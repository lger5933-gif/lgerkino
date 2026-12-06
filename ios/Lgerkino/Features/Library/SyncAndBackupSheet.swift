import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// SwiftUI `FileDocument` wrapper for exporting portable `lgerkino-backup.json` (compatible with AirDrop / Files).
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

/// Dedicated iPhone ↔ iPad Sync Center (zero PC dependency, zero paid Apple entitlements):
/// 1. Same-Wi-Fi LAN Peer Direct Sync (Bonjour auto-discovery + 6-digit PIN + QR code)
/// 2. Cross-network Cloud Sync (GitHub Private Gist & WebDAV Nutstore/Alist/NAS with tombstone-aware merge & overwrite)
/// 3. AirDrop / Files JSON Import & Export + Clipboard Paste
struct SyncAndBackupSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    enum SyncTab: String, CaseIterable, Identifiable {
        case lanPeer = "局域网直连"
        case cloud = "云端同步"
        case files = "文件/隔空投送"
        var id: String { rawValue }
    }

    enum CloudProvider: String, CaseIterable, Identifiable {
        case githubGist = "GitHub 私有云"
        case webdav = "WebDAV 网盘"
        var id: String { rawValue }
    }

    @State private var selectedTab: SyncTab = .lanPeer
    @State private var cloudProvider: CloudProvider = .githubGist

    // LAN Peer Sync state
    @StateObject private var lanHost = LANPeerSyncHost()
    @StateObject private var lanClient = LANPeerSyncClient()
    @State private var peerAddressInput: String = ""
    @State private var peerPinInput: String = ""
    @State private var isSyncingLAN: Bool = false

    // GitHub Private Gist state
    @State private var githubToken: String = ""
    @State private var gistId: String = ""
    @State private var gistAutoSyncOnLaunch: Bool = false
    @State private var isTestingGist: Bool = false
    @State private var isSyncingGist: Bool = false

    // WebDAV form state
    @State private var serverURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var remotePath: String = "/Lgerkino/cinema-store.json"
    @State private var autoSyncOnLaunch: Bool = false
    @State private var isTestingWebDAV: Bool = false
    @State private var isSyncingWebDAV: Bool = false

    // File import/export state
    @State private var showingFileImporter: Bool = false
    @State private var showingFileExporter: Bool = false
    @State private var showingPasteSheet: Bool = false
    @State private var exportDocument: CinemaBackupFileDocument = CinemaBackupFileDocument()
    @State private var mergeOnImport: Bool = true

    @State private var statusBanner: String?
    @State private var statusIsError: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.74)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let statusBanner {
                            bannerCard(text: statusBanner, isError: statusIsError)
                        }

                        if !container.store.localLoopbackCatVodSubscriptions.isEmpty {
                            legacyDesktopCleanupCard
                        }

                        Picker("同步方式", selection: $selectedTab) {
                            ForEach(SyncTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)

                        switch selectedTab {
                        case .lanPeer:
                            lanPeerSection
                        case .cloud:
                            cloudSyncSection
                        case .files:
                            fileTransferSection
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("手机 ↔ 平板同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        lanHost.stop()
                        lanClient.stopBrowsing()
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.json, .plainText],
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
                    showStatus("已导出备份文件（lgerkino-backup.json），可通过隔空投送传给另一台设备", isError: false)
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
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadPersistedSyncConfigs()
            lanClient.startBrowsing()
        }
        .onDisappear {
            lanHost.stop()
            lanClient.stopBrowsing()
        }
    }

    // MARK: - Top Alerts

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

    private var legacyDesktopCleanupCard: some View {
        let count = container.store.localLoopbackCatVodSubscriptions.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "trash.slash.circle.fill")
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Text("发现 \(count) 个旧版电脑端 127.0.0.1 订阅")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            Text("清理后可同步给另一台设备，手机与平板均无需再依赖电脑端服务。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            KinoAmberButton("一键清理旧版电脑 127.0.0.1 源", icon: "trash") {
                let removed = container.store.removeAllLoopbackCatVodSubscriptions()
                KinoHaptics.shared.success()
                showStatus("已清理 \(removed) 个旧版 127.0.0.1 订阅，建议随后执行一次同步以同步清理另一台设备", isError: false)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.84, highlighted: true)
    }

    // MARK: - Tab 1: Same-Wi-Fi iPhone <-> iPad Direct Sync

    private var lanPeerSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Card A: Host (This device shares)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KinoSectionHeader("第一步：在其中一台设备开启共享", badge: lanHost.isHosting ? "共享中" : "免账号")
                }

                Text("iPhone 与 iPad 连在同一 Wi-Fi 时，在一台设备开启共享，另一台设备会自动发现并一键同步全部订阅源、配置中心网盘挂载、观看历史、收藏与直播源。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if lanHost.isHosting, let hostURL = lanHost.hostURL {
                    HStack(alignment: .center, spacing: 14) {
                        if let qrPayload = lanHost.qrPayload,
                           let qrImage = generateQRImage(from: qrPayload.encodedString) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 108, height: 108)
                                .padding(6)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("6 位数字配对码")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                            Text(lanHost.pin)
                                .font(.system(size: 28, weight: .bold, design: .monospaced))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .tracking(3)

                            Text(hostURL)
                                .font(KinoTheme.Typography.telemetry)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .lineLimit(1)

                            #if canImport(UIKit)
                            Button {
                                if let code = lanHost.qrPayload?.encodedString {
                                    UIPasteboard.general.string = code
                                    KinoHaptics.shared.success()
                                    showStatus("已复制配对链接，可直接粘贴到另一台设备的「快速配对」框中", isError: false)
                                }
                            } label: {
                                Label("复制配对码链接", systemImage: "doc.on.doc")
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            #endif
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if let msg = lanHost.lastActivityMessage {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(KinoTheme.Palette.onlineGreen)
                                .frame(width: 6, height: 6)
                            Text(msg)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }

                    KinoGlassButton("停止共享", icon: "stop.circle") {
                        lanHost.stop()
                    }
                } else {
                    KinoAmberButton("开启本机局域网同步共享", icon: "iphone.and.arrow.forward") {
                        do {
                            try lanHost.start(store: container.store)
                            KinoHaptics.shared.success()
                        } catch {
                            KinoHaptics.shared.error()
                            showStatus(error.localizedDescription, isError: true)
                        }
                    }
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78)

            // Card B: Client (Connect to peer)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KinoSectionHeader("第二步：在另一台设备连接并同步", badge: lanClient.isBrowsing ? "自动发现中" : "Wi-Fi")
                    Spacer()
                    Button {
                        lanClient.startBrowsing()
                        KinoHaptics.shared.tap()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }

                if !lanClient.discoveredPeers.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(lanClient.discoveredPeers) { peer in
                            Button {
                                KinoHaptics.shared.selection()
                                peerAddressInput = peer.baseURL
                                showStatus("已选中「\(peer.name)」，请输入对方屏幕上的 6 位配对码后点击同步", isError: false)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: peer.deviceCategory == "iPad" ? "ipad" : "iphone")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(KinoTheme.Palette.onlineGreen)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peer.name)
                                            .font(KinoTheme.Typography.cardTitle)
                                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                                        Text(peer.baseURL)
                                            .font(KinoTheme.Typography.micro)
                                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    }
                                    Spacer()
                                    Text(peerAddressInput == peer.baseURL ? "已选中" : "点击选择")
                                        .font(KinoTheme.Typography.metaMedium)
                                        .foregroundStyle(KinoTheme.Palette.amberBright)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .kinoGlassCard(
                                    cornerRadius: KinoTheme.Radius.small,
                                    tintOpacity: 0.82,
                                    highlighted: peerAddressInput == peer.baseURL
                                )
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                        }
                    }
                } else {
                    Text("正在自动搜索同 Wi-Fi 下开启共享的 iPhone / iPad，也可以在下方手动填写对方地址与 6 位配对码。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }

                HStack(spacing: 8) {
                    inputRow(title: "对方地址或配对链接", placeholder: "192.168.1.x:端口 或 lgerkino-sync://...", text: $peerAddressInput)
                        .onChange(of: peerAddressInput) { newVal in
                            if let parsed = LANPeerQRPayload.parse(newVal) {
                                peerAddressInput = parsed.baseURL
                                peerPinInput = parsed.pin
                            }
                        }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("6 位配对码")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    TextField("输入另一台设备显示的 6 位数字", text: $peerPinInput)
                        .font(.system(size: 16, weight: .semibold, design: .monospaced))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .keyboardType(.numberPad)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                }

                KinoAmberButton(isSyncingLAN ? "正在直连同步..." : "双向智能合并（推荐）", icon: "arrow.triangle.2.circlepath") {
                    Task { await runLANPeerSync(mode: .bidirectionalMerge) }
                }
                .frame(maxWidth: .infinity)
                .disabled(isSyncingLAN || peerAddressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || peerPinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                HStack(spacing: 10) {
                    KinoGlassButton("拉取覆盖本机", icon: "arrow.down.circle") {
                        Task { await runLANPeerSync(mode: .pullOverwriteLocal) }
                    }
                    .disabled(isSyncingLAN || peerAddressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || peerPinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    KinoGlassButton("推送覆盖对方", icon: "arrow.up.circle") {
                        Task { await runLANPeerSync(mode: .pushOverwriteRemote) }
                    }
                    .disabled(isSyncingLAN || peerAddressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || peerPinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
        }
    }

    // MARK: - Tab 2: Cross-Network Cloud Sync (GitHub Private Gist + WebDAV)

    private var cloudSyncSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(CloudProvider.allCases) { provider in
                    let isSelected = cloudProvider == provider
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            cloudProvider = provider
                        }
                    } label: {
                        Text(provider.rawValue)
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(isSelected ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(
                                        isSelected
                                            ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient)
                                            : AnyShapeStyle(KinoTheme.Palette.surfaceElevated)
                                    )
                            }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }
                Spacer()
            }

            if cloudProvider == .githubGist {
                githubGistCard
            } else {
                webdavSyncCard
            }
        }
    }

    private var githubGistCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                KinoSectionHeader("GitHub 私有 Gist 云同步", badge: "KEYCHAIN 加密")
            }

            Text("无需第三方网盘：在 GitHub 创建一个勾选「gist」权限的 Personal Access Token 填入 iPhone 和 iPad，数据自动存入你的私有 Gist（仅自己可见），出门在外 5G 也能双端无缝同步。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                Text("GitHub Token（仅存于本机 Keychain）")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                SecureField("ghp_... 或 github_pat_...", text: $githubToken)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
            }

            inputRow(title: "私有 Gist ID（留空则自动发现或新建）", placeholder: "首次同步后自动填充", text: $gistId)

            Toggle(isOn: $gistAutoSyncOnLaunch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启动时自动同步 iPhone / iPad")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("打开 App 时静默合并订阅、观看进度与收藏")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .tint(KinoTheme.Palette.amber)

            if let summary = container.store.gistSyncConfig.lastSyncSummary {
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
                KinoGlassButton(isTestingGist ? "验证中..." : "验证 Token", icon: "checkmark.shield") {
                    Task { await runGistTest() }
                }
                .disabled(isTestingGist || isSyncingGist)

                KinoAmberButton(isSyncingGist ? "同步中..." : "双向智能合并", icon: "arrow.triangle.2.circlepath") {
                    Task { await runGistSync(mode: .bidirectionalMerge) }
                }
                .disabled(isTestingGist || isSyncingGist)
            }

            HStack(spacing: 10) {
                KinoGlassButton("以本机覆盖云端", icon: "icloud.and.arrow.up") {
                    Task { await runGistSync(mode: .pushOverwriteRemote) }
                }
                .disabled(isTestingGist || isSyncingGist)

                KinoGlassButton("从云端拉取覆盖", icon: "icloud.and.arrow.down") {
                    Task { await runGistSync(mode: .pullOverwriteLocal) }
                }
                .disabled(isTestingGist || isSyncingGist)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
    }

    private var webdavSyncCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("WebDAV 云端双向同步", badge: "KEYCHAIN 加密")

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
                    Text("iPhone / iPad 打开时静默合并最新观看进度与订阅")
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

                KinoAmberButton(isSyncingWebDAV ? "同步中..." : "双向智能合并", icon: "arrow.triangle.2.circlepath") {
                    Task { await runWebDAVSync(mode: .bidirectionalMerge) }
                }
                .disabled(isTestingWebDAV || isSyncingWebDAV)
            }

            HStack(spacing: 10) {
                KinoGlassButton("以本机覆盖云端", icon: "icloud.and.arrow.up") {
                    Task { await runWebDAVSync(mode: .pushOverwriteRemote) }
                }
                .disabled(isTestingWebDAV || isSyncingWebDAV)

                KinoGlassButton("从云端拉取覆盖", icon: "icloud.and.arrow.down") {
                    Task { await runWebDAVSync(mode: .pullOverwriteLocal) }
                }
                .disabled(isTestingWebDAV || isSyncingWebDAV)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
    }

    // MARK: - Tab 3: AirDrop / File Import & Export

    private var fileTransferSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("隔空投送 / 文件备份迁移", badge: "JSON & TXT")

            Text("导出完整配置后可通过隔空投送（AirDrop）直接传给 iPad / iPhone；导入时自动识别 Lgerkino 备份、TVBox / MoonTV JSON 以及批量文本片源。")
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
                KinoAmberButton("导入文件", icon: "square.and.arrow.down") {
                    showingFileImporter = true
                }
                KinoGlassButton("导出 / 隔空投送", icon: "square.and.arrow.up") {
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
                    Text("从剪贴板粘贴 JSON 或片源文本导入")
                        .font(KinoTheme.Typography.metaMedium)
                }
                .foregroundStyle(KinoTheme.Palette.amberBright)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
    }

    // MARK: - Helpers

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

    #if canImport(UIKit)
    private func generateQRImage(from text: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    #endif

    // MARK: - Actions

    private func loadPersistedSyncConfigs() {
        let wd = container.store.webdavConfig
        serverURL = wd.serverURL
        username = wd.username
        remotePath = wd.remotePath.isEmpty ? "/Lgerkino/cinema-store.json" : wd.remotePath
        autoSyncOnLaunch = wd.autoSyncOnLaunch
        password = container.webdavService.loadPassword()

        let gc = container.store.gistSyncConfig
        gistId = gc.gistId
        gistAutoSyncOnLaunch = gc.autoSyncOnLaunch
        githubToken = container.gistSyncService.loadToken()

        if wd.isConfigured && !gc.isConfigured {
            cloudProvider = .webdav
        }
    }

    private func runLANPeerSync(mode: SyncDirectionMode) async {
        isSyncingLAN = true
        defer { isSyncingLAN = false }
        do {
            let report = try await lanClient.syncWithPeer(
                rawAddress: peerAddressInput,
                pin: peerPinInput,
                mode: mode,
                store: container.store
            )
            KinoHaptics.shared.success()
            showStatus(report.summaryText, isError: false)
        } catch {
            KinoHaptics.shared.error()
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func saveGistForm() throws {
        var cfg = container.store.gistSyncConfig
        cfg.gistId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.autoSyncOnLaunch = gistAutoSyncOnLaunch
        container.store.gistSyncConfig = cfg
        try container.gistSyncService.saveToken(githubToken)
    }

    private func runGistTest() async {
        isTestingGist = true
        defer { isTestingGist = false }
        do {
            try saveGistForm()
            let login = try await container.gistSyncService.testConnection(tokenOverride: githubToken)
            var cfg = container.store.gistSyncConfig
            cfg.accountLogin = login
            container.store.gistSyncConfig = cfg
            KinoHaptics.shared.success()
            showStatus("GitHub 账号「\(login)」校验通过，Token 已安全写入本机 Keychain", isError: false)
        } catch {
            KinoHaptics.shared.error()
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func runGistSync(mode: SyncDirectionMode) async {
        isSyncingGist = true
        defer { isSyncingGist = false }
        do {
            try saveGistForm()
            let report = try await container.gistSyncService.sync(
                store: container.store,
                mode: mode,
                tokenOverride: githubToken
            )
            gistId = report.gistId
            KinoHaptics.shared.success()
            showStatus(report.summaryText, isError: false)
        } catch {
            KinoHaptics.shared.error()
            showStatus(error.localizedDescription, isError: true)
        }
    }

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

    private func runWebDAVSync(mode: SyncDirectionMode) async {
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            _ = try saveWebDAVForm()
            let report = try await container.webdavService.sync(
                store: container.store,
                mode: mode,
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

// MARK: - Paste JSON / Batch Source Fallback Import Sheet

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
                    Text("粘贴 Lgerkino 备份 JSON、TVBox / MoonTV 配置 JSON 或每行「名称,URL」文本，点击即可导入。")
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
            .navigationTitle("粘贴内容导入")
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
