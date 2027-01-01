import AVFoundation
import SwiftUI

struct MusicSoundSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var sound: MusicSound
    @ObservedObject private var test: MusicListeningTest
    let palette: MusicCanvasPalette

    init(coordinator: MusicPlayerCoordinator, palette: MusicCanvasPalette) {
        self.coordinator = coordinator
        self._test = ObservedObject(wrappedValue: coordinator.listeningTest)
        self._sound = ObservedObject(wrappedValue: coordinator.sound)
        self.palette = palette
    }

    @State private var waitingSince = Date()
    private let bands = ["低频", "厚度", "中频", "清晰度", "空气感"]
    private let frequencies = ["70 Hz", "250 Hz", "1 kHz", "3.2 kHz", "10 kHz"]
    private var tuning: MusicTuning { sound.profile.selection }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if test.stage == .idle {
                        controls
                        Divider()
                        MusicAudioDetails(coordinator: coordinator, store: coordinator.store, palette: palette)
                    } else {
                        audition
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .foregroundStyle(palette.titleInk)
            }
            .id(test.stage == .idle)
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle("音质与调音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if test.stage == .idle {
                        Button("完成") { dismiss() }
                    } else {
                        Button("取消测试") { test.cancel() }
                    }
                }
            }
        }
        .tint(palette.vermilion)
        .preferredColorScheme(palette.preferredColorScheme)
        .presentationDragIndicator(.visible)
        .onAppear { coordinator.refreshSoundOutput() }
        .onDisappear { test.cancel() }
    }

    @ViewBuilder private var controls: some View {
        Toggle(isOn: Binding(get: { sound.enabled }, set: { sound.setEnabled($0) })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sound.enabled ? (sound.device?.rawValue ?? "调音 · \(sound.profile.mode.rawValue)") : "原声直通")
                    .font(.title3.bold())
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(status(coordinator.soundItem, now: context.date))
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            }
        }
        .onChange(of: coordinator.currentTrack?.id) { _ in waitingSince = Date() }
        .accessibilityHint("关闭调音可对比原声，保留当前设置")

        VStack(alignment: .leading, spacing: 10) {
            Label(sound.output.name, systemImage: "speaker.wave.2").font(.headline)
            Text("为当前输出选择模式，下次连接时自动恢复。")
                .font(.footnote).foregroundStyle(palette.textSecondary)
            ForEach(MusicDevice.allCases, id: \.self) { mode in
                Button {
                    sound.bind(mode)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: mode == .pad ? "ipad.landscape" : "airpodspro")
                        Text(mode.rawValue).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if sound.device == mode { Image(systemName: "checkmark.circle.fill") }
                    }
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 14).frame(minHeight: 46)
                    .background(sound.device == mode ? palette.vermilion.opacity(0.16) : palette.canvasRecessed,
                                in: RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(.plain)
                .disabled(sound.output.id.isEmpty)
                .accessibilityAddTraits(sound.device == mode ? .isSelected : [])
            }
            if sound.device != nil {
                Button("解除绑定，返回手动预设") { sound.bind(nil) }.font(.subheadline).frame(minHeight: 40)
            }
        }
        Divider()
        if sound.device != nil {
            Text("听感风格 · \(sound.voicing.rawValue)").font(.headline)
            presets
            Text(sound.voicing == .natural ? "使用当前设备的基础调音。切换风格会保留你的盲听偏好。" : sound.voicing.detail)
                .font(.subheadline).foregroundStyle(palette.textSecondary)
            Divider()
            personalization
        } else {
            manual
        }
    }

    @ViewBuilder private var manual: some View {
        presets
        Text(sound.profile.enabled ? sound.profile.mode.detail : "已保留设置。选择预设或调节滑杆即可重新开启。")
            .font(.subheadline).foregroundStyle(palette.textSecondary)
        Divider()
        HStack {
            Text("五段均衡").font(.headline)
            Spacer()
            Button("自定归零") { sound.tune { $0 = .flat } }
                .font(.subheadline).disabled(sound.profile.custom == .flat && sound.profile.mode == .custom)
        }
        VStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { index in
                band(index)
            }
        }
        Divider()
        width
        Text("提升频段时会自动预留音量余量，并对左右声道同步限峰。")
            .font(.footnote).foregroundStyle(palette.textSecondary)
    }

    @ViewBuilder private var personalization: some View {
        if let taste = sound.taste {
            Toggle("个性化逐曲调音", isOn: Binding(get: { sound.personal }, set: { sound.setPersonal($0) }))
                .font(.headline)
            Text(taste.summary).font(.subheadline)
        } else {
            Text("找到你喜欢的听感").font(.headline)
            Text("播放熟悉的副歌，截取接下来 5 秒。用同一片段做三轮盲选，确认后才开启个性化逐曲调音。")
                .font(.subheadline)
        }
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 12) {
                if !coordinator.isPlaying && coordinator.currentTrack != nil {
                    Button("播放当前歌曲") { coordinator.togglePlayPause() }
                }
                Button {
                    test.start(coordinator)
                } label: {
                    Label(sound.taste == nil ? "开始偏好测试" : "重新测试", systemImage: "waveform")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.white)
                .disabled(!coordinator.canStartListeningTest)
                if !coordinator.canStartListeningTest {
                    Text("需正在播放可调音的歌曲。HLS 等无法读取音频的流保留原声，可改用本地歌曲。")
                        .font(.footnote).foregroundStyle(palette.textSecondary)
                }
                if let message = test.message { Text(message).font(.footnote) }
                Divider()
                Text(sound.personal ? "本曲调整" : "当前调音").font(.headline)
                let adjusted = sound.analysis
                if !sound.enabled {
                    Text("正在对比原声，以下为保留的设置。").font(.footnote)
                } else if sound.channels == 0 || coordinator.soundItem == nil {
                    Text("尚未接入音频，以下为预设值。").font(.footnote)
                } else if sound.personal {
                    Text(adjusted == nil ? "正在收集有效片段，暂用偏好值。" :
                            "根据本曲频段能量和声场缓慢调整，括号内为相对偏好的变化。")
                        .font(.footnote).foregroundStyle(palette.textSecondary)
                }
                curve(adjusted ?? sound.selection, relativeTo: adjusted == nil ? nil : sound.selection)
                Text("仅在本机处理。专用模式为试听起点，提升频段时会预留音量余量并同步限峰。")
                    .font(.footnote).foregroundStyle(palette.textSecondary)
            }
        }
    }

    private func curve(_ tuning: MusicTuning, relativeTo base: MusicTuning? = nil) -> some View {
        VStack(spacing: 10) {
            ForEach(0..<5, id: \.self) { i in
                HStack {
                    Text(frequencies[i]).foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 4)
                    Text(String(format: "%+.1f dB", Double(tuning.steps[i]) / 2))
                    if let base {
                        Text(String(format: "(%+.1f)", Double(tuning.steps[i] - base.steps[i]) / 2))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            }
            HStack {
                Text("声场宽度").foregroundStyle(palette.textSecondary)
                Spacer()
                Text(sound.channels == 1 ? "单声道" : "\(tuning.width)%")
                if let base, sound.channels == 2 {
                    Text(String(format: "(%+d)", tuning.width - base.width)).foregroundStyle(palette.textSecondary)
                }
            }
        }
        .font(.subheadline.monospacedDigit())
    }

    private var listeningHint: String {
        switch test.taste.votes.count {
        case 0: return "留意鼓点的力度和贝斯的厚度。"
        case 1: return "留意歌声与伴奏的前后距离。"
        default: return "留意齿音、镲片和尾音的明暗。"
        }
    }

    @ViewBuilder private var audition: some View {
        Label(sound.device?.rawValue ?? sound.output.name, systemImage: "waveform").font(.headline)
        if let title = coordinator.currentTrack?.title { Text(title).font(.subheadline) }
        if test.stage == .result, let device = sound.device {
            Text("你的听感偏好").font(.title2.bold())
            Text(test.taste.summary).font(.body.weight(.medium))
            Text("这是你在这台设备上的起点。播放时会根据每首歌微调，每个频段最多降低 2 dB 或提升 1.5 dB。")
                .font(.subheadline).foregroundStyle(palette.textSecondary)
            curve(test.taste.tuning(for: device, mode: sound.voicing))
            Button { test.confirm() } label: {
                Text("确认并开启逐曲调音").frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.borderedProminent).foregroundStyle(Color.white)
            Button("用同一片段重测") { test.restart() }.frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Text("第 \(test.taste.votes.count + 1) 轮 / 共 3 轮").font(.title2.bold())
            ProgressView(value: Double(test.taste.votes.count), total: 3)
            if test.stage == .comparing {
                Text("\(listeningHint) 保持音量不变，听完两段再选。每轮顺序随机，可以反复回听。")
                    .font(.subheadline).foregroundStyle(palette.textSecondary)
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { index in
                        let letter = index == 0 ? "A" : "B"
                        let active = test.playing == index
                        Button { test.listen(index) } label: {
                            VStack(spacing: 10) {
                                Image(systemName: active ? "waveform" : "play.circle").font(.title)
                                Text(active ? "播放中 \(letter)" : (test.heard.contains(index) ? "回听 \(letter)" : "试听 \(letter)"))
                            }
                            .frame(maxWidth: .infinity, minHeight: 108)
                            .background(active ? palette.vermilion.opacity(0.16) : palette.canvasRecessed,
                                        in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(test.playing != nil)
                    }
                }
                VStack(spacing: 8) {
                    Button("更喜欢 A") { test.choose(0) }.frame(minHeight: 44)
                    Button("更喜欢 B") { test.choose(1) }.frame(minHeight: 44)
                    Button("差不多") { test.choose(nil) }.frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(test.heard.count < 2 || test.playing != nil)
            } else {
                ProgressView(test.stage == .capturing ? "正在截取 5 秒音乐…" : "正在匹配试听音量…")
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            Text("试听片段仅留在本机内存。取消会保留之前的调音设置。")
                .font(.footnote).foregroundStyle(palette.textSecondary)
        }
    }

    private func status(_ item: AVPlayerItem?, now: Date) -> String {
        if !sound.enabled { return "设置已保留" }
        guard let item else { return "下一次播放时应用" }
        if sound.selection == .flat { return "均衡归零 · 原声直通" }
        if (item.asset as? AVURLAsset)?.url.pathExtension.lowercased() == "m3u8" { return "HLS · 原声直通" }
        switch coordinator.sound.channels {
        case 1: return "单声道 · 仅均衡"
        case 2: return "立体声 · 调音已接入"
        default:
            if !coordinator.isPlaying || now.timeIntervalSince(waitingSince) < 2 { return "等待音频" }
            return "未收到可处理的音频 · 原声直通"
        }
    }

    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 3)) {
            ForEach(MusicVoicing.allCases.filter { $0 != .custom || sound.device == nil }, id: \.self) { voice in
                let selected = voice == sound.voicing
                Button {
                    sound.select(voice)
                } label: {
                    HStack(spacing: 5) {
                        if selected { Image(systemName: "checkmark").font(.caption.bold()) }
                        Text(voice.rawValue).font(.body.weight(selected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(selected ? palette.vermilion.opacity(0.16) : palette.canvasRecessed,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func band(_ index: Int) -> some View {
        let value = String(format: "%+.1f dB", Double(tuning.steps[index]) / 2)
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(bands[index]).font(.subheadline.weight(.medium))
                Text(frequencies[index]).font(.caption).foregroundStyle(palette.textSecondary)
                Spacer()
                Text(value).font(.subheadline.monospacedDigit())
            }
            Slider(value: Binding<Double>(
                get: { Double(tuning.steps[index]) },
                set: { next in sound.tune { $0.steps[index] = Int(next.rounded()) } }
            ), in: -12...12, step: 1)
            .accessibilityLabel("\(bands[index]) \(frequencies[index])")
            .accessibilityValue(value)
        }
    }

    private var width: some View {
        VStack(spacing: 3) {
            HStack {
                Text("立体声宽度").font(.headline)
                Spacer()
                Text("\(tuning.width)%").monospacedDigit()
            }
            Slider(value: Binding<Double>(
                get: { Double(tuning.width) },
                set: { next in sound.tune { $0.width = Int(next.rounded()) } }
            ), in: 0...150, step: 2)
            .accessibilityLabel("立体声宽度")
            .accessibilityValue("\(tuning.width)%")
            HStack {
                Text("单声道")
                Spacer()
                Button("还原 100%") { sound.tune { $0.width = 100 } }
                Spacer()
                Text("更宽")
            }
            .font(.caption)
        }
    }
}

private struct MusicAudioDetails: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject var store: MusicStore
    let palette: MusicCanvasPalette
    @State private var trackInfo = "读取中"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("播放链路").font(.headline)
                Spacer()
                MusicAirPlayRoutePicker(tint: UIColor(palette.titleInk)).frame(width: 36, height: 36)
            }
            HStack {
                Text("优先音质").font(.subheadline)
                Spacer()
                Picker("优先音质", selection: Binding(
                    get: { store.config.preferredQuality },
                    set: { coordinator.setQuality($0) }
                )) {
                    ForEach(MusicAudioQuality.allCases) { q in Text(q.displayName).tag(q) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            Text("优先音质仅影响在线选源。已下载和导入的文件优先播放。")
                .font(.footnote).foregroundStyle(palette.textSecondary)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let item = coordinator.soundItem
                let session = AVAudioSession.sharedInstance()
                VStack(alignment: .leading, spacing: 12) {
                    row("音源标注", item == nil ? "—" : "\(coordinator.activeSourceLabel) · \(coordinator.activeQualityLabel)")
                    row("音轨", item == nil ? "—" : trackInfo)
                    row("系统输出", Self.rate(session.sampleRate, channels: session.outputNumberOfChannels))
                    row("设备", session.currentRoute.outputs.first?.portName ?? "未连接")
                }
                .task(id: item.map { ObjectIdentifier($0) }) {
                    trackInfo = "读取中"
                    guard let item else { return }
                    let info = await Self.describe(item)
                    if !Task.isCancelled { trackInfo = info }
                }
            }
            Text("音轨参数来自媒体文件，系统输出为当前音频会话参数。蓝牙传输可能再次编码。")
                .font(.footnote).foregroundStyle(palette.textSecondary)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).foregroundStyle(palette.textSecondary)
            Spacer(minLength: 0)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private static func rate(_ rate: Double, channels: Int) -> String {
        guard rate.isFinite, rate > 0, channels > 0 else { return "未知" }
        return String(format: "%g kHz · %d 声道", rate / 1000, channels)
    }

    private static func describe(_ item: AVPlayerItem) async -> String {
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio),
              let track = tracks.first,
              let formats = try? await track.load(.formatDescriptions),
              let format = formats.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return "未知" }
        let codec: String
        switch asbd.mFormatID {
        case kAudioFormatFLAC: codec = "FLAC"
        case kAudioFormatAppleLossless: codec = "ALAC"
        case kAudioFormatMPEGLayer3: codec = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: codec = "AAC"
        case kAudioFormatLinearPCM: codec = "PCM"
        default: codec = "其他"
        }
        var result = "\(codec) · \(rate(asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame)))"
        if let bitrate = try? await track.load(.estimatedDataRate), bitrate.isFinite, bitrate > 0 {
            result += String(format: " · 约 %.0f kbps", bitrate / 1000)
        }
        return result
    }
}
