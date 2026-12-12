//
//  KSAudioSampleReader.swift
//  KSPlayer (Lgerkino addition)
//
//  Audio-only FFmpeg reader that decodes a media URL independently from playback and
//  resamples it to mono Float32 PCM (16 kHz by default) for speech recognition.
//  Because it runs ahead of the playhead, recognized subtitles are ready before they are shown.
//  Works for every URL KSMEPlayer can open (HLS, MP4, MKV, FLV, loopback proxies…).
//

import AVFoundation
import Foundation
import Libavcodec
import Libavformat
import Libavutil
import Libswresample

public final class KSAudioSampleReader: @unchecked Sendable {
    public struct Block: Sendable {
        /// Seconds on the player's timeline (stream `start_time` already removed).
        public let startTime: TimeInterval
        public let samples: [Float]
        public let sampleRate: Double

        public var duration: TimeInterval { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }
    }

    public let url: URL
    public let sampleRate: Int32
    /// Container duration in seconds (0 when unknown / live).
    public private(set) var durationSeconds: TimeInterval = 0
    /// `true` when the last read stopped because of a network / demux error rather than a clean EOF.
    public private(set) var endedWithError = false

    private let formatOptions: [String: Any]
    private var formatCtx: UnsafeMutablePointer<AVFormatContext>?
    private var codecCtx: UnsafeMutablePointer<AVCodecContext>?
    private var swrCtx: OpaquePointer?
    private var packet: UnsafeMutablePointer<AVPacket>?
    private var frame: UnsafeMutablePointer<AVFrame>?
    private var audioIndex: Int32 = -1
    private var timeBase: Double = 0
    private var startOffset: Double = 0

    private var inFormat: Int32 = -1
    private var inRate: Int32 = 0
    private var inChannels: Int32 = 0

    private var pending: [Float] = []
    private var pendingStart: TimeInterval?
    private var discardBefore: TimeInterval = -.infinity
    private var reachedEnd = false

    private let lock = NSLock()
    private var cancelled = false

    public init(url: URL, formatOptions: [String: Any], sampleRate: Int32 = 16000) {
        self.url = url
        self.formatOptions = formatOptions
        self.sampleRate = sampleRate
    }

    deinit {
        close()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// Thread-safe: aborts any blocking network read through FFmpeg's interrupt callback.
    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    // MARK: Open / close (call on one serial queue)

    public func open() throws {
        close()
        var ctx = avformat_alloc_context()
        guard let allocated = ctx else {
            throw NSError(errorCode: .formatCreate)
        }
        var interruptCB = AVIOInterruptCB()
        interruptCB.opaque = Unmanaged.passUnretained(self).toOpaque()
        interruptCB.callback = { opaque -> Int32 in
            guard let opaque else { return 0 }
            let reader = Unmanaged<KSAudioSampleReader>.fromOpaque(opaque).takeUnretainedValue()
            return reader.isCancelled ? 1 : 0
        }
        allocated.pointee.interrupt_callback = interruptCB

        var avOptions = formatOptions.avOptions
        let urlString = url.isFileURL ? url.path : url.absoluteString
        var result = avformat_open_input(&ctx, urlString, nil, &avOptions)
        av_dict_free(&avOptions)
        guard result == 0, let opened = ctx else {
            throw NSError(errorCode: .formatOpenInput, avErrorCode: result)
        }
        formatCtx = opened
        opened.pointee.flags |= AVFMT_FLAG_GENPTS

        result = avformat_find_stream_info(opened, nil)
        guard result >= 0 else {
            close()
            throw NSError(errorCode: .formatFindStreamInfo, avErrorCode: result)
        }

        audioIndex = av_find_best_stream(opened, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0)
        guard audioIndex >= 0, let stream = opened.pointee.streams[Int(audioIndex)] else {
            close()
            throw NSError(description: "该视频没有可识别的音轨")
        }
        // Only demux the audio stream (video packets are still downloaded but never decoded).
        for i in 0 ..< Int(opened.pointee.nb_streams) where Int32(i) != audioIndex {
            opened.pointee.streams[i]?.pointee.discard = AVDISCARD_ALL
        }

        timeBase = av_q2d(stream.pointee.time_base)
        if opened.pointee.start_time != Int64.min {
            startOffset = Double(opened.pointee.start_time) / Double(AV_TIME_BASE)
        }
        if opened.pointee.duration > 0 {
            durationSeconds = Double(opened.pointee.duration) / Double(AV_TIME_BASE)
        }

        codecCtx = try stream.pointee.codecpar.pointee.createContext(options: nil)
        packet = av_packet_alloc()
        frame = av_frame_alloc()
        reachedEnd = false
        endedWithError = false
    }

    public func close() {
        swr_free(&swrCtx)
        if codecCtx != nil {
            avcodec_free_context(&codecCtx)
        }
        if packet != nil {
            av_packet_free(&packet)
        }
        if frame != nil {
            av_frame_free(&frame)
        }
        if formatCtx != nil {
            avformat_close_input(&formatCtx)
        }
        inFormat = -1
        pending = []
        pendingStart = nil
    }

    /// Seeks to `seconds` on the player's timeline; samples before it are dropped.
    public func seek(to seconds: TimeInterval) {
        guard let formatCtx else { return }
        let target = max(0, seconds)
        let ts = Int64((target + startOffset) * Double(AV_TIME_BASE))
        _ = avformat_seek_file(formatCtx, -1, Int64.min, ts, ts, 0)
        if let codecCtx {
            avcodec_flush_buffers(codecCtx)
        }
        pending = []
        pendingStart = nil
        discardBefore = target - 0.05
        reachedEnd = false
        endedWithError = false
    }

    // MARK: Reading

    /// Blocks until `seconds` of PCM are decoded (less at end of stream). Returns `nil` when nothing is left.
    public func readBlock(seconds: TimeInterval) -> Block? {
        let wanted = max(1, Int(seconds * Double(sampleRate)))
        while pending.count < wanted, !reachedEnd, !isCancelled {
            pump()
        }
        guard !pending.isEmpty, let start = pendingStart else { return nil }
        let take = min(wanted, pending.count)
        let samples = Array(pending[0 ..< take])
        pending.removeFirst(take)
        pendingStart = start + Double(take) / Double(sampleRate)
        return Block(startTime: start, samples: samples, sampleRate: Double(sampleRate))
    }

    private func pump() {
        guard let formatCtx, let codecCtx, let packet else {
            reachedEnd = true
            return
        }
        let readResult = av_read_frame(formatCtx, packet)
        if readResult < 0 {
            if !isCancelled {
                _ = avcodec_send_packet(codecCtx, nil)
                drainFrames()
                // Anything that isn't a clean EOF (timeouts after a long pause, 403, reset…) lets the caller reopen.
                endedWithError = readResult != AVError.eof.code
            }
            reachedEnd = true
            return
        }
        defer { av_packet_unref(packet) }
        guard packet.pointee.stream_index == audioIndex else { return }
        guard avcodec_send_packet(codecCtx, packet) >= 0 else { return }
        drainFrames()
    }

    private func drainFrames() {
        guard let codecCtx, let frame else { return }
        while avcodec_receive_frame(codecCtx, frame) == 0 {
            append(frame)
            av_frame_unref(frame)
        }
    }

    private func append(_ frame: UnsafeMutablePointer<AVFrame>) {
        let numberOfSamples = frame.pointee.nb_samples
        guard numberOfSamples > 0, ensureResampler(frame.pointee), let swrCtx else { return }
        let capacity = swr_get_out_samples(swrCtx, numberOfSamples)
        guard capacity > 0, let extended = frame.pointee.extended_data else { return }

        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(capacity))
        defer { buffer.deallocate() }
        var outPlanes: [UnsafeMutablePointer<UInt8>?] = [
            UnsafeMutableRawPointer(buffer).assumingMemoryBound(to: UInt8.self)
        ]
        let planeCount = max(1, Int(frame.pointee.ch_layout.nb_channels))
        let converted = extended.withMemoryRebound(to: UnsafePointer<UInt8>?.self, capacity: planeCount) { inPlanes in
            swr_convert(swrCtx, &outPlanes, capacity, inPlanes, numberOfSamples)
        }
        guard converted > 0 else { return }
        var samples = Array(UnsafeBufferPointer(start: buffer, count: Int(converted)))

        var pts = frame.pointee.best_effort_timestamp
        if pts == Int64.min { pts = frame.pointee.pts }
        let rate = Double(sampleRate)
        var frameTime: TimeInterval? = pts == Int64.min ? nil : Double(pts) * timeBase - startOffset

        // Drop audio before the requested seek position.
        if let t = frameTime, t < discardBefore {
            let dropCount = Int((discardBefore - t) * rate)
            if dropCount >= samples.count { return }
            samples.removeFirst(dropCount)
            frameTime = t + Double(dropCount) / rate
        }

        guard let start = pendingStart else {
            pendingStart = frameTime ?? max(0, discardBefore)
            pending.append(contentsOf: samples)
            return
        }
        let expected = start + Double(pending.count) / rate
        if let t = frameTime {
            let diff = t - expected
            if diff > 0.25 && diff < 120 {
                // Gap in the stream (HLS discontinuity, missing segment): pad silence to keep timing exact.
                pending.append(contentsOf: [Float](repeating: 0, count: Int(diff * rate)))
            } else if diff < -0.25 && diff > -10 {
                // Overlap: drop the repeated head of this frame.
                let overlap = Int(-diff * rate)
                if overlap >= samples.count { return }
                samples.removeFirst(overlap)
            }
        }
        pending.append(contentsOf: samples)
    }

    private func ensureResampler(_ frame: AVFrame) -> Bool {
        let rate = frame.sample_rate > 0 ? frame.sample_rate : (codecCtx?.pointee.sample_rate ?? 48000)
        let channels = frame.ch_layout.nb_channels
        if swrCtx != nil, frame.format == inFormat, rate == inRate, channels == inChannels {
            return true
        }
        swr_free(&swrCtx)
        var inLayout = frame.ch_layout
        if inLayout.nb_channels <= 0 {
            av_channel_layout_default(&inLayout, 2)
        }
        var outLayout = AVChannelLayout()
        av_channel_layout_default(&outLayout, 1)
        var context: OpaquePointer?
        let result = swr_alloc_set_opts2(
            &context,
            &outLayout,
            AV_SAMPLE_FMT_FLT,
            sampleRate,
            &inLayout,
            AVSampleFormat(rawValue: frame.format),
            rate,
            0,
            nil
        )
        guard result >= 0, context != nil, swr_init(context) >= 0 else {
            swr_free(&context)
            return false
        }
        swrCtx = context
        inFormat = frame.format
        inRate = rate
        inChannels = channels
        return true
    }
}
