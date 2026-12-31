import Combine
import Foundation
import SwiftUI
#if canImport(UIKit)
import QuartzCore
import UIKit
#endif

// MARK: - Pure Kinematics Anti-Overlap Track Scheduler (Testable Independently of UIKit)

public struct DanmuTrackSlot: Sendable {
    public var trailingRightEdge: CGFloat
    public var speedPxPerSec: CGFloat
    public var occupiedUntil: TimeInterval

    public init(trailingRightEdge: CGFloat = -10_000, speedPxPerSec: CGFloat = 0, occupiedUntil: TimeInterval = 0) {
        self.trailingRightEdge = trailingRightEdge
        self.speedPxPerSec = speedPxPerSec
        self.occupiedUntil = occupiedUntil
    }
}

public struct DanmuTrackScheduler: Sendable {
    public let minHorizontalGap: CGFloat

    public init(minHorizontalGap: CGFloat = 28) {
        self.minHorizontalGap = minHorizontalGap
    }

    /// Returns the first non-colliding scroll lane index (`0..<laneCount`), or `nil` if all lanes are congested.
    public func findAvailableScrollLane(
        slots: [DanmuTrackSlot],
        canvasWidth: CGFloat,
        newBulletWidth: CGFloat,
        newSpeedPxPerSec: CGFloat
    ) -> Int? {
        guard canvasWidth > 0, newSpeedPxPerSec > 0 else { return nil }
        let newTravelTime = canvasWidth / newSpeedPxPerSec

        for (index, slot) in slots.enumerated() {
            // 1. Immediate spatial clearance at right spawn edge
            if slot.trailingRightEdge + minHorizontalGap > canvasWidth {
                continue
            }
            // 2. Kinematic catch-up prevention: if the new bullet is faster, the horizontal gap at the moment the
            //    previous bullet fully leaves the screen must still be >= minHorizontalGap (otherwise it overtakes & overlaps).
            if slot.speedPxPerSec > 0 && newSpeedPxPerSec > slot.speedPxPerSec {
                let prevRemainingDistance = max(0, slot.trailingRightEdge)
                let prevExitTime = prevRemainingDistance / slot.speedPxPerSec
                let initialGap = (canvasWidth + 12) - slot.trailingRightEdge
                let checkpoint = min(prevExitTime, newTravelTime)
                let gapAtCheckpoint = initialGap - (newSpeedPxPerSec - slot.speedPxPerSec) * checkpoint
                if gapAtCheckpoint < minHorizontalGap {
                    continue
                }
            }
            return index
        }
        return nil
    }

    /// Returns an available pinned (top/bottom) lane index whose expiration time has passed.
    public func findAvailablePinnedLane(slots: [DanmuTrackSlot], now: TimeInterval) -> Int? {
        for (index, slot) in slots.enumerated() {
            if now >= slot.occupiedUntil {
                return index
            }
        }
        return nil
    }

    /// Computes vertical active band `(minY, maxY)` based on `areaLimit` and `displayPosition`.
    public static func verticalRegion(
        canvasHeight: CGFloat,
        areaLimit: Double,
        position: DanmuDisplayPosition
    ) -> (minY: CGFloat, maxY: CGFloat) {
        let clampedLimit = CGFloat(min(max(areaLimit, 0.25), 1.0))
        let bandHeight = canvasHeight * clampedLimit
        switch position {
        case .full:
            return (8, max(8, canvasHeight - 8))
        case .top:
            return (8, min(canvasHeight - 8, 8 + bandHeight))
        case .middle:
            let start = max(8, (canvasHeight - bandHeight) * 0.5)
            return (start, min(canvasHeight - 8, start + bandHeight))
        case .bottom:
            let end = max(8, canvasHeight - 8)
            return (max(8, end - bandHeight), end)
        }
    }
}

// MARK: - 120Hz iPhone / 60Hz iPad Adaptive CADisplayLink Danmu Renderer

#if canImport(UIKit)
struct DanmuFrameClock {
    private var lastTarget: TimeInterval?
    private(set) var elapsed: TimeInterval = 0

    mutating func suspend() { lastTarget = nil }

    mutating func advance(to target: TimeInterval, rate: Float) -> TimeInterval {
        defer { lastTarget = target }
        guard let lastTarget else { return 0 }
        let delta = min(max(target - lastTarget, 0), 0.1) * Double(rate)
        elapsed += delta
        return delta
    }
}

/// Wake a little before the next comment using the existing media clock, even after a seek.
enum DanmuFrameDemand {
    static func needsFrames(active: Bool, next: TimeInterval?, time: TimeInterval, rate: Float) -> Bool {
        if active { return true }
        guard let next else { return false }
        return next - time <= max(0.5, Double(rate) * 0.5)
    }
}

public struct DanmuRendererView: UIViewRepresentable {
    @ObservedObject var engine: DanmuEngine
    var currentTime: TimeInterval
    var isPlaying: Bool
    var playbackRate: Float
    var timeline: PlayerTimelineState?
    var timeProvider: (() -> TimeInterval)?

    public init(
        engine: DanmuEngine,
        currentTime: TimeInterval = 0,
        isPlaying: Bool,
        playbackRate: Float = 1,
        timeline: PlayerTimelineState? = nil,
        timeProvider: (() -> TimeInterval)? = nil
    ) {
        self.playbackRate = playbackRate
        self.engine = engine
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.timeline = timeline
        self.timeProvider = timeProvider
    }

    public func makeUIView(context: Context) -> DanmuCanvasUIView {
        let canvas = DanmuCanvasUIView()
        canvas.backgroundColor = .clear
        canvas.isUserInteractionEnabled = false
        canvas.clipsToBounds = true
        canvas.playbackTimeProvider = timeProvider
        canvas.bind(engine: engine, timeline: timeline)
        return canvas
    }

    public func updateUIView(_ uiView: DanmuCanvasUIView, context: Context) {
        uiView.playbackTimeProvider = timeProvider
        uiView.updateState(
            settings: engine.settings,
            playbackTime: timeProvider?() ?? currentTime,
            isPlaying: isPlaying,
            playbackRate: playbackRate
        )
    }

    public static func dismantleUIView(_ uiView: DanmuCanvasUIView, coordinator: ()) {
        uiView.teardown()
    }
}

public final class DanmuCanvasUIView: UIView {
    private final class ActiveBullet {
        let layer: CALayer
        let type: DanmuType
        let laneIndex: Int
        let width: CGFloat
        let speedPxPerSec: CGFloat
        var x: CGFloat
        var remainingPinnedLifetime: TimeInterval

        init(
            layer: CALayer,
            type: DanmuType,
            laneIndex: Int,
            width: CGFloat,
            speedPxPerSec: CGFloat,
            x: CGFloat,
            pinnedLifetime: TimeInterval = 4.2
        ) {
            self.layer = layer
            self.type = type
            self.laneIndex = laneIndex
            self.width = width
            self.speedPxPerSec = speedPxPerSec
            self.x = x
            self.remainingPinnedLifetime = pinnedLifetime
        }
    }

    private weak var engine: DanmuEngine?
    public var playbackTimeProvider: (() -> TimeInterval)?
    private var cancellables: Set<AnyCancellable> = []

    private var displayLink: CADisplayLink?
    var isFrameClockRunning: Bool { displayLink?.isPaused == false }
    private var frameClock = DanmuFrameClock()
    private var playbackRate: Float = 1
    private var currentSettings: DanmuSettings = .default
    private var playbackTime: TimeInterval = 0
    private var lastPlaybackTime: TimeInterval = 0
    private var isPlaying: Bool = false

    private var timelineCursor: Int = 0
    private var activeBullets: [ActiveBullet] = []
    private var layerPool: [CALayer] = []
    private var scrollSlots: [DanmuTrackSlot] = []
    private var topSlots: [DanmuTrackSlot] = []
    private var bottomSlots: [DanmuTrackSlot] = []
    private let scheduler = DanmuTrackScheduler(minHorizontalGap: 30)

    private var isAppInBackground: Bool = false
    private var maxActiveBullets: Int {
        let thermal = ProcessInfo.processInfo.thermalState
        let baseCap: Double
        if ProcessInfo.processInfo.isLowPowerModeEnabled || thermal == .serious || thermal == .critical {
            baseCap = 48
        } else {
            baseCap = 90
        }
        let densityFactor = min(max(currentSettings.density, 0.2), 1.0)
        return max(12, Int((baseCap * densityFactor).rounded()))
    }
    private var droppedCount = 0
    private var lastStatReportTime: CFTimeInterval = 0

    public func bind(engine: DanmuEngine, timeline: PlayerTimelineState? = nil) {
        self.engine = engine
        cancellables.removeAll()
        // The inline session already calls updateUIView on its own clock. Full screen
        // receives the same signal here without invalidating the SwiftUI player.
        timeline?.$currentTime.sink { [weak self] time in
            guard let self, self.displayLink?.isPaused == true,
                  self.currentSettings.enabled, !self.isAppInBackground, time.isFinite,
                  self.engine?.timelineItems.isEmpty == false else { return }
            self.updatePlaybackPosition(time)
            self.syncDisplayLinkPauseState()
        }.store(in: &cancellables)

        engine.realtimeBulletSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] item in
                guard let self, !self.isAppInBackground else { return }
                let needsWake = self.activeBullets.isEmpty
                self.spawn(item: item)
                if needsWake { self.syncDisplayLinkPauseState() }
            }
            .store(in: &cancellables)

        engine.resetCursorSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] seekTime in
                self?.resetForSeek(to: seekTime)
                self?.syncDisplayLinkPauseState()
            }
            .store(in: &cancellables)

        engine.$timelineItems
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncDisplayLinkPauseState()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                self?.handleDidEnterBackground()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                self?.handleWillEnterForeground()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                self?.layerPool.removeAll(keepingCapacity: false)
            }
            .store(in: &cancellables)

        startDisplayLink()
    }

    private func handleDidEnterBackground() {
        isAppInBackground = true
        displayLink?.isPaused = true
        frameClock.suspend()
        clearActiveBullets()
        layerPool.removeAll(keepingCapacity: false)
    }

    private func handleWillEnterForeground() {
        isAppInBackground = false
        frameClock.suspend()
        syncDisplayLinkPauseState()
    }

    private func syncDisplayLinkPauseState() {
        guard let displayLink else { return }
        let timeline = engine?.timelineItems ?? []
        let next = timeline.indices.contains(timelineCursor) ? timeline[timelineCursor].time : nil
        let shouldRun = isPlaying && !isAppInBackground && currentSettings.enabled &&
            DanmuFrameDemand.needsFrames(active: !activeBullets.isEmpty, next: next,
                                         time: playbackTime + currentSettings.timeOffset, rate: playbackRate)
        guard isFrameClockRunning != shouldRun else { return }
        displayLink.isPaused = !shouldRun
        if !shouldRun {
            frameClock.suspend()
        } else {
            configureAdaptiveFrameRate(for: displayLink)
        }
    }

    public func updateState(settings: DanmuSettings, playbackTime: TimeInterval, isPlaying: Bool, playbackRate: Float = 1) {
        self.playbackRate = min(max(playbackRate, 0.5), 3)
        let previous = currentSettings
        currentSettings = settings
        self.isPlaying = isPlaying

        if !settings.enabled {
            if previous.enabled { clearActiveBullets() }
            syncDisplayLinkPauseState()
            return
        }

        // Apply live visual changes immediately without waiting for new bullets
        if abs(previous.opacity - settings.opacity) > 0.005 {
            let nextOpacity = Float(min(max(settings.opacity, 0.1), 1.0))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bullet in activeBullets {
                bullet.layer.opacity = nextOpacity
            }
            CATransaction.commit()
        }

        // Purge any active bullets whose type was just disabled
        if (previous.allowScroll && !settings.allowScroll)
            || (previous.allowTop && !settings.allowTop)
            || (previous.allowBottom && !settings.allowBottom) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            activeBullets.removeAll { bullet in
                let keep: Bool
                switch bullet.type {
                case .scroll: keep = settings.allowScroll
                case .top: keep = settings.allowTop
                case .bottom: keep = settings.allowBottom
                }
                if !keep { recycle(bullet.layer) }
                return !keep
            }
            CATransaction.commit()
        }

        // Rebuild lane geometry whenever font size, spacing, display area, or region changes
        if abs(previous.fontSize - settings.fontSize) > 0.5
            || abs(previous.lineSpacing - settings.lineSpacing) > 0.5
            || abs(previous.strokeWidth - settings.strokeWidth) > 0.05
            || abs(previous.areaLimit - settings.areaLimit) > 0.01
            || previous.displayPosition != settings.displayPosition {
            rebuildLaneCapacities()
        }

        updatePlaybackPosition(playbackTime, realign: previous.timeOffset != settings.timeOffset || !previous.enabled)
        syncDisplayLinkPauseState()
    }

    private func updatePlaybackPosition(_ time: TimeInterval, realign: Bool = false) {
        guard time.isFinite else { return }
        let delta = time - lastPlaybackTime
        if realign || delta < -1.5 || delta > 2.5 { resetForSeek(to: time) }
        playbackTime = time
        lastPlaybackTime = time
    }

    public func teardown() {
        displayLink?.invalidate()
        displayLink = nil
        cancellables.removeAll()
        clearActiveBullets()
        layerPool.removeAll()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        rebuildLaneCapacities()
        // Re-center pinned bullets cleanly on rotation without implicit animation
        guard !activeBullets.isEmpty, bounds.width > 40 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bullet in activeBullets where bullet.type == .top || bullet.type == .bottom {
            let centeredX = max(8, (bounds.width - bullet.width) * 0.5)
            bullet.x = centeredX
            bullet.layer.frame.origin.x = centeredX
        }
        CATransaction.commit()
    }

    // MARK: - 120Hz iPhone / 60Hz iPad Adaptive CADisplayLink

    private func startDisplayLink() {
        displayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(stepFrame(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link
        syncDisplayLinkPauseState()
    }

    private func configureAdaptiveFrameRate(for link: CADisplayLink) {
        let screenMax = UIScreen.main.maximumFramesPerSecond
        let thermalState = ProcessInfo.processInfo.thermalState
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        // Keep danmu at 120Hz only when thermally nominal; step down to smooth 60Hz when fair/warm or low-power
        // to save GPU composition power during long video sessions.
        if screenMax >= 120 && !lowPower && thermalState == .nominal {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    @objc private func stepFrame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = frameClock.advance(to: now, rate: playbackRate)
        guard currentSettings.enabled, bounds.width > 40, bounds.height > 40 else { return }

        // Periodically adapt frame rate if thermal state or bullet activity changes
        if now - lastStatReportTime >= 0.5 {
            configureAdaptiveFrameRate(for: link)
            engine?.reportRenderStats(active: activeBullets.count, dropped: droppedCount)
            lastStatReportTime = now
        }

        if isPlaying {
            if let provider = playbackTimeProvider { updatePlaybackPosition(provider()) }
            advanceActiveBullets(dt: dt)
            drainTimelineBullets()
            if activeBullets.isEmpty { syncDisplayLinkPauseState() }
        } else if activeBullets.isEmpty {
            syncDisplayLinkPauseState()
        }
    }

    private func drainTimelineBullets() {
        guard let timeline = engine?.timelineItems, !timeline.isEmpty else { return }
        let effectiveTime = playbackTime + currentSettings.timeOffset
        // Leave time for video composition even on 120 Hz screens.
        guard timelineCursor < timeline.count, timeline[timelineCursor].time <= effectiveTime else { return }
        let deadline = CACurrentMediaTime() + 0.002
        var attempts = 0

        while timelineCursor < timeline.count {
            let item = timeline[timelineCursor]
            if item.time > effectiveTime {
                break
            }
            if attempts >= 6 || CACurrentMediaTime() >= deadline { break }
            timelineCursor += 1

            // Skip stale bullets older than 1.2s behind playhead
            if effectiveTime - item.time > 1.2 {
                continue
            }
            if DanmuParser.isBlocked(item.text, blockWords: currentSettings.blockWords) {
                continue
            }
            // Defer excess work to the next tick, including rejected lane attempts.
            attempts += 1
            spawn(item: item)
        }
    }

    private func advanceActiveBullets(dt: CFTimeInterval) {
        guard !activeBullets.isEmpty else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Reset right-edge tracker per lane before recalculating current trailing edges
        for idx in scrollSlots.indices {
            scrollSlots[idx].trailingRightEdge = -10_000
            scrollSlots[idx].speedPxPerSec = 0
        }

        // Compact in place so steady-state scrolling does not allocate an array every tick.
        activeBullets.removeAll { bullet in
            switch bullet.type {
            case .scroll:
                bullet.x -= bullet.speedPxPerSec * CGFloat(dt)
                let rightEdge = bullet.x + bullet.width
                if rightEdge < -24 {
                    recycle(bullet.layer)
                    return true
                } else {
                    bullet.layer.position.x = bullet.x + bullet.width * 0.5
                    if scrollSlots.indices.contains(bullet.laneIndex),
                       rightEdge > scrollSlots[bullet.laneIndex].trailingRightEdge {
                        scrollSlots[bullet.laneIndex].trailingRightEdge = rightEdge
                        scrollSlots[bullet.laneIndex].speedPxPerSec = bullet.speedPxPerSec
                    }
                    return false
                }

            case .top, .bottom:
                bullet.remainingPinnedLifetime -= dt
                if bullet.remainingPinnedLifetime <= 0 {
                    recycle(bullet.layer)
                    return true
                }
                return false
            }
        }
        CATransaction.commit()
    }

    @discardableResult
    private func spawn(item: DanmuItem) -> Bool {
        guard currentSettings.enabled, bounds.width > 40, bounds.height > 40 else { return false }

        // Respect bullet type filters
        switch item.type {
        case .scroll:
            guard currentSettings.allowScroll else { return false }
        case .top:
            guard currentSettings.allowTop else { return false }
        case .bottom:
            guard currentSettings.allowBottom else { return false }
        }

        if activeBullets.count >= maxActiveBullets {
            droppedCount += 1
            return false
        }

        if scrollSlots.isEmpty {
            rebuildLaneCapacities()
        }

        let fontSize = CGFloat(min(max(currentSettings.fontSize, 12), 40))
        let font = UIFont.systemFont(ofSize: fontSize, weight: currentSettings.fontWeightBold ? .bold : .medium)
        let strokePt = CGFloat(min(max(currentSettings.strokeWidth, 0), 3.0))
        let fillColor = currentSettings.allowColorful
            ? uiColor(fromHex: item.color)
            : UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)

        // Measure first. A full lane must not pay for a two-pass bitmap.
        let measured = (item.text as NSString).size(withAttributes: [.font: font])
        let pad = ceil(strokePt) + 2
        let bulletWidth = ceil(measured.width) + pad * 2
        let bulletHeight = max(ceil(font.lineHeight), ceil(measured.height)) + pad * 2
        let laneHeight = Self.laneStride(fontSize: fontSize, lineSpacing: CGFloat(currentSettings.lineSpacing), strokePt: strokePt)
        let region = DanmuTrackScheduler.verticalRegion(
            canvasHeight: bounds.height,
            areaLimit: currentSettings.areaLimit,
            position: currentSettings.displayPosition
        )

        let now = frameClock.elapsed
        let speedMultiplier = CGFloat(min(max(currentSettings.speed, 0.4), 2.2))
        // Longer comments move slightly faster so travel duration feels visually uniform
        let baseSpeed = (bounds.width * 0.145 + bulletWidth * 0.18) * speedMultiplier

        // Density dynamically modulates horizontal gap between consecutive bullets in the same lane
        let densityFactor = CGFloat(min(max(currentSettings.density, 0.2), 1.0))
        let dynamicGap = max(18, 76 - densityFactor * 52)
        let activeScheduler = DanmuTrackScheduler(minHorizontalGap: dynamicGap)

        let laneIndex: Int
        let startX: CGFloat
        let yPos: CGFloat

        switch item.type {
        case .scroll:
            let chosenLane: Int
            if let found = activeScheduler.findAvailableScrollLane(
                slots: scrollSlots,
                canvasWidth: bounds.width,
                newBulletWidth: bulletWidth,
                newSpeedPxPerSec: baseSpeed
            ) {
                chosenLane = found
            } else if !currentSettings.antiOverlap && !scrollSlots.isEmpty {
                // When anti-overlap is disabled by user, pick the lane with the leftmost trailing edge
                chosenLane = scrollSlots.enumerated().min(by: { $0.element.trailingRightEdge < $1.element.trailingRightEdge })?.offset ?? 0
            } else {
                droppedCount += 1
                return false
            }
            laneIndex = min(chosenLane, max(0, scrollSlots.count - 1))
            startX = bounds.width + 12
            yPos = region.minY + CGFloat(laneIndex) * laneHeight
            if scrollSlots.indices.contains(laneIndex) {
                scrollSlots[laneIndex].trailingRightEdge = startX + bulletWidth
                scrollSlots[laneIndex].speedPxPerSec = baseSpeed
            }

        case .top:
            guard let found = activeScheduler.findAvailablePinnedLane(slots: topSlots, now: now) else {
                droppedCount += 1
                return false
            }
            laneIndex = found
            startX = max(8, (bounds.width - bulletWidth) * 0.5)
            yPos = region.minY + CGFloat(laneIndex) * laneHeight
            topSlots[laneIndex].occupiedUntil = now + 4.2

        case .bottom:
            guard let found = activeScheduler.findAvailablePinnedLane(slots: bottomSlots, now: now) else {
                droppedCount += 1
                return false
            }
            laneIndex = found
            startX = max(8, (bounds.width - bulletWidth) * 0.5)
            yPos = max(region.minY, region.maxY - CGFloat(laneIndex + 1) * laneHeight)
            bottomSlots[laneIndex].occupiedUntil = now + 4.2
        }

        let image = Self.renderBulletBitmap(
            text: item.text, font: font, fill: fillColor, strokePt: strokePt,
            size: CGSize(width: bulletWidth, height: bulletHeight), scale: UIScreen.main.scale
        )
        let textLayer = dequeueTextLayer()

        // CRITICAL: Wrap ALL layer property & geometry mutations inside a disabled-actions transaction
        // so recycled/new layers NEVER animate implicitly from their old left-edge or (0,0) frame to startX!
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.removeAllAnimations()
        textLayer.contents = image.cgImage
        textLayer.opacity = Float(min(max(currentSettings.opacity, 0.1), 1.0))
        textLayer.contentsScale = UIScreen.main.scale
        textLayer.frame = CGRect(x: startX, y: yPos, width: bulletWidth, height: bulletHeight)
        layer.addSublayer(textLayer)
        CATransaction.commit()

        activeBullets.append(
            ActiveBullet(
                layer: textLayer,
                type: item.type,
                laneIndex: laneIndex,
                width: bulletWidth,
                speedPxPerSec: baseSpeed,
                x: startX
            )
        )
        return true
    }

    private func rebuildLaneCapacities() {
        let laneHeight = Self.laneStride(
            fontSize: CGFloat(min(max(currentSettings.fontSize, 12), 40)),
            lineSpacing: CGFloat(currentSettings.lineSpacing),
            strokePt: CGFloat(min(max(currentSettings.strokeWidth, 0), 3.0))
        )
        let region = DanmuTrackScheduler.verticalRegion(
            canvasHeight: max(bounds.height, 200),
            areaLimit: currentSettings.areaLimit,
            position: currentSettings.displayPosition
        )
        let availableHeight = max(laneHeight, region.maxY - region.minY)
        let scrollCount = max(2, Int(availableHeight / laneHeight))
        let pinnedCount = max(2, min(6, scrollCount / 2))

        if scrollSlots.count != scrollCount {
            scrollSlots = Array(repeating: DanmuTrackSlot(), count: scrollCount)
        }
        if topSlots.count != pinnedCount {
            topSlots = Array(repeating: DanmuTrackSlot(), count: pinnedCount)
            bottomSlots = Array(repeating: DanmuTrackSlot(), count: pinnedCount)
        }
    }

    private func resetForSeek(to time: TimeInterval) {
        clearActiveBullets()
        guard let timeline = engine?.timelineItems else {
            timelineCursor = 0
            return
        }
        let target = time + currentSettings.timeOffset
        // Binary search for first bullet >= target
        var low = 0
        var high = timeline.count
        while low < high {
            let mid = (low + high) / 2
            if timeline[mid].time < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        timelineCursor = low
    }

    private func clearActiveBullets() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bullet in activeBullets {
            recycle(bullet.layer)
        }
        activeBullets.removeAll()
        for idx in scrollSlots.indices { scrollSlots[idx] = DanmuTrackSlot() }
        for idx in topSlots.indices { topSlots[idx] = DanmuTrackSlot() }
        for idx in bottomSlots.indices { bottomSlots[idx] = DanmuTrackSlot() }
        CATransaction.commit()
    }

    private static let disabledLayerActions: [String: CAAction] = [
        "position": NSNull(),
        "bounds": NSNull(),
        "frame": NSNull(),
        "opacity": NSNull(),
        "contents": NSNull(),
        "string": NSNull(),
        "foregroundColor": NSNull(),
        "fontSize": NSNull(),
        "shadowOpacity": NSNull(),
        "hidden": NSNull(),
        "sublayers": NSNull(),
        "onOrderIn": NSNull(),
        "onOrderOut": NSNull()
    ]

    /// Single source of truth for vertical lane pitch, shared by lane-slot construction and bullet spawning
    /// so adjacent lanes can never overlap vertically.
    private static func laneStride(fontSize: CGFloat, lineSpacing: CGFloat, strokePt: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let pad = ceil(strokePt) + 2
        let spacing = min(max(lineSpacing, 2), 28)
        // 1.18 slack absorbs taller fallback glyphs (emoji / symbols) in the bullet bitmap height.
        return max(ceil(font.lineHeight * 1.18) + pad * 2 + spacing, 24)
    }

    /// Renders one danmu bullet to a transparent bitmap: stroke-only outline pass, then solid fill pass.
    private static func renderBulletBitmap(
        text: String,
        font: UIFont,
        fill: UIColor,
        strokePt: CGFloat,
        size: CGSize,
        scale: CGFloat
    ) -> UIImage {
        let ns = text as NSString
        let pad = ceil(strokePt) + 2
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let ctx = rendererContext.cgContext
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setMiterLimit(2)
            let origin = CGPoint(x: pad, y: pad)

            if strokePt > 0.05 {
                // Positive NSStrokeWidth = stroke only (no fill). Width is a percentage of font size;
                // half of the centred line sits outside the glyph, half is later covered by the fill pass.
                let percent = strokePt * 2.0 / max(font.pointSize, 1) * 100.0
                ns.draw(at: origin, withAttributes: [
                    .font: font,
                    .foregroundColor: UIColor.black,
                    .strokeColor: UIColor.black.withAlphaComponent(0.92),
                    .strokeWidth: NSNumber(value: Float(percent))
                ])
            } else {
                ctx.setShadow(offset: CGSize(width: 0.8, height: 1.0), blur: 2.0, color: UIColor.black.withAlphaComponent(0.8).cgColor)
            }

            ns.draw(at: origin, withAttributes: [
                .font: font,
                .foregroundColor: fill
            ])
        }
        return image
    }

    private func dequeueTextLayer() -> CALayer {
        if let reused = layerPool.popLast() {
            reused.actions = Self.disabledLayerActions
            return reused
        }
        let tl = CALayer()
        tl.actions = Self.disabledLayerActions
        tl.contentsGravity = .resize
        tl.minificationFilter = .linear
        tl.magnificationFilter = .linear
        tl.isOpaque = false
        return tl
    }

    private func recycle(_ textLayer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textLayer.removeAllAnimations()
        textLayer.removeFromSuperlayer()
        CATransaction.commit()
        if layerPool.count < 90 {
            layerPool.append(textLayer)
        }
    }

    private func uiColor(fromHex hex: String) -> UIColor {
        let cleaned = hex.replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else {
            return UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}
#endif
