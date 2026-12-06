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
            // 2. Kinematic catch-up prevention: if the new bullet is faster, ensure previous bullet exits left first
            if slot.speedPxPerSec > 0 && newSpeedPxPerSec > slot.speedPxPerSec {
                let prevRemainingDistance = max(0, slot.trailingRightEdge)
                let prevExitTime = prevRemainingDistance / slot.speedPxPerSec
                if prevExitTime > newTravelTime {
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
public struct DanmuRendererView: UIViewRepresentable {
    @ObservedObject var engine: DanmuEngine
    var currentTime: TimeInterval
    var isPlaying: Bool

    public init(engine: DanmuEngine, currentTime: TimeInterval, isPlaying: Bool) {
        self.engine = engine
        self.currentTime = currentTime
        self.isPlaying = isPlaying
    }

    public func makeUIView(context: Context) -> DanmuCanvasUIView {
        let canvas = DanmuCanvasUIView()
        canvas.backgroundColor = .clear
        canvas.isUserInteractionEnabled = false
        canvas.clipsToBounds = true
        canvas.bind(engine: engine)
        return canvas
    }

    public func updateUIView(_ uiView: DanmuCanvasUIView, context: Context) {
        uiView.updateState(
            settings: engine.settings,
            playbackTime: currentTime,
            isPlaying: isPlaying
        )
    }

    public static func dismantleUIView(_ uiView: DanmuCanvasUIView, coordinator: ()) {
        uiView.teardown()
    }
}

public final class DanmuCanvasUIView: UIView {
    private final class ActiveBullet {
        let layer: CATextLayer
        let type: DanmuType
        let laneIndex: Int
        let width: CGFloat
        let speedPxPerSec: CGFloat
        var x: CGFloat
        var remainingPinnedLifetime: TimeInterval

        init(
            layer: CATextLayer,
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
    private var cancellables: Set<AnyCancellable> = []

    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var currentSettings: DanmuSettings = .default
    private var playbackTime: TimeInterval = 0
    private var lastPlaybackTime: TimeInterval = 0
    private var isPlaying: Bool = false

    private var timelineCursor: Int = 0
    private var activeBullets: [ActiveBullet] = []
    private var layerPool: [CATextLayer] = []
    private var scrollSlots: [DanmuTrackSlot] = []
    private var topSlots: [DanmuTrackSlot] = []
    private var bottomSlots: [DanmuTrackSlot] = []
    private let scheduler = DanmuTrackScheduler(minHorizontalGap: 30)

    private var isAppInBackground: Bool = false
    private var maxActiveBullets: Int {
        let thermal = ProcessInfo.processInfo.thermalState
        if ProcessInfo.processInfo.isLowPowerModeEnabled || thermal == .serious || thermal == .critical {
            return 48
        }
        return 85
    }
    private var droppedCount = 0
    private var lastStatReportTime: CFTimeInterval = 0

    public func bind(engine: DanmuEngine) {
        self.engine = engine
        cancellables.removeAll()

        engine.realtimeBulletSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] item in
                self?.spawn(item: item)
            }
            .store(in: &cancellables)

        engine.resetCursorSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] seekTime in
                self?.resetForSeek(to: seekTime)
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
        lastFrameTimestamp = 0
        clearActiveBullets()
        layerPool.removeAll(keepingCapacity: false)
    }

    private func handleWillEnterForeground() {
        isAppInBackground = false
        lastFrameTimestamp = 0
        syncDisplayLinkPauseState()
    }

    private func syncDisplayLinkPauseState() {
        let shouldRun = !isAppInBackground && currentSettings.enabled && (isPlaying || !activeBullets.isEmpty)
        displayLink?.isPaused = !shouldRun
        if !shouldRun {
            lastFrameTimestamp = 0
        }
    }

    public func updateState(settings: DanmuSettings, playbackTime: TimeInterval, isPlaying: Bool) {
        let wasEnabled = currentSettings.enabled
        currentSettings = settings
        self.isPlaying = isPlaying

        if !settings.enabled {
            if wasEnabled { clearActiveBullets() }
            syncDisplayLinkPauseState()
            return
        }

        // Detect seek jumps (> 1.8s backward or > 2.5s forward) and realign timeline cursor cleanly
        let delta = playbackTime - lastPlaybackTime
        if delta < -1.5 || delta > 2.5 {
            resetForSeek(to: playbackTime)
        }
        self.playbackTime = playbackTime
        self.lastPlaybackTime = playbackTime
        syncDisplayLinkPauseState()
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
    }

    // MARK: - 120Hz iPhone / 60Hz iPad Adaptive CADisplayLink

    private func startDisplayLink() {
        displayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(stepFrame(_:)))
        configureAdaptiveFrameRate(for: link)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func configureAdaptiveFrameRate(for link: CADisplayLink) {
        let screenMax = UIScreen.main.maximumFramesPerSecond
        let thermalState = ProcessInfo.processInfo.thermalState
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

        // 120Hz iPhone Pro runs silky 120fps unless device is hot or Low Power Mode is active;
        // 60Hz iPad locks cleanly to 60fps with zero wasted ticks.
        if screenMax >= 120 && !lowPower && thermalState != .serious && thermalState != .critical {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    @objc private func stepFrame(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastFrameTimestamp == 0 {
            lastFrameTimestamp = now
            return
        }
        let dt = min(max(now - lastFrameTimestamp, 0), 0.05) // clamp spike to 50ms
        lastFrameTimestamp = now

        guard currentSettings.enabled, bounds.width > 40, bounds.height > 40 else { return }

        // Periodically adapt frame rate if thermal state changes
        if now - lastStatReportTime >= 1.0 {
            configureAdaptiveFrameRate(for: link)
            engine?.reportRenderStats(active: activeBullets.count, dropped: droppedCount)
            lastStatReportTime = now
        }

        if isPlaying {
            drainTimelineBullets()
            advanceActiveBullets(dt: dt, now: now)
        } else if activeBullets.isEmpty {
            syncDisplayLinkPauseState()
        }
    }

    private func drainTimelineBullets() {
        guard let timeline = engine?.timelineItems, !timeline.isEmpty else { return }
        let effectiveTime = playbackTime + currentSettings.timeOffset
        var spawnedThisFrame = 0

        while timelineCursor < timeline.count {
            let item = timeline[timelineCursor]
            if item.time > effectiveTime {
                break
            }
            timelineCursor += 1

            // Skip stale bullets older than 1.2s behind playhead
            if effectiveTime - item.time > 1.2 {
                continue
            }
            if DanmuParser.isBlocked(item.text, blockWords: currentSettings.blockWords) {
                continue
            }
            // Cap burst spawns per single frame to prevent stutter on dense anime climaxes
            if spawnedThisFrame >= 6 {
                droppedCount += 1
                continue
            }
            if spawn(item: item) {
                spawnedThisFrame += 1
            }
        }
    }

    private func advanceActiveBullets(dt: CFTimeInterval, now: CFTimeInterval) {
        guard !activeBullets.isEmpty else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Reset right-edge tracker per lane before recalculating current trailing edges
        for idx in scrollSlots.indices {
            scrollSlots[idx].trailingRightEdge = -10_000
            scrollSlots[idx].speedPxPerSec = 0
        }

        var remaining: [ActiveBullet] = []
        remaining.reserveCapacity(activeBullets.count)

        for bullet in activeBullets {
            switch bullet.type {
            case .scroll:
                bullet.x -= bullet.speedPxPerSec * CGFloat(dt)
                let rightEdge = bullet.x + bullet.width
                if rightEdge < -24 {
                    recycle(bullet.layer)
                } else {
                    bullet.layer.frame.origin.x = bullet.x
                    if scrollSlots.indices.contains(bullet.laneIndex),
                       rightEdge > scrollSlots[bullet.laneIndex].trailingRightEdge {
                        scrollSlots[bullet.laneIndex].trailingRightEdge = rightEdge
                        scrollSlots[bullet.laneIndex].speedPxPerSec = bullet.speedPxPerSec
                    }
                    remaining.append(bullet)
                }

            case .top, .bottom:
                bullet.remainingPinnedLifetime -= dt
                if bullet.remainingPinnedLifetime <= 0 {
                    recycle(bullet.layer)
                } else {
                    remaining.append(bullet)
                }
            }
        }

        activeBullets = remaining
        CATransaction.commit()
    }

    @discardableResult
    private func spawn(item: DanmuItem) -> Bool {
        guard bounds.width > 40, bounds.height > 40 else { return false }
        if activeBullets.count >= maxActiveBullets {
            droppedCount += 1
            return false
        }

        if scrollSlots.isEmpty {
            rebuildLaneCapacities()
        }

        let fontSize = CGFloat(min(max(item.fontSize ?? currentSettings.fontSize, 13), 40))
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let textSize = (item.text as NSString).size(withAttributes: [.font: font])
        let bulletWidth = ceil(textSize.width) + 10
        let bulletHeight = ceil(textSize.height) + 4
        let laneHeight = max(bulletHeight + 6, 26)
        let region = DanmuTrackScheduler.verticalRegion(
            canvasHeight: bounds.height,
            areaLimit: currentSettings.areaLimit,
            position: currentSettings.displayPosition
        )

        let now = CACurrentMediaTime()
        let speedMultiplier = CGFloat(min(max(currentSettings.speed, 0.5), 2.0))
        // Longer comments move slightly faster so travel duration feels visually uniform
        let baseSpeed = (bounds.width * 0.145 + bulletWidth * 0.18) * speedMultiplier

        let laneIndex: Int
        let startX: CGFloat
        let yPos: CGFloat

        switch item.type {
        case .scroll:
            guard let found = scheduler.findAvailableScrollLane(
                slots: scrollSlots,
                canvasWidth: bounds.width,
                newBulletWidth: bulletWidth,
                newSpeedPxPerSec: baseSpeed
            ) else {
                droppedCount += 1
                return false
            }
            laneIndex = found
            startX = bounds.width + 8
            yPos = region.minY + CGFloat(laneIndex) * laneHeight
            scrollSlots[laneIndex].trailingRightEdge = startX + bulletWidth
            scrollSlots[laneIndex].speedPxPerSec = baseSpeed

        case .top:
            guard let found = scheduler.findAvailablePinnedLane(slots: topSlots, now: now) else {
                droppedCount += 1
                return false
            }
            laneIndex = found
            startX = max(8, (bounds.width - bulletWidth) * 0.5)
            yPos = region.minY + CGFloat(laneIndex) * laneHeight
            topSlots[laneIndex].occupiedUntil = now + 4.2

        case .bottom:
            guard let found = scheduler.findAvailablePinnedLane(slots: bottomSlots, now: now) else {
                droppedCount += 1
                return false
            }
            laneIndex = found
            startX = max(8, (bounds.width - bulletWidth) * 0.5)
            yPos = max(region.minY, region.maxY - CGFloat(laneIndex + 1) * laneHeight)
            bottomSlots[laneIndex].occupiedUntil = now + 4.2
        }

        let textLayer = dequeueTextLayer()
        textLayer.string = item.text
        textLayer.font = font
        textLayer.fontSize = fontSize
        textLayer.foregroundColor = uiColor(fromHex: item.color).cgColor
        textLayer.opacity = Float(min(max(currentSettings.opacity, 0.1), 1.0))
        textLayer.contentsScale = UIScreen.main.scale
        textLayer.frame = CGRect(x: startX, y: yPos, width: bulletWidth, height: bulletHeight)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        syncDisplayLinkPauseState()
        return true
    }

    private func rebuildLaneCapacities() {
        let laneHeight = max(CGFloat(currentSettings.fontSize) + 12, 28)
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

    private func dequeueTextLayer() -> CATextLayer {
        if let reused = layerPool.popLast() {
            return reused
        }
        let tl = CATextLayer()
        tl.alignmentMode = .left
        tl.truncationMode = .none
        tl.isWrapped = false
        tl.shadowColor = UIColor.black.cgColor
        tl.shadowOpacity = 0.85
        tl.shadowRadius = 1.6
        tl.shadowOffset = CGSize(width: 0.8, height: 1.0)
        return tl
    }

    private func recycle(_ textLayer: CATextLayer) {
        textLayer.removeFromSuperlayer()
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
