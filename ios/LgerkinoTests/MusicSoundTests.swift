import AVFoundation
import CryptoKit
import XCTest
@testable import Lgerkino

final class MusicSoundTests: XCTestCase {
    private func buffer(channels: AVAudioChannelCount = 2, interleaved: Bool = false) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000,
                                                 channels: channels, interleaved: interleaved))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096))
        pcm.frameLength = pcm.frameCapacity
        return pcm
    }

    private func process(_ pcm: AVAudioPCMBuffer, _ tone: MusicToneProcessor, reset: Bool = false) {
        tone.render(UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList),
                    frames: Int(pcm.frameLength), discontinuity: reset)
    }

    @MainActor
    func testPlayerTapReceivesPCMWithoutAVisualConsumer() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let pcm = try buffer()
            let samples = try XCTUnwrap(pcm.floatChannelData)
            for channel in 0..<2 {
                for i in 0..<Int(pcm.frameLength) {
                    samples[channel][i] = Float(0.15 * sin(Double(i) * Double.pi / 64))
                }
            }
            let disk = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                                  channels: 2, interleaved: true))
            let file = try AVAudioFile(forWriting: url, settings: disk.settings)
            for _ in 0..<144 { try file.write(from: pcm) }
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        defer { player.pause(); player.replaceCurrentItem(with: nil) }
        for _ in 0..<100 {
            if item.status != .unknown { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(item.status, .readyToPlay)
        let sound = MusicSound()
        MusicRhythmEngine.shared.attachAudioTap(to: item, sound: sound)
        XCTAssertNotNil(item.audioMix?.inputParameters.first?.audioTapProcessor)
        player.play()
        for _ in 0..<100 {
            if sound.channels > 0 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if player.currentTime().seconds == 0 && sound.channels == 0 {
            throw XCTSkip("Simulator audio clock did not start")
        }
        XCTAssertEqual(sound.channels, 2)
        let tone = try XCTUnwrap(sound.current)
        XCTAssertTrue(tone.beginClip())
        var captured: ListeningClip?
        for _ in 0..<200 {
            if let value = tone.takeClip() { captured = value; break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let clip = try XCTUnwrap(captured)
        XCTAssertEqual(Double(clip.frames) / clip.rate, 5, accuracy: 0.001)
        XCTAssertGreaterThan(clip.level.rms, 0.01)
        let taste = ListeningTaste()
        let pair = try XCTUnwrap(clip.matchedPair(taste.tuning(for: .buds, trial: 1),
                                                  taste.tuning(for: .buds, trial: -1)))
        let audition = try AVAudioPlayer(data: pair[0])
        XCTAssertEqual(audition.duration, 5, accuracy: 0.001)
    }

    func testBypassPreservesSamplesAndRejectsSurround() throws {
        let tone = MusicToneProcessor()
        tone.prepare(rate: 48000)
        let pcm = try buffer()
        let data = try XCTUnwrap(pcm.floatChannelData)
        for i in 0..<4096 {
            data[0][i] = Float(i) / 8192
            data[1][i] = -data[0][i]
        }
        process(pcm, tone)
        XCTAssertEqual(tone.channels, 2)
        for i in 0..<4096 {
            XCTAssertEqual(data[0][i], Float(i) / 8192)
            XCTAssertEqual(data[1][i], -Float(i) / 8192)
        }
        tone.prepare(rate: 48000)
        tone.publish(MusicVoicing.bass.tuning)
        // Supply a six-channel interleaved buffer directly. AVAudioFormat's
        // channel-count initializer only infers mono and stereo layouts.
        var surround = (0..<(64 * 6)).map { Float($0) / 512 }
        let original = surround
        surround.withUnsafeMutableBytes { bytes in
            let buffer = AudioBuffer(mNumberChannels: 6, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
            withUnsafeMutablePointer(to: &list) { pointer in
                tone.render(UnsafeMutableAudioBufferListPointer(pointer), frames: 64, discontinuity: false)
            }
        }
        XCTAssertEqual(surround, original)
        XCTAssertEqual(tone.channels, 0)
    }

    func testLiveWidthRampAndDiscontinuityForPlanarAndInterleaved() throws {
        for packed in [true, false] {
            let tone = MusicToneProcessor()
            tone.prepare(rate: 48000)
            let pcm = try buffer(interleaved: packed)
            let buffers = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            let l = try XCTUnwrap(buffers[0].mData).assumingMemoryBound(to: Float.self)
            let r: UnsafeMutablePointer<Float>
            if packed {
                r = l.advanced(by: 1)
            } else {
                r = try XCTUnwrap(buffers[1].mData).assumingMemoryBound(to: Float.self)
            }
            let stride = packed ? 2 : 1
            for i in 0..<4096 {
                l[i * stride] = 0.6
                r[i * stride] = -0.2
            }
            process(pcm, tone)
            tone.publish(.init(steps: [0, 0, 0, 0, 0], width: 0))
            process(pcm, tone)
            XCTAssertEqual(l[0], 0.6, accuracy: 0.00001)
            XCTAssertEqual(l[600 * stride], 0.4, accuracy: 0.0001)
            XCTAssertEqual(l[1200 * stride], 0.2, accuracy: 0.0001)
            XCTAssertEqual(r[4095 * stride], 0.2, accuracy: 0.0001)
            tone.publish(.flat)
            l[0] = -0.8
            process(pcm, tone, reset: true)
            XCTAssertEqual(l[0], -0.8)
        }
    }

    @MainActor
    func testDeviceMemoryAndConfirmationGate() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let speaker = SoundOutput(id: "speaker", name: "iPad")
        let buds = SoundOutput(id: "bt-1", name: "AirPods Pro")
        let sound = MusicSound(defaults: defaults, output: speaker)
        sound.tune { $0.steps[2] = -4 }
        let manual = sound.profile
        sound.bind(.pad)
        XCTAssertEqual(sound.selection, MusicTuning(steps: [3, -4, 3, 5, 3], width: 130))
        sound.setPersonal(true)
        sound.setPersonal(true, result: ListeningTaste(votes: [1, 2, -1]))
        XCTAssertFalse(sound.personal)
        let taste = ListeningTaste(votes: [1, 0, -1])
        sound.setPersonal(true, result: taste)
        XCTAssertTrue(sound.personal)
        XCTAssertEqual(sound.selection.steps, [8, 1, 3, 3, -4])
        sound.setEnabled(false)
        sound.connect(buds)
        XCTAssertNil(sound.device)
        sound.bind(.buds)
        XCTAssertEqual(sound.selection, MusicTuning(steps: [6, -3, 1, 3, 5], width: 114))
        XCTAssertFalse(sound.personal)
        sound.setPersonal(true, result: ListeningTaste(votes: [0, 0, 0]))
        sound.bind(.pad)
        XCTAssertNil(sound.taste)
        sound.bind(.buds)
        XCTAssertTrue(sound.personal)
        sound.connect(SoundOutput(id: "bt-2", name: buds.name))
        XCTAssertNil(sound.device)
        let restored = MusicSound(defaults: defaults, output: speaker)
        XCTAssertEqual(restored.device, .pad)
        XCTAssertFalse(restored.enabled)
        XCTAssertEqual(restored.taste, taste)
        restored.setPersonal(false)
        XCTAssertEqual(restored.selection, MusicDevice.pad.tuning)
        restored.setPersonal(true)
        XCTAssertTrue(restored.enabled)
        restored.bind(nil)
        XCTAssertEqual(restored.profile, manual)
        XCTAssertEqual(restored.selection, manual.selection)
        restored.connect(buds)
        XCTAssertEqual(restored.device, .buds)
        XCTAssertTrue(restored.personal)
    }

    @MainActor
    func testLegacyRouteKeepsVotesAndStylesStayIndependent() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let legacy = """
        {"speaker":{"device":"iPad Air 5 外放","enabled":false,
        "tastes":{"iPad Air 5 外放":{"votes":[1,-1,0]}},"automatic":["iPad Air 5 外放"]}}
        """
        defaults.set(Data(legacy.utf8), forKey: "music.sound.outputs.v1")
        let speaker = SoundOutput(id: "speaker", name: "iPad")
        let sound = MusicSound(defaults: defaults, output: speaker)
        XCTAssertEqual(sound.device, .pad)
        XCTAssertTrue(sound.personal)
        XCTAssertFalse(sound.enabled)
        XCTAssertEqual(sound.voicing, .natural)
        sound.select(.bass)
        XCTAssertTrue(sound.enabled)
        XCTAssertEqual(sound.selection, ListeningTaste(votes: [1, -1, 0]).tuning(for: .pad, mode: .bass))
        sound.bind(.buds)
        XCTAssertEqual(sound.voicing, .natural)
        sound.select(.warm)
        sound.bind(.pad)
        let restored = MusicSound(defaults: defaults, output: speaker)
        XCTAssertEqual(restored.voicing, .bass)
        XCTAssertEqual(restored.taste?.votes, [1, -1, 0])
        restored.bind(.buds)
        XCTAssertEqual(restored.voicing, .warm)
        XCTAssertFalse(restored.personal)
    }

    func testBlindChoicesKeepTheirFullStrengthDuringPlayback() {
        for device in MusicDevice.allCases {
            for mode in MusicVoicing.allCases where mode != .custom {
                var taste = ListeningTaste()
                for (index, vote) in [1, -1, 1].enumerated() {
                    let a = taste.tuning(for: device, mode: mode, trial: vote)
                    let b = taste.tuning(for: device, mode: mode, trial: -vote)
                    let band = index * 2
                    XCTAssertGreaterThanOrEqual(abs(a.steps[band] - b.steps[band]), 7)
                    taste.votes.append(vote)
                    XCTAssertEqual(taste.tuning(for: device, mode: mode), a)
                }
            }
        }
    }

    func testPresetContrastAndFrequencySelectiveWidth() throws {
        // Measure settled PCM, including output trim, on both channels.
        let pcm = try buffer()
        let data = try XCTUnwrap(pcm.floatChannelData)
        func gain(_ mode: MusicVoicing, _ hz: Double, side: Bool = false) -> Double {
            let tone = MusicToneProcessor()
            tone.prepare(rate: 48000)
            tone.publish(mode.tuning)
            var input = 0.0
            for i in 0..<4096 {
                let sample = 0.05 * sin(Double(i) * 2 * .pi * hz / 48000)
                data[0][i] = Float(sample)
                data[1][i] = Float(side ? -sample : sample)
                if i >= 2048 { input += sample * sample }
            }
            process(pcm, tone)
            var output = 0.0
            for i in 2048..<4096 {
                let sample = Double(data[0][i])
                output += sample * sample
            }
            return 10 * log10(output / input)
        }
        XCTAssertGreaterThan(gain(.bass, 70), 3.5)
        XCTAssertGreaterThan(gain(.bass, 70) - gain(.voice, 70), 7)
        XCTAssertGreaterThan(gain(.voice, 1000) - gain(.bass, 1000), 5)
        XCTAssertGreaterThan(gain(.wide, 10000) - gain(.warm, 10000), 7)
        XCTAssertLessThan(abs(gain(.wide, 40, side: true) - gain(.wide, 40)), 0.6)
        XCTAssertGreaterThan(gain(.wide, 3200, side: true) - gain(.wide, 3200), 3)
    }

    func testAdaptiveSpectrumSilenceResetAndSongIsolation() throws {
        let bass = MusicToneProcessor()
        let treble = MusicToneProcessor()
        let base = MusicDevice.buds.tuning
        let pcm = try buffer()
        let data = try XCTUnwrap(pcm.floatChannelData)
        func feed(_ tone: MusicToneProcessor, frequency: Double, level: Double = 0.4) {
            let omega = 2 * Double.pi * frequency / 48000
            let samples = (0..<4096).map { Float(level * sin(Double($0) * omega)) }
            for _ in 0..<72 {
                samples.withUnsafeBufferPointer { values in
                    for c in 0..<2 { data[c].update(from: values.baseAddress!, count: values.count) }
                }
                process(pcm, tone)
            }
        }
        for tone in [bass, treble] {
            tone.prepare(rate: 48000)
            tone.publish(base, adaptive: true)
        }
        feed(bass, frequency: 0)
        XCTAssertNil(bass.analysis)
        feed(bass, frequency: 70)
        feed(treble, frequency: 10000, level: 2)
        let a = try XCTUnwrap(bass.analysis)
        let b = try XCTUnwrap(treble.analysis)
        XCTAssertLessThan(a.steps[0], b.steps[0])
        XCTAssertLessThan(b.steps[4], a.steps[4])
        XCTAssertTrue((0..<4096).allSatisfy { abs(data[1][$0]) < 0.981 })
        for target in [a, b] {
            for i in 0..<5 { XCTAssertTrue((-4...3).contains(target.steps[i] - base.steps[i])) }
        }
        process(pcm, bass, reset: true)
        XCTAssertNil(bass.analysis)
        XCTAssertEqual(treble.analysis, b)
        treble.publish(base, adaptive: true, bypass: true)
        process(pcm, treble)
        XCTAssertEqual(treble.analysis, b)
        treble.publish(.flat)
        process(pcm, treble)
        XCTAssertNil(treble.analysis)
    }

    func testClipIsDryAndCancelledPartialCannotLeak() throws {
        let tone = MusicToneProcessor()
        tone.prepare(rate: 48000)
        tone.publish(MusicVoicing.voice.tuning)
        let pcm = try buffer(channels: 1)
        let data = try XCTUnwrap(pcm.floatChannelData)[0]
        func feed(_ sample: Float) {
            for i in 0..<4096 { data[i] = sample }
            process(pcm, tone)
        }
        feed(0)
        XCTAssertTrue(tone.beginClip())
        feed(0.7)
        tone.cancelClip()
        XCTAssertNil(tone.takeClip())
        XCTAssertTrue(tone.beginClip())
        for _ in 0..<59 { feed(-0.25) }
        let clip = try XCTUnwrap(tone.takeClip())
        XCTAssertEqual(clip.frames, 240000)
        XCTAssertEqual(clip.channels, 1)
        XCTAssertTrue(clip.samples.allSatisfy { $0 == -0.25 })
        XCTAssertNil(tone.takeClip())
    }

    func testBlindPairIsDecodableMatchedAndFaded() throws {
        let taste = ListeningTaste()
        let a = taste.tuning(for: .pad, trial: -1)
        let b = taste.tuning(for: .pad, trial: 1)
        var samples = [Float]()
        for i in 0..<48000 {
            let t = Double(i) * 2 * Double.pi / 48000
            let low = Float(0.25 * sin(t * 70))
            let high = Float(0.1 * sin(t * 3200))
            samples.append(low + high)
            samples.append(low - high)
        }
        let clip = ListeningClip(samples: samples, channels: 2, rate: 48000)
        let pair = try XCTUnwrap(clip.matchedPair(a, b))
        XCTAssertNotEqual(pair[0], pair[1])
        var levels = [Double]()
        for wave in pair {
            let player = try AVAudioPlayer(data: wave)
            XCTAssertEqual(player.duration, 1, accuracy: 0.001)
            let decoded = wave.dropFirst(44).withUnsafeBytes { bytes in
                bytes.bindMemory(to: Int16.self).map { Float($0) / 32767 }
            }
            XCTAssertEqual(decoded.first, 0)
            XCTAssertEqual(decoded.last, 0)
            let measured = ListeningClip(samples: decoded, channels: 2, rate: 48000).level
            levels.append(measured.rms)
            XCTAssertLessThan(measured.peak, 0.981)
        }
        XCTAssertLessThan(abs(20 * log10(levels[0] / levels[1])), 0.1)
        let silent = ListeningClip(samples: [Float](repeating: 0, count: 4800), channels: 1, rate: 48000)
        XCTAssertNil(silent.matchedPair(a, b))
    }

    func testFallbackQualityWinsBeforeSourcePriority() {
        let best = MusicSourceFilter.fallbackRank("320K", primary: false)
        XCTAssertGreaterThan(best, MusicSourceFilter.fallbackRank("128K", primary: true))
        XCTAssertGreaterThan(best, MusicSourceFilter.fallbackRank("HIGHER", primary: true))
        XCTAssertGreaterThan(MusicSourceFilter.fallbackRank("EXHIGH", primary: true), best)
        XCTAssertGreaterThan(MusicSourceFilter.fallbackRank("FLAC", primary: false), best)
    }

    func testMonoEqualizerResponseAndPeakProtection() throws {
        let tone = MusicToneProcessor()
        tone.prepare(rate: 48000)
        let pcm = try buffer(channels: 1)
        let data = try XCTUnwrap(pcm.floatChannelData)[0]
        for i in 0..<4096 { data[i] = Float(sin(Double(i) * .pi / 24)) * 0.5 }
        tone.publish(.init(steps: [0, 0, -12, 0, 0], width: 150))
        process(pcm, tone)
        XCTAssertEqual(tone.channels, 1)
        XCTAssertEqual(data[2412], 0.25059, accuracy: 0.001)
        for i in 0..<4096 { data[i] = i % 2 == 0 ? 2 : -2 }
        tone.publish(MusicVoicing.natural.tuning)
        process(pcm, tone, reset: true)
        XCTAssertTrue((0..<4096).allSatisfy { data[$0].isFinite && abs(data[$0]) <= 0.981 })
    }

    @MainActor
    func testProfileComparisonAndCustomMemory() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let sound = MusicSound(defaults: defaults)
        XCTAssertEqual(sound.profile.mode, .natural)
        sound.tune { $0.steps[0] = 99; $0.width = -2 }
        XCTAssertEqual(sound.profile.selection.steps[0], 12)
        XCTAssertEqual(sound.profile.selection.width, 0)
        let saved = sound.profile.custom
        sound.update { $0.mode = .voice; $0.enabled = false }
        XCTAssertEqual(sound.profile.effective, .flat)
        let restored = MusicSound(defaults: defaults)
        restored.update { $0.mode = .custom; $0.enabled = true }
        XCTAssertEqual(restored.profile.effective, saved)
        XCTAssertEqual(MusicTuning(steps: [1], width: 500).validated, .flat)
    }

    @MainActor
    func testAutoCacheSeparatesQualityAndRetainsLegacyFallback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MusicStore(baseDirectory: root)
        let track = MusicTrack(sourceKind: .cloudDrive, sourceID: "audio-test", title: "测试", artists: [])
        let hash = SHA256.hash(data: Data(track.id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let legacy = root.appendingPathComponent("MusicAutoCache/\(hash).mp3")
        let standard = root.appendingPathComponent("MusicAutoCache/\(hash)-standard.mp3")
        let bytes = Data(repeating: 0, count: 260_000)
        try bytes.write(to: legacy)
        XCTAssertEqual(store.localPlayableURL(for: track)?.path, legacy.path)
        try bytes.write(to: standard)
        XCTAssertEqual(store.cachedAudioURL(for: track, quality: .standard)?.path, standard.path)
        XCTAssertNil(store.cachedAudioURL(for: track, quality: .lossless))
        XCTAssertNil(store.savedAudioURL(for: track))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
        store.removeAutoCache(for: track, matching: standard)
        XCTAssertEqual(store.localPlayableURL(for: track)?.path, legacy.path)
        store.removeAutoCache(for: track)
        XCTAssertNil(store.localPlayableURL(for: track))
    }
}
