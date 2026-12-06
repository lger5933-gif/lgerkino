import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Local On-Device Config Center (配置中心 — 脱离电脑、本地网盘挂载 & 手机↔平板自动同步):
/// 1. Cloud Drive Credentials (夸克 / UC / 阿里云盘 / 115 / 天翼 / 移动 / 123 / 百度) with live verification
/// 2. Mounted Media Libraries (Alist / OpenList / WebDAV) that appear directly in Cinema's site switcher
/// 3. One-tap desktop CatVod `config.json` import/export & direct jump to iPhone ↔ iPad Sync
struct ConfigCenterSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    enum ConfigTab: String, CaseIterable, Identifiable {
        case cloudDrives = "网盘凭证"
        case mountedLibs = "挂载片库"
        case importSync = "导入与同步"
        var id: String { rawValue }
    }

    let initialTab: ConfigTab
    let initialProvider: CloudDriveProvider?
    let onOpenSyncCenter: (() -> Void)?

    @State private var selectedTab: ConfigTab
    @State private var selectedProvider: CloudDriveProvider
    @State private var editingCredential: CloudDriveCredential = CloudDriveCredential(provider: .quark)
    @State private var isVerifyingProvider: Bool = false

    // Mounted Alist / WebDAV editor state
    @State private var showingMountEditor: Bool = false
    @State private var editingMount: MountedDriveSource?
    @State private var testingMountId: String?

    // JSON import state
    @State private var configJSONInput: String = ""

    @State private var bannerMessage: String?
    @State private var bannerIsError: Bool = false

    private let qualityOptions = ["原画", "4K", "1080P", "720P"]

    init(
        initialTab: ConfigTab = .cloudDrives,
        initialProvider: CloudDriveProvider? = nil,
        onOpenSyncCenter: (() -> Void)? = nil
    ) {
        self.initialTab = initialTab
        self.initialProvider = initialProvider
        self.onOpenSyncCenter = onOpenSyncCenter
        _selectedTab = State(initialValue: initialTab)
        _selectedProvider = State(initialValue: initialProvider ?? .quark)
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
                    Button("完成") { dismiss() }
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
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadProviderIntoEditor(selectedProvider)
        }
        .onChange(of: selectedProvider) { next in
            loadProviderIntoEditor(next)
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

    // MARK: - Tab 1: Cloud Drive Credentials

    private var cloudDrivesSection: some View {
        let cfg = container.store.cloudDriveConfig
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    KinoTelemetryBadge("本地网盘直连", tone: .amber, showDot: true)
                    Spacer()
                    KinoTelemetryBadge(
                        "\(cfg.configuredProvidersCount) / \(CloudDriveProvider.allCases.count) 已配置",
                        tone: cfg.configuredProvidersCount > 0 ? .online : .neutral
                    )
                }
                Text("无需电脑与远程服务：直接在本机填入网盘 Cookie 或 Token，打开网盘影视站即可本地转存并原画播放；配置完成后可一键同步到 iPad。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)

            // Provider Selector Grid (4 columns on wide screens / 2 rows x 4 on iPhone)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(CloudDriveProvider.allCases) { provider in
                    let isSelected = selectedProvider == provider
                    let isReady = cfg.isConfigured(provider)
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            selectedProvider = provider
                        }
                    } label: {
                        VStack(spacing: 5) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: provider.iconName)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : (isReady ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textSecondary))
                                if isReady {
                                    Circle()
                                        .fill(KinoTheme.Palette.onlineGreen)
                                        .frame(width: 7, height: 7)
                                        .offset(x: 6, y: -3)
                                }
                            }
                            Text(provider.shortName)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .kinoGlassCard(
                            cornerRadius: KinoTheme.Radius.small,
                            tintOpacity: isSelected ? 0.88 : 0.66,
                            highlighted: isSelected
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }
            }

            // Active Provider Editor Card
            providerEditorCard
        }
    }

    private var providerEditorCard: some View {
        let provider = selectedProvider
        let saved = container.store.cloudDriveConfig.credential(for: provider)

        return VStack(alignment: .leading, spacing: 14) {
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

            Text(provider.helpHint)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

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

                Toggle(isOn: $editingCredential.autoCleanTempFiles) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动清理播放转存缓存")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("避免临时转存文件占满网盘空间")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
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
                    Text("清除当前网盘凭证")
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
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    KinoTelemetryBadge("Alist / OpenList / WebDAV", tone: .amber, showDot: true)
                    Spacer()
                    KinoTelemetryBadge("\(drives.filter(\.enabled).count) 个挂载", tone: drives.isEmpty ? .neutral : .online)
                }
                Text("直接挂载你的 Alist / OpenList 或 WebDAV 网盘（支持坚果云、115/夸克 WebDAV、NAS 等）。挂载后自动作为独立片库出现在「影院」顶部站点切换，点开即可 4K 原画直播。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                KinoAmberButton("添加本地网盘挂载", icon: "externaldrive.badge.plus") {
                    editingMount = nil
                    showingMountEditor = true
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)

            if drives.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(KinoTheme.Palette.amber.opacity(0.8))
                    Text("暂未挂载 Alist / WebDAV 片库")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("添加后可在 iPhone 和 iPad 上直接浏览网盘目录并硬解播放，支持双端自动同步。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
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
                            ProgressView().scaleEffect(0.7).tint(KinoTheme.Palette.onlineGreen)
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

    // MARK: - Tab 3: Import / Export & iPhone <-> iPad Sync

    private var importAndSyncSection: some View {
        let syncEnabled = container.store.cloudDriveConfig.syncConfigAcrossDevices
        return VStack(alignment: .leading, spacing: 14) {
            // Sync toggle & direct jump to iPhone <-> iPad Sync
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("手机 ↔ 平板同步挂载配置", badge: syncEnabled ? "已开启" : "仅本机")

                Toggle(isOn: Binding(
                    get: { container.store.cloudDriveConfig.syncConfigAcrossDevices },
                    set: { container.store.setSyncCloudDriveConfigAcrossDevices($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双端同步包含网盘凭证与挂载片库")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("在手机配置好后，通过局域网直连、GitHub 私有云或 WebDAV 一键同步到平板，平板免重复配置。")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                if let onOpenSyncCenter {
                    KinoAmberButton("立即同步到我的平板", icon: "iphone.and.arrow.forward") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            onOpenSyncCenter()
                        }
                    }
                    .frame(maxWidth: .infinity)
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
        showBanner("已保存「\(selectedProvider.displayName)」本地配置，可在同 Wi-Fi 或云端一键同步到平板", isError: false)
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
        .preferredColorScheme(.dark)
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
