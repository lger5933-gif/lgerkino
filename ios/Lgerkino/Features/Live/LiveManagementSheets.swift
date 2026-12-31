import SwiftUI
import UniformTypeIdentifiers

// MARK: - Angel Live Plugin Repository & Platform Cookie Vault Sheet

struct AngelLiveConfigSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var sourceNameInput: String = ""
    @State private var sourceURLInput: String = ""
    @State private var isSubmitting: Bool = false
    @State private var syncingSourceId: String?
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    @State private var editingCookiePlatform: CookiePlatformTarget?
    @State private var cookieDraft: String = ""
    @State private var qrLoginTarget: QRLoginTarget?
    @State private var showingBilibiliQRLogin = false
    @State private var validatingPlatform: String?

    private struct QRLoginTarget: Identifiable {
        let id: String
        let profile: AngelLiveWebLoginProfile
    }

    private struct CookiePlatformTarget: Identifiable {
        let id: String
        let displayName: String
        let hint: String
    }

    private var knownCookiePlatforms: [CookiePlatformTarget] {
        var map: [String: CookiePlatformTarget] = [
            "bilibili": CookiePlatformTarget(
                id: "bilibili",
                displayName: "哔哩哔哩",
                hint: "点右侧「扫码」用哔哩哔哩 App 登录，解锁原画 / 蓝光；与 B 站模块共享登录态"
            ),
            "douyin": CookiePlatformTarget(
                id: "douyin",
                displayName: "抖音直播",
                hint: "点右侧「扫码」用抖音 App 登录，启用搜索与更稳定的取流；也可手动粘贴 Cookie"
            ),
            "douyu": CookiePlatformTarget(
                id: "douyu",
                displayName: "斗鱼直播",
                hint: "点右侧「扫码」用斗鱼 App 登录，解锁原画 1080P60 / 2K；也可手动粘贴 Cookie"
            ),
            "huya": CookiePlatformTarget(
                id: "huya",
                displayName: "虎牙直播",
                hint: "通常免登录观看，如有特殊房间需求可填入虎牙 Cookie"
            )
        ]

        for plugin in container.store.enabledAngelLivePlugins {
            let pid = plugin.platform.lowercased()
            if map[pid] == nil {
                map[pid] = CookiePlatformTarget(
                    id: pid,
                    displayName: plugin.platformName,
                    hint: plugin.authReason ?? "粘贴对应平台网页端 Cookie 字符串"
                )
            }
        }

        let preferredOrder = ["bilibili", "douyin", "douyu", "huya"]
        return map.values.sorted { lhs, rhs in
            let li = preferredOrder.firstIndex(of: lhs.id) ?? 99
            let ri = preferredOrder.firstIndex(of: rhs.id) ?? 99
            if li != ri { return li < ri }
            return lhs.displayName < rhs.displayName
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    addSourceSection
                    bannerSection
                    sourcesListSection
                    cookieVaultSection
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(ObsidianBackdrop(accentIntensity: 0.7))
            .navigationTitle("Angel Live 插件与凭证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
            .sheet(item: $editingCookiePlatform) { target in
                cookieEditorSheet(target: target)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $qrLoginTarget) { target in
                AngelLiveQRLoginSheet(profile: target.profile) { platformId in
                    statusBanner = "\(target.profile.displayName) 扫码登录成功，已解锁登录画质并刷新插件"
                    _ = platformId
                }
                .environmentObject(container)
            }
            .sheet(isPresented: $showingBilibiliQRLogin, onDismiss: {
                Task { await validateAfterLogin(platformId: "bilibili", displayName: "哔哩哔哩") }
            }) {
                BilibiliAuthSheet()
                    .environmentObject(container)
                    .environmentObject(container.bilibiliClient)
            }
        }
    }

    private var addSourceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("添加插件仓库 (manifest.json)", badge: "ZIP 热更新")

            VStack(spacing: 10) {
                TextField("插件源名称（可选，留空自动识别）", text: $sourceNameInput)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .padding(12)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                TextField("https://.../manifest.json", text: $sourceURLInput)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                HStack(spacing: 10) {
                    KinoAmberButton(
                        isSubmitting ? "正在下载并校验 SHA-256…" : "添加并安装插件包",
                        icon: isSubmitting ? "arrow.triangle.2.circlepath" : "plus.circle.fill"
                    ) {
                        Task { await addNewSource() }
                    }
                    .disabled(isSubmitting || sourceURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if !container.store.angelLiveSources.isEmpty {
                        KinoGlassButton("全部热更", icon: "arrow.clockwise") {
                            Task { await syncAll() }
                        }
                        .disabled(isSubmitting || container.angelLiveManager.isSyncing)
                    }
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
        }
    }

    @ViewBuilder
    private var bannerSection: some View {
        if let status = statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(KinoTheme.Palette.onlineGreen)
                Text(status)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.75)
        }

        if let err = errorBanner {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text(err)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78, highlighted: true)
        }
    }

    private var sourcesListSection: some View {
        let sources = container.store.angelLiveSources
        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("已配置插件源", badge: "\(sources.count) 个仓库")

            if sources.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("尚未添加 Angel Live 插件源")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("支持直接粘贴标准 manifest.json 订阅地址，或在「我的 → 数据备份」中导入桌面端 cinema-store.json 自动迁入全部插件源与 Cookie。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineSpacing(3)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
            } else {
                ForEach(sources) { src in
                    sourceCard(src)
                }
            }
        }
    }

    private func sourceCard(_ source: AngelLiveSourceItem) -> some View {
        let plugins = source.plugins ?? []
        let installedCount = plugins.filter { $0.installed == true }.count
        let isBusy = syncingSourceId == source.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(source.name)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        KinoTelemetryBadge(
                            "\(installedCount)/\(plugins.count) 已安装",
                            tone: installedCount > 0 ? .online : .neutral
                        )
                    }
                    Text(source.url)
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { container.angelLiveManager.toggleSource(id: source.id, enabled: $0) }
                ))
                .labelsHidden()
                .tint(KinoTheme.Palette.amber)
            }

            if !plugins.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(plugins) { plugin in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hexString: plugin.themeColor ?? "") ?? KinoTheme.Palette.amber)
                                    .frame(width: 6, height: 6)
                                Text(plugin.platformName)
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Text("v\(plugin.version)")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                            }
                        }
                    }
                }
            }

            if let err = source.lastError, !err.isEmpty {
                Text(err)
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                KinoGlassButton(isBusy ? "热更新中…" : "拉取更新", icon: "arrow.clockwise") {
                    Task { await refreshSingleSource(source.id) }
                }
                .disabled(isBusy)

                Spacer()

                Button(role: .destructive) {
                    KinoHaptics.shared.warning()
                    container.angelLiveManager.removeSource(id: source.id)
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    private var cookieVaultSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("平台登录 Cookie 金库", badge: "Keychain 加密")

            VStack(spacing: 0) {
                ForEach(KinoIndexed(knownCookiePlatforms), id: \.element.id) { idx, item in
                    let hasCookie = !container.angelLiveManager.resolvedCookie(for: item.id).isEmpty
                    let supportsQR = item.id == "bilibili" || AngelLiveWebLoginProfile.profile(for: item.id) != nil
                    HStack(spacing: 8) {
                        Button {
                            KinoHaptics.shared.tap()
                            cookieDraft = container.angelLiveManager.resolvedCookie(for: item.id)
                            editingCookiePlatform = item
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: hasCookie ? "key.fill" : "key")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(hasCookie ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textSecondary)
                                    .frame(width: 30, height: 30)
                                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(KinoTheme.Typography.cardTitle)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    Text(item.hint)
                                        .font(KinoTheme.Typography.micro)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 6)

                                KinoTelemetryBadge(
                                    validatingPlatform == item.id ? "校验中" : (hasCookie ? "已登录" : "未登录"),
                                    tone: hasCookie ? .online : .neutral
                                )
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                        if supportsQR {
                            Button {
                                KinoHaptics.shared.tap()
                                startQRLogin(for: item)
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: "qrcode.viewfinder")
                                        .font(.system(size: 17, weight: .semibold))
                                    Text("扫码")
                                        .font(KinoTheme.Typography.micro)
                                }
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .frame(width: 50, height: 46)
                                .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }
                    .padding(13)

                    if idx < knownCookiePlatforms.count - 1 {
                        Rectangle()
                            .fill(KinoTheme.Palette.hairline)
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                }
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
        }
    }

    private func cookieEditorSheet(target: CookiePlatformTarget) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(target.hint)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)

                TextEditor(text: $cookieDraft)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 130)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                HStack(spacing: 10) {
                    KinoAmberButton("加密保存至 Keychain", icon: "checkmark.shield.fill") {
                        container.angelLiveManager.setCookie(cookieDraft, for: target.id)
                        KinoHaptics.shared.success()
                        statusBanner = "已保存 \(target.displayName) 登录凭证并刷新插件运行时"
                        editingCookiePlatform = nil
                    }

                    KinoGlassButton("清除", icon: "trash") {
                        container.angelLiveManager.setCookie("", for: target.id)
                        KinoHaptics.shared.warning()
                        statusBanner = "已清除 \(target.displayName) Cookie"
                        editingCookiePlatform = nil
                    }
                }

                Spacer()
            }
            .padding(16)
            .background(ObsidianBackdrop(accentIntensity: 0.6))
            .navigationTitle("\(target.displayName) Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { editingCookiePlatform = nil }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
    }

    private func startQRLogin(for item: CookiePlatformTarget) {
        if item.id == "bilibili" {
            // Native Bilibili passport QR (shares Keychain with the Bilibili module and the Angel Live plugin)
            showingBilibiliQRLogin = true
            return
        }
        guard let profile = AngelLiveWebLoginProfile.profile(for: item.id) else { return }
        qrLoginTarget = QRLoginTarget(id: item.id, profile: profile)
    }

    @MainActor
    private func validateAfterLogin(platformId: String, displayName: String) async {
        guard !container.angelLiveManager.resolvedCookie(for: platformId).isEmpty else { return }
        validatingPlatform = platformId
        defer { validatingPlatform = nil }
        guard let result = await container.angelLiveManager.validateCredential(forPlatform: platformId) else { return }
        switch result.state {
        case "valid":
            statusBanner = "\(displayName)：\(result.message.isEmpty ? "登录有效" : result.message)"
        case "expired", "invalid":
            errorBanner = "\(displayName) 登录未生效：\(result.message)"
        default:
            break
        }
    }

    private func addNewSource() async {
        isSubmitting = true
        statusBanner = nil
        errorBanner = nil
        defer { isSubmitting = false }

        do {
            let saved = try await container.angelLiveManager.saveSource(
                name: sourceNameInput.isEmpty ? nil : sourceNameInput,
                url: sourceURLInput
            )
            let okCount = (saved.plugins ?? []).filter { $0.installed == true }.count
            KinoHaptics.shared.success()
            statusBanner = "已同步「\(saved.name)」，成功安装 \(okCount) 个端侧直播插件"
            sourceNameInput = ""
            sourceURLInput = ""
        } catch {
            KinoHaptics.shared.error()
            errorBanner = error.localizedDescription
        }
    }

    private func refreshSingleSource(_ id: String) async {
        syncingSourceId = id
        statusBanner = nil
        errorBanner = nil
        defer { syncingSourceId = nil }

        do {
            let updated = try await container.angelLiveManager.syncSource(id: id, force: true)
            let okCount = (updated.plugins ?? []).filter { $0.installed == true }.count
            KinoHaptics.shared.success()
            statusBanner = "「\(updated.name)」热更新完成，\(okCount) 个插件就绪"
        } catch {
            KinoHaptics.shared.error()
            errorBanner = error.localizedDescription
        }
    }

    private func syncAll() async {
        statusBanner = nil
        errorBanner = nil
        await container.angelLiveManager.syncAllSources(force: true)
        if let err = container.angelLiveManager.lastSyncError {
            errorBanner = err
        } else {
            KinoHaptics.shared.success()
            statusBanner = "全部插件源已完成热更新"
        }
    }
}

// MARK: - IPTV Remote & Local M3U / TXT Source Manager Sheet

struct IPTVSourceManagerSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var nameInput: String = ""
    @State private var urlInput: String = ""
    @State private var epgInput: String = ""
    @State private var isLoading: Bool = false
    @State private var showingFileImporter: Bool = false
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    addRemoteSection
                    localImportSection
                    banners
                    sourcesListSection
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(ObsidianBackdrop(accentIntensity: 0.7))
            .navigationTitle("IPTV 直播源管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.plainText, .m3uPlaylist, .data],
                allowsMultipleSelection: false
            ) { result in
                handleLocalFileImport(result)
            }
        }
    }

    private var addRemoteSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("添加远程订阅 (M3U / M3U8 / TXT)")

            VStack(spacing: 10) {
                TextField("源名称（如：央视卫视高清）", text: $nameInput)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .padding(12)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                TextField("https://.../iptv.m3u 或 .txt", text: $urlInput)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                TextField("EPG 节目单地址（可选，支持 XMLTV / .xml.gz）", text: $epgInput)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                KinoAmberButton(
                    isLoading ? "正在解析频道列表…" : "添加并加载直播源",
                    icon: "plus.circle.fill"
                ) {
                    Task { await addRemoteSource() }
                }
                .disabled(isLoading || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
        }
    }

    private var localImportSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amber)
                .frame(width: 38, height: 38)
                .background(KinoTheme.Palette.amberGlow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("导入本地 M3U / TXT 歌单")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("从「文件」App 导入歌单并自动缓存至沙盒")
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer()

            KinoGlassButton("选择文件", icon: "folder") {
                showingFileImporter = true
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    @ViewBuilder
    private var banners: some View {
        if let status = statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(KinoTheme.Palette.onlineGreen)
                Text(status)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.76)
        }

        if let err = errorBanner {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text(err)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78, highlighted: true)
        }
    }

    private var sourcesListSection: some View {
        let sources = container.store.liveSources
        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("已配置 IPTV 源", badge: "\(sources.count) 个")

            if sources.isEmpty {
                Text("暂无 IPTV 直播源。你也可以在「我的 → 数据备份」导入桌面端 cinema-store.json 一键同步。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
            } else {
                ForEach(sources) { src in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(src.name)
                                        .font(KinoTheme.Typography.cardTitle)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    KinoTelemetryBadge(originLabel(src.origin), tone: src.origin == .tvbox ? .amber : .neutral)
                                    if let count = src.channelCount, count > 0 {
                                        KinoTelemetryBadge("\(count) 频道", tone: .online)
                                    }
                                }
                                Text(src.url)
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { src.enabled },
                                set: { container.store.toggleLiveSource(id: src.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .tint(KinoTheme.Palette.amber)
                        }

                        if let err = src.lastError, !err.isEmpty {
                            Text(err)
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.amber)
                        }

                        HStack {
                            KinoGlassButton("刷新解析", icon: "arrow.clockwise") {
                                Task { await reloadSource(src.id) }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                KinoHaptics.shared.warning()
                                container.iptvService.removeSource(id: src.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(KinoTheme.Palette.liveRed)
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }
                    .padding(14)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                }
            }
        }
    }

    private func originLabel(_ origin: LiveSourceOrigin) -> String {
        switch origin {
        case .manual: return "远程订阅"
        case .local: return "本地文件"
        case .tvbox: return "TVBox 伴随"
        }
    }

    private func addRemoteSource() async {
        let trimmedURL = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }

        isLoading = true
        statusBanner = nil
        errorBanner = nil
        defer { isLoading = false }

        let id = "live-manual-\(Int(Date().timeIntervalSince1970 * 1000))"
        let trimmedName = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEPG = epgInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = LiveSourceItem(
            id: id,
            name: trimmedName.isEmpty ? (URL(string: trimmedURL)?.host ?? "自定义 IPTV") : trimmedName,
            url: trimmedURL,
            origin: .manual,
            enabled: true,
            epgUrl: trimmedEPG.isEmpty ? nil : trimmedEPG
        )
        container.store.upsertLiveSource(item)

        do {
            let loaded = try await container.iptvService.loadSource(id: id, force: true)
            KinoHaptics.shared.success()
            statusBanner = "已解析「\(loaded.sourceName)」，共 \(loaded.channels.count) 个频道 · \(loaded.groups.count) 个分组"
            nameInput = ""
            urlInput = ""
            epgInput = ""
        } catch {
            KinoHaptics.shared.error()
            errorBanner = error.localizedDescription
        }
    }

    private func reloadSource(_ id: String) async {
        statusBanner = nil
        errorBanner = nil
        do {
            let loaded = try await container.iptvService.loadSource(id: id, force: true)
            KinoHaptics.shared.success()
            statusBanner = "已刷新「\(loaded.sourceName)」(\(loaded.channels.count) 频道)"
        } catch {
            KinoHaptics.shared.error()
            errorBanner = error.localizedDescription
        }
    }

    private func handleLocalFileImport(_ result: Result<[URL], Error>) {
        statusBanner = nil
        errorBanner = nil
        switch result {
        case .failure(let error):
            errorBanner = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let saved = try container.iptvService.importLocalPlaylist(data: data, fileName: url.lastPathComponent)
                KinoHaptics.shared.success()
                statusBanner = "已导入「\(saved.name)」，共 \(saved.channelCount ?? 0) 个频道"
            } catch {
                KinoHaptics.shared.error()
                errorBanner = error.localizedDescription
            }
        }
    }
}
