import Accelerate
import AVFoundation
import CoreMedia
import Foundation
import QuartzCore

// MARK: - Real-Time Music Rhythm & Beat Snapshot (Lock-Free / Zero SwiftUI Re-Layout)

public struct MusicRhythmSnapshot: Sendable, Equatable {
    public var bass: Float
    public var mid: Float
    public var high: Float
    public var beatPulse: Float
    public var energy: Float
    public var swayPhase: Double
    public var isRealAudioActive: Bool

    public static let idle = MusicRhythmSnapshot(
        bass: 0,
        mid: 0,
        high: 0,
        beatPulse: 0,
        energy: 0,
        swayPhase: 0,
        isRealAudioActive: false
    )
}

// MARK: - Unified Real-Time Audio Tap + Musical Groove Rhythm Engine

/// Extracts live bass / mid / high / beat-pulse energy from `AVPlayerItem` PCM buffers via
/// `MTAudioProcessingTap` (shared with the playback equalizer) and seamlessly
/// falls back to a per-track BPM-seeded organic groove generator when a stream format (e.g. HLS)
/// does not expose raw PCM frames to the tap.
public final class MusicRhythmEngine: @unchecked Sendable {
    public static let shared = MusicRhythmEngine()

    private let lock = NSLock()
    private var isBackgrounded: Bool = false
    private var liveBass: Float = 0
    private var liveMid: Float = 0
    private var liveHigh: Float = 0
    private var liveEnergy: Float = 0
    private var liveBeatPulse: Float = 0
    private var movingBassAvg: Float = 0.14
    private var lastLiveIngestTime: CFTimeInterval = 0

    private var smoothedBass: Float = 0
    private var smoothedMid: Float = 0
    private var smoothedHigh: Float = 0
    private var smoothedEnergy: Float = 0
    private var smoothedBeat: Float = 0
    private var swayPhase: Double = 0
    private var lastSampleTime: CFTimeInterval = 0
    private var trackTempoBPM: Double = 116.0
    private var trackPhaseSeed: Double = 0.0

    private init() {}

    /// Updates groove tempo seed when track changes so fallback synthesis feels distinct per song.
    public func configureForTrack(id: String) {
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        // Musical tempo range 98...134 BPM
        let bpm = 98.0 + Double(hash % 37)
        let seed = Double((hash >> 8) % 628) / 100.0
        lock.lock()
        trackTempoBPM = bpm
        trackPhaseSeed = seed
        liveBass = 0
        liveMid = 0
        liveHigh = 0
        liveEnergy = 0
        liveBeatPulse = 0
        movingBassAvg = 0.14
        lock.unlock()
    }

    public func setBackgrounded(_ backgrounded: Bool) {
        lock.lock()
        isBackgrounded = backgrounded
        lock.unlock()
    }

    public var isCurrentlyBackgrounded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isBackgrounded
    }

    // The audio callback must always forward the PCM buffers. Skip only visual
    // analysis when no surface has sampled recently, or the render lock is busy.
    static func needsAnalysis(background: Bool, lastSample: CFTimeInterval, now: CFTimeInterval) -> Bool {
        !background && lastSample > 0 && now >= lastSample && now - lastSample < 0.35
    }

    private func shouldAnalyzeFrame() -> Bool {
        guard lock.try() else { return false }
        defer { lock.unlock() }
        return Self.needsAnalysis(background: isBackgrounded, lastSample: lastSampleTime, now: CACurrentMediaTime())
    }

    public func reset() {
        lock.lock()
        liveBass = 0
        liveMid = 0
        liveHigh = 0
        liveEnergy = 0
        liveBeatPulse = 0
        smoothedBass = 0
        smoothedMid = 0
        smoothedHigh = 0
        smoothedEnergy = 0
        smoothedBeat = 0
        lastLiveIngestTime = 0
        lock.unlock()
    }

    /// Attaches a shared listening and visualization `MTAudioProcessingTap` to a ready `AVPlayerItem`.
    /// Uses tracks already loaded by `AVPlayer` (zero extra network requests) so rapid track
    /// switches never compete with stream startup or exhaust CDN connection limits.
    @MainActor
    func attachAudioTap(to item: AVPlayerItem, sound: MusicSound) {
        guard item.status == .readyToPlay, item.audioMix == nil else { return }
        guard let audioTrack = item.tracks.compactMap(\.assetTrack).first(where: { $0.mediaType == .audio }) else {
            return
        }

        if let asset = item.asset as? AVURLAsset, asset.url.pathExtension.lowercased() == "m3u8" { return }
        let state = TapCookie()
        sound.attach(state.tone)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(state).toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapCookie>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let cookie = Unmanaged<TapCookie>.fromOpaque(storage).takeUnretainedValue()
                let format = processingFormat.pointee
                cookie.sampleRate = Float(format.mSampleRate)
                let planar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
                cookie.isFloat = format.mFormatID == kAudioFormatLinearPCM &&
                    format.mFormatFlags & kAudioFormatFlagIsFloat != 0 &&
                    format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 &&
                    format.mBitsPerChannel == 32 && (1...2).contains(format.mChannelsPerFrame) &&
                    format.mBytesPerFrame == (planar ? 4 : 4 * format.mChannelsPerFrame)
                cookie.tone.prepare(rate: cookie.isFloat ? format.mSampleRate : 0)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<TapCookie>.fromOpaque(storage).takeUnretainedValue().tone.prepare(rate: 0)
            },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    nil,
                    numberFramesOut
                )
                guard status == noErr, numberFramesOut.pointee > 0 else { return }

                let storage = MTAudioProcessingTapGetStorage(tap)
                let cookie = Unmanaged<TapCookie>.fromOpaque(storage).takeUnretainedValue()
                guard cookie.isFloat else { return }
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                // Audio processing also runs when locked. Only the visual meter may sleep.
                cookie.tone.render(buffers, frames: Int(numberFramesOut.pointee),
                                   discontinuity: flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0)
                guard MusicRhythmEngine.shared.shouldAnalyzeFrame() else { return }
                guard let firstBuf = buffers.first,
                      let rawData = firstBuf.mData else {
                    return
                }

                let sampleCount = min(Int(numberFramesOut.pointee), Int(firstBuf.mDataByteSize) / MemoryLayout<Float>.size)
                guard sampleCount >= 16 else { return }

                let ptr = rawData.assumingMemoryBound(to: Float.self)

                // Compute fast overall RMS with Accelerate vDSP
                var rms: Float = 0
                vDSP_rmsqv(ptr, 1, &rms, vDSP_Length(sampleCount))

                // Fast 1-pole low-pass (~160Hz) and high-pass (~2200Hz) band estimators (zero heap allocs)
                let sr = max(22_050.0, cookie.sampleRate)
                let lpAlpha = min(0.35, max(0.01, (2.0 * Float.pi * 165.0) / sr))
                let hpAlpha: Float = 0.72
                var lp = cookie.lpState
                var prevSample = cookie.prevSample
                var hp = cookie.hpState

                var bassAcc: Float = 0
                var highAcc: Float = 0
                var midAcc: Float = 0
                let strideStep = sampleCount > 512 ? 2 : 1
                var counted: Float = 0

                var i = 0
                while i < sampleCount {
                    let x = ptr[i]
                    lp += lpAlpha * (x - lp)
                    hp = hpAlpha * (hp + x - prevSample)
                    prevSample = x
                    let mid = x - lp - hp * 0.65

                    bassAcc += lp * lp
                    midAcc += mid * mid
                    highAcc += hp * hp
                    counted += 1
                    i += strideStep
                }

                cookie.lpState = lp
                cookie.hpState = hp
                cookie.prevSample = prevSample

                guard counted > 0 else { return }
                let bassRMS = sqrtf(bassAcc / counted)
                let midRMS = sqrtf(midAcc / counted)
                let highRMS = sqrtf(highAcc / counted)

                MusicRhythmEngine.shared.ingestAudioFrame(
                    bass: min(1.0, bassRMS * 4.4),
                    mid: min(1.0, midRMS * 4.8),
                    high: min(1.0, highRMS * 6.2),
                    energy: min(1.0, rms * 3.8)
                )
            }
        )

        var tapOut: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapOut
        )
        guard err == noErr, let tap = tapOut else {
            // Release retained clientInfo if creation failed before init/finalize could own it
            if let ptr = callbacks.clientInfo {
                Unmanaged<TapCookie>.fromOpaque(ptr).release()
            }
            return
        }

        let params = AVMutableAudioMixInputParameters(track: audioTrack)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
    }

    fileprivate func ingestAudioFrame(bass: Float, mid: Float, high: Float, energy: Float) {
        let now = CACurrentMediaTime()
        guard lock.try() else { return }
        // Smooth attack / faster release for punchy visual bounce
        liveBass = bass > liveBass ? (liveBass * 0.25 + bass * 0.75) : (liveBass * 0.78 + bass * 0.22)
        liveMid = mid > liveMid ? (liveMid * 0.30 + mid * 0.70) : (liveMid * 0.80 + mid * 0.20)
        liveHigh = high > liveHigh ? (liveHigh * 0.25 + high * 0.75) : (liveHigh * 0.76 + high * 0.24)
        liveEnergy = energy > liveEnergy ? (liveEnergy * 0.30 + energy * 0.70) : (liveEnergy * 0.82 + energy * 0.18)

        // Adaptive bass onset detector -> crisp beat transient pulse
        movingBassAvg = movingBassAvg * 0.94 + bass * 0.06
        let threshold = max(0.14, movingBassAvg * 1.24)
        if bass > threshold {
            let punch = min(1.0, (bass - movingBassAvg) * 3.6 + 0.35)
            liveBeatPulse = max(liveBeatPulse, punch)
        } else {
            liveBeatPulse *= 0.86
        }
        lastLiveIngestTime = now
        lock.unlock()
    }

    /// Samples a silky 60fps-ready rhythm snapshot. Safe to call from both `MTKView` and SwiftUI `TimelineView`.
    public func sample(at timestamp: CFTimeInterval = CACurrentMediaTime(), isPlaying: Bool) -> MusicRhythmSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let dt: Double
        if lastSampleTime > 0 {
            dt = min(0.05, max(0.0, timestamp - lastSampleTime))
        } else {
            dt = 1.0 / 60.0
        }
        lastSampleTime = timestamp

        guard isPlaying else {
            let decay = Float(max(0.0, 1.0 - dt * 8.0))
            smoothedBass *= decay
            smoothedMid *= decay
            smoothedHigh *= decay
            smoothedEnergy *= decay
            smoothedBeat *= decay
            return MusicRhythmSnapshot(
                bass: smoothedBass,
                mid: smoothedMid,
                high: smoothedHigh,
                beatPulse: smoothedBeat,
                energy: smoothedEnergy,
                swayPhase: swayPhase,
                isRealAudioActive: false
            )
        }

        let hasFreshRealAudio = (timestamp - lastLiveIngestTime) < 0.35 && (liveEnergy > 0.015 || liveBass > 0.015)

        // Organic musical groove wave (used as fallback on HLS/non-PCM streams and subtle groove floor during quiet intros)
        let beatsPerSec = trackTempoBPM / 60.0
        let beatCycles = timestamp * beatsPerSec + trackPhaseSeed
        let beatFrac = beatCycles - floor(beatCycles)
        // Sharp kick attack + smooth exponential decay every beat
        let synthKick = Float(exp(-beatFrac * 5.2))
        // Syncopated 2-beat & 4-beat swell for rich musical feel
        let barWave = Float(0.5 + 0.5 * sin(beatCycles * Double.pi * 0.5))
        let offbeatWave = Float(0.5 + 0.5 * sin(beatCycles * Double.pi * 2.0 + 1.1))

        let targetBass: Float
        let targetMid: Float
        let targetHigh: Float
        let targetEnergy: Float
        let targetBeat: Float

        if hasFreshRealAudio {
            // Amplify real PCM dynamics so visual movement is unmistakable even on calm/acoustic tracks
            targetBass = min(1.0, max(liveBass * 1.28, synthKick * 0.14))
            targetMid = min(1.0, max(liveMid * 1.22, barWave * 0.14))
            targetHigh = min(1.0, max(liveHigh * 1.32, offbeatWave * 0.12))
            targetEnergy = min(1.0, max(liveEnergy * 1.25, 0.22))
            targetBeat = min(1.0, max(liveBeatPulse, liveBass * 0.82))
            // Natural beat pulse decay between audio tap callbacks
            liveBeatPulse *= Float(max(0.0, 1.0 - dt * 6.2))
        } else {
            targetBass = min(1.0, 0.26 + synthKick * 0.68)
            targetMid = min(1.0, 0.28 + barWave * 0.46 + synthKick * 0.18)
            targetHigh = min(1.0, 0.20 + offbeatWave * 0.52)
            targetEnergy = min(1.0, 0.34 + synthKick * 0.46 + barWave * 0.18)
            targetBeat = synthKick
        }

        let riseLerp = Float(min(1.0, dt * 22.0))
        let fallLerp = Float(min(1.0, dt * 8.5))
        smoothedBass += (targetBass - smoothedBass) * (targetBass > smoothedBass ? riseLerp : fallLerp)
        smoothedMid += (targetMid - smoothedMid) * (targetMid > smoothedMid ? riseLerp : fallLerp)
        smoothedHigh += (targetHigh - smoothedHigh) * (targetHigh > smoothedHigh ? riseLerp : fallLerp)
        smoothedEnergy += (targetEnergy - smoothedEnergy) * (targetEnergy > smoothedEnergy ? riseLerp : fallLerp)
        smoothedBeat += (targetBeat - smoothedBeat) * (targetBeat > smoothedBeat ? Float(min(1.0, dt * 28.0)) : Float(min(1.0, dt * 7.5)))

        // Groove pendulum phase advances smoothly & accelerates gently with song energy
        swayPhase += dt * (2.15 + Double(smoothedEnergy) * 1.45)

        return MusicRhythmSnapshot(
            bass: smoothedBass,
            mid: smoothedMid,
            high: smoothedHigh,
            beatPulse: smoothedBeat,
            energy: smoothedEnergy,
            swayPhase: swayPhase,
            isRealAudioActive: hasFreshRealAudio
        )
    }
}

private final class TapCookie: @unchecked Sendable {
    let tone = MusicToneProcessor()
    var sampleRate: Float = 44_100
    var isFloat: Bool = true
    var lpState: Float = 0
    var hpState: Float = 0
    var prevSample: Float = 0
}
