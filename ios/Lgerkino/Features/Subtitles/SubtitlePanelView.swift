import SwiftUI
import UniformTypeIdentifiers

// MARK: - Context handed to the subtitle panel by each player

public struct SubtitlePanelContext {
    public var query: SubtitleSearchQuery
    /// Episode key of the player that opened the panel (`nil` = inline preview, adopted later by full screen).
    public var mediaKey: String?
    public var showKey: String?
    /// Audio of the playing video for AI speech recognition (full-screen player only).
    public var speechSource: SpeechAudioSource?

    public init(
        query: SubtitleSearchQuery,
        mediaKey: String? = nil,
        showKey: String? = nil,
        speechSource: SpeechAudioSource? = nil
    ) {
        self.query = query
        self.mediaKey = mediaKey
        self.showKey = showKey
        self.speechSource = speechSource
    }

    public static func from(request: PlaybackMediaRequest?, speechSource: SpeechAudioSource? = nil) -> SubtitlePanelContext {
        guard let request else { return SubtitlePanelContext(query: SubtitleSearchQuery(title: "")) }
        let keys = SubtitleQueryBuilder.keys(for: request)
        return SubtitlePanelContext(
            query: SubtitleQueryBuilder.query(from: request),
            mediaKey: keys.media,
            showKey: keys.show,
            speechSource: speechSource
        )
    }
}

// MARK: - Subtitle Panel (外挂字幕 · 在线搜索 · 翻译 · 样式 · 设置)

struct SubtitlePanelSection: View {
    let context: SubtitlePanelContext

    @ObservedObject private var manager = ExternalSubtitleManager.shared
    @ObservedObject private var settings = SubtitleServiceSettings.shared
    @ObservedObject private var matcher = SubtitleSmartMatcher.shared
    @ObservedObject private var speech = SpeechSubtitleGenerator.shared

    @State private var searchTitle: String = ""
    @State private var seasonText: String = ""
    @State private var episodeText: String = ""
    @State private var didSeed = false
    @State private var showFileImporter = false
    @State private var importMediaKey: String?
    @State private var remoteTask: Task<Void, Never>?
    @State private var showRemoteField = false
    @State private var remoteURLText: String = ""
    @State private var localMessage: String?
    @State private var showSettings = false

    private static let subtitleTypes: [UTType] = {
        let byExtension = ["srt", "ass", "ssa", "vtt"].compactMap { UTType(filenameExtension: $0) }
        return byExtension + [.plainText, .text, .data]
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            currentTrackSection
            quickActions
            searchSection
            if context.speechSource != nil {
                speechSection
            }
            if manager.hasSubtitle {
                translationSection
                styleSection
            }
            settingsSection
        }
        .onAppear(perform: seedIfNeeded)
        .onDisappear { cancelRemote() }
        .onChange(of: context.mediaKey) { _ in
            cancelRemote()
            remoteURLText = ""
            localMessage = nil
            searchTitle = context.query.title
            seasonText = context.query.season.map(String.init) ?? ""
            episodeText = context.query.episode.map(String.init) ?? ""
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: Self.subtitleTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
    }

    // MARK: Current track

    private var currentTrackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                "外挂字幕",
                subtitle: context.query.title.isEmpty ? nil : context.query.displayLabel,
                badge: manager.hasSubtitle ? manager.languageLabel : nil
            )

            if manager.hasSubtitle {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manager.activeTrackName ?? "外挂字幕")
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(2)
                            Text("\(manager.cues.count) 条 · \(manager.languageLabel) · \(sourceLabel)")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                        Spacer()
                        Button {
                            KinoHaptics.shared.tap()
                            cancelRemote()
                            matcher.cancel()
                            speech.stop(resetPhase: true)
                            manager.clear()
                            localMessage = nil
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .frame(width: 34, height: 34)
                                .background(KinoTheme.Palette.surfaceElevated, in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityLabel("移除外挂字幕")
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    }
                    Toggle("显示外挂字幕", isOn: $manager.isEnabled)
                        .font(KinoTheme.Typography.body)
                        .tint(KinoTheme.Palette.amber)
                }
                .padding(12)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68, highlighted: manager.isEnabled)
            } else {
                Text("还没有外挂字幕。可以一键匹配中文字幕，也可以导入本地或网络上的 SRT / ASS / VTT 文件；外文字幕可以自动翻译成中文。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
        }
    }

    private var sourceLabel: String {
        switch manager.sourceKind {
        case .online: return "在线匹配"
        case .remote: return "网络链接"
        case .speech: return "AI 语音识别"
        case .local: return "本地文件"
        case .none: return "—"
        }
    }

    // MARK: Quick actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoAmberButton("一键匹配中文字幕", icon: "wand.and.stars") {
                KinoHaptics.shared.tap()
                cancelRemote()
                localMessage = nil
                matcher.autoMatch(
                    editedQuery,
                    mediaKey: context.mediaKey,
                    showKey: context.showKey,
                    manager: manager,
                    settings: settings
                )
            }
            HStack(spacing: 10) {
                KinoGlassButton("本地文件", icon: "folder") {
                    cancelRemote()
                    importMediaKey = context.mediaKey
                    showFileImporter = true
                }
                KinoGlassButton("网络链接", icon: "link") {
                    cancelRemote()
                    withAnimation(.easeInOut(duration: 0.2)) { showRemoteField.toggle() }
                }
            }
            if showRemoteField {
                HStack(spacing: 8) {
                    TextField("https://…/subtitle.srt", text: $remoteURLText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .modifier(SubtitleFieldStyle())
                        .disabled(remoteTask != nil)
                        .onSubmit { loadRemote() }
                    if remoteTask != nil {
                        KinoGlassButton("取消", icon: nil) { cancelRemote() }
                    } else {
                        KinoGlassButton("加载", icon: nil) { loadRemote() }
                    }
                }
            }
            if matcher.isWorking {
                HStack(spacing: 8) {
                    ProgressView().tint(KinoTheme.Palette.amber)
                    Text(matcher.statusMessage ?? "处理中…")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    Spacer(minLength: 0)
                    Button("取消") { matcher.cancel() }
                        .frame(minHeight: 44)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            } else if let message = localMessage ?? matcher.statusMessage {
                Text(message)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
        }
    }

    // MARK: Online search

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("在线搜索", subtitle: "射手网（中文字幕为主） · OpenSubtitles（多语种）")
            HStack(spacing: 8) {
                TextField("片名 / 剧名（可填英文原名）", text: $searchTitle)
                    .modifier(SubtitleFieldStyle())
                TextField("季", text: $seasonText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 46)
                    .modifier(SubtitleFieldStyle())
                TextField("集", text: $episodeText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 46)
                    .modifier(SubtitleFieldStyle())
            }
            KinoGlassButton("搜索字幕", icon: "magnifyingglass") {
                localMessage = nil
                cancelRemote()
                matcher.search(editedQuery, settings: settings)
            }

            ForEach(matcher.lastErrors, id: \.self) { error in
                Text(error)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(Color(hex: 0xFF8A8A))
            }

            ForEach(Array(matcher.lastResults.prefix(30))) { result in
                resultRow(result)
            }
        }
    }

    private func resultRow(_ result: SubtitleSearchResult) -> some View {
        Button {
            KinoHaptics.shared.tap()
            localMessage = nil
            cancelRemote()
            matcher.load(
                result,
                query: matcher.lastQuery ?? editedQuery,
                mediaKey: context.mediaKey,
                showKey: context.showKey,
                manager: manager,
                settings: settings
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(result.title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                if !result.detail.isEmpty {
                    Text(result.detail)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    KinoTelemetryBadge(result.languageLabel, tone: result.isChinese ? .online : .neutral)
                    KinoTelemetryBadge(result.provider.rawValue, tone: .neutral)
                    if (matcher.lastQuery ?? editedQuery).isEpisode && result.matchesEpisode {
                        KinoTelemetryBadge("本集", tone: .amber)
                    }
                    if result.isMachineTranslated {
                        KinoTelemetryBadge("机翻", tone: .neutral)
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
        .disabled(matcher.isWorking)
    }

    // MARK: Translation

    private var translationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                "翻译成中文",
                subtitle: manager.isForeignLanguage ? "当前是\(manager.languageLabel)字幕" : "当前字幕已是中文，一般不需要翻译",
                badge: translationBadge
            )

            Picker("显示方式", selection: $manager.displayMode) {
                ForEach(SubtitleDisplayMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("翻译引擎", selection: $settings.translationEngine) {
                ForEach(SubtitleTranslationEngine.allCases) { engine in
                    Text(engine.rawValue).tag(engine)
                }
            }
            .pickerStyle(.segmented)

            Text(engineHint)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textTertiary)

            translationStatusView

            HStack(spacing: 10) {
                if manager.translationState.isRunning {
                    KinoGlassButton("停止翻译", icon: "stop.fill") {
                        manager.cancelTranslation()
                    }
                } else {
                    KinoAmberButton(manager.translatedCount > 0 ? "继续翻译" : "开始翻译", icon: "character.bubble") {
                        startTranslation()
                    }
                    if manager.translatedCount > 0 {
                        KinoGlassButton("重新翻译", icon: "arrow.clockwise") {
                            manager.resetTranslations()
                            startTranslation()
                        }
                    }
                }
            }

            Toggle("加载外文字幕后自动翻译", isOn: $settings.autoTranslate)
                .font(KinoTheme.Typography.body)
                .tint(KinoTheme.Palette.amber)
        }
    }

    private var translationBadge: String? {
        guard manager.hasSubtitle else { return nil }
        let done = manager.translatedCount
        return done == 0 ? nil : "\(done)/\(manager.cues.count)"
    }

    private var engineHint: String {
        switch settings.translationEngine {
        case .apple:
            if SubtitleTranslationEngine.isAppleTranslationSupported {
                return "免费、离线、不上传内容。首次使用会提示下载语言包，也可以在系统设置 › App › 翻译里提前下载。"
            }
            return "苹果本机翻译需要 iOS 18 或更高版本，当前会自动改用大模型 API。"
        case .llm:
            return settings.hasLLM
                ? "使用兼容 OpenAI 格式的接口（DeepSeek、通义千问、Kimi、OpenAI 等），译文更自然，按接口计费。"
                : "请先在下方「字幕源与翻译设置」填写大模型 API Key。"
        }
    }

    @ViewBuilder
    private var translationStatusView: some View {
        switch manager.translationState {
        case .idle:
            EmptyView()
        case .running(let done, let total, let engine):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .tint(KinoTheme.Palette.amber)
                Text("\(engine) 翻译中 \(done)/\(total)，从当前播放位置开始，已翻译的会立刻显示")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
        case .finished(let engine):
            Text("\(engine) 已完成：\(manager.translatedCount)/\(manager.cues.count) 条")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.onlineGreen)
        case .failed(let message):
            Text("翻译中断：\(message)")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(Color(hex: 0xFF8A8A))
        }
    }

    private func startTranslation() {
        KinoHaptics.shared.tap()
        let title = searchTitle.isEmpty ? context.query.title : searchTitle
        localMessage = SubtitleTranslationLauncher.start(manager: manager, settings: settings, context: title)
    }

    // MARK: AI speech recognition

    private var speechSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                "AI 语音识别字幕",
                subtitle: "找不到任何字幕时，直接识别视频里的对白",
                badge: speech.lineCount > 0 ? "\(speech.lineCount) 句" : nil
            )

            Picker("识别引擎", selection: $settings.speechEngine) {
                ForEach(SpeechRecognitionEngine.allCases) { engine in
                    Text(engine.rawValue).tag(engine)
                }
            }
            .pickerStyle(.segmented)
            .disabled(speech.isActive)

            HStack {
                Text("对白语言")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                Spacer()
                Picker("对白语言", selection: $settings.speechLanguage) {
                    ForEach(SpeechLanguageOption.options(for: settings.speechEngine)) { option in
                        Text(option.label).tag(option.code)
                    }
                }
                .pickerStyle(.menu)
                .tint(KinoTheme.Palette.amberBright)
                .disabled(speech.isActive)
            }

            Text(speechHint)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textTertiary)

            speechStatusView

            HStack(spacing: 10) {
                if speech.isActive {
                    KinoGlassButton("停止识别", icon: "stop.fill") {
                        speech.stop()
                    }
                } else {
                    KinoAmberButton(manager.sourceKind == .speech && manager.hasSubtitle ? "重新识别" : "开始识别", icon: "waveform") {
                        startSpeech()
                    }
                }
            }

            Toggle("同一部剧换集后继续识别", isOn: $settings.speechContinueNextEpisode)
                .font(KinoTheme.Typography.body)
                .tint(KinoTheme.Palette.amber)
        }
        .onChange(of: settings.speechEngine) { engine in
            if engine == .apple && settings.speechLanguage == SpeechLanguageOption.auto.code {
                settings.speechLanguage = "en-US"
            }
        }
    }

    private var speechHint: String {
        switch settings.speechEngine {
        case .apple:
            return "免费。英语、日语、韩语、普通话等常见语言在本机识别，不上传声音；其他语言需要联网。会比播放进度提前识别，提前量最多约 2 分钟；外文识别出来后会按上面的设置自动翻译成中文。"
        case .whisper:
            return settings.hasWhisper
                ? "识别更准，口音和背景音乐的影响也更小。每段约 28 秒的声音会上传到你填写的接口，按接口计费。"
                : "请先在下方「字幕源与翻译设置」填写 Whisper API Key。"
        }
    }

    @ViewBuilder
    private var speechStatusView: some View {
        switch speech.phase {
        case .idle:
            EmptyView()
        case .preparing:
            HStack(spacing: 8) {
                ProgressView().tint(KinoTheme.Palette.amber)
                Text("正在准备音轨…")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
        case .running:
            HStack(spacing: 8) {
                ProgressView().tint(KinoTheme.Palette.amber)
                Text("\(speech.engineLabel) 识别中 · 已识别到 \(PlayerTimeFormatter.format(speech.recognizedUntil))")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
        case .buffered:
            Text("已提前识别到 \(PlayerTimeFormatter.format(speech.recognizedUntil))，等播放追上后继续")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
        case .finished:
            Text("已识别到结尾，共 \(speech.lineCount) 句")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.onlineGreen)
        case .failed(let message):
            Text(message)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(Color(hex: 0xFF8A8A))
        }
    }

    private func startSpeech() {
        guard let source = context.speechSource else { return }
        KinoHaptics.shared.tap()
        localMessage = nil
        cancelRemote()
        matcher.cancel()
        speech.start(
            source: source,
            mediaKey: context.mediaKey,
            showKey: context.showKey,
            title: editedQuery.title
        )
    }

    // MARK: Style

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("字幕样式与同步")
            HStack {
                Text("字号")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(width: 64, alignment: .leading)
                Slider(value: $manager.style.fontSize, in: 12...32, step: 1)
                    .tint(KinoTheme.Palette.amber)
                Text("\(Int(manager.style.fontSize))")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .frame(width: 28)
            }
            HStack {
                Text("离底部")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(width: 64, alignment: .leading)
                Slider(value: $manager.style.bottomPadding, in: 4...160, step: 2)
                    .tint(KinoTheme.Palette.amber)
                Text("\(Int(manager.style.bottomPadding))")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .frame(width: 28)
            }
            HStack {
                Text("底色浓度")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(width: 74, alignment: .leading)
                Slider(value: $manager.style.backgroundOpacity, in: 0...1, step: 0.05)
                    .tint(KinoTheme.Palette.amber)
                    .accessibilityLabel("字幕底色浓度")
                Text("\(Int((manager.style.backgroundOpacity * 100).rounded()))%")
                    .font(KinoTheme.Typography.meta)
                    .monospacedDigit()
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            Toggle("文字阴影", isOn: $manager.style.outlineEnabled)
                .tint(KinoTheme.Palette.amber)
            HStack {
                Text(manager.style.synchronizationLabel)
                    .monospacedDigit()
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Spacer()
                Button("归零") { manager.style.timeOffsetSeconds = 0 }
                    .disabled(manager.style.timeOffsetSeconds == 0)
                    .frame(minWidth: 44, minHeight: 44)
            }
            HStack(spacing: 6) {
                offsetButton(-0.5)
                offsetButton(-0.1)
                offsetButton(0.1)
                offsetButton(0.5)
            }
            Text("字幕早了就选「延后」，晚了就选「提前」。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
        }
    }

    private func offsetButton(_ delta: Double) -> some View {
        let direction = delta > 0 ? "提前" : "延后"
        let seconds = String(format: "%.1f 秒", abs(delta))
        return Button {
            KinoHaptics.shared.soft()
            manager.style.shift(by: delta)
        } label: {
            VStack(spacing: 2) {
                Text(direction).font(.subheadline.weight(.medium))
                Text(seconds).font(.caption.monospacedDigit())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(KinoTheme.Palette.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        .accessibilityLabel("字幕\(direction)\(seconds)")
    }

    // MARK: Settings

    private var settingsSection: some View {
        DisclosureGroup(isExpanded: $showSettings) {
            VStack(alignment: .leading, spacing: 10) {
                settingsLabel("射手网 Token（assrt.net 注册后在用户面板查看，免费，每分钟 20 次）")
                SecureField("assrt Token", text: $settings.assrtToken)
                    .modifier(SubtitleFieldStyle())

                settingsLabel("OpenSubtitles API Key（opensubtitles.com 免费申请，未登录每天约 5 次下载）")
                SecureField("OpenSubtitles API Key", text: $settings.openSubtitlesApiKey)
                    .modifier(SubtitleFieldStyle())
                TextField("搜索语言，默认 \(SubtitleServiceSettings.defaultOpenSubtitlesLanguages)", text: $settings.openSubtitlesLanguages)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .modifier(SubtitleFieldStyle())

                settingsLabel("大模型翻译接口（兼容 OpenAI 格式）")
                TextField("接口地址，默认 \(LLMSubtitleTranslator.defaultBaseURL)", text: $settings.llmBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .modifier(SubtitleFieldStyle())
                TextField("模型名，默认 \(LLMSubtitleTranslator.defaultModel)", text: $settings.llmModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .modifier(SubtitleFieldStyle())
                SecureField("大模型 API Key", text: $settings.llmApiKey)
                    .modifier(SubtitleFieldStyle())

                settingsLabel("Whisper 语音识别接口（兼容 OpenAI 格式，例如 OpenAI whisper-1、Groq whisper-large-v3）")
                TextField("接口地址，默认 \(WhisperChunkTranscriber.defaultBaseURL)", text: $settings.whisperBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .modifier(SubtitleFieldStyle())
                TextField("模型名，默认 \(WhisperChunkTranscriber.defaultModel)", text: $settings.whisperModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .modifier(SubtitleFieldStyle())
                SecureField("Whisper API Key", text: $settings.whisperApiKey)
                    .modifier(SubtitleFieldStyle())

                Toggle("同一部剧切到下一集时自动匹配字幕", isOn: $settings.autoMatchNextEpisode)
                    .font(KinoTheme.Typography.body)
                    .tint(KinoTheme.Palette.amber)

                Text(settings.tmdbToken.isEmpty
                     ? "提示：在配置中心填写 TMDB Token 后，OpenSubtitles 会先识别英文原名和 TMDB 编号，中文片名也能搜得更准。"
                     : "已使用配置中心的 TMDB Token 识别原名，OpenSubtitles 搜索会更准。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                Text("内封字幕轨由播放器直接渲染，暂不支持翻译；需要翻译时请加载外挂字幕。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
            .padding(.top, 8)
        } label: {
            Text("字幕源与翻译设置")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
        }
        .tint(KinoTheme.Palette.textSecondary)
    }

    private func settingsLabel(_ text: String) -> some View {
        Text(text)
            .font(KinoTheme.Typography.meta)
            .foregroundStyle(KinoTheme.Palette.textSecondary)
    }

    // MARK: Helpers

    private var editedQuery: SubtitleSearchQuery {
        let title = searchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return SubtitleSearchQuery(
            title: title.isEmpty ? context.query.title : title,
            season: Int(seasonText.trimmingCharacters(in: .whitespaces)),
            episode: Int(episodeText.trimmingCharacters(in: .whitespaces))
        )
    }

    private func seedIfNeeded() {
        guard !didSeed else { return }
        didSeed = true
        searchTitle = context.query.title
        seasonText = context.query.season.map(String.init) ?? ""
        episodeText = context.query.episode.map(String.init) ?? ""
        if !settings.hasAnySearchProvider { showSettings = true }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first, importMediaKey == context.mediaKey else { return }
            cancelRemote()
            matcher.cancel()
            localMessage = "正在读取字幕…"
            remoteTask = Task { @MainActor in
                defer { if !Task.isCancelled { remoteTask = nil } }
                do {
                    let count = try await manager.importFile(url, mediaKey: context.mediaKey, showKey: context.showKey)
                    guard !Task.isCancelled else { return }
                    localMessage = "已加载「\(url.lastPathComponent)」\(count) 条 · \(manager.languageLabel)"
                    autoTranslateIfNeeded()
                } catch {
                    guard !Task.isCancelled else { return }
                    localMessage = error is CancellationError ? nil : error.localizedDescription
                }
            }
        case .failure(let error):
            localMessage = error.localizedDescription
        }
    }

    private func cancelRemote() {
        guard let remoteTask else { return }
        remoteTask.cancel()
        self.remoteTask = nil
        localMessage = nil
    }

    private func loadRemote() {
        guard remoteTask == nil else { return }
        let raw = remoteURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host?.isEmpty == false else {
            localMessage = "请输入以 http(s):// 开头的字幕链接"
            return
        }
        matcher.cancel()
        localMessage = "正在下载字幕…"
        remoteTask = Task { @MainActor in
            defer { if !Task.isCancelled { remoteTask = nil } }
            do {
                let count = try await manager.loadFromRemoteURL(url, mediaKey: context.mediaKey, showKey: context.showKey)
                localMessage = "已加载 \(count) 条 · \(manager.languageLabel)"
                showRemoteField = false
                autoTranslateIfNeeded()
            } catch is CancellationError {
                if !Task.isCancelled { localMessage = nil }
            } catch {
                guard !Task.isCancelled else { return }
                localMessage = error.localizedDescription
            }
        }
    }

    private func autoTranslateIfNeeded() {
        guard manager.isForeignLanguage, settings.autoTranslate else { return }
        if let problem = SubtitleTranslationLauncher.start(manager: manager, settings: settings, context: editedQuery.title) {
            localMessage = (localMessage.map { $0 + "；" } ?? "") + problem
        } else {
            localMessage = (localMessage.map { $0 + "，" } ?? "") + "正在翻译成中文…"
        }
    }
}

private struct SubtitleFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(KinoTheme.Typography.body)
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(KinoTheme.Palette.surfaceElevated)
            )
    }
}

// MARK: - Stand-alone sheet (inline 16:9 player)

struct SubtitlePanelSheet: View {
    let context: SubtitlePanelContext

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.6)
            ScrollView(showsIndicators: false) {
                SubtitlePanelSection(context: context)
                    .padding(20)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
