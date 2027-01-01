import AVFoundation
import Foundation

struct ListeningClip: Sendable {
    let samples: [Float]
    let channels: Int
    let rate: Double
    var frames: Int { samples.count / channels }

    private func render(_ tuning: MusicTuning) -> ListeningClip {
        let processor = MusicToneProcessor()
        processor.publish(tuning)
        processor.prepare(rate: rate)
        var copy = samples
        copy.withUnsafeMutableBytes { bytes in
            let buffer = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count),
                                     mData: bytes.baseAddress)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
            withUnsafeMutablePointer(to: &list) {
                processor.render(UnsafeMutableAudioBufferListPointer($0), frames: frames, discontinuity: true)
            }
        }
        return ListeningClip(samples: copy, channels: channels, rate: rate)
    }

    var level: (rms: Double, peak: Double) {
        var peak = 0.0
        let power = KinoClipPower(samples, Int32(frames), Int32(channels), rate, &peak)
        return (sqrt(power), peak)
    }

    private func wave(gain: Double) -> Data {
        var pcm = [Int16](repeating: 0, count: samples.count)
        KinoClipEncode(samples, &pcm, Int32(frames), Int32(channels), rate, gain)
        var data = Data()
        func number<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) }
        }
        let length = UInt32(pcm.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        number(length + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(channels))
        number(UInt32(rate))
        number(UInt32(rate) * UInt32(channels * 2))
        number(UInt16(channels * 2))
        number(UInt16(16))
        data.append(contentsOf: "data".utf8)
        number(length)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    func matchedPair(_ a: MusicTuning, _ b: MusicTuning) -> [Data]? {
        guard (1...2).contains(channels), (8000...192000).contains(rate),
              !samples.isEmpty, samples.count % channels == 0 else { return nil }
        let first = render(a), second = render(b)
        let x = first.level, y = second.level
        // Attenuate to the quieter candidate. No level boost for quiet passages.
        let target = min(x.rms, y.rms, level.rms * 0.70)
        guard target.isFinite, target > 0.0005 else { return nil }
        return [first.wave(gain: target / x.rms), second.wave(gain: target / y.rms)]
    }
}

@MainActor
final class MusicListeningTest: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Stage: Equatable { case idle, capturing, preparing, comparing, result }
    @Published private(set) var stage = Stage.idle
    @Published private(set) var taste = ListeningTaste()
    @Published private(set) var playing: Int?
    @Published private(set) var heard = Set<Int>()
    @Published private(set) var message: String?
    private var clip: ListeningClip?
    private var candidates = [Data]()
    private var player: AVAudioPlayer?
    private var work: Task<Void, Never>?
    private var sign = 1
    private var generation = 0
    private var pausedForTest = false
    private weak var owner: MusicPlayerCoordinator?
    private weak var item: AVPlayerItem?
    private weak var processor: MusicToneProcessor?
    private var output: SoundOutput?
    private var device: MusicDevice?
    private var mode = MusicVoicing.natural

    private var isCurrent: Bool {
        guard let owner, let item, let processor else { return false }
        return item === owner.soundItem && processor === owner.sound.current &&
            output == SoundOutput.live && device == owner.sound.device && output == owner.sound.output &&
            mode == owner.sound.voicing
    }

    func start(_ coordinator: MusicPlayerCoordinator) {
        guard stage == .idle else { return }
        coordinator.refreshSoundOutput()
        guard coordinator.canStartListeningTest, let tone = coordinator.sound.current,
              tone.beginClip() else {
            message = "请播放支持调音的歌曲，等切歌或缓冲完成后再试。"
            return
        }
        message = nil
        owner = coordinator
        item = coordinator.soundItem
        processor = tone
        output = coordinator.sound.output
        device = coordinator.sound.device
        mode = coordinator.sound.voicing
        taste = ListeningTaste()
        stage = .capturing
        let token = generation
        work = Task { [weak self, weak tone] in
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self, self.generation == token else { return }
                guard self.isCurrent else { self.cancel(resume: false); return }
                if let sample = tone?.takeClip() {
                    guard let owner = self.owner, owner.isPlaying else { self.cancel(resume: false); return }
                    self.clip = sample
                    self.pausedForTest = true
                    owner.pauseForListeningTest()
                    self.prepareRound()
                    return
                }
            }
            self?.cancel(reason: "没有取得完整片段，请换一首可调音的歌曲。")
        }
    }

    private func prepareRound() {
        guard isCurrent, let clip, let device else { cancel(resume: false); return }
        heard.removeAll()
        candidates.removeAll()
        stage = .preparing
        sign = Bool.random() ? 1 : -1
        let a = taste.tuning(for: device, mode: mode, trial: sign)
        let b = taste.tuning(for: device, mode: mode, trial: -sign)
        let token = generation
        work = Task { [weak self] in
            let pair = await Task.detached(priority: .userInitiated) { clip.matchedPair(a, b) }.value
            guard !Task.isCancelled, let self, self.generation == token else { return }
            guard self.isCurrent else { self.cancel(resume: false); return }
            guard let pair else {
                self.cancel(reason: "片段太安静，请在音乐响起后再试。")
                return
            }
            self.candidates = pair
            self.stage = .comparing
        }
    }

    func listen(_ index: Int) {
        guard stage == .comparing, candidates.indices.contains(index), playing == nil else { return }
        guard isCurrent else { cancel(resume: false); return }
        do {
            let sample = try AVAudioPlayer(data: candidates[index])
            sample.delegate = self
            guard sample.play() else { cancel(reason: "试听无法播放，请检查输出设备。"); return }
            player = sample
            playing = index
        } catch {
            cancel(reason: "无法播放这个音频格式，请换一首歌曲。")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let active = self.player, ObjectIdentifier(active) == id,
                  let index = self.playing else { return }
            guard flag else { self.cancel(reason: "试听中断，请重试。"); return }
            self.heard.insert(index)
            self.playing = nil
            self.player = nil
        }
    }

    func choose(_ index: Int?) {
        guard stage == .comparing, playing == nil, heard.count == 2 else { return }
        guard isCurrent else { cancel(resume: false); return }
        taste.votes.append(index.map { $0 == 0 ? sign : -sign } ?? 0)
        if taste.complete { stage = .result } else { prepareRound() }
    }

    func restart() {
        guard stage == .result else { return }
        taste = ListeningTaste()
        prepareRound()
    }

    func confirm() {
        guard stage == .result, taste.complete, isCurrent else { cancel(resume: false); return }
        owner?.sound.setPersonal(true, result: taste)
        cancel()
    }

    func cancel(resume: Bool = true, reason: String? = nil) {
        guard stage != .idle else { return }
        generation &+= 1
        work?.cancel()
        work = nil
        processor?.cancelClip()
        player?.stop()
        player = nil
        playing = nil
        clip = nil
        candidates.removeAll()
        heard.removeAll()
        message = reason
        let shouldResume = resume && pausedForTest && isCurrent
        pausedForTest = false
        stage = .idle
        if shouldResume { owner?.resumeFromListeningTest() }
    }
}
