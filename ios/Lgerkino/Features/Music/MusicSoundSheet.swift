import AVFoundation
import SwiftUI

struct MusicSoundSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var coordinator: MusicPlayerCoordinator
    @ObservedObject private var sound: MusicSound
    let palette: MusicCanvasPalette

    init(coordinator: MusicPlayerCoordinator, palette: MusicCanvasPalette) {
        self.coordinator = coordinator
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
                    Toggle(isOn: Binding(get: { sound.profile.enabled }, set: { enabled in
                        sound.update { $0.enabled = enabled }
                    })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sound.profile.enabled ? "调音 · \(sound.profile.mode.rawValue)" : "原声直通")
                                .font(.title3.bold())
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(status(coordinator.soundItem, now: context.date))
                                    .font(.caption).foregroundStyle(palette.textSecondary)
                            }
                        }
                    }
                    .onChange(of: coordinator.currentTrack?.id) { _ in waitingSince = Date() }
                    .accessibilityHint("关闭调音可对比原声，保留当前设置")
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
                    Divider()
                    MusicAudioDetails(coordinator: coordinator, store: coordinator.store, palette: palette)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .foregroundStyle(palette.titleInk)
            }
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle("音质与调音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tint(palette.vermilion)
        .preferredColorScheme(palette.preferredColorScheme)
        .presentationDragIndicator(.visible)
    }

    private func status(_ item: AVPlayerItem?, now: Date) -> String {
        if !sound.profile.enabled { return "设置已保留" }
        guard let item else { return "下一次播放时应用" }
        if sound.profile.effective == .flat { return "均衡归零 · 原声直通" }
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
            ForEach(MusicVoicing.allCases, id: \.self) { voice in
                let selected = voice == sound.profile.mode
                Button {
                    sound.update { $0.mode = voice; $0.enabled = true }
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
