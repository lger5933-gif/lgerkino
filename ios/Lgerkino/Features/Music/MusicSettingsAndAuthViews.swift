import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Music Settings Sheet

struct MusicSettingsSheet: View {
    @Environment(\.accessibilityReduceTransparency) private var useSolidPanel
    @Environment(\.kinoGlassTheme) private var panelTheme
    @EnvironmentObject private var container: AppContainer
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    let palette: MusicCanvasPalette
    let onPlayLocalOrCloudTrack: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var showingSound = false
    @State private var showingNeteaseLogin: Bool = false
    @State private var showingPlugins: Bool = false
    @State private var showingLocalAndCloud: Bool = false
    @State private var cacheSizeText: String = ""

    init(
        coordinator: MusicPlayerCoordinator,
        palette: MusicCanvasPalette,
        onPlayLocalOrCloudTrack: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self.palette = palette
        self.onPlayLocalOrCloudTrack = onPlayLocalOrCloudTrack
    }

    private let storefronts: [(String, String)] = [
        ("cn", "中国大陆"), ("hk", "中国香港"), ("tw", "中国台湾"), ("us", "美国"), ("jp", "日本")
    ]

    var body: some View {
        NavigationStack {
            List {
                // Appearance (Follow Lgerkino Warm Paper / Warm Paper / Warm Charcoal)
                Section("纸面外观") {
                    Picker("主题模式", selection: Binding(
                        get: { coordinator.store.config.appearanceMode },
                        set: { mode in coordinator.store.updateConfig { $0.appearanceMode = mode } }
                    )) {
                        ForEach(MusicAppearanceMode.allCases) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // NetEase Account
                Section("网易云音乐账号") {
                    Button {
                        showingNeteaseLogin = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(coordinator.netease.profile?.nickname ?? (coordinator.netease.isAuthenticated ? "已登录网易云" : "登录网易云音乐"))
                                    .foregroundStyle(.primary)
                                Text(coordinator.netease.isAuthenticated ? "已同步红心、歌单、每日推荐与私人 FM" : "支持扫码登录或粘贴 MUSIC_U Cookie")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                // Multi-source & Scripts
                Section("多源与本地资源") {
                    Button {
                        showingPlugins = true
                    } label: {
                        HStack {
                            Text("音源与脚本管理")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(store.plugins.filter(\.isEnabled).count) 已启用")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        showingLocalAndCloud = true
                    } label: {
                        HStack {
                            Text("本地与网盘音频")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(coordinator.store.localImportedTracks.count) 首本机")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("Apple Music 榜单地区", selection: Binding(
                        get: { coordinator.store.config.appleStorefront },
                        set: { sf in coordinator.store.updateConfig { $0.appleStorefront = sf } }
                    )) {
                        ForEach(storefronts, id: \.0) { code, label in
                            Text(label).tag(code)
                        }
                    }
                }

                // Quality, Crossfade & Auto Cache
                Section("音质、无缝过渡与缓存") {
                    Button { showingSound = true } label: {
                        Label("音质与调音", systemImage: "slider.horizontal.3")
                    }
                    Picker("默认优先音质", selection: Binding(
                        get: { coordinator.store.config.preferredQuality },
                        set: { q in coordinator.setQuality(q) }
                    )) {
                        ForEach(MusicAudioQuality.allCases) { q in
                            Text(q.displayName).tag(q)
                        }
                    }

                    Picker("切歌淡入淡出过渡", selection: Binding(
                        get: { Int(coordinator.store.config.effectiveCrossfadeSeconds.rounded()) },
                        set: { sec in coordinator.setCrossfadeSeconds(Double(sec)) }
                    )) {
                        Text("关闭").tag(0)
                        Text("2 秒（轻快）").tag(2)
                        Text("4 秒（推荐 · Apple Music）").tag(4)
                        Text("6 秒（舒缓）").tag(6)
                        Text("8 秒（沉浸）").tag(8)
                    }

                    Picker("最近播放自动缓存上限", selection: Binding(
                        get: { coordinator.store.config.autoCacheLimitMB },
                        set: { mb in coordinator.store.updateConfig { $0.autoCacheLimitMB = mb } }
                    )) {
                        Text("关闭").tag(0)
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("2 GB（推荐）").tag(2048)
                        Text("5 GB").tag(5120)
                    }

                    Button(role: .destructive) {
                        coordinator.store.clearAutoCache()
                        cacheSizeText = coordinator.store.formattedAutoCacheSize()
                    } label: {
                        HStack {
                            Text("清理自动缓存")
                            Spacer()
                            Text(cacheSizeText)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Drawer Tools Customization
                Section("工具抽屉图标显示") {
                    ForEach(coordinator.store.config.drawerTools) { tool in
                        Toggle(tool.kind.title, isOn: Binding(
                            get: { tool.isVisible },
                            set: { val in
                                coordinator.store.updateConfig { cfg in
                                    if let idx = cfg.drawerTools.firstIndex(where: { $0.kind == tool.kind }) {
                                        cfg.drawerTools[idx].isVisible = val
                                    }
                                }
                            }
                        ))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background {
                if useSolidPanel {
                    KinoGlassRole.panel.base(panelTheme.resolved(for: palette.preferredColorScheme)).ignoresSafeArea()
                } else {
                    palette.canvas.ignoresSafeArea()
                }
            }
            .environment(\.colorScheme, palette.preferredColorScheme)
            .navigationTitle("音乐设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                cacheSizeText = coordinator.store.formattedAutoCacheSize()
            }
            .sheet(isPresented: $showingSound) {
                MusicSoundSheet(coordinator: coordinator, palette: palette)
            }
            .sheet(isPresented: $showingNeteaseLogin) {
                NeteaseLoginSheet(netease: coordinator.netease, palette: palette)
            }
            .sheet(isPresented: $showingPlugins) {
                MusicPluginManagerSheet(coordinator: coordinator, palette: palette)
            }
            .sheet(isPresented: $showingLocalAndCloud) {
                NavigationStack {
                    LocalAndCloudMusicView(onTrackStarted: {
                        showingLocalAndCloud = false
                        dismiss()
                        onPlayLocalOrCloudTrack()
                    })
                    .environmentObject(container)
                }
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
    }
}

// MARK: - NetEase QR Code + Cookie Login Sheet (100% On-Device)

struct NeteaseLoginSheet: View {
    @ObservedObject var netease: NeteaseMusicClient
    let palette: MusicCanvasPalette
    @Environment(\.dismiss) private var dismiss

    @State private var useCookieMode: Bool = false
    @State private var qrSession: NeteaseQRSession?
    @State private var qrState: NeteaseQRState = .waitingScan
    @State private var cookieInput: String = ""
    @State private var statusMessage: String?
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if netease.isAuthenticated {
                        VStack(spacing: 12) {
                            Text(netease.profile?.nickname ?? "网易云账号已登录")
                                .font(.system(size: 18, weight: .semibold))
                            Text("凭证已通过 iOS Keychain 加密保存，支持同步红心、歌单与私人 FM。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)

                            HStack(spacing: 12) {
                                Button("刷新歌单") {
                                    Task {
                                        await netease.refreshSessionData()
                                        statusMessage = "已刷新网易云歌单与红心"
                                    }
                                }
                                .buttonStyle(.bordered)

                                Button("退出登录", role: .destructive) {
                                    netease.logout()
                                    statusMessage = "已退出登录"
                                    startQRFlow()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.top, 20)
                    } else {
                        Picker("登录方式", selection: $useCookieMode) {
                            Text("扫码登录").tag(false)
                            Text("Cookie 导入").tag(true)
                        }
                        .pickerStyle(.segmented)

                        if !useCookieMode {
                            qrCodeSection
                        } else {
                            cookieImportSection
                        }
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(22)
            }
            .navigationTitle("网易云音乐账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        pollTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if !netease.isAuthenticated && !useCookieMode {
                    startQRFlow()
                }
            }
            .onDisappear {
                pollTask?.cancel()
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
    }

    private var qrCodeSection: some View {
        VStack(spacing: 16) {
            if let session = qrSession, let qrImage = generateQRImage(from: session.qrURL) {
                Image(uiImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 210, height: 210)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12))

                Text(qrStateLabel)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    #if canImport(UIKit)
                    Button("保存二维码到相册") {
                        UIImageWriteToSavedPhotosAlbum(qrImage, nil, nil, nil)
                        statusMessage = "已保存二维码，可打开网易云音乐 App 从相册扫码登录"
                    }
                    .buttonStyle(.borderedProminent)
                    #endif
                    Button("刷新") { startQRFlow() }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView("正在生成网易云二维码…")
                    .padding(.vertical, 48)
            }
        }
    }

    private var cookieImportSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("粘贴包含 MUSIC_U 的 Cookie 字符串（或直接粘贴 MUSIC_U 值）：")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)

            TextEditor(text: $cookieInput)
                .frame(height: 110)
                .padding(8)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3), lineWidth: 1))

            Button("导入并验证") {
                Task {
                    do {
                        try await netease.importCookie(cookieInput)
                        statusMessage = "Cookie 导入成功"
                    } catch {
                        statusMessage = error.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
        }
    }

    private var qrStateLabel: String {
        switch qrState {
        case .waitingScan: return "请使用网易云音乐 App 扫描上方二维码"
        case .waitingConfirm(let nick): return "已扫码（\(nick ?? "")），请在网易云 App 点击确认"
        case .authorized: return "登录成功"
        case .expired: return "二维码已过期，请点击刷新"
        case .failed(let msg): return msg
        }
    }

    private func startQRFlow() {
        pollTask?.cancel()
        qrState = .waitingScan
        pollTask = Task {
            do {
                let session = try await netease.createQRSession()
                qrSession = session
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if Task.isCancelled { break }
                    let state = try await netease.pollQRSession(unikey: session.unikey)
                    qrState = state
                    if state == .authorized || state == .expired {
                        break
                    }
                }
            } catch {
                qrState = .failed(error.localizedDescription)
            }
        }
    }

    #if canImport(UIKit)
    private func generateQRImage(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
    #endif
}

// MARK: - Community Script & Built-in Source Manager Sheet (MusicFree / LX Music)

struct MusicPluginManagerSheet: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var store: MusicStore
    let palette: MusicCanvasPalette
    @Environment(\.dismiss) private var dismiss

    @State private var urlInput: String = ""
    @State private var customNameInput: String = ""
    @State private var isImporting: Bool = false
    @State private var message: String?

    @State private var renamingPlugin: MusicPluginRecord?
    @State private var renameDraft: String = ""
    @State private var deletingPlugin: MusicPluginRecord?

    init(coordinator: MusicPlayerCoordinator, palette: MusicCanvasPalette) {
        self.coordinator = coordinator
        self._store = ObservedObject(wrappedValue: coordinator.store)
        self.palette = palette
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("自定义名称（可选，留空自动识别）", text: $customNameInput)
                        .autocorrectionDisabled()
                    TextField("粘贴 .js 插件链接或 plugins.json 订阅", text: $urlInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    Button {
                        importFromURL()
                    } label: {
                        HStack(spacing: 8) {
                            if isImporting { ProgressView() }
                            Text(isImporting ? "正在拉取脚本…" : "从链接导入脚本 / 订阅")
                        }
                    }
                    .disabled(isImporting || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    #if canImport(UIKit)
                    Button("从剪贴板导入 JS 脚本或链接") {
                        importFromClipboard()
                    }
                    .disabled(isImporting)
                    #endif
                } header: {
                    Text("导入插件脚本（兼容 MusicFree / LX 格式）")
                } footer: {
                    Text("默认采用无损源优先（网易云无损 + JOOX 无损），保留酷我直连与网易云 VIP 解锁作为兜底，自动屏蔽低效/非音乐/视频音源以加速解析。")
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if store.plugins.isEmpty {
                        Text("当前没有音源，可点击下方恢复内置免费音源，或导入自定义脚本。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.plugins) { plugin in
                            pluginRow(plugin)
                        }
                        .onDelete { offsets in
                            let ids = offsets.compactMap { idx in
                                store.plugins.indices.contains(idx) ? store.plugins[idx].id : nil
                            }
                            for id in ids {
                                store.deletePlugin(id: id)
                            }
                        }
                    }

                    if store.missingBuiltinPluginCount > 0 {
                        Button {
                            store.restoreBuiltinPlugins()
                            message = "已恢复内置免费音源"
                        } label: {
                            Label("恢复内置免费音源（\(store.missingBuiltinPluginCount)）", systemImage: "arrow.counterclockwise")
                        }
                    }
                } header: {
                    Text("已安装音源（\(store.plugins.count)）")
                }
            }
            .navigationTitle("音源与脚本管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("重命名音源", isPresented: Binding(
                get: { renamingPlugin != nil },
                set: { if !$0 { renamingPlugin = nil } }
            )) {
                TextField("输入音源名称", text: $renameDraft)
                Button("取消", role: .cancel) {
                    renamingPlugin = nil
                }
                Button("保存") {
                    if let target = renamingPlugin {
                        store.renamePlugin(id: target.id, newName: renameDraft)
                        message = "已重命名为：\(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines))"
                    }
                    renamingPlugin = nil
                }
            } message: {
                Text("给该音源设置一个便于识别的名称")
            }
            .alert("删除音源", isPresented: Binding(
                get: { deletingPlugin != nil },
                set: { if !$0 { deletingPlugin = nil } }
            )) {
                Button("取消", role: .cancel) {
                    deletingPlugin = nil
                }
                Button("删除", role: .destructive) {
                    if let target = deletingPlugin {
                        store.deletePlugin(id: target.id)
                        message = "已删除：\(target.name)"
                    }
                    deletingPlugin = nil
                }
            } message: {
                if let target = deletingPlugin {
                    Text("确定要删除「\(target.name)」吗？\(target.isBuiltin ? "内置音源可随时一键恢复。" : "")")
                }
            }
        }
        .preferredColorScheme(palette.preferredColorScheme)
    }

    private func pluginRow(_ plugin: MusicPluginRecord) -> some View {
        let tier = MusicSourceFilter.tier(for: plugin)
        let roleText = MusicSourceFilter.roleBadge(for: plugin)
        let badgeColor: Color = {
            switch tier {
            case .losslessPrimary: return Color(hex: 0xC96442)
            case .reliableFallback: return Color(hex: 0x5E6B5A)
            case .blocked: return Color.secondary.opacity(0.65)
            }
        }()

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                    Text(roleText)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(badgeColor, in: Capsule())
                }
                Text(plugin.formatBadge)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                renameDraft = plugin.name
                renamingPlugin = plugin
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("重命名")

            Button {
                deletingPlugin = plugin
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.red.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("删除")

            Toggle("", isOn: Binding(
                get: { plugin.isEnabled },
                set: { newValue in
                    store.setPluginEnabled(id: plugin.id, isEnabled: newValue)
                }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 2)
    }

    private func importFromURL() {
        let targetURL = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetURL.isEmpty else { return }
        let preferred = customNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        isImporting = true
        message = nil
        Task {
            defer { isImporting = false }
            do {
                var records = try await coordinator.pluginRuntime.fetchScripts(from: targetURL)
                if records.count == 1 && !preferred.isEmpty {
                    records[0].name = preferred
                }
                for rec in records {
                    store.upsertPlugin(rec)
                }
                urlInput = ""
                customNameInput = ""
                if records.count == 1, let first = records.first {
                    message = first.isEnabled
                        ? "已成功导入：\(first.name)"
                        : "已导入并默认屏蔽低效源：\(first.name)"
                } else {
                    let activeCount = records.filter(\.isEnabled).count
                    let mutedCount = records.count - activeCount
                    message = mutedCount > 0
                        ? "已导入 \(records.count) 个音源（启用 \(activeCount) 个无损/有效源，自动屏蔽 \(mutedCount) 个低效源）"
                        : "已成功从订阅导入 \(records.count) 个音源脚本"
                }
            } catch {
                message = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    #if canImport(UIKit)
    private func importFromClipboard() {
        guard let paste = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !paste.isEmpty else {
            message = "剪贴板为空"
            return
        }
        if (paste.hasPrefix("http://") || paste.hasPrefix("https://")) && !paste.contains("\n") {
            urlInput = paste
            importFromURL()
            return
        }
        let preferred = customNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let rec = MusicPluginRuntime.makeRecord(from: paste, preferredName: preferred.isEmpty ? nil : preferred)
        store.upsertPlugin(rec)
        customNameInput = ""
        message = "已导入：\(rec.name)"
    }
    #endif
}

// MARK: - Pure Monochrome Lyric Share Card Generator

struct MusicLyricShareSheet: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var selectedLineIDs: Set<String> = []
    @State private var cardDarkMode: Bool = false
    @State private var savedBanner: String?

    private var selectedLines: [MusicLyricLine] {
        let picked = coordinator.lyrics.lines.filter { selectedLineIDs.contains($0.id) }
        if !picked.isEmpty { return Array(picked.prefix(6)) }
        if let active = coordinator.lyrics.activeLineIndex(at: max(0, coordinator.clock.effectiveTime + coordinator.lyricTimeOffset)) {
            let start = max(0, active - 1)
            let end = min(coordinator.lyrics.lines.count, start + 3)
            return Array(coordinator.lyrics.lines[start..<end])
        }
        return Array(coordinator.lyrics.lines.prefix(3))
    }

    var body: some View {
        let previewPalette = MusicCanvasPalette(isDark: cardDarkMode)

        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    // Live Gallery Poster Card Preview
                    shareCardPoster(palette: previewPalette)
                        .padding(.horizontal, 24)
                        .padding(.top, 12)

                    // Warm Paper / Warm Charcoal theme dots
                    HStack(spacing: 16) {
                        Button {
                            cardDarkMode = false
                        } label: {
                            Circle()
                                .fill(Color(hex: 0xF5F1E8))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(!cardDarkMode ? Color(hex: 0xC96442) : Color.gray.opacity(0.4), lineWidth: 2))
                        }
                        Button {
                            cardDarkMode = true
                        } label: {
                            Circle()
                                .fill(Color(hex: 0x131210))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(cardDarkMode ? Color(hex: 0xDF8C5E) : Color.gray.opacity(0.4), lineWidth: 2))
                        }
                    }

                    #if canImport(UIKit)
                    Button {
                        saveCardToPhotos(palette: previewPalette)
                    } label: {
                        Text("保存海报到相册")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color.black, in: Capsule())
                    }
                    .padding(.horizontal, 28)
                    #endif

                    if let savedBanner {
                        Text(savedBanner)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    // Lyric line picker (1-6 lines)
                    if !coordinator.lyrics.lines.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("点选歌词（最多 6 句）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 24)
                            ForEach(coordinator.lyrics.lines) { line in
                                let picked = selectedLineIDs.contains(line.id)
                                Button {
                                    if picked {
                                        selectedLineIDs.remove(line.id)
                                    } else if selectedLineIDs.count < 6 {
                                        selectedLineIDs.insert(line.id)
                                    }
                                } label: {
                                    HStack {
                                        Text(line.text)
                                            .font(.system(size: 14))
                                            .foregroundStyle(picked ? .primary : .secondary)
                                        Spacer()
                                        if picked {
                                            Image(systemName: "checkmark")
                                                .font(.caption)
                                                .foregroundStyle(Color(red: 0.98, green: 0.18, blue: 0.28))
                                        }
                                    }
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                            }
                        }
                    }
                }
                .padding(.bottom, 30)
            }
            .navigationTitle("歌词分享卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func shareCardPoster(palette: MusicCanvasPalette) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 14) {
                MusicArtworkImage(urlString: MusicArtworkURLNormalizer.upgradeToHD(coordinator.currentTrack?.artworkURL), maxPixelSize: 640, isDarkCanvas: palette.isDark)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(coordinator.currentTrack?.title ?? "Lgerkino")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(coordinator.currentTrack?.artistDisplay ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 12) {
                if selectedLines.isEmpty {
                    Text(coordinator.currentTrack?.title ?? "纯粹聆听")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                } else {
                    ForEach(selectedLines) { line in
                        Text(line.text)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                            .lineSpacing(5)
                    }
                }
            }
            .padding(.vertical, 10)

            HStack {
                Text("Lgerkino")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.textTertiary)
                Spacer()
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    #if canImport(UIKit)
    @MainActor
    private func saveCardToPhotos(palette: MusicCanvasPalette) {
        let renderer = ImageRenderer(content: shareCardPoster(palette: palette).frame(width: 340).padding(20).background(palette.canvas))
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            UIImageWriteToSavedPhotosAlbum(uiImage, nil, nil, nil)
            savedBanner = "已保存高清歌词卡片到相册"
        } else {
            savedBanner = "生成图片失败"
        }
    }
    #endif
}

// MARK: - Local & Cloud Drive Music View (Hosted in "更多", NOT on Playlist Page)

struct LocalAndCloudMusicView: View {
    @EnvironmentObject private var container: AppContainer
    var onTrackStarted: (() -> Void)? = nil

    @State private var showingFileImporter: Bool = false
    @State private var statusText: String?

    private var configuredMounts: [MountedDriveSource] {
        container.store.cloudDriveConfig.mountedDrives.filter { $0.enabled && $0.isConfigured }
    }

    var body: some View {
        List {
            Section("本机音频文件") {
                Button {
                    showingFileImporter = true
                } label: {
                    Label("从「文件」App 导入音频 (FLAC / MP3 / M4A / WAV)", systemImage: "folder.badge.plus")
                }

                if container.musicCoordinator.store.localImportedTracks.isEmpty {
                    Text("尚未导入本机音频文件")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(KinoIndexed(container.musicCoordinator.store.localImportedTracks), id: \.element.id) { idx, track in
                        Button {
                            container.musicCoordinator.play(
                                tracks: container.musicCoordinator.store.localImportedTracks,
                                startingAt: idx
                            )
                            container.enterMusicMode()
                            onTrackStarted?()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title)
                                        .foregroundStyle(.primary)
                                    Text("\(track.artistDisplay) · \(track.qualityTag ?? "本地")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            let id = container.musicCoordinator.store.localImportedTracks[idx].id
                            container.musicCoordinator.store.deleteLocalImportedTrack(id: id)
                        }
                    }
                }
            }

            Section("已挂载网盘与 WebDAV / Alist") {
                if configuredMounts.isEmpty {
                    Text("尚未在「配置中心」挂载 WebDAV / Alist 网盘。配置后可直接从「更多 → 网盘文件」浏览并点播无损音频。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(configuredMounts) { mount in
                        NavigationLink {
                            CloudFilesBrowserView()
                        } label: {
                            HStack {
                                Image(systemName: "externaldrive.connected.to.line.below")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mount.name.isEmpty ? mount.kind.displayName : mount.name)
                                    Text(mount.serverURL)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }

            if let statusText {
                Section {
                    Text(statusText).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("本地与网盘音乐")
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task {
                    let imported = await container.musicCoordinator.store.importLocalAudioFiles(urls: urls)
                    statusText = imported.isEmpty ? "未识别到支持的音频文件" : "已导入 \(imported.count) 首本机音频"
                }
            case .failure(let err):
                statusText = "导入失败：\(err.localizedDescription)"
            }
        }
    }
}
