import SwiftUI
import WebKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Angel Live platform QR login (Douyu / Douyin / Bilibili web QR)
//
// Loads the platform's own official login page (desktop layout → it shows a QR code by default) inside an
// isolated, non-persistent WKWebView. The user scans it with the platform's phone App (or, on a single
// iPhone, saves a screenshot and picks it from the album inside the App's scanner). The page itself handles
// risk control, slider captchas and SMS second-factor, which is why this is far more robust than replaying
// private QR APIs from JavaScript. Once the platform's login cookie appears, the cookies of the platform
// domains are serialized into a single `Cookie` header string, stored in the Keychain vault via
// `AngelLiveManager.setCookie`, and the plugin's `validateCredential` is run to confirm 原画 is unlocked.

struct AngelLiveWebLoginProfile: Sendable {
    let platformId: String
    let displayName: String
    let appName: String
    let loginURL: URL
    let alternateURL: URL?
    /// Registrable domains whose cookies form the credential (no leading dot).
    let cookieDomains: [String]
    /// Any one of these (non-empty) means the account is logged in.
    let signalCookies: [String]

    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func profile(for platformId: String) -> AngelLiveWebLoginProfile? {
        switch platformId.lowercased() {
        case "douyu":
            return AngelLiveWebLoginProfile(
                platformId: "douyu",
                displayName: "斗鱼直播",
                appName: "斗鱼 App",
                loginURL: URL(string: "https://passport.douyu.com/index/login?type=login&client_id=1")!,
                alternateURL: URL(string: "https://www.douyu.com/directory/myFollow"),
                cookieDomains: ["douyu.com"],
                signalCookies: ["acf_auth", "acf_uid"]
            )
        case "douyin":
            return AngelLiveWebLoginProfile(
                platformId: "douyin",
                displayName: "抖音直播",
                appName: "抖音 App",
                loginURL: URL(string: "https://www.douyin.com/")!,
                alternateURL: URL(string: "https://live.douyin.com/"),
                cookieDomains: ["douyin.com"],
                signalCookies: ["sessionid", "sessionid_ss"]
            )
        case "bilibili":
            return AngelLiveWebLoginProfile(
                platformId: "bilibili",
                displayName: "哔哩哔哩",
                appName: "哔哩哔哩 App",
                loginURL: URL(string: "https://passport.bilibili.com/login")!,
                alternateURL: URL(string: "https://www.bilibili.com/"),
                cookieDomains: ["bilibili.com"],
                signalCookies: ["SESSDATA"]
            )
        default:
            return nil
        }
    }
}

struct AngelLiveQRLoginSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let profile: AngelLiveWebLoginProfile
    var onFinished: ((String) -> Void)?

    private enum Phase: Equatable {
        case waiting
        case capturing
        case validating
        case succeeded(String)
        case failed(String)
    }

    @State private var webView: WKWebView?
    @State private var phase: Phase = .waiting
    @State private var currentURL: URL?
    @State private var reloadToken = UUID()
    @State private var banner: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                guideCard

                LoginWebContainer(
                    url: currentURL ?? profile.loginURL,
                    userAgent: AngelLiveWebLoginProfile.desktopUserAgent,
                    reloadToken: reloadToken,
                    webView: $webView
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                }
                .overlay(alignment: .center) { phaseOverlay }

                actionBar
            }
            .padding(14)
            .background(ObsidianBackdrop(accentIntensity: 0.62))
            .navigationTitle("\(profile.displayName) 扫码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .task { await pollForLogin() }
        }
    }

    // MARK: Sections

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                KinoTelemetryBadge("官方登录页", tone: .online, showDot: true)
                KinoTelemetryBadge("Cookie 仅存本机 Keychain", tone: .amber)
                Spacer()
            }
            Text("用\(profile.appName)扫描下方网页里的二维码，并在手机上确认登录。只有这一台 iPhone 时：点「保存二维码」，再到\(profile.appName)的扫一扫里从相册选这张图。没看到二维码就点网页上的「登录」或「扫码登录」。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.7)
    }

    @ViewBuilder
    private var phaseOverlay: some View {
        switch phase {
        case .waiting:
            EmptyView()
        case .capturing, .validating:
            statusPill(icon: "checkmark.shield", text: phase == .capturing ? "已检测到登录，正在保存凭证…" : "正在校验登录态…", tint: KinoTheme.Palette.amber, spinning: true)
        case .succeeded(let message):
            statusPill(icon: "checkmark.circle.fill", text: message, tint: KinoTheme.Palette.onlineGreen, spinning: false)
        case .failed(let message):
            statusPill(icon: "exclamationmark.triangle.fill", text: message, tint: KinoTheme.Palette.liveRed, spinning: false)
        }
    }

    private func statusPill(icon: String, text: String, tint: Color, spinning: Bool) -> some View {
        HStack(spacing: 10) {
            if spinning {
                KinoIrisLoader().tint(tint)
            } else {
                Image(systemName: icon).foregroundStyle(tint)
            }
            Text(text)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.92)
        .padding(20)
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            if let banner {
                Text(banner)
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                KinoAmberButton("保存二维码", icon: "square.and.arrow.down") {
                    saveSnapshot()
                }
                KinoGlassButton("刷新", icon: "arrow.clockwise") {
                    KinoHaptics.shared.tap()
                    phase = .waiting
                    reloadToken = UUID()
                }
                if let alt = profile.alternateURL {
                    KinoGlassButton("换个入口", icon: "arrow.triangle.swap") {
                        KinoHaptics.shared.tap()
                        phase = .waiting
                        currentURL = (currentURL == alt) ? profile.loginURL : alt
                        reloadToken = UUID()
                    }
                }
            }
        }
    }

    // MARK: Login detection

    @MainActor
    private func pollForLogin() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            if case .waiting = phase, let webView {
                let cookies = await Self.allCookies(of: webView)
                if Self.isLoggedIn(cookies, profile: profile) {
                    await finishLogin()
                    return
                }
            }
        }
    }

    @MainActor
    private func finishLogin() async {
        phase = .capturing
        // Login pages usually set the remaining session cookies on the following redirect hops.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard let webView else { return }
        let cookies = await Self.allCookies(of: webView)
        let header = Self.cookieHeader(from: cookies, profile: profile)
        guard !header.isEmpty, Self.isLoggedIn(cookies, profile: profile) else {
            phase = .failed("没有拿到完整的登录 Cookie，请点「刷新」重试")
            KinoHaptics.shared.error()
            return
        }
        container.angelLiveManager.setCookie(header, for: profile.platformId)

        phase = .validating
        let result = await container.angelLiveManager.validateCredential(forPlatform: profile.platformId)
        switch result?.state {
        case "valid":
            KinoHaptics.shared.success()
            phase = .succeeded(result?.message.isEmpty == false ? result!.message : "登录成功")
        case "expired", "invalid":
            KinoHaptics.shared.warning()
            phase = .failed("已保存，但插件校验未通过：\(result?.message ?? "")")
            return
        default:
            // Validation unavailable (no live room / network) — credential is stored anyway.
            KinoHaptics.shared.success()
            phase = .succeeded("登录成功，已保存（校验：\(result?.message.isEmpty == false ? result!.message : "暂不可用")）")
        }
        onFinished?(profile.platformId)
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        dismiss()
    }

    @MainActor
    private func saveSnapshot() {
        #if canImport(UIKit)
        guard let webView else { return }
        webView.takeSnapshot(with: nil) { image, _ in
            guard let image else {
                banner = "截图失败，请直接用系统截屏"
                return
            }
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            KinoHaptics.shared.success()
            banner = "已保存到相册：打开\(profile.appName) → 扫一扫 → 相册，选这张图（二维码约 2 分钟过期）"
        }
        #endif
    }

    // MARK: Cookie helpers

    @MainActor
    private static func allCookies(of webView: WKWebView) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    private static func matches(_ cookie: HTTPCookie, profile: AngelLiveWebLoginProfile) -> Bool {
        var domain = cookie.domain.lowercased()
        if domain.hasPrefix(".") { domain.removeFirst() }
        return profile.cookieDomains.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    static func isLoggedIn(_ cookies: [HTTPCookie], profile: AngelLiveWebLoginProfile) -> Bool {
        cookies.contains { cookie in
            matches(cookie, profile: profile)
                && profile.signalCookies.contains(cookie.name)
                && !cookie.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (cookie.expiresDate.map { $0 > Date() } ?? true)
        }
    }

    /// Flattens the platform-domain cookies into `name=value; …`. Root-domain cookies win over
    /// sub-domain duplicates of the same name (the vault stores a single flat Cookie string).
    static func cookieHeader(from cookies: [HTTPCookie], profile: AngelLiveWebLoginProfile) -> String {
        let relevant = cookies
            .filter { matches($0, profile: profile) && !$0.value.isEmpty }
            .filter { $0.expiresDate.map { $0 > Date() } ?? true }
            .sorted { $0.domain.count > $1.domain.count }
        var values: [String: String] = [:]
        var order: [String] = []
        for cookie in relevant {
            if values[cookie.name] == nil { order.append(cookie.name) }
            values[cookie.name] = cookie.value
        }
        return order.compactMap { name in values[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
    }
}

// MARK: - Isolated login web view

private struct LoginWebContainer: UIViewRepresentable {
    let url: URL
    let userAgent: String
    let reloadToken: UUID
    @Binding var webView: WKWebView?

    final class Coordinator {
        var lastToken: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Fresh, non-persistent jar per login: never mixes with other web views or old sessions.
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = userAgent
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.minimumZoomScale = 0.5
        view.scrollView.maximumZoomScale = 3
        view.backgroundColor = .black
        context.coordinator.lastToken = reloadToken
        view.load(URLRequest(url: url))
        DispatchQueue.main.async { self.webView = view }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.lastToken != reloadToken {
            context.coordinator.lastToken = reloadToken
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }
}
