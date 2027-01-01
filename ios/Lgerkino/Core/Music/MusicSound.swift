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
        case .natural: return .init(steps: [5, -3, 0, 2, 4], width: 108)
        case .voice: return .init(steps: [-6, -4, 6, 7, -2], width: 84)
        case .bass: return .init(steps: [12, 4, -4, -2, 1], width: 100)
        case .wide: return .init(steps: [3, -5, -2, 3, 8], width: 150)
        case .warm: return .init(steps: [4, 5, 1, -5, -10], width: 104)
        case .custom: return .flat
        }
    }

    var detail: String {
        switch self {
        case .natural: return "轻提两端，减轻中低频的浑浊感。"
        case .voice: return "收紧低频，让歌声和对白更靠前。"
        case .bass: return "加重底鼓和贝斯，突出节拍和厚度。"
        case .wide: return "拉开两侧伴奏和混响，保留低频的定位。"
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

    var analysis: MusicTuning? {
        var word = KinoToneAnalysis(handle)
        guard word != 0 else { return nil }
        var values = [Int]()
        for _ in 0..<5 {
            values.append(Int(word & 31) - 12)
            word >>= 5
        }
        return MusicTuning(steps: values, width: Int(word) * 2)
    }

    func beginClip() -> Bool { KinoToneBeginClip(handle) }
    func cancelClip() { KinoToneCancelClip(handle) }
    func takeClip() -> ListeningClip? {
        var frames: Int32 = 0, count: Int32 = 0, rate = 0.0
        guard let samples = KinoToneClip(handle, &frames, &count, &rate) else { return nil }
        let copy = Array(UnsafeBufferPointer(start: samples, count: Int(frames * count)))
        cancelClip()
        return ListeningClip(samples: copy, channels: Int(count), rate: rate)
    }

    func publish(_ tuning: MusicTuning, adaptive: Bool = false, bypass: Bool = false) {
        let safe = tuning.validated
        let v = safe.steps
        if adaptive {
            KinoToneSetAdaptive(handle, Int32(v[0]), Int32(v[1]), Int32(v[2]), Int32(v[3]), Int32(v[4]), Int32(safe.width), bypass)
        } else {
            KinoToneSet(handle, Int32(v[0]), Int32(v[1]), Int32(v[2]), Int32(v[3]), Int32(v[4]), Int32(safe.width))
        }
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

enum MusicDevice: String, CaseIterable, Codable {
    case pad = "iPad Air 5 外放"
    case buds = "AirPods Pro 2"

    var tuning: MusicTuning {
        switch self {
        case .pad: return MusicTuning(steps: [3, -4, 3, 5, 3], width: 130)
        case .buds: return MusicTuning(steps: [6, -3, 1, 3, 5], width: 114)
        }
    }

    func voiced(_ mode: MusicVoicing) -> MusicTuning {
        guard mode != .natural, mode != .custom else { return tuning }
        // Transfer the difference between the device and generic neutral
        // curves to each preset. Keep some headroom for individual votes.
        let neutral = MusicVoicing.natural.tuning
        var result = mode.tuning
        for i in 0..<5 {
            let offset = tuning.steps[i] - neutral.steps[i]
            result.steps[i] = max(-10, min(10, result.steps[i] + offset))
        }
        result.width += (tuning.width - neutral.width) / 2
        return result.validated
    }
}

struct ListeningTaste: Codable, Equatable {
    // Signed preferences for body, vocal presence and treble respectively.
    var votes: [Int] = []
    var complete: Bool { votes.count == 3 && votes.allSatisfy { (-1...1).contains($0) } }

    var summary: String {
        guard complete else { return "尚未完成测试" }
        let names = [["低频轻盈", "低频均衡", "低频饱满"],
                     ["人声舒缓", "人声自然", "人声靠前"],
                     ["高音柔和", "高音均衡", "高音通透"]]
        return votes.enumerated().map { names[$0.offset][$0.element + 1] }.joined(separator: " · ")
    }

    func tuning(for device: MusicDevice, mode: MusicVoicing = .natural, trial: Int? = nil) -> MusicTuning {
        var value = device.voiced(mode)
        // Commit the same increment heard in the level-matched trial.
        // Include upper bass on speakers with limited low-end extension.
        let bass = device == .pad ? [5, 5, 0, 0, 0] : [7, 3, 0, 0, 0]
        let axes = [bass, [0, -1, 6, 4, 0], [0, 0, 0, 2, 7]]
        var factors = votes
        if let trial { factors.append(trial) }
        for (axis, factor) in zip(axes, factors) {
            for i in 0..<5 { value.steps[i] += axis[i] * factor }
        }
        return value.validated
    }
}

struct SoundOutput: Equatable {
    let id: String
    let name: String

    static var live: SoundOutput {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            return SoundOutput(id: "", name: "未连接")
        }
        // Display names can be changed or duplicated. Never infer an AirPods
        // generation from a Bluetooth type or a substring in the name.
        return SoundOutput(id: port.uid.isEmpty ? "" : port.portType.rawValue + "|" + port.uid,
                           name: port.portName)
    }
}

private struct RouteSound: Codable, Equatable {
    var device: MusicDevice?
    var enabled = true
    var tastes: [String: ListeningTaste] = [:]
    var automatic = Set<String>()
    var voicings: [String: MusicVoicing]? // Missing in v1 profiles.
}

@MainActor
final class MusicSound: ObservableObject {
    private static let key = "music.sound.profile.v1"
    private let defaults: UserDefaults
    private weak var previous: MusicToneProcessor?
    private(set) weak var current: MusicToneProcessor?
    private static let routesKey = "music.sound.outputs.v1"
    @Published private(set) var output: SoundOutput
    @Published private var routes: [String: RouteSound]
    private var route: RouteSound { routes[output.id] ?? RouteSound() }
    var device: MusicDevice? { route.device }
    var enabled: Bool { device == nil ? profile.enabled : route.enabled }
    var taste: ListeningTaste? {
        guard let device, let result = route.tastes[device.rawValue], result.complete else { return nil }
        return result
    }
    var personal: Bool {
        guard let device, taste != nil else { return false }
        return route.automatic.contains(device.rawValue)
    }
    var voicing: MusicVoicing {
        guard let device else { return profile.mode }
        return route.voicings?[device.rawValue] ?? .natural
    }

    func select(_ mode: MusicVoicing) {
        guard let device else {
            update { $0.mode = mode; $0.enabled = true }
            return
        }
        guard mode != .custom else { return }
        changeRoute {
            var choices = $0.voicings ?? [:]
            choices[device.rawValue] = mode
            $0.voicings = choices
            $0.enabled = true
        }
    }

    var selection: MusicTuning {
        guard let device else { return profile.selection }
        if personal, let taste { return taste.tuning(for: device, mode: voicing) }
        return device.voiced(voicing)
    }
    var analysis: MusicTuning? { enabled && personal ? current?.analysis : nil }

    func connect(_ next: SoundOutput) {
        guard output != next else { return }
        output = next
        apply()
    }

    private func changeRoute(_ edit: (inout RouteSound) -> Void) {
        guard !output.id.isEmpty else { return }
        var value = route
        edit(&value)
        routes[output.id] = value
        if let data = try? JSONEncoder().encode(routes) {
            defaults.set(data, forKey: Self.routesKey)
        }
        apply()
    }

    func bind(_ device: MusicDevice?) {
        changeRoute { $0.device = device; $0.enabled = true }
    }

    func setEnabled(_ value: Bool) {
        if device == nil { update { $0.enabled = value } }
        else { changeRoute { $0.enabled = value } }
    }

    func setPersonal(_ value: Bool, result: ListeningTaste? = nil) {
        guard let device, !value || (result ?? taste)?.complete == true else { return }
        changeRoute {
            if value {
                if let result { $0.tastes[device.rawValue] = result }
                $0.automatic.insert(device.rawValue)
                $0.enabled = true
            } else {
                $0.automatic.remove(device.rawValue)
            }
        }
    }

    private func apply() {
        let value: MusicTuning = enabled || personal ? selection : .flat
        current?.publish(value, adaptive: personal, bypass: !enabled)
        previous?.publish(value, adaptive: personal, bypass: !enabled)
    }
    @Published private(set) var profile: MusicSoundProfile

    init(defaults: UserDefaults = .standard, output: SoundOutput = .live) {
        self.defaults = defaults
        self.output = output
        routes = defaults.data(forKey: Self.routesKey).flatMap {
            try? JSONDecoder().decode([String: RouteSound].self, from: $0)
        } ?? [:]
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
        current = processor
        apply()
    }

    func update(_ edit: (inout MusicSoundProfile) -> Void) {
        var next = profile
        edit(&next)
        next.custom = next.custom.validated
        guard next != profile else { return }
        profile = next
        apply()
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
