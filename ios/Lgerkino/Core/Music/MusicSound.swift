import AVFoundation
import Foundation

struct MusicTuning: Equatable, Codable {
    // 70 Hz, 250 Hz, 1 kHz, 3.2 kHz, 10 kHz in half dB steps.
    var steps: [Int]
    var width: Int

    static let flat = MusicTuning(steps: [0, 0, 0, 0, 0], width: 100)
    var validated: MusicTuning {
        guard steps.count == 5 else { return .flat }
        return MusicTuning(steps: steps.map { min(12, max(-12, $0)) },
                           width: min(150, max(0, width)) / 2 * 2)
    }
}

enum MusicVoicing: String, CaseIterable, Codable {
    case natural = "自然"
    case voice = "人声"
    case bass = "低频"
    case wide = "开阔"
    case warm = "柔和"
    case custom = "自定"

    var tuning: MusicTuning {
        switch self {
        case .natural: return .init(steps: [3, -2, 0, 2, 2], width: 100)
        case .voice: return .init(steps: [-2, -3, 3, 5, 1], width: 96)
        case .bass: return .init(steps: [9, 1, -2, 1, 3], width: 100)
        case .wide: return .init(steps: [2, -2, 0, 1, 4], width: 122)
        case .warm: return .init(steps: [3, 2, 0, -3, -5], width: 100)
        case .custom: return .flat
        }
    }

    var detail: String {
        switch self {
        case .natural: return "轻提两端，减轻中低频的浑浊感。"
        case .voice: return "收紧低频，让歌声和对白更靠前。"
        case .bass: return "突出底鼓和贝斯的下潜。"
        case .wide: return "适度拉开左右声场，保留中央人声。"
        case .warm: return "柔化高频和齿音，适合长时间聆听。"
        case .custom: return "调整后自动保存，切换预设也会保留。"
        }
    }
}

struct MusicSoundProfile: Equatable, Codable {
    var enabled = true
    var mode = MusicVoicing.natural
    var custom = MusicTuning.flat
    var selection: MusicTuning { mode == .custom ? custom.validated : mode.tuning }
    var effective: MusicTuning { enabled ? selection : .flat }
}

// Never share delay lines between tracks, even during a crossfade.
final class MusicToneProcessor: @unchecked Sendable {
    private let handle = KinoToneCreate()
    deinit { KinoToneDestroy(handle) }
    var channels: Int { Int(KinoToneChannels(handle)) }

    func publish(_ tuning: MusicTuning) {
        let safe = tuning.validated
        let v = safe.steps
        KinoToneSet(handle, Int32(v[0]), Int32(v[1]), Int32(v[2]), Int32(v[3]), Int32(v[4]), Int32(safe.width))
    }

    func prepare(rate: Double) { KinoTonePrepare(handle, rate) }

    func render(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, discontinuity: Bool) {
        guard frames > 0, frames <= Int(Int32.max) / 2, buffers.count == 1 || buffers.count == 2,
              let first = buffers[0].mData else { return }
        let bytes = frames * MemoryLayout<Float>.stride
        let left = first.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>?
        let stride: Int32
        if buffers.count == 2 {
            guard buffers[0].mNumberChannels == 1, buffers[1].mNumberChannels == 1,
                  Int(buffers[0].mDataByteSize) >= bytes, Int(buffers[1].mDataByteSize) >= bytes,
                  let other = buffers[1].mData else { return }
            right = other.assumingMemoryBound(to: Float.self)
            stride = 1
        } else {
            let n = buffers[0].mNumberChannels
            guard n == 1 || n == 2, Int(buffers[0].mDataByteSize) >= bytes * Int(n) else { return }
            right = n == 2 ? left.advanced(by: 1) : nil
            stride = Int32(n)
        }
        KinoToneRender(handle, left, right, stride, Int32(frames), discontinuity)
    }
}

@MainActor
final class MusicSound: ObservableObject {
    private static let key = "music.sound.profile.v1"
    private let defaults: UserDefaults
    private weak var previous: MusicToneProcessor?
    private weak var current: MusicToneProcessor?
    @Published private(set) var profile: MusicSoundProfile

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profile = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(MusicSoundProfile.self, from: $0)
        } ?? MusicSoundProfile()
    }

    var channels: Int { current?.channels ?? 0 }

    func startItem() {
        previous = current
        current = nil
    }

    func attach(_ processor: MusicToneProcessor) {
        processor.publish(profile.effective)
        current = processor
    }

    func update(_ edit: (inout MusicSoundProfile) -> Void) {
        var next = profile
        edit(&next)
        next.custom = next.custom.validated
        guard next != profile else { return }
        current?.publish(next.effective)
        previous?.publish(next.effective)
        profile = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.key)
        }
    }

    func tune(_ edit: (inout MusicTuning) -> Void) {
        update {
            var value = $0.selection
            edit(&value)
            $0.custom = value
            $0.mode = .custom
            $0.enabled = true
        }
    }
}
