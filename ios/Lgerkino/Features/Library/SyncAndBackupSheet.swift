import SwiftUI
import UniformTypeIdentifiers

/// SwiftUI `FileDocument` wrapper for exporting desktop-compatible `cinema-store.json` / `lgerkino-backup.json`.
struct CinemaBackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Unified Desktop Backup (`cinema-store.json`) & WebDAV Cloud Bidirectional Sync console.
struct SyncAndBackupSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var showingFileImporter: Bool = false
    @State private var showingFileExporter: Bool = false
    @State private var showingPasteSheet: Bool = false
    @State private var showingCatVodFix: Bool = false
    @State private var exportDocument: CinemaBackupFileDocument = CinemaBackupFileDocument()
    @State private var mergeOnImport: Bool = true

    // WebDAV form state
    @State private var serverURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var remotePath: String = "/Lgerkino/cinema-store.json"
    @State private var autoSyncOnLaunch: Bool = false

    @State private var isTestingWebDAV: Bool = false
    @State private var isSyncingWebDAV: Bool = false
    @State private var statusBanner: String?
    @State private var statusIsError: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.74)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        if let statusBanner {
                            bannerCard(text: statusBanner, isError: statusIsError)
                        }

                        if !container.store.localLoopbackCatVodSubscriptions.isEmpty {
                            catVodLoopbackFixCard
                        }

                        desktopBackupSection
                        webdavSyncSection
                    }
                    .padding(18)
                }
            }
            .navigationTitle("备份与跨端同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleImportedFile(result)
            }
            .fileExporter(
                isPresented: $showingFileExporter,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "lgerkino-backup"
            ) { result in
                switch result {
                case .success:
                    KinoHaptics.shared.success()
                    showStatus("已成功导出桌面端兼容备份文件（lgerkino-backup.json）", isError: false)
                case .failure(let error):
                    KinoHaptics.shared.error()
                    showStatus("导出失败：\(error.localizedDescription)", isError: true)
                }
            }
            .sheet(isPresented: $showingPasteSheet) {
                PasteJSONImportSheet(mergeWithExisting: mergeOnImport) { summary in
                    showStatus(formatImportSummary(summary), isError: false)
                }
                .environmentObject(container)
            }
            .sheet(isPresented: $showingCatVodFix) {
                CatVodLANFixSheet {
                    showStatus("局域网 CatVod 地址已更新，返回影院即可立即加载片库", isError: false)
                }
                .environmentObject(container)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            let cfg = container.store.webdavConfig
            serverURL = cfg.serverURL
            username = cfg.username
            remotePath = cfg.remotePath.isEmpty ? "/Lgerkino/cinema-store.json" : cfg.remotePath
            autoSyncOnLaunch = cfg.autoSyncOnLaunch
            password = container.webdavService.loadPassword()
        }
    }

    private func bannerCard(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? KinoTheme.Palette.amber : KinoTheme.Palette.onlineGreen)
            Text(text)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(13)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.86, highlighted: isError)
    }

    private var catVodLoopbackFixCard: some View {
        let count = container.store.localLoopbackCatVodSubscriptions.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "network.badge.shield.half.filled")
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Text("检测到 \(count) 个桌面端 127.0.0.1 CatVod 订阅")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            Text("桌面备份里的 CatVod 服务地址为电脑本机 127.0.0.1，手机/iPad 需替换为局域网 IP（如 192.168.x.x:19988）才能加载影院片库。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            KinoAmberButton("一键扫描并修复局域网 IP", icon: "wand.and.stars") {
                showingCatVodFix = true
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.84, highlighted: true)
    }

    // MARK: - Section 1: Desktop cinema-store.json Lossless Import/Export

    private var desktopBackupSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("桌面端「映胶」无损互通", badge: "JSON 自动识别")

            VStack(alignment: .leading, spacing: 14) {
                Text("支持导入桌面端 `cinema-store.json` 完整备份，也支持直接导入标准 TVBox / CatVod 配置 JSON（含注释亦可自动识别转换）。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle(isOn: $mergeOnImport) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("智能合并导入（推荐）")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("按最新时间戳合并历史与收藏，不覆盖本机已有记录")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                HStack(spacing: 10) {
                    KinoAmberButton("导入 JSON 文件", icon: "square.and.arrow.down") {
                        showingFileImporter = true
                    }
                    KinoGlassButton("导出兼容备份", icon: "square.and.arrow.up") {
                        prepareExport()
                    }
                }

                Button {
                    KinoHaptics.shared.tap()
                    showingPasteSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 12.5))
                        Text("从剪贴板粘贴 JSON 导入")
                            .font(KinoTheme.Typography.metaMedium)
                    }
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
        }
    }

    // MARK: - Section 2: WebDAV Cloud Bidirectional Sync

    private var webdavSyncSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("WebDAV 云端双向同步", badge: "KEYCHAIN 加密")

            VStack(alignment: .leading, spacing: 14) {
                // Quick presets
                HStack(spacing: 8) {
                    presetPill("坚果云") {
                        serverURL = "https://dav.jianguoyun.com/dav/"
                        remotePath = "/Lgerkino/cinema-store.json"
                    }
                    presetPill("Alist") {
                        serverURL = "https://your-alist.com/dav/"
                        remotePath = "/Lgerkino/cinema-store.json"
                    }
                    presetPill("局域网 NAS") {
                        serverURL = "http://192.168.1.10:5005/"
                        remotePath = "/Lgerkino/cinema-store.json"
                    }
                }

                inputRow(title: "服务器地址", placeholder: "https://dav.jianguoyun.com/dav/", text: $serverURL)
                inputRow(title: "账号", placeholder: "邮箱或用户名", text: $username)

                VStack(alignment: .leading, spacing: 5) {
                    Text("密码 / 应用专用密码（加密存入 Keychain）")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    SecureField("仅存于本机 Keychain，不写入任何 JSON", text: $password)
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                }

                inputRow(title: "远端文件路径", placeholder: "/Lgerkino/cinema-store.json", text: $remotePath)

                Toggle(isOn: $autoSyncOnLaunch) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启动时自动双向合并同步")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("iPhone / iPad 打开时静默合并最新观看进度")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                if let summary = container.store.webdavConfig.lastSyncSummary {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(KinoTheme.Palette.onlineGreen)
                            .frame(width: 6, height: 6)
                        Text(summary)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }

                HStack(spacing: 10) {
                    KinoGlassButton(isTestingWebDAV ? "测试中..." : "测试连接", icon: "antenna.radiowaves.left.and.right") {
                        Task { await runWebDAVTest() }
                    }
                    .disabled(isTestingWebDAV || isSyncingWebDAV)

                    KinoAmberButton(isSyncingWebDAV ? "同步中..." : "立即双向同步", icon: "arrow.triangle.2.circlepath") {
                        Task { await runWebDAVSync() }
                    }
                    .disabled(isTestingWebDAV || isSyncingWebDAV)
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
        }
    }

    private func presetPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.selection()
            action()
        } label: {
            Text(title)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.5)
                }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
    }

    private func inputRow(title: String, placeholder: String, text: Binding<String>) -> some View {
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

    // MARK: - Actions

    private func saveWebDAVForm() throws -> WebDAVConfig {
        let cfg = WebDAVConfig(
            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            remotePath: remotePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "/Lgerkino/cinema-store.json"
                : remotePath.trimmingCharacters(in: .whitespacesAndNewlines),
            autoSyncOnLaunch: autoSyncOnLaunch,
            lastSyncAt: container.store.webdavConfig.lastSyncAt,
            lastSyncSummary: container.store.webdavConfig.lastSyncSummary
        )
        container.store.webdavConfig = cfg
        try container.webdavService.savePassword(password)
        return cfg
    }

    private func runWebDAVTest() async {
        isTestingWebDAV = true
        defer { isTestingWebDAV = false }
        do {
            let cfg = try saveWebDAVForm()
            try await container.webdavService.testConnection(config: cfg, passwordOverride: password)
            KinoHaptics.shared.success()
            showStatus("WebDAV 连接校验通过，凭证已安全写入 Keychain", isError: false)
        } catch {
            KinoHaptics.shared.error()
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func runWebDAVSync() async {
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            _ = try saveWebDAVForm()
            let report = try await container.webdavService.syncBidirectional(
                store: container.store,
                passwordOverride: password
            )
            remotePath = container.store.webdavConfig.remotePath
            KinoHaptics.shared.success()
            showStatus(report.summaryText, isError: false)
        } catch {
            KinoHaptics.shared.error()
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func handleImportedFile(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let summary = try container.store.importBackupData(data, mergeWithExisting: mergeOnImport)
                KinoHaptics.shared.success()
                showStatus(formatImportSummary(summary), isError: false)
            } catch {
                KinoHaptics.shared.error()
                showStatus(error.localizedDescription, isError: true)
            }
        case .failure(let error):
            KinoHaptics.shared.error()
            showStatus("读取文件失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func prepareExport() {
        do {
            let data = try container.store.exportBackupData()
            exportDocument = CinemaBackupFileDocument(data: data)
            showingFileExporter = true
        } catch {
            KinoHaptics.shared.error()
            showStatus("生成备份失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func formatImportSummary(_ s: BackupImportSummary) -> String {
        "导入完成：\(s.subscriptionsCount) 订阅 · \(s.cachedSitesCount) 站点 · \(s.historyCount) 历史 · \(s.favoritesCount) 收藏 · \(s.liveSourcesCount) 直播源"
    }

    private func showStatus(_ message: String, isError: Bool) {
        withAnimation(KinoTheme.Motion.standard) {
            statusIsError = isError
            statusBanner = message
        }
    }
}

// MARK: - Paste JSON Fallback Import Sheet

private struct PasteJSONImportSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let mergeWithExisting: Bool
    let onImported: (BackupImportSummary) -> Void

    @State private var rawJSON: String = ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                VStack(alignment: .leading, spacing: 14) {
                    Text("将桌面端 `cinema-store.json` 的全部内容粘贴到下方，点击导入即可完成无缝迁移。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)

                    TextEditor(text: $rawJSON)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.8)

                    if let errorMsg {
                        Text(errorMsg)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.liveRed)
                    }

                    KinoAmberButton("立即解析并导入", icon: "square.and.arrow.down") {
                        do {
                            guard let data = rawJSON.data(using: .utf8) else {
                                throw CinemaBackupError.emptyPayload
                            }
                            let summary = try container.store.importBackupData(data, mergeWithExisting: mergeWithExisting)
                            KinoHaptics.shared.success()
                            onImported(summary)
                            dismiss()
                        } catch {
                            KinoHaptics.shared.error()
                            errorMsg = error.localizedDescription
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .disabled(rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(18)
            }
            .navigationTitle("粘贴 JSON 导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
