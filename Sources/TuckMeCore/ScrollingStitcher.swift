#if os(macOS)
import Foundation
import AppKit
import CoreGraphics

// MARK: - 2D Normalized Grayscale Correlation Vertical Stitcher (Sticky-Header/Footer Immune!)

public final class LiveVerticalStitcher: @unchecked Sendable {
    public struct StepResult: @unchecked Sendable {
        public let didAppend: Bool
        public let count: Int
        public let totalHeight: Int
        public let preview: NSImage?
        public let reachedCap: Bool
        public let shiftPx: Int
    }

    private struct Slice {
        let image: CGImage
        let cropTopPx: Int
        let cropBottomPx: Int
    }

    private struct GrayBand {
        let width: Int
        let height: Int
        let pixels: [UInt8]
    }

    private var slices: [Slice] = []
    private var lastFrame: CGImage?
    private var lastGray: GrayBand?
    public private(set) var detectedStickyTopPx: Int = 0
    public private(set) var detectedStickyBottomPx: Int = 0
    private var detectedStickyTopGray: Int = 0
    private var detectedStickyBottomGray: Int = 0
    private var accumulatedHeight: Int = 0
    private let maxTotalHeightPx: Int
    private var lastPreviewBuildTime: TimeInterval = 0

    public var segmentCount: Int { slices.count }
    public var totalHeightPx: Int { accumulatedHeight }

    public init(maxTotalHeightPx: Int = 16_000) {
        self.maxTotalHeightPx = maxTotalHeightPx
    }

    public func addFirstFrame(_ cg: CGImage) -> StepResult {
        slices = [Slice(image: cg, cropTopPx: 0, cropBottomPx: 0)]
        lastFrame = cg
        lastGray = downsampleGray(cg)
        accumulatedHeight = cg.height
        return StepResult(didAppend: true, count: 1, totalHeight: accumulatedHeight, preview: makeMiniPreview(), reachedCap: false, shiftPx: cg.height)
    }

    public func tryAppend(_ cg: CGImage, buildPreview: Bool = true) -> StepResult {
        guard let prevGray = lastGray, let prevCG = lastFrame, cg.width == prevCG.width, cg.height == prevCG.height else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }
        if accumulatedHeight >= maxTotalHeightPx {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: true, shiftPx: 0)
        }

        let curGray = downsampleGray(cg)
        let h = prevGray.height
        let w = prevGray.width
        guard h >= 40, w >= 16 else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        // 1. Stationary check across middle 60%
        let overallDiff = bandMAD(a: prevGray, yA: h / 5, b: curGray, yB: h / 5, rows: h * 3 / 5)
        if overallDiff < 2.2 {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        // 2. Detect sticky header & sticky footer (rows staying identical at top/bottom while middle scrolls!)
        var topStatic = 0
        let maxStickyTop = h / 4
        while topStatic < maxStickyTop && rowMAD(a: prevGray, yA: topStatic, b: curGray, yB: topStatic) < 2.6 {
            topStatic += 1
        }
        var bottomStatic = 0
        let maxStickyBot = h / 4
        while bottomStatic < maxStickyBot && rowMAD(a: prevGray, yA: h - 1 - bottomStatic, b: curGray, yB: h - 1 - bottomStatic) < 2.6 {
            bottomStatic += 1
        }
        if topStatic > 8 { detectedStickyTopGray = max(detectedStickyTopGray, min(topStatic + 2, maxStickyTop)) }
        if bottomStatic > 8 { detectedStickyBottomGray = max(detectedStickyBottomGray, min(bottomStatic + 2, maxStickyBot)) }

        let activeTop = detectedStickyTopGray
        let activeBottom = h - detectedStickyBottomGray
        let activeHeight = activeBottom - activeTop
        guard activeHeight >= 44 else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        // 3. Pick a high-variance 24-row anchor strip inside prevGray's moving band
        let stripH = min(28, max(16, activeHeight / 6))
        let preferredAnchor = activeBottom - stripH - max(6, activeHeight / 10)
        var anchorY = preferredAnchor
        var bestVar = rowRangeVariance(prevGray, startY: anchorY, rows: stripH)
        if bestVar < 12.0 {
            for candidate in stride(from: preferredAnchor, through: activeTop + 12, by: -12) {
                let v = rowRangeVariance(prevGray, startY: candidate, rows: stripH)
                if v > bestVar {
                    bestVar = v
                    anchorY = candidate
                    if v >= 24.0 { break }
                }
            }
        }

        // 4. Coarse-to-fine 2D grayscale band matching (scroll down -> content shifts UP: yCur < anchorY)
        let minShift = max(4, activeHeight / 28)
        let maxShift = activeHeight - stripH - 4
        guard maxShift > minShift else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        var bestShift = -1
        var bestErr = Double.greatestFiniteMagnitude
        for shift in stride(from: minShift, through: maxShift, by: 2) {
            let yCur = anchorY - shift
            guard yCur >= activeTop else { break }
            let err = bandMAD(a: prevGray, yA: anchorY, b: curGray, yB: yCur, rows: stripH)
            if err < bestErr {
                bestErr = err
                bestShift = shift
            }
        }
        if bestShift >= minShift {
            let lo = max(minShift, bestShift - 2)
            let hi = min(maxShift, bestShift + 2)
            for shift in lo...hi {
                let yCur = anchorY - shift
                guard yCur >= activeTop else { continue }
                let err = bandMAD(a: prevGray, yA: anchorY, b: curGray, yB: yCur, rows: stripH)
                if err < bestErr {
                    bestErr = err
                    bestShift = shift
                }
            }
        }

        guard bestShift >= minShift, bestErr < 13.5 else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        let scaleY = Double(cg.height) / Double(h)
        let shiftPx = Int(round(Double(bestShift) * scaleY))
        let stickyBotPx = Int(round(Double(detectedStickyBottomGray) * scaleY))
        detectedStickyTopPx = Int(round(Double(detectedStickyTopGray) * scaleY))
        detectedStickyBottomPx = stickyBotPx

        guard shiftPx >= 8 else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        // Clip sticky footer off previous slice so only the final frame keeps any sticky footer
        if stickyBotPx > 0, var prevSlice = slices.popLast() {
            let prevDelta = stickyBotPx - prevSlice.cropBottomPx
            prevSlice = Slice(image: prevSlice.image, cropTopPx: prevSlice.cropTopPx, cropBottomPx: stickyBotPx)
            slices.append(prevSlice)
            accumulatedHeight -= max(0, prevDelta)
        }

        let newSliceTop = max(0, cg.height - stickyBotPx - shiftPx)
        let addedH = max(0, cg.height - newSliceTop)
        guard addedH >= 8 else {
            return StepResult(didAppend: false, count: slices.count, totalHeight: accumulatedHeight, preview: nil, reachedCap: false, shiftPx: 0)
        }

        slices.append(Slice(image: cg, cropTopPx: newSliceTop, cropBottomPx: 0))
        accumulatedHeight += addedH
        lastFrame = cg
        lastGray = curGray

        var preview: NSImage?
        if buildPreview {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastPreviewBuildTime > 0.22 {
                lastPreviewBuildTime = now
                preview = makeMiniPreview()
            }
        }

        return StepResult(
            didAppend: true,
            count: slices.count,
            totalHeight: accumulatedHeight,
            preview: preview,
            reachedCap: accumulatedHeight >= maxTotalHeightPx,
            shiftPx: shiftPx
        )
    }

    public func renderFinalImage() -> CGImage? {
        guard let first = slices.first else { return nil }
        if slices.count == 1 { return first.image }

        let w = first.image.width
        let totalH = slices.reduce(0) { acc, s in
            acc + max(0, s.image.height - s.cropTopPx - s.cropBottomPx)
        }
        guard totalH > 0 else { return first.image }

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: totalH, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return first.image }

        var cursorY = totalH
        for s in slices {
            let drawH = s.image.height - s.cropTopPx - s.cropBottomPx
            guard drawH > 0 else { continue }
            cursorY -= drawH
            let cropRect = CGRect(x: 0, y: s.cropTopPx, width: w, height: drawH)
            if let sub = s.image.cropping(to: cropRect) {
                ctx.draw(sub, in: CGRect(x: 0, y: cursorY, width: w, height: drawH))
            }
        }
        return ctx.makeImage()
    }

    private func makeMiniPreview() -> NSImage? {
        guard let first = slices.first else { return nil }
        let targetW = 216
        let aspectScale = Double(targetW) / Double(max(1, first.image.width))
        let totalSrcH = slices.reduce(0) { $0 + max(0, $1.image.height - $1.cropTopPx - $1.cropBottomPx) }
        let targetH = min(960, max(40, Int(round(Double(totalSrcH) * aspectScale))))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: targetW, height: targetH, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium

        let drawScale = Double(targetH) / Double(max(1, totalSrcH))
        var cursorY = Double(targetH)
        for s in slices {
            let srcH = s.image.height - s.cropTopPx - s.cropBottomPx
            guard srcH > 0 else { continue }
            let dh = Double(srcH) * drawScale
            cursorY -= dh
            let cropRect = CGRect(x: 0, y: s.cropTopPx, width: s.image.width, height: srcH)
            if let sub = s.image.cropping(to: cropRect) {
                ctx.draw(sub, in: CGRect(x: 0, y: cursorY, width: Double(targetW), height: dh))
            }
        }
        guard let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: targetW, height: targetH))
    }

    private func downsampleGray(_ cg: CGImage) -> GrayBand {
        let cropX = Int(Double(cg.width) * 0.14)
        let cropW = max(16, Int(Double(cg.width) * 0.72))
        let src = cg.cropping(to: CGRect(x: cropX, y: 0, width: cropW, height: cg.height)) ?? cg

        let dstW = min(144, max(32, cropW / 3))
        let dstH = min(420, max(48, cg.height / 2))
        var pixels = [UInt8](repeating: 0, count: dstW * dstH)
        let cs = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { ptr in
            if let ctx = CGContext(
                data: ptr.baseAddress, width: dstW, height: dstH,
                bitsPerComponent: 8, bytesPerRow: dstW,
                space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .low
                ctx.draw(src, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
            }
        }
        return GrayBand(width: dstW, height: dstH, pixels: pixels)
    }

    private func rowMAD(a: GrayBand, yA: Int, b: GrayBand, yB: Int) -> Double {
        let w = a.width
        let offA = yA * w
        let offB = yB * w
        var sum = 0
        for x in 0..<w {
            sum += abs(Int(a.pixels[offA + x]) - Int(b.pixels[offB + x]))
        }
        return Double(sum) / Double(w)
    }

    private func bandMAD(a: GrayBand, yA: Int, b: GrayBand, yB: Int, rows: Int) -> Double {
        let w = a.width
        var sum = 0
        var count = 0
        for dy in 0..<rows {
            let offA = (yA + dy) * w
            let offB = (yB + dy) * w
            var x = 0
            while x < w {
                sum += abs(Int(a.pixels[offA + x]) - Int(b.pixels[offB + x]))
                count += 1
                x += 2
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 255.0
    }

    private func rowRangeVariance(_ g: GrayBand, startY: Int, rows: Int) -> Double {
        let w = g.width
        var sum = 0
        var sumSq = 0
        var n = 0
        for dy in stride(from: 0, to: rows, by: 2) {
            let off = (startY + dy) * w
            for x in stride(from: 0, to: w, by: 4) {
                let v = Int(g.pixels[off + x])
                sum += v
                sumSq += v * v
                n += 1
            }
        }
        guard n > 1 else { return 0 }
        let mean = Double(sum) / Double(n)
        return sqrt(max(0, Double(sumSq) / Double(n) - mean * mean))
    }
}
#endif
