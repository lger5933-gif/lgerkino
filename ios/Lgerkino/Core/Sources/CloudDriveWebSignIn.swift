import Foundation
import SwiftUI
#if canImport(WebKit)
import WebKit
#endif

// MARK: - Cloud Drive In-App Web Sign-In Specification & Credential Extractor

/// Official web login configuration for each supported cloud drive so iPhone / iPad users
/// can sign in directly inside Lgerkino without a computer or manual cookie copying.
public struct CloudDriveWebLoginSpec: Sendable {
    public let provider: CloudDriveProvider
    public let loginURL: URL
    public let followUpURL: URL?
    public let userAgent: String?
    public let cookieDomains: [String]
    public let preferredCookieHost: String?
    public let localStorageKey: String?
    public let localStorageHosts: [String]
    public let guideText: String

    /// Standard desktop Safari User-Agent used on drives whose mobile web pages force-redirect to native apps.
    public static let desktopSafariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    public static func spec(for provider: CloudDriveProvider) -> CloudDriveWebLoginSpec {
        switch provider {
        case .quark:
            return CloudDriveWebLoginSpec(
                provider: .quark,
                loginURL: URL(string: "https://pan.quark.cn/")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["quark.cn"],
                preferredCookieHost: "pan.quark.cn",
                localStorageKey: nil,
                localStorageHosts: [],
                guideText: "使用手机号验证码、密码或扫码登录夸克网盘，登录完成后将自动提取 Cookie 并关闭页面。"
            )
        case .uc:
            return CloudDriveWebLoginSpec(
                provider: .uc,
                loginURL: URL(string: "https://drive.uc.cn/")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["uc.cn"],
                preferredCookieHost: "drive.uc.cn",
                localStorageKey: nil,
                localStorageHosts: [],
                guideText: "在 UC 网盘官方页面完成登录后，将自动提取 Cookie 并保存到本地配置中心。"
            )
        case .alipan:
            return CloudDriveWebLoginSpec(
                provider: .alipan,
                loginURL: URL(string: "https://www.alipan.com/sign/in")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["alipan.com", "aliyundrive.com"],
                preferredCookieHost: "www.alipan.com",
                localStorageKey: "token",
                localStorageHosts: ["www.alipan.com", "www.aliyundrive.com"],
                guideText: "在阿里云盘官方页面登录成功后，将自动读取 Refresh Token 并保存。"
            )
        case .baidu:
            return CloudDriveWebLoginSpec(
                provider: .baidu,
                loginURL: URL(string: "https://wappass.baidu.com/passport/?login&tpl=netdisk&u=https%3A%2F%2Fpan.baidu.com%2Fwap%2Fhome")!,
                followUpURL: URL(string: "https://passport.baidu.com/v3/login/api/auth/?return_type=5&tpl=netdisk&u=https%3A%2F%2Fpan.baidu.com%2Fdisk%2Fhome")!,
                userAgent: nil,
                cookieDomains: ["baidu.com"],
                preferredCookieHost: "pan.baidu.com",
                localStorageKey: nil,
                localStorageHosts: [],
                guideText: "在百度网盘页面完成登录，系统会自动补全 BDUSS 与 STOKEN 并保存。"
            )
        case .mobile139:
            return CloudDriveWebLoginSpec(
                provider: .mobile139,
                loginURL: URL(string: "https://yun.139.com/w/")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["139.com"],
                preferredCookieHost: "yun.139.com",
                localStorageKey: "authorization",
                localStorageHosts: ["yun.139.com", "caiyun.139.com"],
                guideText: "在移动云盘网页登录完成后，自动提取 Authorization 凭证并保存。"
            )
        case .cloud115:
            return CloudDriveWebLoginSpec(
                provider: .cloud115,
                loginURL: URL(string: "https://115.com/")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["115.com"],
                preferredCookieHost: "115.com",
                localStorageKey: nil,
                localStorageHosts: [],
                guideText: "在 115 官方页面登录完成后，自动提取包含 UID / CID / SEID 的 Cookie。"
            )
        case .tianyi:
            return CloudDriveWebLoginSpec(
                provider: .tianyi,
                loginURL: URL(string: "https://cloud.189.cn/web/login.html")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["189.cn"],
                preferredCookieHost: "cloud.189.cn",
                localStorageKey: nil,
                localStorageHosts: [],
                guideText: "在天翼云盘官方页面登录完成后，自动提取 COOKIE_LOGIN_USER 凭证。"
            )
        case .pan123:
            return CloudDriveWebLoginSpec(
                provider: .pan123,
                loginURL: URL(string: "https://www.123pan.com/login")!,
                followUpURL: nil,
                userAgent: desktopSafariUserAgent,
                cookieDomains: ["123pan.com", "123pan.cn"],
                preferredCookieHost: "www.123pan.com",
                localStorageKey: "authorToken",
                localStorageHosts: ["www.123pan.com", "www.123pan.cn"],
                guideText: "在 123 云盘官方页面登录完成后，自动提取访问 Token 并保存。"
            )
        }
    }
}

/// Pure, unit-testable extractor that inspects cookies and `localStorage` values captured from an in-app web login.
public enum CloudDriveWebSignInExtractor {
    public struct CookieEntry: Sendable, Equatable {
        public let name: String
        public let value: String
        public let domain: String
        public let expiresDate: Date?

        public init(name: String, value: String, domain: String, expiresDate: Date? = nil) {
            self.name = name
            self.value = value
            self.domain = domain
            self.expiresDate = expiresDate
        }
    }

    /// Returns extracted credential string (Cookie or Token) if sign-in is complete, or `nil` while still signing in.
    public static func extractCredential(
        for provider: CloudDriveProvider,
        cookies: [CookieEntry],
        localStorageValue: String? = nil,
        now: Date = Date()
    ) -> String? {
        let spec = CloudDriveWebLoginSpec.spec(for: provider)
        let fields = mergeCookies(
            cookies,
            allowedDomains: spec.cookieDomains,
            preferredHost: spec.preferredCookieHost,
            now: now
        )

        switch provider {
        case .quark, .uc:
            guard let pus = fields["__pus"], !pus.isEmpty else { return nil }
            return formatCookieHeader(fields)

        case .baidu:
            guard let bduss = fields["BDUSS"], !bduss.isEmpty,
                  let stoken = fields["STOKEN"], !stoken.isEmpty else {
                return nil
            }
            return formatCookieHeader(fields, onlyKeys: ["BDUSS", "STOKEN", "PTOKEN"])

        case .alipan:
            if let raw = localStorageValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                if let data = raw.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let refresh = obj["refresh_token"] as? String,
                   !refresh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return refresh.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if raw.count >= 24 && !raw.contains("{") {
                    return raw
                }
            }
            return nil

        case .mobile139:
            let candidate = fields["authorization"] ?? localStorageValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let candidate, !candidate.isEmpty else { return nil }
            let clean = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \r\n\t"))
            guard clean.count >= 12 else { return nil }
            return clean

        case .cloud115:
            guard let uid = fields["UID"], !uid.isEmpty,
                  let cid = fields["CID"], !cid.isEmpty,
                  let seid = fields["SEID"], !seid.isEmpty else {
                return nil
            }
            return formatCookieHeader(fields, onlyKeys: ["UID", "CID", "SEID", "KID"])

        case .tianyi:
            guard let loginUser = fields["COOKIE_LOGIN_USER"], !loginUser.isEmpty else { return nil }
            return formatCookieHeader(fields)

        case .pan123:
            let rawToken = (localStorageValue ?? fields["authorToken"] ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' \r\n\t"))
            guard rawToken.count >= 20 else { return nil }
            return rawToken
        }
    }

    /// Returns true for Baidu when `BDUSS` has been issued by Passport but the drive's `STOKEN` needs a follow-up visit.
    public static func needsFollowUpNavigation(
        for provider: CloudDriveProvider,
        cookies: [CookieEntry],
        now: Date = Date()
    ) -> Bool {
        guard provider == .baidu else { return false }
        let fields = mergeCookies(cookies, allowedDomains: ["baidu.com"], preferredHost: "pan.baidu.com", now: now)
        let hasBDUSS = !(fields["BDUSS"] ?? "").isEmpty
        let hasSTOKEN = !(fields["STOKEN"] ?? "").isEmpty
        return hasBDUSS && !hasSTOKEN
    }

    public static func mergeCookies(
        _ cookies: [CookieEntry],
        allowedDomains: [String],
        preferredHost: String?,
        now: Date = Date()
    ) -> [String: String] {
        var matched: [(rank: Int, name: String, value: String)] = []
        for entry in cookies {
            guard !entry.value.isEmpty else { continue }
            if let exp = entry.expiresDate, exp <= now { continue }
            let cleanHost = entry.domain.hasPrefix(".") ? String(entry.domain.dropFirst()).lowercased() : entry.domain.lowercased()
            let domainMatch = allowedDomains.contains { dom in
                let d = dom.lowercased()
                return cleanHost == d || cleanHost.hasSuffix("." + d)
            }
            guard domainMatch else { continue }

            let rank: Int
            if let preferredHost, cleanHost == preferredHost.lowercased() {
                rank = 2
            } else if allowedDomains.contains(where: { cleanHost == $0.lowercased() }) {
                rank = 0
            } else {
                rank = 1
            }
            matched.append((rank, entry.name, entry.value))
        }

        var merged: [String: String] = [:]
        for item in matched.sorted(by: { $0.rank < $1.rank }) {
            merged[item.name] = item.value
        }
        return merged
    }

    public static func formatCookieHeader(_ fields: [String: String], onlyKeys: Set<String>? = nil) -> String {
        fields
            .filter { key, value in
                !value.isEmpty && (onlyKeys?.contains(key) ?? true)
            }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }
}

// MARK: - In-App WKWebView Sign-In Sheet (iOS 16+)

#if canImport(WebKit) && canImport(UIKit)
struct CloudDriveWebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss

    let provider: CloudDriveProvider
    let onCaptured: (String) -> Void

    @State private var webView: WKWebView
    @State private var isLoading: Bool = true
    @State private var statusNotice: String?
    @State private var isErrorNotice: Bool = false
    @State private var hasCompleted: Bool = false
    @State private var didTriggerFollowUp: Bool = false

    private let spec: CloudDriveWebLoginSpec

    init(provider: CloudDriveProvider, onCaptured: @escaping (String) -> Void) {
        self.provider = provider
        self.onCaptured = onCaptured
        let resolvedSpec = CloudDriveWebLoginSpec.spec(for: provider)
        self.spec = resolvedSpec

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.ignoresViewportScaleLimits = true
        config.allowsInlineMediaPlayback = true

        let view = WKWebView(frame: .zero, configuration: config)
        if let ua = resolvedSpec.userAgent {
            view.customUserAgent = ua
        }
        view.isOpaque = false
        view.backgroundColor = .systemBackground
        _webView = State(initialValue: view)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Guidance & live status strip
                HStack(spacing: 8) {
                    Image(systemName: isErrorNotice ? "exclamationmark.triangle.fill" : "lock.shield.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isErrorNotice ? KinoTheme.Palette.amber : KinoTheme.Palette.onlineGreen)
                    Text(statusNotice ?? spec.guideText)
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if isLoading {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(KinoTheme.Palette.amber)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(KinoTheme.Palette.canvasRecessed)

                Divider()
                    .background(KinoTheme.Palette.hairline)

                CloudDriveWebViewRepresentable(
                    webView: webView,
                    initialURL: spec.loginURL,
                    isLoading: $isLoading,
                    onError: { message in
                        isErrorNotice = true
                        statusNotice = message
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("登录 \(provider.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        isErrorNotice = false
                        statusNotice = nil
                        didTriggerFollowUp = false
                        webView.load(URLRequest(url: spec.loginURL))
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                    .accessibilityLabel("重新加载")

                    Button("提取凭证") {
                        Task { await attemptCapture(manualTrigger: true) }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await pollForCredentials()
        }
    }

    private func pollForCredentials() async {
        while !Task.isCancelled && !hasCompleted {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled || hasCompleted { break }
            await attemptCapture(manualTrigger: false)
        }
    }

    @MainActor
    private func attemptCapture(manualTrigger: Bool) async {
        guard !hasCompleted else { return }

        let rawCookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let entries = rawCookies.map { cookie in
            CloudDriveWebSignInExtractor.CookieEntry(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain,
                expiresDate: cookie.expiresDate
            )
        }

        var storedValue: String?
        if let storageKey = spec.localStorageKey,
           let host = webView.url?.host?.lowercased(),
           spec.localStorageHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            let escapedKey = storageKey.replacingOccurrences(of: "'", with: "\\'")
            if let jsVal = try? await webView.evaluateJavaScript("window.localStorage ? window.localStorage.getItem('\(escapedKey)') : null") as? String {
                storedValue = jsVal
            }
        }

        if let credential = CloudDriveWebSignInExtractor.extractCredential(
            for: provider,
            cookies: entries,
            localStorageValue: storedValue
        ) {
            hasCompleted = true
            KinoHaptics.shared.success()
            onCaptured(credential)
            dismiss()
            return
        }

        if !didTriggerFollowUp,
           !isLoading,
           let followUp = spec.followUpURL,
           CloudDriveWebSignInExtractor.needsFollowUpNavigation(for: provider, cookies: entries) {
            didTriggerFollowUp = true
            isErrorNotice = false
            statusNotice = "已检测到主账号登录，正在自动补全网盘权限..."
            webView.load(URLRequest(url: followUp))
            return
        }

        if manualTrigger {
            isErrorNotice = true
            statusNotice = "尚未检测到「\(provider.displayName)」完整登录凭证，请先在网页内完成登录。"
            KinoHaptics.shared.warning()
        }
    }
}

private struct CloudDriveWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    let initialURL: URL
    @Binding var isLoading: Bool
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        if webView.url == nil {
            webView.load(URLRequest(url: initialURL))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var isLoading: Bool
        let onError: (String) -> Void

        init(isLoading: Binding<Bool>, onError: @escaping (String) -> Void) {
            _isLoading = isLoading
            self.onError = onError
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            let ns = error as NSError
            if ns.code != NSURLErrorCancelled {
                onError("页面加载失败：\(error.localizedDescription)")
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            let ns = error as NSError
            if ns.code != NSURLErrorCancelled {
                onError("连接失败：\(error.localizedDescription)")
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // Block external app deep links (quark://, uc://, alipan://, baidunetdisk://) so login stays inside the app
            if let scheme = navigationAction.request.url?.scheme?.lowercased(),
               scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" && scheme != "data" {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            // Keep target="_blank" OAuth popups inside the same web view
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
#endif
