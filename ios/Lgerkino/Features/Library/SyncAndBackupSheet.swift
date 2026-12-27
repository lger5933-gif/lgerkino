import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// SwiftUI `FileDocument` wrapper for exporting portable `lgerkino-backup.json` (compatible with AirDrop / Files / iCloud Drive).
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

/// Minimalist iCloud Sync & Local Backup Center:
/// 1. iCloud / Sign in with Apple Account & Status Card
/// 2. Dual-mode iCloud Sync (Native CloudKit Private DB primary, zero-crash iCloud Drive Document fallback for sideloaded builds)
/// 3. Portable Local JSON Backup Import / Export
struct SyncAndBackupSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoGlassTheme) private var rawTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var autoSyncOnLaunch: Bool = false
    @State private var isSyncing: Bool = false
    @State private var isSigningIn: Bool = false
    @State private var isRefreshingAccount: Bool = false
    @State private var statusBanner: String?
    @State private var isErrorBanner: Bool = false
    @State private var didAppear: Bool = false

    // iCloud Drive file binding (fallback mode)
    @State private var showingDriveBinder: Bool = false
    @State private var showingDriveCreator: Bool = false
    @State private var driveExportDoc = CinemaBackupFileDocument()

    // Local JSON Backup
    @State private var showingJSONExporter: Bool = false
    @State private var showingJSONImporter: Bool = false
    @State private var exportDoc = CinemaBackupFileDocument()

    private var theme: KinoGlassTheme { rawTheme.resolved(for: colorScheme) }
    private var iCloud: ICloudSyncService { container.iCloudSyncService }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.45)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        iCloudAccountCard
                        iCloudSyncCard
                        localJSONBackupCard

                        if let statusBanner {
                            statusBannerView(statusBanner, isError: isErrorBanner)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 36)
                    .opacity(didAppear ? 1 : 0)
                    .offset(y: didAppear ? 0 : 10)
                    .animation(KinoTheme.Motion.pageTransition, value: didAppear)
                }
            }
            .navigationTitle("iCloud 同步与备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(accentPalette.primary)
                }
            }
            .onAppear {
                autoSyncOnLaunch = container.store.iCloudSyncConfig.autoSyncOnLaunch
                didAppear = true
                Task {
                    isRefreshingAccount = true
                    _ = await iCloud.refreshAccountStatus()
                    isRefreshingAccount = false
                }
            }
            .onChange(of: autoSyncOnLaunch) { enabled in
                var cfg = container.store.iCloudSyncConfig
                cfg.autoSyncOnLaunch = enabled
                container.store.iCloudSyncConfig = cfg
            }
            // Bind existing iCloud Drive JSON file (sideload fallback)
            .fileImporter(
                isPresented: $showingDriveBinder,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleDriveFileSelection(result)
            }
            // Create a fresh sync JSON inside iCloud Drive first
            .fileExporter(
                isPresented: $showingDriveCreator,
                document: driveExportDoc,
                contentType: .json,
                defaultFilename: ICloudSyncService.defaultSyncFileName
            ) { result in
                switch result {
                case .success(let url):
                    do {
                        try iCloud.bindDriveSyncFile(url: url, store: container.store)
                        showStatus("已在 iCloud 云盘创建并绑定同步文件：\(url.lastPathComponent)", isError: false)
                    } catch {
                        showStatus("文件已导出，但自动绑定失败，请再点一次「绑定已有文件」：\(error.localizedDescription)", isError: true)
                    }
                case .failure(let error):
                    showStatus("创建同步文件取消或失败：\(error.localizedDescription)", isError: true)
                }
            }
            // Local JSON backup exporter
            .fileExporter(
                isPresented: $showingJSONExporter,
                document: exportDoc,
                contentType: .json,
                defaultFilename: "lgerkino-backup-\(formattedDateStamp()).json"
            ) { result in
                switch result {
                case .success(let url):
                    showStatus("本地备份已导出：\(url.lastPathComponent)", isError: false)
                case .failure(let error):
                    showStatus("导出失败：\(error.localizedDescription)", isError: true)
                }
            }
            // Local JSON backup importer
            .fileImporter(
                isPresented: $showingJSONImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleLocalBackupImport(result)
            }
        }
    }

    // MARK: - 1. iCloud / Apple Account Card

    private var iCloudAccountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accentPalette.primary.opacity(0.12))
                        .frame(width: 46, height: 46)
                    Image(systemName: iCloud.activeMode == .nativeCloudKit ? "icloud.fill" : "icloud.and.arrow.up.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accentPalette.primary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(iCloud.accountProfile?.displayName ?? iCloud.accountState.title)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)

                        Text(iCloud.activeMode.shortBadge)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(accentPalette.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(accentPalette.primary.opacity(0.11), in: Capsule())
                    }

                    if let email = iCloud.accountProfile?.email, !email.isEmpty {
                        Text(email)
                            .font(.system(size: 12.5))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    } else {
                        Text(iCloud.accountState.detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }

            Divider().opacity(0.45)

            HStack(spacing: 10) {
                if iCloud.accountProfile != nil {
                    KinoGlassButton("退出 Apple 登录", icon: "rectangle.portrait.and.arrow.right") {
                        KinoHaptics.shared.tap()
                        iCloud.signOutAppleAccount()
                        showStatus("已退出 Apple 账户登录状态", isError: false)
                    }
                } else {
                    Button {
                        KinoHaptics.shared.tap()
                        Task { await performAppleSignIn() }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 14, weight: .semibold))
                            Text(isSigningIn ? "正在验证 Apple ID…" : "通过 Apple / iCloud 登录")
                                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(theme == .daylight ? .white : .black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(theme == .daylight ? Color(hex: 0x111318) : Color.white)
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                    .disabled(isSigningIn)
                }

                if iCloud.activeMode == .nativeCloudKit && iCloud.accountState == .noAccount {
                    KinoGlassButton("去系统设置", icon: "gear") {
                        openSystemSettings()
                    }
                } else {
                    Button {
                        KinoHaptics.shared.tap()
                        Task {
                            isRefreshingAccount = true
                            let state = await iCloud.refreshAccountStatus()
                            isRefreshingAccount = false
                            showStatus("iCloud 状态：\(state.title)", isError: state == .noAccount || state == .restricted)
                        }
                    } label: {
                        Image(systemName: isRefreshingAccount ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 42, height: 42)
                            .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.72)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                    .accessibilityLabel("刷新 iCloud 状态")
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.85)
    }

    // MARK: - 2. iCloud Sync Actions Card

    private var iCloudSyncCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("iCloud 数据同步", systemImage: "arrow.triangle.2.circlepath.icloud")
                    .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Text(iCloud.activeMode.displayTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }

            Text("同步片源订阅、观看历史、收藏夹、追剧记忆、已关注主播与 Bilibili 搜索历史（含墓碑删除合并）。")
                .font(.system(size: 12.5))
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if iCloud.activeMode == .iCloudDriveDocument {
                driveBindingPanel
            }

            Toggle(isOn: $autoSyncOnLaunch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启动时静默同步")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("冷启动完成后在后台与 iCloud 自动智能合并，不影响首屏滑动")
                        .font(.system(size: 11.5))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .tint(accentPalette.primary)

            if let summary = container.store.iCloudSyncConfig.lastSyncSummary {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(KinoTheme.Palette.onlineGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        if let ts = container.store.iCloudSyncConfig.lastSyncAt {
                            Text("上次同步：\(formatTimestamp(ts))")
                                .font(.system(size: 11))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                    }
                    Spacer()
                }
                .padding(10)
                .background(KinoTheme.Palette.surfaceElevated.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            let syncDisabled = isSyncing || (iCloud.activeMode == .iCloudDriveDocument && !container.store.iCloudSyncConfig.hasBoundDriveFile)

            KinoAmberButton(
                isSyncing ? "正在与 iCloud 同步…" : "立即双向智能合并（推荐）",
                icon: "arrow.triangle.2.circlepath"
            ) {
                Task { await runICloudSync(direction: .bidirectionalMerge) }
            }
            .disabled(syncDisabled)

            HStack(spacing: 10) {
                KinoGlassButton("以本机覆盖云端", icon: "icloud.and.arrow.up") {
                    Task { await runICloudSync(direction: .pushOverwriteRemote) }
                }
                .disabled(syncDisabled)

                KinoGlassButton("从云端拉取覆盖", icon: "icloud.and.arrow.down") {
                    Task { await runICloudSync(direction: .pullOverwriteLocal) }
                }
                .disabled(syncDisabled)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.85)
    }

    private var driveBindingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: container.store.iCloudSyncConfig.hasBoundDriveFile ? "doc.badge.checkmark.fill" : "folder.badge.plus")
                    .foregroundStyle(container.store.iCloudSyncConfig.hasBoundDriveFile ? KinoTheme.Palette.onlineGreen : accentPalette.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.store.iCloudSyncConfig.hasBoundDriveFile
                         ? "已绑定 iCloud 云盘文件：\(container.store.iCloudSyncConfig.driveFileName ?? ICloudSyncService.defaultSyncFileName)"
                         : "未绑定 iCloud 云盘同步文件")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("在系统「文件 → iCloud 云盘」中创建或选择同一个 JSON 文件，多台设备即可免付费证书自动互传同步。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                KinoGlassButton("新建并绑定云盘文件", icon: "doc.badge.plus") {
                    KinoHaptics.shared.tap()
                    if let data = try? CinemaBackupCodec.encode(container.store.documentForExternalSync) {
                        driveExportDoc = CinemaBackupFileDocument(data: data)
                        showingDriveCreator = true
                    } else {
                        showStatus("无法生成云盘备份，请检查当前配置后重试。", isError: true)
                    }
                }

                KinoGlassButton("绑定已有文件", icon: "folder") {
                    KinoHaptics.shared.tap()
                    showingDriveBinder = true
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accentPalette.primary.opacity(0.06))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(accentPalette.primary.opacity(0.18), lineWidth: 0.7)
                }
        )
    }

    // MARK: - 3. Local JSON Backup Card

    private var localJSONBackupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("本地 JSON 备份", systemImage: "doc.text.fill")
                .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Text("导出完整配置与观影数据 JSON 文件，随时通过隔空投送（AirDrop）或「文件」手动备份恢复。")
                .font(.system(size: 12.5))
                .foregroundStyle(KinoTheme.Palette.textSecondary)

            HStack(spacing: 10) {
                KinoGlassButton("导出本地备份", icon: "square.and.arrow.up") {
                    KinoHaptics.shared.tap()
                    if let data = try? CinemaBackupCodec.encode(container.store.documentForExternalSync) {
                        exportDoc = CinemaBackupFileDocument(data: data)
                        showingJSONExporter = true
                    } else {
                        showStatus("备份序列化失败", isError: true)
                    }
                }

                KinoGlassButton("导入并合并备份", icon: "square.and.arrow.down") {
                    KinoHaptics.shared.tap()
                    showingJSONImporter = true
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.85)
    }

    // MARK: - Status Banner

    private func statusBannerView(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? KinoTheme.Palette.liveRed : KinoTheme.Palette.onlineGreen)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill((isError ? KinoTheme.Palette.liveRed : KinoTheme.Palette.onlineGreen).opacity(0.10))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder((isError ? KinoTheme.Palette.liveRed : KinoTheme.Palette.onlineGreen).opacity(0.28), lineWidth: 0.6)
                }
        )
    }

    // MARK: - Actions

    private func performAppleSignIn() async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let profile = try await iCloud.signInWithApple()
            KinoHaptics.shared.success()
            showStatus("已登录 Apple 账户：\(profile.displayName)", isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func runICloudSync(direction: ICloudSyncDirection) async {
        isSyncing = true
        defer { isSyncing = false }
        do {
            let res = try await iCloud.sync(store: container.store, direction: direction)
            KinoHaptics.shared.success()
            showStatus("同步成功：\(res.summaryText)", isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func handleDriveFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                try iCloud.bindDriveSyncFile(url: url, store: container.store)
                KinoHaptics.shared.success()
                showStatus("已绑定 iCloud 云盘同步文件：\(url.lastPathComponent)", isError: false)
            } catch {
                showStatus("绑定文件失败：\(error.localizedDescription)", isError: true)
            }
        case .failure(let error):
            showStatus("选择文件失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func handleLocalBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let incoming = try CinemaBackupCodec.decode(data: data)
                let merged = CinemaBackupCodec.merge(local: container.store.document, incoming: incoming)
                container.store.replaceDocumentAfterSync(merged)
                KinoHaptics.shared.success()
                showStatus("本地备份导入并合并完成（\(merged.subscriptions.count) 订阅 · \(merged.history.count) 历史）", isError: false)
            } catch {
                showStatus("导入备份失败：\(error.localizedDescription)", isError: true)
            }
        case .failure(let error):
            showStatus("选择备份文件失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #endif
    }

    private func showStatus(_ message: String, isError: Bool) {
        withAnimation(KinoTheme.Motion.snappy) {
            statusBanner = message
            isErrorBanner = isError
        }
    }

    private func formatTimestamp(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }

    private func formattedDateStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return f.string(from: Date())
    }
}
