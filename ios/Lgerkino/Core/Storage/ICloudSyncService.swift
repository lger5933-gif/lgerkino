import AuthenticationServices
import CloudKit
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - iCloud Sync Capability & Mode

public enum ICloudSyncMode: String, Codable, Sendable, Equatable {
    /// Paid Apple Developer signing with active CloudKit entitlements.
    case nativeCloudKit
    /// Sideload / Free Apple ID fallback using system Files app iCloud Drive document bookmark.
    case iCloudDriveDocument

    public var displayTitle: String {
        switch self {
        case .nativeCloudKit:
            return "原生 iCloud CloudKit 云同步"
        case .iCloudDriveDocument:
            return "iCloud 云盘文件同步（兼容侧载）"
        }
    }

    public var shortBadge: String {
        switch self {
        case .nativeCloudKit: return "CloudKit 原生"
        case .iCloudDriveDocument: return "iCloud 云盘"
        }
    }
}

public enum ICloudSyncDirection: String, CaseIterable, Identifiable, Sendable {
    case bidirectionalMerge = "双向智能合并（推荐）"
    case pushOverwriteRemote = "以本机覆盖 iCloud"
    case pullOverwriteLocal = "从 iCloud 拉取覆盖"

    public var id: String { rawValue }
}

public enum ICloudAccountState: Equatable, Sendable {
    case available
    case noAccount
    case restricted
    case temporarilyUnavailable
    case entitlementUnavailable
    case unknown(String)

    public var title: String {
        switch self {
        case .available: return "系统 iCloud 已就绪"
        case .noAccount: return "未登录系统 iCloud"
        case .restricted: return "iCloud 权限受限"
        case .temporarilyUnavailable: return "iCloud 暂时不可用"
        case .entitlementUnavailable: return "iCloud 云盘兼容模式"
        case .unknown(let msg): return msg
        }
    }

    public var detail: String {
        switch self {
        case .available:
            return "已连接当前 Apple ID 的私有 iCloud 数据库，数据仅对你本人可见。"
        case .noAccount:
            return "请前往「系统设置 → Apple 账户 → iCloud」登录并开启本应用的 iCloud 权限。"
        case .restricted:
            return "设备开启了屏幕使用时间或企业限制，暂无法访问 iCloud。"
        case .temporarilyUnavailable:
            return "Apple iCloud 服务暂时波动，请稍后重试。"
        case .entitlementUnavailable:
            return "当前安装包未包含付费 CloudKit 权限（如 SideStore 侧载），已自动切换为免权限 iCloud 云盘文件直读写同步。"
        case .unknown(let msg):
            return msg
        }
    }
}

public struct ICloudSyncResult: Equatable, Sendable {
    public let mode: ICloudSyncMode
    public let direction: ICloudSyncDirection
    public let subscriptionCount: Int
    public let siteCount: Int
    public let historyCount: Int
    public let favoriteCount: Int
    public let biliSearchHistoryCount: Int
    public let syncedAt: Date

    public var summaryText: String {
        "\(mode.shortBadge) · \(subscriptionCount) 订阅 · \(siteCount) 站点 · \(historyCount) 历史 · \(favoriteCount) 收藏"
    }
}

public enum ICloudSyncError: Error, LocalizedError {
    case cloudKitEntitlementMissing
    case appleSignInEntitlementMissing
    case iCloudAccountUnavailable(String)
    case noDriveFileBound
    case bookmarkAccessDenied
    case remoteRecordNotFound
    case concurrentChange
    case payloadEncodingFailed
    case appleSignInCancelled
    case appleSignInFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cloudKitEntitlementMissing:
            return "当前签名不含 CloudKit 权限，请使用下方「iCloud 云盘文件同步」或使用付费开发者证书重新签名。"
        case .appleSignInEntitlementMissing:
            return "当前签名不含「通过 Apple 登录」权限（需要付费开发者证书）。你仍可直接使用下方「iCloud 云盘文件同步」。"
        case .iCloudAccountUnavailable(let reason):
            return reason
        case .noDriveFileBound:
            return "尚未绑定 iCloud 云盘同步文件，请先点击「绑定 iCloud 云盘文件」。"
        case .bookmarkAccessDenied:
            return "无法访问已绑定的 iCloud 云盘文件，请重新选择文件授权。"
        case .remoteRecordNotFound:
            return "iCloud 中还没有历史备份记录，请先执行「双向智能合并」或「以本机覆盖 iCloud」上传。"
        case .concurrentChange:
            return "同步进行中或数据已经变化。已保留本机更改，请稍后重试。"
        case .payloadEncodingFailed:
            return "备份数据序列化失败。"
        case .appleSignInCancelled:
            return "已取消 Apple 账户登录。"
        case .appleSignInFailed(let reason):
            return "Apple 登录失败：\(reason)"
        }
    }
}

// MARK: - Runtime Entitlement Inspector (Zero-Crash Guard for Sideloaded Builds)

public enum ICloudEntitlementInspector {
    /// Inspects embedded provisioning profile (and ubiquity token) safely without invoking `CKContainer.default()`,
    /// which throws an uncatchable Objective-C `NSException` when CloudKit entitlements are absent.
    public static func hasCloudKitEntitlement(bundle: Bundle = .main) -> Bool {
        if let profileText = readEmbeddedProvisioningProfileText(bundle: bundle) {
            return profileText.contains("com.apple.developer.icloud-services")
                && profileText.contains("CloudKit")
        }
        // Simulator / macOS development builds without embedded.mobileprovision: check ubiquity token conservatively.
        #if targetEnvironment(simulator)
        return FileManager.default.ubiquityIdentityToken != nil
        #else
        return false
        #endif
    }

    public static func hasAppleSignInEntitlement(bundle: Bundle = .main) -> Bool {
        if let profileText = readEmbeddedProvisioningProfileText(bundle: bundle) {
            return profileText.contains("com.apple.developer.applesignin")
        }
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// Pure testable parser for unit tests.
    public static func parseProfileCapabilities(profileContent: String) -> (cloudKit: Bool, appleSignIn: Bool) {
        let hasCK = profileContent.contains("com.apple.developer.icloud-services")
            && profileContent.contains("CloudKit")
        let hasSIWA = profileContent.contains("com.apple.developer.applesignin")
        return (hasCK, hasSIWA)
    }

    private static func readEmbeddedProvisioningProfileText(bundle: Bundle) -> String? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        return raw
    }
}

// MARK: - Dual-Mode iCloud Sync & Apple Sign-In Service

/// Dedicated iCloud Sync & Account Service for Lgerkino:
/// 1. Native CloudKit Private Database (`CKRecord`) + Sign in with Apple when built with paid Apple entitlements.
/// 2. Zero-crash automatic fallback to iCloud Drive Document sync (Files app security-scoped bookmark) when sideloaded.
@MainActor
public final class ICloudSyncService: NSObject, ObservableObject {
    public static let defaultContainerIdentifier = "iCloud.com.lgerkino.app"
    public static let cloudKitRecordType = "LgerkinoBackup"
    public static let cloudKitRecordName = "primary-cinema-store-v1"
    public static let defaultSyncFileName = "lgerkino-icloud-sync.json"

    @Published public private(set) var activeMode: ICloudSyncMode
    @Published public private(set) var accountState: ICloudAccountState = .entitlementUnavailable
    @Published public private(set) var supportsAppleSignIn: Bool
    @Published public private(set) var accountProfile: ICloudAccountProfile?

    private let keychain: KeychainStore
    private let containerIdentifier: String
    private var appleSignInContinuation: CheckedContinuation<ICloudAccountProfile, Error>?

    public init(
        keychain: KeychainStore,
        containerIdentifier: String = ICloudSyncService.defaultContainerIdentifier,
        cloudKitEntitledOverride: Bool? = nil,
        appleSignInEntitledOverride: Bool? = nil
    ) {
        self.keychain = keychain
        self.containerIdentifier = containerIdentifier
        let hasCK = cloudKitEntitledOverride ?? ICloudEntitlementInspector.hasCloudKitEntitlement()
        let hasSIWA = appleSignInEntitledOverride ?? ICloudEntitlementInspector.hasAppleSignInEntitlement()
        self.activeMode = hasCK ? .nativeCloudKit : .iCloudDriveDocument
        self.supportsAppleSignIn = hasSIWA
        self.accountState = hasCK ? .unknown("正在检测 iCloud 状态…") : .entitlementUnavailable
        super.init()
        self.accountProfile = loadStoredAppleProfile()
    }

    // MARK: - Account & Status

    public func refreshAccountStatus() async -> ICloudAccountState {
        guard activeMode == .nativeCloudKit else {
            accountState = .entitlementUnavailable
            return accountState
        }

        do {
            let status = try await makeContainer().accountStatus()
            switch status {
            case .available:
                accountState = .available
            case .noAccount:
                accountState = .noAccount
            case .restricted:
                accountState = .restricted
            case .temporarilyUnavailable:
                accountState = .temporarilyUnavailable
            case .couldNotDetermine:
                accountState = .unknown("暂无法确认 iCloud 账户状态")
            @unknown default:
                accountState = .unknown("未知 iCloud 状态")
            }
        } catch {
            accountState = .unknown("iCloud 检测失败：\(error.localizedDescription)")
        }
        return accountState
    }

    /// Launches native Sign in with Apple (`ASAuthorizationController`) when entitled.
    public func signInWithApple() async throws -> ICloudAccountProfile {
        guard supportsAppleSignIn else {
            throw ICloudSyncError.appleSignInEntitlementMissing
        }

        return try await withCheckedThrowingContinuation { continuation in
            self.appleSignInContinuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = [.fullName, .email]

            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            #if canImport(UIKit)
            controller.presentationContextProvider = self
            #endif
            controller.performRequests()
        }
    }

    public func signOutAppleAccount() {
        try? keychain.delete(for: KeychainKey.appleAccountProfile.rawValue)
        accountProfile = nil
    }

    private func saveAppleProfile(_ profile: ICloudAccountProfile) {
        if let data = try? JSONEncoder().encode(profile) {
            try? keychain.setData(data, for: KeychainKey.appleAccountProfile.rawValue)
        }
        accountProfile = profile
    }

    private func loadStoredAppleProfile() -> ICloudAccountProfile? {
        guard let data = try? keychain.data(for: KeychainKey.appleAccountProfile.rawValue),
              let profile = try? JSONDecoder().decode(ICloudAccountProfile.self, from: data) else {
            return nil
        }
        return profile
    }

    // MARK: - iCloud Drive Document Binding (Fallback Mode)

    public func bindDriveSyncFile(url: URL, store: LocalStore) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        #if os(iOS)
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif

        var cfg = store.iCloudSyncConfig
        cfg.driveBookmarkBase64 = bookmark.base64EncodedString()
        cfg.driveFileName = url.lastPathComponent
        store.iCloudSyncConfig = cfg
    }

    public func clearBoundDriveFile(store: LocalStore) {
        var cfg = store.iCloudSyncConfig
        cfg.driveBookmarkBase64 = nil
        cfg.driveFileName = nil
        store.iCloudSyncConfig = cfg
    }

    // MARK: - Unified Sync Entry Point

    private var syncInProgress = false

    public func sync(
        store: LocalStore,
        direction: ICloudSyncDirection = .bidirectionalMerge
    ) async throws -> ICloudSyncResult {
        guard !syncInProgress else { throw ICloudSyncError.concurrentChange }
        syncInProgress = true
        defer { syncInProgress = false }
        switch activeMode {
        case .nativeCloudKit:
            return try await syncViaCloudKit(store: store, direction: direction)
        case .iCloudDriveDocument:
            return try await syncViaICloudDriveDocument(store: store, direction: direction)
        }
    }

    // MARK: - Mode 1: Native CloudKit Private Database

    private func makeContainer() -> CKContainer {
        CKContainer(identifier: containerIdentifier)
    }

    private func syncViaCloudKit(
        store: LocalStore,
        direction: ICloudSyncDirection
    ) async throws -> ICloudSyncResult {
        let state = await refreshAccountStatus()
        guard state == .available else {
            throw ICloudSyncError.iCloudAccountUnavailable(state.detail)
        }

        let db = makeContainer().privateCloudDatabase
        let recordID = CKRecord.ID(recordName: Self.cloudKitRecordName)

        let beforeRead = store.document
        let existingRecord: CKRecord?
        do {
            existingRecord = try await db.record(for: recordID)
        } catch let ckError as CKError where ckError.code == .unknownItem {
            existingRecord = nil
        }

        let remoteDoc: CinemaStoreDocument?
        if let existingRecord, direction != .pushOverwriteRemote {
            guard let remoteData = Self.extractPayloadData(from: existingRecord) else { throw CinemaBackupError.emptyPayload }
            remoteDoc = try Self.checkedDocument(remoteData)
        } else {
            remoteDoc = nil
        }

        try Task.checkCancellation()
        let baseline = store.document
        if direction == .pullOverwriteLocal && baseline != beforeRead {
            throw ICloudSyncError.concurrentChange
        }
        let finalDoc: CinemaStoreDocument
        switch direction {
        case .bidirectionalMerge:
            if let remoteDoc {
                finalDoc = CinemaBackupCodec.merge(local: store.document, incoming: remoteDoc)
            } else {
                finalDoc = store.document
            }
        case .pushOverwriteRemote:
            finalDoc = store.document
        case .pullOverwriteLocal:
            guard let remoteDoc else {
                throw ICloudSyncError.remoteRecordNotFound
            }
            finalDoc = remoteDoc
        }

        if direction != .pullOverwriteLocal {
            let payloadData = try CinemaBackupCodec.encode(store.externalSnapshot(finalDoc))
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("lgerkino-ck-\(UUID().uuidString).json")
            try payloadData.write(to: tempURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempURL) }

            let recordToSave = existingRecord ?? CKRecord(recordType: Self.cloudKitRecordType, recordID: recordID)
            recordToSave["payloadData"] = nil
            recordToSave["payloadAsset"] = CKAsset(fileURL: tempURL)
            recordToSave["schemaVersion"] = NSNumber(value: 1)
            recordToSave["updatedAt"] = Date() as NSDate
            _ = try await db.save(recordToSave)
        }

        if direction != .pushOverwriteRemote {
            guard store.document == baseline else {
                throw ICloudSyncError.concurrentChange
            }
            store.replaceDocumentAfterSync(finalDoc)
        }

        return recordSyncSuccess(store: store, document: finalDoc, mode: .nativeCloudKit, direction: direction)
    }

    private static func extractPayloadData(from record: CKRecord) -> Data? {
        if let asset = record["payloadAsset"] as? CKAsset {
            guard let fileURL = asset.fileURL else { return nil }
            return try? Data(contentsOf: fileURL)
        }
        if let rawData = record["payloadData"] as? Data {
            return rawData
        }
        return nil
    }

    // MARK: - Mode 2: iCloud Drive Document Fallback (Zero Entitlement Required)

    private func syncViaICloudDriveDocument(
        store: LocalStore,
        direction: ICloudSyncDirection
    ) async throws -> ICloudSyncResult {
        guard let bookmarkBase64 = store.iCloudSyncConfig.driveBookmarkBase64,
              let bookmarkData = Data(base64Encoded: bookmarkBase64) else {
            throw ICloudSyncError.noDriveFileBound
        }

        var isStale = false
        let fileURL = try URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )

        guard fileURL.startAccessingSecurityScopedResource() else {
            throw ICloudSyncError.bookmarkAccessDenied
        }
        defer { fileURL.stopAccessingSecurityScopedResource() }

        let beforeRead = store.document
        let remoteDoc: CinemaStoreDocument?
        let originalBytes: Data?
        if direction == .pushOverwriteRemote {
            originalBytes = nil
            remoteDoc = nil
        } else {
            let remote = try await Task.detached(priority: .utility) {
                try Self.coordinatedReadDocument(at: fileURL)
            }.value
            originalBytes = remote.0
            remoteDoc = remote.1
        }

        try Task.checkCancellation()
        let baseline = store.document
        if direction == .pullOverwriteLocal && baseline != beforeRead {
            throw ICloudSyncError.concurrentChange
        }
        let finalDoc: CinemaStoreDocument
        switch direction {
        case .bidirectionalMerge:
            if let remoteDoc {
                finalDoc = CinemaBackupCodec.merge(local: store.document, incoming: remoteDoc)
            } else {
                finalDoc = store.document
            }
        case .pushOverwriteRemote:
            finalDoc = store.document
        case .pullOverwriteLocal:
            guard let remoteDoc else {
                throw ICloudSyncError.remoteRecordNotFound
            }
            finalDoc = remoteDoc
        }

        if direction != .pullOverwriteLocal {
            let encoded = try CinemaBackupCodec.encode(store.externalSnapshot(finalDoc))
            try await Task.detached(priority: .utility) {
                try Self.coordinatedWriteData(encoded, to: fileURL, expected: originalBytes)
            }.value
        }

        if direction != .pushOverwriteRemote {
            guard store.document == baseline else {
                throw ICloudSyncError.concurrentChange
            }
            store.replaceDocumentAfterSync(finalDoc)
        }

        if isStale {
            try? bindDriveSyncFile(url: fileURL, store: store)
        }

        return recordSyncSuccess(store: store, document: finalDoc, mode: .iCloudDriveDocument, direction: direction)
    }

    nonisolated static func checkedDocument(_ data: Data) throws -> CinemaStoreDocument {
        let document = try CinemaBackupCodec.decode(data: data, strict: true)
        guard let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              fields["subscriptions"] is [Any], fields["history"] is [Any], fields["favorites"] is [Any] else {
            throw CinemaBackupError.invalidJSON("云端备份不完整，已停止同步")
        }
        guard document.format == nil || document.format == "kino-film-backup-v1" else {
            throw CinemaBackupError.invalidJSON("不支持此云端备份版本，已停止同步")
        }
        return document
    }

    private nonisolated static func coordinatedReadDocument(at url: URL) throws -> (Data, CinemaStoreDocument) {
        var readData: Data?
        var coordError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { actualURL in
            readData = try? Data(contentsOf: actualURL)
        }
        if let coordError { throw coordError }
        guard let readData else { throw CinemaBackupError.emptyPayload }
        return (readData, try checkedDocument(readData))
    }

    private nonisolated static func coordinatedWriteData(_ data: Data, to url: URL, expected: Data?) throws {
        var writeError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { actualURL in
            do {
                if let expected, try Data(contentsOf: actualURL) != expected {
                    throw ICloudSyncError.concurrentChange
                }
                try data.write(to: actualURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }

    private func recordSyncSuccess(
        store: LocalStore,
        document: CinemaStoreDocument,
        mode: ICloudSyncMode,
        direction: ICloudSyncDirection
    ) -> ICloudSyncResult {
        let now = Date()
        let result = ICloudSyncResult(
            mode: mode,
            direction: direction,
            subscriptionCount: document.subscriptions.count,
            siteCount: document.cachedSites.values.reduce(0) { $0 + $1.count },
            historyCount: document.history.count,
            favoriteCount: document.favorites.count,
            biliSearchHistoryCount: document.bilibiliSearchHistory?.count ?? 0,
            syncedAt: now
        )
        var cfg = store.iCloudSyncConfig
        cfg.lastSyncAt = now.timeIntervalSince1970 * 1000
        cfg.lastSyncSummary = result.summaryText
        store.iCloudSyncConfig = cfg
        return result
    }
}

// MARK: - ASAuthorizationControllerDelegate

extension ICloudSyncService: ASAuthorizationControllerDelegate {
    nonisolated public func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            Task { @MainActor in
                self.appleSignInContinuation?.resume(throwing: ICloudSyncError.appleSignInFailed("未返回 Apple ID 凭证"))
                self.appleSignInContinuation = nil
            }
            return
        }

        let userId = credential.user
        let fullName = [credential.fullName?.familyName, credential.fullName?.givenName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined()
        let email = credential.email

        Task { @MainActor in
            let existing = self.accountProfile
            let resolvedName: String
            if !fullName.isEmpty {
                resolvedName = fullName
            } else if let existingName = existing?.displayName, !existingName.isEmpty {
                resolvedName = existingName
            } else {
                resolvedName = "Apple 账户"
            }

            let profile = ICloudAccountProfile(
                appleUserId: userId,
                displayName: resolvedName,
                email: email ?? existing?.email,
                signedInAt: Date().timeIntervalSince1970 * 1000
            )
            self.saveAppleProfile(profile)
            self.appleSignInContinuation?.resume(returning: profile)
            self.appleSignInContinuation = nil
        }
    }

    nonisolated public func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        Task { @MainActor in
            if let authErr = error as? ASAuthorizationError, authErr.code == .canceled {
                self.appleSignInContinuation?.resume(throwing: ICloudSyncError.appleSignInCancelled)
            } else {
                self.appleSignInContinuation?.resume(throwing: ICloudSyncError.appleSignInFailed(error.localizedDescription))
            }
            self.appleSignInContinuation = nil
        }
    }
}

#if canImport(UIKit)
extension ICloudSyncService: ASAuthorizationControllerPresentationContextProviding {
    public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstWindow = scenes.flatMap(\.windows).first {
            return firstWindow
        }
        return ASPresentationAnchor()
    }
}
#endif
