import SwiftUI
import AppKit
import CoreImage
import TuckMeCore

// MARK: - Inline Screenshot Markup / Redact / Crop Studio

enum MarkupTool: String, CaseIterable, Identifiable {
    case arrow = "Arrow"
    case rect = "Box"
    case redact = "Redact"
    case crop = "Crop"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .redact: return "eye.slash"
        case .crop: return "crop"
        }
    }
}

struct MarkupAnnotation: Identifiable, Equatable {
    let id = UUID()
    var tool: MarkupTool
    var start: CGPoint // normalized 0..1 in image space
    var end: CGPoint
    var colorHex: String
    var lineWidth: CGFloat
}

@MainActor
final class MarkupWindowController {
    static let shared = MarkupWindowController()
    private var panel: NSPanel?

    func open(for item: ClipItem) {
        guard let url = item.imageURL, let nsImage = NSImage(contentsOf: url) else { return }
        panel?.close()

        let winSize = NSSize(width: 780, height: 600)
        let screen = EdgePanelController.shared.activeScreen()
        let origin = NSPoint(
            x: screen.visibleFrame.midX - winSize.width / 2,
            y: screen.visibleFrame.midY - winSize.height / 2
        )

        let p = NSPanel(
            contentRect: NSRect(origin: origin, size: winSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.title = "Markup — \(item.title)"
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: winSize))
        glass.cornerRadius = 18
        glass.style = .regular

        let root = MarkupStudioView(item: item, sourceImage: nsImage) { [weak p] in
            p?.close()
        }
        let host = NSHostingView(rootView: root)
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        p.contentView = glass

        panel = p
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct MarkupStudioView: View {
    let item: ClipItem
    let sourceImage: NSImage
    let onClose: () -> Void

    @State private var tool: MarkupTool = .arrow
    @State private var colorHex: String = "#FF3B30"
    @State private var lineWidth: CGFloat = 4.0
    @State private var annotations: [MarkupAnnotation] = []
    @State private var activeDraft: MarkupAnnotation?
    @State private var cropRect: CGRect? // normalized 0..1

    private let palette = ["#FF3B30", "#FF9500", "#34C759", "#007AFF", "#FFFFFF", "#111111"]

    var body: some View {
        VStack(spacing: 0) {
            // Top Liquid Glass Toolbar
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ForEach(MarkupTool.allCases) { t in
                        Button {
                            tool = t
                        } label: {
                            Label(t.rawValue, systemImage: t.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(tool == t ? Color.accentColor.opacity(0.25) : Color.clear)
                        )
                        .foregroundStyle(tool == t ? Color.accentColor : .primary)
                    }
                }
                .padding(3)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Divider().frame(height: 18)

                HStack(spacing: 6) {
                    ForEach(palette, id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(colorHex == hex ? 0.9 : 0.2), lineWidth: colorHex == hex ? 2 : 1)
                                    .padding(-2)
                            )
                            .onTapGesture { colorHex = hex }
                    }
                }

                Spacer()

                Button {
                    if !annotations.isEmpty { annotations.removeLast() }
                    else if cropRect != nil { cropRect = nil }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(annotations.isEmpty && cropRect == nil)
                .keyboardShortcut("z", modifiers: .command)

                Button("Reset") {
                    annotations.removeAll()
                    cropRect = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(annotations.isEmpty && cropRect == nil)

                Button("Save & Copy") {
                    saveAndCopy()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider().opacity(0.25)

            // Interactive Canvas
            GeometryReader { geo in
                let imgSize = sourceImage.size
                let fit = fittedRect(imageSize: imgSize, in: geo.size.inset(by: 24))
                ZStack {
                    Image(nsImage: sourceImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: fit.width, height: fit.height)
                        .position(x: fit.midX, y: fit.midY)
                        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)

                    // Render annotations + draft
                    Canvas { ctx, _ in
                        let all = annotations + (activeDraft.map { [$0] } ?? [])
                        for ann in all {
                            drawAnnotation(ann, in: fit, ctx: &ctx)
                        }
                        if let crop = cropRect {
                            let r = denormalize(crop, in: fit)
                            var dim = Path(fit)
                            dim.addRect(r)
                            ctx.fill(dim, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
                            ctx.stroke(Path(r), with: .color(.white), lineWidth: 2)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { val in
                            let s = normalize(val.startLocation, in: fit)
                            let e = normalize(val.location, in: fit)
                            if tool == .crop {
                                cropRect = CGRect(
                                    x: min(s.x, e.x), y: min(s.y, e.y),
                                    width: abs(e.x - s.x), height: abs(e.y - s.y)
                                )
                            } else {
                                activeDraft = MarkupAnnotation(tool: tool, start: s, end: e, colorHex: colorHex, lineWidth: lineWidth)
                            }
                        }
                        .onEnded { _ in
                            if let d = activeDraft {
                                annotations.append(d)
                                activeDraft = nil
                            }
                        }
                )
            }
        }
    }

    private func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2 + 12, y: (container.height - h) / 2 + 12, width: w, height: h)
    }

    private func normalize(_ pt: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(0, (pt.x - rect.minX) / max(1, rect.width)), 1),
            y: min(max(0, (pt.y - rect.minY) / max(1, rect.height)), 1)
        )
    }

    private func denormalize(_ r: CGRect, in fit: CGRect) -> CGRect {
        CGRect(
            x: fit.minX + r.minX * fit.width,
            y: fit.minY + r.minY * fit.height,
            width: r.width * fit.width,
            height: r.height * fit.height
        )
    }

    private func drawAnnotation(_ ann: MarkupAnnotation, in fit: CGRect, ctx: inout GraphicsContext) {
        let p1 = CGPoint(x: fit.minX + ann.start.x * fit.width, y: fit.minY + ann.start.y * fit.height)
        let p2 = CGPoint(x: fit.minX + ann.end.x * fit.width, y: fit.minY + ann.end.y * fit.height)
        let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))

        switch ann.tool {
        case .rect:
            ctx.stroke(Path(roundedRect: r, cornerRadius: 5), with: .color(Color(hex: ann.colorHex)), lineWidth: ann.lineWidth)
        case .redact:
            // Visual checkered privacy block preview (baked as genuine CoreImage pixelation on export!)
            ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(.black.opacity(0.75)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 4), with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        case .arrow:
            var path = Path()
            path.move(to: p1)
            path.addLine(to: p2)
            let angle = atan2(p2.y - p1.y, p2.x - p1.x)
            let headLen: CGFloat = 15 + ann.lineWidth
            let a1 = CGPoint(x: p2.x - headLen * cos(angle - .pi / 6), y: p2.y - headLen * sin(angle - .pi / 6))
            let a2 = CGPoint(x: p2.x - headLen * cos(angle + .pi / 6), y: p2.y - headLen * sin(angle + .pi / 6))
            path.move(to: p2); path.addLine(to: a1)
            path.move(to: p2); path.addLine(to: a2)
            ctx.stroke(path, with: .color(Color(hex: ann.colorHex)), style: StrokeStyle(lineWidth: ann.lineWidth, lineCap: .round, lineJoin: .round))
        case .crop:
            break
        }
    }

    private func saveAndCopy() {
        guard let cgSource = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let w = cgSource.width
        let h = cgSource.height

        // Apply irreversible CoreImage CIPixellate for any Redact boxes first!
        var baseCI = CIImage(cgImage: cgSource)
        let ciCtx = CIContext(options: nil)
        let redacts = annotations.filter { $0.tool == .redact }
        if !redacts.isEmpty {
            let pix = baseCI.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(14.0, Double(w) / 55.0)])
            for ann in redacts {
                let rx = min(ann.start.x, ann.end.x) * CGFloat(w)
                let ryTop = min(ann.start.y, ann.end.y) * CGFloat(h)
                let rw = abs(ann.end.x - ann.start.x) * CGFloat(w)
                let rh = abs(ann.end.y - ann.start.y) * CGFloat(h)
                // CIImage origin is bottom-left
                let ciRect = CGRect(x: rx, y: CGFloat(h) - ryTop - rh, width: rw, height: rh)
                let patch = pix.cropped(to: ciRect)
                baseCI = patch.composited(over: baseCI)
            }
        }
        guard let redactedCG = ciCtx.createCGImage(baseCI, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return }

        // Draw vector arrows & boxes in full Retina resolution
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(redactedCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        let scaleFactor = max(1.0, CGFloat(w) / 700.0)
        for ann in annotations where ann.tool == .arrow || ann.tool == .rect {
            let p1 = CGPoint(x: ann.start.x * CGFloat(w), y: (1 - ann.start.y) * CGFloat(h))
            let p2 = CGPoint(x: ann.end.x * CGFloat(w), y: (1 - ann.end.y) * CGFloat(h))
            let color = (NSColor(hexString: ann.colorHex) ?? .systemRed).cgColor
            ctx.setStrokeColor(color)
            ctx.setLineWidth(ann.lineWidth * scaleFactor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            if ann.tool == .rect {
                let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * scaleFactor, cornerHeight: 6 * scaleFactor, transform: nil))
                ctx.strokePath()
            } else if ann.tool == .arrow {
                ctx.move(to: p1); ctx.addLine(to: p2)
                let angle = atan2(p2.y - p1.y, p2.x - p1.x)
                let head = (16 + ann.lineWidth) * scaleFactor
                ctx.move(to: p2)
                ctx.addLine(to: CGPoint(x: p2.x - head * cos(angle - .pi / 6), y: p2.y - head * sin(angle - .pi / 6)))
                ctx.move(to: p2)
                ctx.addLine(to: CGPoint(x: p2.x - head * cos(angle + .pi / 6), y: p2.y - head * sin(angle + .pi / 6)))
                ctx.strokePath()
            }
        }

        guard var finalCG = ctx.makeImage() else { return }
        if let crop = cropRect, crop.width > 0.03, crop.height > 0.03 {
            let pixelCrop = CGRect(
                x: crop.minX * CGFloat(w),
                y: crop.minY * CGFloat(h),
                width: crop.width * CGFloat(w),
                height: crop.height * CGFloat(h)
            )
            if let cropped = finalCG.cropping(to: pixelCrop) {
                finalCG = cropped
            }
        }

        let rep = NSBitmapImageRep(cgImage: finalCG)
        if let png = rep.representation(using: .png, properties: [:]) {
            ClipStore.shared.replaceImage(id: item.id, pngData: png)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(png, forType: .png)
            ClipboardWatcher.shared.markSelfChangeCount(pb.changeCount)
            ClipStore.shared.flashStatus("Markup saved & copied")
        }
        onClose()
    }
}

private extension CGSize {
    func inset(by margin: CGFloat) -> CGSize {
        CGSize(width: max(0, width - margin), height: max(0, height - margin))
    }
}
