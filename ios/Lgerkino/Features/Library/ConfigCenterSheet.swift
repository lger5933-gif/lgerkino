import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Unified Local On-Device Config Center (配置中心 — 借鉴映匣「片源与账号中心」设计，完全脱离电脑):
/// 1. Cloud Drive Accounts (夸克 / UC / 阿里云盘 / 百度 / 移动 / 115 / 天翼 / 123) with one-tap in-app WKWebView sign-in + manual paste
/// 2. Mounted Media Libraries (Alist / OpenList / WebDAV) that appear directly in Cinema's site switcher
/// 3. Built-in LAN Web Config Page (局域网网页配置页面 — QR code + HTTP server to push subscriptions/cookies/mounts from any browser)
/// 4. Batch CatVod `config.json` import/export & direct jump to Source Manager / iPhone ↔ iPad Sync
struct ConfigCenterSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    enum ConfigTab: String, CaseIterable, Identifiable {
        case cloudDrives = "网盘账号"
        case mountedLibs = "挂载片库"
        case lanWebConfig = "网页配置"
        case importSync = "导入同步"
        var id: String { rawValue }
    }

    let initialTab: ConfigTab
    let initialProvider: CloudDriveProvider?
    let onOpenSyncCenter: (() -> Void)?
    let onOpenSourceManager: (() -> Void)?

    @State private var selectedTab: ConfigTab
    @State private var selectedProvider: CloudDriveProvider
    @State private var editingCredential: CloudDriveCredential = CloudDriveCredential(provider: .quark)
    @State private var isVerifyingProvider: Bool = false
    @State private var showManualEditor: Bool = false
    @State private var webLoginProvider: CloudDriveProvider?

    // Mounted Alist / WebDAV editor state
    @State private var showingMountEditor: Bool = false
    @State private var editingMount: MountedDriveSource?
    @State private var testingMountId: String?

    // Built-in LAN Web Config Page server
    @StateObject private var lanWebServer = LANWebConfigServer()
    @State private var isApplyingLANSubmission: Bool = false
    @State private var catPawWebsiteBundleURL: URL?
    @State private var showingCatPawWebsite: Bool = false

    // JSON import state
    @State private var configJSONInput: String = ""
    @State private var tmdbTokenInput: String = ""
    @State private var omdbKeyInput: String = ""
    @State private var mdblistKeyInput: String = ""
    @State private var tmdbBaseInput: String = ""
    @State private var tmdbImageBaseInput: String = ""
    @State private var isVerifyingTMDB: Bool = false
    @State private var tmdbDiagnosis: String?

    @State private var bannerMessage: String?
    @State private var bannerIsError: Bool = false

    private let qualityOptions = ["原画", "4K", "1080P", "720P"]
    private static let ciContext = CIContext()

    private var activeCatPawBundleURL: URL? {
        if let active = container.activeSite, active.apiType == 14, let raw = active.baseUrl, let u = URL(string: raw) {
            return u
        }
        for site in container.store.mergedSites(includeHidden: true) where site.apiType == 14 {
            if let raw = site.baseUrl, let u = URL(string: raw) {
                return u
            }
        }
        for sub in container.store.subscriptions where CatPawBundleHelper.isCatPawSubscriptionURL(sub.url) {
            if let u = URL(string: sub.url) {
                return u
            }
        }
        return nil
    }

    init(
        initialTab: ConfigTab = .cloudDrives,
        initialProvider: CloudDriveProvider? = nil,
        onOpenSyncCenter: (() -> Void)? = nil,
        onOpenSourceManager: (() -> Void)? = nil
    ) {
        self.initialTab = initialTab
        self.initialProvider = initialProvider
        self.onOpenSyncCenter = onOpenSyncCenter
        self.onOpenSourceManager = onOpenSourceManager
        _selectedTab = State(initialValue: initialTab)
        _selectedProvider = State(initialValue: initialProvider ?? .quark)
        _showManualEditor = State(initialValue: initialProvider != nil)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.74)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let bannerMessage {
                            bannerCard(text: bannerMessage, isError: bannerIsError)
                        }

                        if let bundleURL = activeCatPawBundleURL {
                            HStack(spacing: 12) {
                                KinoTelemetryBadge("猫源配置", tone: .amber, showDot: true)
                                Spacer()
                                KinoAmberButton("打开 /website", icon: "globe") {
                                    catPawWebsiteBundleURL = bundleURL
                                    showingCatPawWebsite = true
                                }
                            }
                            .padding(14)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.84, highlighted: true)
                        }

                        Picker("配置分区", selection: $selectedTab) {
                            ForEach(ConfigTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)

                        switch selectedTab {
                        case .cloudDrives:
                            cloudDrivesSection
                        case .mountedLibs:
                            mountedLibrariesSection
                        case .lanWebConfig:
                            lanWebConfigSection
                        case .importSync:
                            importAndSyncSection
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("配置中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        lanWebServer.stop()
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                if selectedTab == .mountedLibs {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            KinoHaptics.shared.tap()
                            editingMount = nil
                            showingMountEditor = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                        }
                    }
                } else if selectedTab == .lanWebConfig {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            KinoHaptics.shared.tap()
                            lanWebServer.start()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                        }
                        .accessibilityLabel("重新开启配置服务")
                    }
                }
            }
            .sheet(isPresented: $showingMountEditor) {
                MountedDriveEditorSheet(existing: editingMount) { saved in
                    container.store.upsertMountedDrive(saved)
                    KinoHaptics.shared.success()
                    showBanner("已挂载「\(saved.name)」，现已同步显示在「影院」站点列表中", isError: false)
                }
                .environmentObject(container)
            }
            #if canImport(WebKit) && canImport(UIKit)
            .sheet(item: $webLoginProvider) { provider in
                CloudDriveWebLoginSheet(provider: provider) { capturedCredential in
                    handleWebLoginCaptured(provider: provider, credential: capturedCredential)
                }
            }
            .sheet(isPresented: $showingCatPawWebsite) {
                CatPawConfigWebSheet(
                    title: "猫源内置配置中心",
                    bundleURL: catPawWebsiteBundleURL ?? activeCatPawBundleURL
                )
            }
            #endif
        }
        .kinoThemedColorScheme()
        .onAppear {
            loadProviderIntoEditor(selectedProvider)
            syncMetadataCredentialEditors()
            if selectedTab == .lanWebConfig && !lanWebServer.isListening {
                lanWebServer.start()
            }
        }
        .onDisappear {
            lanWebServer.stop()
        }
        .onChange(of: selectedProvider) { next in
            loadProviderIntoEditor(next)
        }
        .onChange(of: selectedTab) { next in
            if next == .lanWebConfig {
                if !lanWebServer.isListening {
                    lanWebServer.start()
                }
            } else if lanWebServer.isListening {
                lanWebServer.stop()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background && lanWebServer.isListening {
                lanWebServer.stop(reason: "应用退到后台时已自动关闭本地配置页面，回到前台点击下方可重新开启。")
            }
        }
    }

    // MARK: - Banner

    private func bannerCard(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? KinoTheme.Palette.amber : KinoTheme.Palette.onlineGreen)
            Text(text)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                withAnimation(KinoTheme.Motion.standard) { bannerMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.86, highlighted: isError)
    }

    // MARK: - Tab 1: Cloud Drive Accounts (In-App Web Sign-In + Manual Advanced)

    private var cloudDrivesSection: some View {
        let cfg = container.store.cloudDriveConfig
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                KinoSectionHeader("网盘账号")
                Spacer()
                KinoTelemetryBadge(
                    "\(cfg.configuredProvidersCount)/\(CloudDriveProvider.allCases.count)",
                    tone: cfg.configuredProvidersCount > 0 ? .online : .neutral
                )
            }

            // Yingxia-style Cloud Drive Accounts list with direct Web Sign-In button per provider
            VStack(spacing: 0) {
                ForEach(KinoIndexed(CloudDriveProvider.allCases), id: \.element.id) { index, provider in
                    cloudDriveAccountRow(provider)
                    if index < CloudDriveProvider.allCases.count - 1 {
                        Rectangle()
                            .fill(KinoTheme.Palette.hairlineSubtle)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                }
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)

            // Expandable Manual Cookie / Token & Transfer Folder settings
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(KinoTheme.Motion.standard) {
                        showManualEditor.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .frame(width: 30, height: 30)
                            .background(KinoTheme.Palette.amberGlow, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("高级：手动粘贴 Cookie / Token 与转存设置")
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Text("当前编辑：\(selectedProvider.displayName)")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: showManualEditor ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                    .padding(14)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.74, highlighted: showManualEditor)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                if showManualEditor {
                    providerEditorCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func cloudDriveAccountRow(_ provider: CloudDriveProvider) -> some View {
        let saved = container.store.cloudDriveConfig.credential(for: provider)
        let isReady = saved.isConfigured
        let isSelected = selectedProvider == provider

        return HStack(spacing: 11) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: provider.iconName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isReady ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(
                        (isReady ? KinoTheme.Palette.amberGlow : KinoTheme.Palette.surfaceElevated),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                if isReady {
                    Circle()
                        .fill(KinoTheme.Palette.onlineGreen)
                        .frame(width: 8, height: 8)
                        .offset(x: 2, y: -2)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.displayName)
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    if isReady {
                        KinoTelemetryBadge("已登录", tone: .online)
                    }
                }
                if let msg = saved.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.onlineGreen.opacity(0.9))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            #if canImport(WebKit) && canImport(UIKit)
            Button {
                KinoHaptics.shared.tap()
                selectedProvider = provider
                webLoginProvider = provider
            } label: {
                Text(isReady ? "重登" : "网页登录")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isReady ? KinoTheme.Palette.textPrimary : Color(hex: 0x0B0C10))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background {
                        if isReady {
                            Capsule(style: .continuous).fill(KinoTheme.Palette.surfaceElevated)
                        } else {
                            Capsule(style: .continuous).fill(KinoTheme.Palette.amberButtonGradient)
                        }
                    }
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            #endif

            Button {
                KinoHaptics.shared.selection()
                withAnimation(KinoTheme.Motion.standard) {
                    selectedProvider = provider
                    showManualEditor = true
                }
            } label: {
                Image(systemName: isSelected && showManualEditor ? "slider.horizontal.3" : "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isSelected && showManualEditor ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .padding(5)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            .accessibilityLabel("手动编辑 \(provider.displayName)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var providerEditorCard: some View {
        let provider = selectedProvider
        let saved = container.store.cloudDriveConfig.credential(for: provider)

        return VStack(alignment: .leading, spacing: 14) {
            // Provider quick-switch strip inside manual editor
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(CloudDriveProvider.allCases) { item in
                        let sel = item == selectedProvider
                        Button {
                            KinoHaptics.shared.selection()
                            selectedProvider = item
                        } label: {
                            Text(item.shortName)
                                .font(.system(size: 12, weight: sel ? .semibold : .medium))
                                .foregroundStyle(sel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background {
                                    Capsule(style: .continuous)
                                        .fill(sel ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    }
                }
            }

            HStack {
                HStack(spacing: 8) {
                    Image(systemName: provider.iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    Text(provider.displayName)
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                Spacer()
                KinoTelemetryBadge(saved.isConfigured ? "已挂载" : "未配置", tone: saved.isConfigured ? .online : .neutral, showDot: saved.isConfigured)
            }

            if let status = saved.statusMessage, !status.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(KinoTheme.Palette.onlineGreen).frame(width: 6, height: 6)
                    Text(status)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.onlineGreen)
                }
            }

            // Primary Cookie / Token field
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(provider.credentialLabel)
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    Spacer()
                    #if canImport(UIKit)
                    Button {
                        if let paste = UIPasteboard.general.string {
                            editingCredential.cookieOrToken = paste.trimmingCharacters(in: .whitespacesAndNewlines)
                            KinoHaptics.shared.tap()
                        }
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    #endif
                }

                TextEditor(text: $editingCredential.cookieOrToken)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 86, maxHeight: 130)
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.8)
            }

            if provider.needsAccountPassword {
                inputField(title: "网盘账号 / 手机号（可选）", placeholder: "输入账号", text: $editingCredential.account)
                VStack(alignment: .leading, spacing: 5) {
                    Text("密码（可选）")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    SecureField("输入密码", text: $editingCredential.password)
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                }
            }

            if provider.supportsTransferFolder {
                inputField(title: "播放转存目录名", placeholder: "Lgerkino", text: $editingCredential.transferFolderName)

                VStack(alignment: .leading, spacing: 6) {
                    Text("优先播放画质")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    HStack(spacing: 8) {
                        ForEach(qualityOptions, id: \.self) { q in
                            let sel = editingCredential.preferredQuality == q
                            Button {
                                KinoHaptics.shared.selection()
                                editingCredential.preferredQuality = q
                            } label: {
                                Text(q)
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(sel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(sel ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                }

                Toggle("自动清理转存缓存", isOn: $editingCredential.autoCleanTempFiles)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .tint(KinoTheme.Palette.amber)
            }

            HStack(spacing: 10) {
                KinoAmberButton("保存配置", icon: "checkmark.circle.fill") {
                    saveCurrentProvider()
                }
                .frame(maxWidth: .infinity)

                KinoGlassButton(isVerifyingProvider ? "校验中..." : "校验状态", icon: "checkmark.shield") {
                    Task { await verifyCurrentProvider() }
                }
                .disabled(isVerifyingProvider)
            }

            if saved.isConfigured {
                Button(role: .destructive) {
                    KinoHaptics.shared.warning()
                    container.store.clearCloudDriveCredential(for: provider)
                    loadProviderIntoEditor(provider)
                    showBanner("已清除「\(provider.displayName)」本地凭证", isError: false)
                } label: {
                    Text("退出并清除当前网盘凭证")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.liveRed.opacity(0.9))
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78)
    }

    // MARK: - Tab 2: Mounted Alist / OpenList / WebDAV Media Libraries

    private var mountedLibrariesSection: some View {
        let drives = container.store.cloudDriveConfig.mountedDrives
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                KinoTelemetryBadge("Alist / WebDAV", tone: .amber, showDot: true)
                Spacer()
                KinoAmberButton("添加挂载", icon: "externaldrive.badge.plus") {
                    editingMount = nil
                    showingMountEditor = true
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)

            if drives.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(KinoTheme.Palette.amber.opacity(0.8))
                    Text("暂未挂载片库")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.66)
            } else {
                ForEach(drives) { drive in
                    mountedDriveCard(drive)
                }
            }
        }
    }

    private func mountedDriveCard(_ drive: MountedDriveSource) -> some View {
        let isTesting = testingMountId == drive.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(drive.name)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        KinoTelemetryBadge(drive.kind.badgeTitle, tone: .amber)
                    }
                    Text("\(drive.serverURL) · 根目录 \(drive.rootPath)")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { drive.enabled },
                    set: { enabled in
                        var copy = drive
                        copy.enabled = enabled
                        container.store.upsertMountedDrive(copy)
                    }
                ))
                .labelsHidden()
                .tint(KinoTheme.Palette.amber)
            }

            HStack(spacing: 8) {
                Button {
                    let site = drive.toSiteConfig(order: -100)
                    container.selectSite(site)
                    container.selectTab(.cinema)
                    dismiss()
                } label: {
                    Label("打开片库", systemImage: "play.rectangle.fill")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(Color(hex: 0x0B0C10))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                }

                Button {
                    Task { await testMount(drive) }
                } label: {
                    HStack(spacing: 4) {
                        if isTesting {
                            KinoIrisLoader().scaleEffect(0.7).tint(KinoTheme.Palette.onlineGreen)
                        } else {
                            Image(systemName: "checkmark.shield").font(.system(size: 11))
                        }
                        Text(isTesting ? "测试中" : "测试")
                            .font(KinoTheme.Typography.metaMedium)
                    }
                    .foregroundStyle(KinoTheme.Palette.onlineGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(KinoTheme.Palette.onlineGreen.opacity(0.14), in: Capsule(style: .continuous))
                }
                .disabled(isTesting)

                Button {
                    editingMount = drive
                    showingMountEditor = true
                } label: {
                    Text("编辑")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(KinoTheme.Palette.surfaceElevated, in: Capsule(style: .continuous))
                }

                Spacer()

                Button(role: .destructive) {
                    KinoHaptics.shared.warning()
                    container.store.removeMountedDrive(id: drive.id)
                    showBanner("已移除挂载「\(drive.name)」", isError: false)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(KinoTheme.Palette.liveRed.opacity(0.85))
                        .padding(6)
                }
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.76)
    }

    // MARK: - Tab 3: Built-in LAN Web Config Page (局域网网页配置页面)

    private var lanWebConfigSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Pending incoming submission confirmation card
            if let pending = lanWebServer.pendingSubmission {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                        Text("收到网页配置推送")
                            .font(KinoTheme.Typography.sectionTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Spacer()
                        KinoTelemetryBadge("待确认", tone: .amber, showDot: true)
                    }

                    Text(pending.summaryTitle)
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.amberBright)

                    Text(pending.summaryDetail)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        KinoAmberButton(isApplyingLANSubmission ? "应用中..." : "确认应用", icon: "checkmark.circle.fill") {
                            Task { await applyLANSubmission(pending) }
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(isApplyingLANSubmission)

                        KinoGlassButton("忽略", icon: "xmark") {
                            lanWebServer.pendingSubmission = nil
                            KinoHaptics.shared.selection()
                        }
                        .disabled(isApplyingLANSubmission)
                    }
                }
                .padding(16)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.88, highlighted: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    KinoTelemetryBadge("局域网网页配置", tone: .amber, showDot: true)
                    Spacer()
                    switch lanWebServer.state {
                    case .listening:
                        KinoTelemetryBadge("运行中", tone: .online, showDot: true)
                    case .starting:
                        KinoTelemetryBadge("启动中", tone: .amber)
                    default:
                        KinoTelemetryBadge("已停止", tone: .neutral)
                    }
                }

                switch lanWebServer.state {
                case .starting:
                    HStack(spacing: 10) {
                        KinoIrisLoader().tint(KinoTheme.Palette.amber)
                        Text("正在启动本地配置页面服务...")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)

                case .listening(let url, let code, let expiresAt):
                    VStack(spacing: 14) {
                        #if canImport(UIKit)
                        if let qrImage = generateQRCodeImage(from: url.absoluteString) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 190, height: 190)
                                .padding(14)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        #endif

                        VStack(spacing: 4) {
                            Text(url.absoluteString)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .multilineTextAlignment(.center)
                                .textSelection(.enabled)

                            Text("安全访问码：\(code) · 自动停止时间：\(expiresAt.formatted(date: .omitted, time: .shortened))")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }

                        HStack(spacing: 10) {
                            #if canImport(UIKit)
                            KinoGlassButton("复制网址", icon: "doc.on.doc") {
                                UIPasteboard.general.string = url.absoluteString
                                KinoHaptics.shared.success()
                                showBanner("已复制本地配置页面网址到剪贴板", isError: false)
                            }
                            #endif

                            KinoAmberButton("在 Safari 打开", icon: "safari") {
                                openURL(url)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity)

                case .idle, .stopped:
                    VStack(spacing: 12) {
                        if case .stopped(let reason) = lanWebServer.state, !reason.isEmpty {
                            Text(reason)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.amber)
                                .multilineTextAlignment(.center)
                        }
                        KinoAmberButton("启动局域网网页配置页面", icon: "network") {
                            lanWebServer.start()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78)
        }
    }

    // MARK: - Tab 4: Import / Export & iPhone <-> iPad Sync

    private var importAndSyncSection: some View {
        let syncEnabled = container.store.cloudDriveConfig.syncConfigAcrossDevices
        return VStack(alignment: .leading, spacing: 14) {
            // Quick navigation shortcuts to Source Manager & Sync Center
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("手机 ↔ 平板同步与片源管理", badge: syncEnabled ? "同步已开启" : "仅本机")

                Toggle(isOn: Binding(
                    get: { container.store.cloudDriveConfig.syncConfigAcrossDevices },
                    set: { container.store.setSyncCloudDriveConfigAcrossDevices($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双端同步包含网盘凭证与挂载片库")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("在手机配置好后，通过 iCloud 一键同步到平板，平板免重复配置。")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                HStack(spacing: 10) {
                    if let onOpenSourceManager {
                        KinoGlassButton("管理订阅源", icon: "server.rack") {
                            lanWebServer.stop()
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                onOpenSourceManager()
                            }
                        }
                    }
                    if let onOpenSyncCenter {
                        KinoAmberButton("同步到平板", icon: "iphone.and.arrow.forward") {
                            lanWebServer.stop()
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                onOpenSyncCenter()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78)

            // Optional TMDB / OMDb Discover metadata tokens
            VStack(alignment: .leading, spacing: 10) {
                KinoSectionHeader("发现页元数据与多站评分 (可选)", badge: container.tmdbToken.isEmpty ? "双擎默认" : "TMDB 已启用")

                Text("默认开箱直连豆瓣榜单与 Bangumi 放送表；选填 TMDB Token 与 OMDb Key 可解锁「本周趋势」、剧照 Logo、分集简介及 IMDb / 烂番茄 / Metacritic 评分条。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("TMDB Read Token (eyJ...) 或 API Key", text: $tmdbTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                TextField("OMDb API Key（可选）", text: $omdbKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                TextField("MDbList API Key（可选，一次补齐七大评分）", text: $mdblistKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                HStack(spacing: 9) {
                    TextField("TMDB 自定义反代（可选）", text: $tmdbBaseInput)
                    TextField("图片 CDN（可选）", text: $tmdbImageBaseInput)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 12, design: .monospaced))
                .padding(10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                if let tmdbDiagnosis {
                    Text(tmdbDiagnosis)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(bannerIsError ? Color.red.opacity(0.9) : KinoTheme.Palette.textSecondary)
                }

                HStack(spacing: 10) {
                    KinoAmberButton(
                        isVerifyingTMDB ? "验证中…" : "验证并保存刷新",
                        icon: "checkmark.shield"
                    ) {
                        verifyAndSaveMetadataCredentials()
                    }
                    .disabled(isVerifyingTMDB)

                    Button {
                        tmdbTokenInput = ""
                        omdbKeyInput = ""
                        mdblistKeyInput = ""
                        container.tmdbToken = ""
                        container.omdbApiKey = ""
                        container.mdblistApiKey = ""
                        tmdbDiagnosis = nil
                    } label: {
                        Text("清除密钥")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.66)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78)

            // Paste CatVod / TVBox config.json
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KinoSectionHeader("批量导入 / 导出配置中心 JSON")
                    Spacer()
                    #if canImport(UIKit)
                    Button {
                        if let str = UIPasteboard.general.string {
                            configJSONInput = str
                            KinoHaptics.shared.tap()
                        }
                    } label: {
                        Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    #endif
                }

                Text("支持直接粘贴电脑端配置中心 JSON（含 quark / uc / ali / pan115 / tianyi / pan123 / baidu / alist / mountedDrives 字段），一键批量导入。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextEditor(text: $configJSONInput)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 130)
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.8)

                HStack(spacing: 10) {
                    KinoAmberButton("导入 JSON 配置", icon: "square.and.arrow.down") {
                        do {
                            let count = try container.store.importCatVodConfigCenterJSON(configJSONInput)
                            if count > 0 {
                                loadProviderIntoEditor(selectedProvider)
                                KinoHaptics.shared.success()
                                showBanner("已成功导入 \(count) 项网盘挂载配置，可直接同步到平板", isError: false)
                            } else {
                                showBanner("未在 JSON 中识别到有效的网盘字段", isError: true)
                            }
                        } catch {
                            KinoHaptics.shared.error()
                            showBanner(error.localizedDescription, isError: true)
                        }
                    }
                    .disabled(configJSONInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    #if canImport(UIKit)
                    KinoGlassButton("复制导出 JSON", icon: "doc.on.doc") {
                        let exported = container.store.cloudDriveConfig.exportCatVodConfigJSON()
                        UIPasteboard.general.string = exported
                        KinoHaptics.shared.success()
                        showBanner("已复制当前配置中心 JSON 到剪贴板", isError: false)
                    }
                    #endif
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
        }
    }

    // MARK: - Helpers & Actions

    private func inputField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField(placeholder, text: text)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
        }
    }

    private func loadProviderIntoEditor(_ provider: CloudDriveProvider) {
        editingCredential = container.store.cloudDriveConfig.credential(for: provider)
    }

    private func handleWebLoginCaptured(provider: CloudDriveProvider, credential: String) {
        var existing = container.store.cloudDriveConfig.credential(for: provider)
        existing.provider = provider
        existing.cookieOrToken = credential
        existing.enabled = true
        if existing.transferFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            existing.transferFolderName = "Lgerkino"
        }
        existing.statusMessage = "网页登录成功"
        container.store.updateCloudDriveCredential(existing)
        selectedProvider = provider
        editingCredential = existing
        showBanner("已通过网页登录保存「\(provider.displayName)」凭证，正在校验账号状态...", isError: false)

        Task {
            do {
                let verified = try await container.cloudDriveService.verifyCredential(existing)
                var updated = container.store.cloudDriveConfig.credential(for: provider)
                updated.statusMessage = verified
                container.store.updateCloudDriveCredential(updated)
                if selectedProvider == provider {
                    editingCredential = updated
                }
                showBanner(verified, isError: false)
            } catch {
                // Keep saved credential even if live verification endpoint fluctuates
                showBanner("已保存「\(provider.displayName)」网页登录凭证（\(error.localizedDescription)）", isError: false)
            }
        }
    }

    private func applyLANSubmission(_ submission: LANWebConfigSubmission) async {
        isApplyingLANSubmission = true
        defer { isApplyingLANSubmission = false }

        switch submission {
        case .subscription(let url, let name):
            let fallbackName = URL(string: url)?.host ?? "网页推送订阅"
            let item = SubscriptionItem(
                id: "sub-\(Int(Date().timeIntervalSince1970 * 1000))",
                name: name.isEmpty ? fallbackName : name,
                url: url,
                type: .tvbox,
                enabled: true
            )
            container.store.upsertSubscription(item)
            do {
                let res = try await container.refreshSubscription(item)
                if !res.multiRepoEntries.isEmpty && res.sites.isEmpty, let first = res.multiRepoEntries.first {
                    var subCopy = item
                    subCopy.name = first.name
                    subCopy.url = first.url
                    subCopy.lastError = nil
                    container.store.upsertSubscription(subCopy)
                    let nested = try await container.refreshSubscription(subCopy)
                    KinoHaptics.shared.success()
                    showBanner("已自动展开多仓首条「\(subCopy.name)」：\(nested.sites.count) 个站点\(nested.liveSources.isEmpty ? "" : "、\(nested.liveSources.count) 个直播源")", isError: false)
                } else {
                    KinoHaptics.shared.success()
                    showBanner(
                        res.warning ?? "已导入订阅「\(item.name)」：\(res.sites.count) 个点播站点\(res.liveSources.isEmpty ? "" : "、\(res.liveSources.count) 个直播源")",
                        isError: res.sites.isEmpty && res.liveSources.isEmpty
                    )
                }
            } catch {
                KinoHaptics.shared.error()
                showBanner("订阅已保存但刷新失败：\(error.localizedDescription)", isError: true)
            }

        case .cloudDrive(let provider, let cred, let folder):
            var entry = container.store.cloudDriveConfig.credential(for: provider)
            entry.provider = provider
            entry.cookieOrToken = cred
            entry.transferFolderName = folder
            entry.enabled = true
            entry.statusMessage = "已通过局域网网页推送"
            container.store.updateCloudDriveCredential(entry)
            selectedProvider = provider
            editingCredential = entry
            KinoHaptics.shared.success()
            showBanner("已保存网页推送的「\(provider.displayName)」凭证", isError: false)

        case .mountedDrive(let name, let kind, let serverURL, let rootPath, let username, let password, let token):
            let mount = MountedDriveSource(
                id: "mount-\(Int(Date().timeIntervalSince1970 * 1000))",
                name: name,
                kind: kind,
                serverURL: serverURL,
                rootPath: rootPath,
                username: username,
                password: password,
                token: token,
                enabled: true
            )
            container.store.upsertMountedDrive(mount)
            KinoHaptics.shared.success()
            showBanner("已挂载「\(mount.name)」，现已显示在影院片源列表中", isError: false)

        case .configJSON(let rawJSON):
            do {
                let count = try container.store.importCatVodConfigCenterJSON(rawJSON)
                loadProviderIntoEditor(selectedProvider)
                KinoHaptics.shared.success()
                showBanner(count > 0 ? "已导入 \(count) 项网盘/挂载配置" : "未在 JSON 中识别到有效字段", isError: count == 0)
            } catch {
                KinoHaptics.shared.error()
                showBanner(error.localizedDescription, isError: true)
            }
        }

        lanWebServer.pendingSubmission = nil
    }

    private func saveCurrentProvider() {
        var copy = editingCredential
        copy.provider = selectedProvider
        copy.cookieOrToken = copy.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.account = copy.account.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.password = copy.password.trimmingCharacters(in: .whitespacesAndNewlines)
        if copy.transferFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.transferFolderName = "Lgerkino"
        }
        copy.enabled = !copy.cookieOrToken.isEmpty || (!copy.account.isEmpty && !copy.password.isEmpty)
        container.store.updateCloudDriveCredential(copy)
        KinoHaptics.shared.success()
        showBanner("已保存「\(selectedProvider.displayName)」本地配置，可通过 iCloud 一键同步到平板", isError: false)
    }

    private func verifyCurrentProvider() async {
        saveCurrentProvider()
        isVerifyingProvider = true
        defer { isVerifyingProvider = false }
        let current = container.store.cloudDriveConfig.credential(for: selectedProvider)
        do {
            let msg = try await container.cloudDriveService.verifyCredential(current)
            var updated = current
            updated.statusMessage = msg
            container.store.updateCloudDriveCredential(updated)
            editingCredential = updated
            KinoHaptics.shared.success()
            showBanner(msg, isError: false)
        } catch {
            KinoHaptics.shared.error()
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func testMount(_ drive: MountedDriveSource) async {
        testingMountId = drive.id
        defer { testingMountId = nil }
        do {
            let msg = try await container.cloudDriveService.testMountedDrive(drive)
            KinoHaptics.shared.success()
            showBanner(msg, isError: false)
        } catch {
            KinoHaptics.shared.error()
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func showBanner(_ text: String, isError: Bool) {
        withAnimation(KinoTheme.Motion.standard) {
            bannerIsError = isError
            bannerMessage = text
        }
    }

    private func syncMetadataCredentialEditors() {
        tmdbTokenInput = container.tmdbToken
        omdbKeyInput = container.omdbApiKey
        mdblistKeyInput = container.mdblistApiKey
        tmdbBaseInput = container.tmdbCustomBaseURL
        tmdbImageBaseInput = container.tmdbCustomImageBaseURL
    }

    private func verifyAndSaveMetadataCredentials() {
        let cleanTMDB = TMDBMetadataClient.sanitizeToken(tmdbTokenInput)
        let cleanBase = tmdbBaseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        isVerifyingTMDB = true
        Task {
            if !cleanTMDB.isEmpty {
                let result = await TMDBMetadataClient.verifyConnection(
                    token: cleanTMDB,
                    baseURL: cleanBase.isEmpty ? nil : cleanBase
                )
                switch result {
                case .success(let diagnosis):
                    tmdbDiagnosis = "\(diagnosis.authMode.displayName) · \(diagnosis.endpointHost) · \(diagnosis.latencyMilliseconds) ms"
                    bannerIsError = false
                    KinoHaptics.shared.success()
                case .failure(let error):
                    tmdbDiagnosis = error.localizedDescription
                    bannerIsError = true
                    isVerifyingTMDB = false
                    showBanner(error.localizedDescription, isError: true)
                    KinoHaptics.shared.error()
                    return
                }
            } else {
                tmdbDiagnosis = "未配置 TMDB，继续使用豆瓣与 Bangumi 数据"
                bannerIsError = false
            }

            container.tmdbToken = cleanTMDB
            container.omdbApiKey = omdbKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            container.mdblistApiKey = mdblistKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            container.tmdbCustomBaseURL = cleanBase
            container.tmdbCustomImageBaseURL = tmdbImageBaseInput.trimmingCharacters(in: .whitespacesAndNewlines)
            await container.discoverService.loadAll(
                tmdbToken: cleanTMDB,
                forceRefresh: true,
                omdbApiKey: container.omdbApiKey,
                mdblistApiKey: container.mdblistApiKey,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
            isVerifyingTMDB = false
            showBanner(tmdbDiagnosis ?? "元数据凭证已保存", isError: false)
        }
    }

    #if canImport(UIKit)
    private func generateQRCodeImage(from text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = Self.ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    #endif
}

// MARK: - Add / Edit Mounted Alist / OpenList / WebDAV Drive Sheet

private struct MountedDriveEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: MountedDriveSource?
    let onSave: (MountedDriveSource) -> Void

    @State private var name: String = ""
    @State private var kind: MountedDriveKind = .alist
    @State private var serverURL: String = ""
    @State private var rootPath: String = "/"
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var token: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("协议类型", selection: $kind) {
                            ForEach(MountedDriveKind.allCases) { k in
                                Text(k.displayName).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            presetChip("Alist / OpenList") {
                                kind = .alist
                                if serverURL.isEmpty { serverURL = "https://your-alist.com" }
                                rootPath = "/"
                            }
                            presetChip("坚果云 WebDAV") {
                                kind = .webdav
                                serverURL = "https://dav.jianguoyun.com/dav/"
                                rootPath = "/"
                            }
                            presetChip("局域网 NAS") {
                                kind = .webdav
                                serverURL = "http://192.168.1.10:5005/"
                                rootPath = "/"
                            }
                        }

                        fieldRow("挂载名称", placeholder: "如：我的 4K 网盘片库", text: $name)
                        fieldRow("服务器地址", placeholder: kind == .alist ? "https://alist.yourdomain.com" : "https://dav.example.com/dav/", text: $serverURL)
                        fieldRow("起始目录路径", placeholder: "/", text: $rootPath)
                        fieldRow("账号（公开目录可留空）", placeholder: "用户名或邮箱", text: $username)

                        VStack(alignment: .leading, spacing: 5) {
                            Text("密码 / 应用专用密码（可选）")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                            SecureField("输入密码或访问密码", text: $password)
                                .font(KinoTheme.Typography.body)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                        }

                        if kind == .alist {
                            fieldRow("Alist API Token（可选，优先于账号密码）", placeholder: "alist-...", text: $token)
                        }

                        KinoAmberButton(existing == nil ? "保存并挂载到影院" : "更新挂载配置", icon: "checkmark.circle.fill") {
                            let cleanURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !cleanURL.isEmpty else { return }
                            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            let fallbackName = URL(string: cleanURL)?.host ?? kind.displayName
                            let item = MountedDriveSource(
                                id: existing?.id ?? "mount-\(Int(Date().timeIntervalSince1970 * 1000))",
                                name: cleanName.isEmpty ? fallbackName : cleanName,
                                kind: kind,
                                serverURL: cleanURL,
                                rootPath: rootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : rootPath.trimmingCharacters(in: .whitespacesAndNewlines),
                                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                password: password.trimmingCharacters(in: .whitespacesAndNewlines),
                                token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                enabled: existing?.enabled ?? true
                            )
                            onSave(item)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(18)
                }
            }
            .navigationTitle(existing == nil ? "挂载本地网盘片库" : "编辑挂载网盘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .kinoThemedColorScheme()
        .onAppear {
            if let existing {
                name = existing.name
                kind = existing.kind
                serverURL = existing.serverURL
                rootPath = existing.rootPath
                username = existing.username
                password = existing.password
                token = existing.token
            }
        }
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.selection()
            action()
        } label: {
            Text(title)
                .font(KinoTheme.Typography.micro)
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
    }

    private func fieldRow(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField(placeholder, text: text)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
        }
    }
}
