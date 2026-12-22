import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Bilibili authentication sheet supporting:
/// 1. Live Passport QR Code generation + 2.5s polling (iPad direct scan / single-iPhone Save & Share QR)
/// 2. Manual Cookie paste import (`SESSDATA=...; bili_jct=...`)
/// 3. Automatic Keychain persistence & live synchronization to Angel Live Bilibili plugin
struct BilibiliAuthSheet: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.dismiss) private var dismiss

    enum AuthMode: String, CaseIterable, Identifiable {
        case qrCode = "扫码登录"
        case cookie = "Cookie 导入"
        var id: String { rawValue }
    }

    @State private var mode: AuthMode = .qrCode
    @State private var qrSession: BiliQRCodeSession?
    @State private var qrState: BiliQRPollState = .waitingScan
    @State private var isGeneratingQR = false
    @State private var pollTask: Task<Void, Never>?

    @State private var rawCookieInput: String = ""
    @State private var isImportingCookie = false
    @State private var bannerMessage: String?
    @State private var bannerIsError = false
    @Namespace private var modeNamespace

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.78)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        headerBadgeRow

                        if bili.isAuthenticated, let profile = bili.profile {
                            authenticatedAccountCard(profile)
                        } else {
                            modePicker
                            if mode == .qrCode {
                                qrLoginCard
                            } else {
                                manualCookieCard
                            }
                        }

                        if let bannerMessage {
                            HStack(spacing: 8) {
                                Image(systemName: bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(bannerIsError ? KinoTheme.Palette.liveRed : KinoTheme.Palette.onlineGreen)
                                Text(bannerMessage)
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Spacer()
                            }
                            .padding(12)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
                        }

                        angelLiveSyncFooter
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Bilibili 账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        stopPolling()
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .onAppear {
                if !bili.isAuthenticated && mode == .qrCode {
                    startFreshQRFlow()
                }
            }
            .onDisappear {
                stopPolling()
            }
        }
    }

    private var headerBadgeRow: some View {
        HStack(spacing: 8) {
            KinoTelemetryBadge("KEYCHAIN 加密存储", tone: .online, showDot: true)
            KinoTelemetryBadge("ANGEL LIVE 自动共享", tone: .amber)
            Spacer()
        }
    }

    private func authenticatedAccountCard(_ profile: BiliAccountProfile) -> some View {
        KinoAmbientGlowCard(accent: KinoTheme.Palette.amber) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    KinoPosterImage(urlString: profile.face, cornerRadius: 28, placeholderIcon: "person.crop.circle")
                        .frame(width: 56, height: 56)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(profile.uname)
                                .font(KinoTheme.Typography.sectionTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            if let vip = profile.vipBadgeText {
                                KinoTelemetryBadge(vip, tone: .amber)
                            }
                        }
                        Text("UID \(profile.mid) · Lv.\(profile.level) · 硬币 \(Int(profile.coins))")
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    KinoTelemetryBadge(
                        bili.isAngelLiveSynced ? "已同步至 B 站直播插件" : "待同步至直播插件",
                        tone: bili.isAngelLiveSynced ? .online : .neutral,
                        showDot: true
                    )
                    Spacer()
                }

                HStack(spacing: 10) {
                    KinoGlassButton("刷新状态", icon: "arrow.clockwise") {
                        Task {
                            _ = try? await bili.refreshAccountAndWbiKeys(forceWbiRefresh: true)
                            bannerIsError = false
                            bannerMessage = "账号信息与 Wbi 密钥已刷新"
                        }
                    }

                    Button {
                        KinoHaptics.shared.tap()
                        bili.logout()
                        bannerIsError = false
                        bannerMessage = "已退出登录并清除 Angel Live B 站凭证"
                        startFreshQRFlow()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                            Text("退出登录")
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }
            .padding(18)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach(AuthMode.allCases) { item in
                KinoFilterPill(
                    title: item.rawValue,
                    isSelected: mode == item,
                    namespace: modeNamespace,
                    matchID: "biliAuthMode"
                ) {
                    withAnimation(KinoTheme.Motion.pillGlide) {
                        mode = item
                    }
                    if item == .qrCode && qrSession == nil {
                        startFreshQRFlow()
                    } else if item == .cookie {
                        stopPolling()
                    }
                }
            }
            Spacer()
        }
    }

    private var qrLoginCard: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 212, height: 212)
                    .shadow(color: KinoTheme.Palette.amber.opacity(0.18), radius: 16)

                if isGeneratingQR {
                    KinoIrisLoader()
                        .tint(KinoTheme.Palette.canvas)
                } else if let qrSession, let qrImage = generateQRImage(from: qrSession.url) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 188, height: 188)
                        .opacity(qrState == .expired ? 0.25 : 1.0)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.black.opacity(0.45))
                        Text("点击下方刷新二维码")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.black.opacity(0.6))
                    }
                }

                if qrState == .expired {
                    Button {
                        startFreshQRFlow()
                    } label: {
                        Label("点击刷新", systemImage: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(KinoTheme.Palette.amber, in: Capsule())
                    }
                }
            }
            .padding(.top, 4)

            VStack(spacing: 6) {
                Text(qrState.statusText)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(qrState == .scannedWaitingConfirm ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                    .multilineTextAlignment(.center)

                Text("iPad 可直接手机扫码；单机 iPhone 可点击下方保存/分享二维码图片后，在 B 站 App「扫一扫 → 相册」识别登录。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            HStack(spacing: 10) {
                KinoGlassButton("刷新二维码", icon: "arrow.clockwise") {
                    startFreshQRFlow()
                }

                #if canImport(UIKit)
                if let qrSession, let qrImage = generateQRImage(from: qrSession.url) {
                    Button {
                        saveQRToPhotos(qrImage)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.down")
                            Text("存相册")
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(KinoTheme.Palette.amberButtonGradient, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
                #endif
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)
    }

    private var manualCookieCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("粘贴浏览器 Cookie")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Text("至少包含 SESSDATA（若需点赞/投币/收藏与同步历史，请一并包含 bili_jct 和 DedeUserID）。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(3)

            TextEditor(text: $rawCookieInput)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 110)
                .padding(10)
                .background(KinoTheme.Palette.canvasRecessed.opacity(0.82), in: RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
                }

            HStack(spacing: 10) {
                #if canImport(UIKit)
                KinoGlassButton("粘贴剪贴板", icon: "doc.on.clipboard") {
                    if let text = UIPasteboard.general.string {
                        rawCookieInput = text
                    }
                }
                #endif

                KinoAmberButton(isImportingCookie ? "校验中…" : "验证并导入", icon: "checkmark.shield.fill") {
                    guard !isImportingCookie else { return }
                    Task {
                        isImportingCookie = true
                        defer { isImportingCookie = false }
                        do {
                            let prof = try await bili.importManualCookie(rawCookieInput)
                            bannerIsError = false
                            bannerMessage = "欢迎回来，\(prof.uname)！凭证已共享至 Angel Live"
                            KinoHaptics.shared.success()
                        } catch {
                            bannerIsError = true
                            bannerMessage = error.localizedDescription
                            KinoHaptics.shared.warning()
                        }
                    }
                }
            }
        }
        .padding(18)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)
    }

    private var angelLiveSyncFooter: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "link.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(KinoTheme.Palette.amber)
                .padding(.top, 1)
            Text("所有凭证仅保存在本机 iOS Keychain（不上传任何第三方服务器），并在登录成功后自动同步到「直播 → Angel Live 哔哩哔哩插件」，解锁原画直播与实时弹幕。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(3)
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.62)
    }

    // MARK: - QR Lifecycle & Polling

    private func startFreshQRFlow() {
        stopPolling()
        isGeneratingQR = true
        bannerMessage = nil
        qrState = .waitingScan

        pollTask = Task {
            do {
                let session = try await bili.generateQRCodeLogin()
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.qrSession = session
                    self.isGeneratingQR = false
                }

                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled else { break }
                    let state = try await bili.pollQRCodeStatus(qrcodeKey: session.qrcodeKey)
                    await MainActor.run {
                        self.qrState = state
                    }
                    switch state {
                    case .succeeded:
                        await MainActor.run {
                            KinoHaptics.shared.success()
                            self.bannerIsError = false
                            self.bannerMessage = "扫码登录成功！已同步至 Keychain 与 Angel Live"
                        }
                        return
                    case .expired, .failed:
                        return
                    case .waitingScan, .scannedWaitingConfirm:
                        continue
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.isGeneratingQR = false
                    self.qrState = .failed("生成二维码失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    #if canImport(UIKit)
    private func generateQRImage(from text: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func saveQRToPhotos(_ image: UIImage) {
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        KinoHaptics.shared.success()
        bannerIsError = false
        bannerMessage = "二维码已保存到系统相册，可在哔哩哔哩 App 扫一扫中选择相册识别"
    }
    #endif
}
