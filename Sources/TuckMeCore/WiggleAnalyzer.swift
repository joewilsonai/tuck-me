import Foundation
import CoreGraphics

// MARK: - Deterministic Horizontal Shake / Wiggle Gesture Analyzer

public final class WiggleAnalyzer {
    public struct Sample: Sendable {
        public let x: CGFloat
        public let y: CGFloat
        public let timestamp: TimeInterval
        public let isDragging: Bool

        public init(x: CGFloat, y: CGFloat, timestamp: TimeInterval, isDragging: Bool) {
            self.x = x
            self.y = y
            self.timestamp = timestamp
            self.isDragging = isDragging
        }
    }

    private var samples: [Sample] = []
    private var lastTriggerTime: TimeInterval = -100
    public var cooldown: TimeInterval = 1.35
    public var windowSeconds: TimeInterval = 0.48

    public init() {}

    public func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    /// Feeds a pointer sample and returns `true` only when a deliberate horizontal wiggle is detected.
    public func ingest(_ sample: Sample, sensitivity: Double) -> Bool {
        guard sample.timestamp - lastTriggerTime > cooldown else { return false }

        samples.append(sample)
        let cutoff = sample.timestamp - windowSeconds
        if let firstValid = samples.firstIndex(where: { $0.timestamp >= cutoff }), firstValid > 0 {
            samples.removeFirst(firstValid)
        }
        guard samples.count >= 6 else { return false }

        let clampedSens = min(max(0.0, sensitivity), 1.0)
        let minStroke: CGFloat = 46.0 - CGFloat(clampedSens) * 20.0 // 26pt..46pt
        let requiredReversals = 3

        var reversals = 0
        var lastDir = 0
        var pivotX = samples[0].x
        var totalX: CGFloat = 0
        var totalY: CGFloat = 0

        for i in 1..<samples.count {
            let dx = samples[i].x - samples[i - 1].x
            let dy = samples[i].y - samples[i - 1].y
            totalX += abs(dx)
            totalY += abs(dy)

            let deltaFromPivot = samples[i].x - pivotX
            if abs(deltaFromPivot) >= minStroke {
                let dir = deltaFromPivot > 0 ? 1 : -1
                if lastDir != 0 && dir != lastDir {
                    reversals += 1
                }
                lastDir = dir
                pivotX = samples[i].x
            }
        }

        guard reversals >= requiredReversals,
              totalX > minStroke * 3.2,
              totalX > totalY * 1.45 else {
            return false
        }

        lastTriggerTime = sample.timestamp
        samples.removeAll(keepingCapacity: true)
        return true
    }
}
