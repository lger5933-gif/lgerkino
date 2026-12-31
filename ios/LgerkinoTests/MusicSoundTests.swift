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
                for i in 0..<Int(pcm.frameLength) { samples[channel][i] = 0 }
            }
            let disk = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                                  channels: 2, interleaved: true))
            let file = try AVAudioFile(forWriting: url, settings: disk.settings)
            for _ in 0..<24 { try file.write(from: pcm) }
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
