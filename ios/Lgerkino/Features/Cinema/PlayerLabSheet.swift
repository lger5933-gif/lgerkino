import SwiftUI

/// Interactive Phase 1 real-device Player Lab:
/// Lets the user launch curated 4K/HDR/60fps/21:9 sample streams or any custom HLS/MP4/MKV/FLV URL
/// with custom HTTP headers and engine selection right on iPhone (120Hz) and iPad (60Hz).
public struct PlayerLabSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var customURLText: String = ""
    @State private var customTitle: String = ""
    @State private var customReferer: String = ""
    @State private var customUserAgent: String = ""
    @State private var selectedEngine: PlayerEnginePreference = .auto
    @State private var isLiveStream: Bool = false
    @State private var enableDemoDanmu: Bool = true
    @State private var validationError: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.75)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        headerCard
                        curatedSamplesSection
                        customStreamSection
                    }
                    .padding(20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                KinoTelemetryBadge("PHASE 1 PLAYER LAB", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("\(container.telemetry.maxRefreshRate)Hz 自适应", tone: .online, showDot: true)
            }
            Text("全能双核播放器实测台")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("直接验证 KSPlayer (AVPlayer/FFmpeg) 硬解、长按倍速、左亮度/右音量/横滑精拖、120Hz/60Hz 防重叠弹幕、画中画 PiP 与 AirPlay/DLNA 投屏。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(3)
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76, highlighted: true)
    }

    private var curatedSamplesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("精选测试流", badge: "一键起播")

            ForEach(PlaybackMediaRequest.sampleStreams) { sample in
                Button {
                    launch(request: sample)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(KinoTheme.Palette.amber)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(sample.title)
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            if let sub = sample.subtitle {
                                Text(sub)
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                    .padding(14)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                }
                .buttonStyle(KinoPressButtonStyle())
            }
        }
    }

    private var customStreamSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("自定义流地址", badge: "HLS / MP4 / MKV / FLV")

            VStack(alignment: .leading, spacing: 12) {
                styledInput("视频流 URL（必填）", placeholder: "https://... 或 http://局域网IP/...", text: $customURLText)
                styledInput("标题（可选）", placeholder: "自定义测试流", text: $customTitle)
                styledInput("Referer 请求头（可选）", placeholder: "https://www.bilibili.com/", text: $customReferer)
                styledInput("User-Agent（可选）", placeholder: "留空使用默认 UA", text: $customUserAgent)

                VStack(alignment: .leading, spacing: 6) {
                    Text("内核策略")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    HStack(spacing: 8) {
                        ForEach(PlayerEnginePreference.allCases) { engine in
                            let active = selectedEngine == engine
                            Button {
                                KinoHaptics.shared.selection()
                                selectedEngine = engine
                            } label: {
                                Text(engine.shortLabel)
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(active ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(active ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Toggle("直播流模式（低延迟无进度条）", isOn: $isLiveStream)
                    .tint(KinoTheme.Palette.amber)
                    .font(KinoTheme.Typography.metaMedium)

                Toggle("自动注入压测弹幕（测试 120Hz/60Hz 流畅度）", isOn: $enableDemoDanmu)
                    .tint(KinoTheme.Palette.amber)
                    .font(KinoTheme.Typography.metaMedium)

                if let err = validationError {
                    Text(err)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                }

                KinoAmberButton("立即起播自定义流", icon: "play.fill") {
                    launchCustomURL()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    private func styledInput(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField("", text: text, prompt: Text(placeholder).foregroundColor(KinoTheme.Palette.textTertiary))
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(KinoTheme.Palette.canvasRecessed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
                }
        }
    }

    private func launchCustomURL() {
        let trimmed = customURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https", "rtmp", "rtsp"].contains(scheme) else {
            validationError = "请输入有效的 http/https/rtmp/rtsp 流地址"
            KinoHaptics.shared.error()
            return
        }
        validationError = nil

        var headers: [String: String] = [:]
        let ref = customReferer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ref.isEmpty { headers["Referer"] = ref }
        let ua = customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ua.isEmpty { headers["User-Agent"] = ua }

        let req = PlaybackMediaRequest(
            title: customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (url.lastPathComponent.isEmpty ? "自定义流" : url.lastPathComponent) : customTitle,
            subtitle: "\(selectedEngine.shortLabel) · \(url.host ?? "直连")",
            url: url,
            headers: headers,
            isLive: isLiveStream,
            preferredEngine: selectedEngine,
            danmuKeyword: enableDemoDanmu ? "custom" : nil
        )
        launch(request: req)
    }

    private func launch(request: PlaybackMediaRequest) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            container.presentPlayer(request: request)
        }
    }
}
