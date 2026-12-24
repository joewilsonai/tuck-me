#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreImage

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let repoDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let masterURL = repoDir.appendingPathComponent("Packaging/AppIconMaster.jpg")

guard let masterNS = NSImage(contentsOf: masterURL),
      let masterCG = masterNS.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("error: missing icon master at \(masterURL.path)\n", stderr)
    exit(1)
}

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// Subtle optical crispness & highlight pop on the master via CoreImage
let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
let baseCI = CIImage(cgImage: masterCG)
let enhancedCI = baseCI
    .applyingFilter("CIColorControls", parameters: [
        kCIInputSaturationKey: 1.12,
        kCIInputContrastKey: 1.06,
        kCIInputBrightnessKey: 0.015
    ])
let enhancedCG = ciCtx.createCGImage(enhancedCI, from: baseCI.extent) ?? masterCG

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Apple HIG macOS icon squircle geometry (100/1024 safe margin = 9.765%)
    let pad = size * 0.09765
    let body = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    let radius = body.width * 0.2237
    let sqPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Authentic macOS Dock drop shadow (scaled cleanly, omitted on 16px micro icon)
    if px >= 32 {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.022),
            blur: size * 0.038,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.44)
        )
        ctx.addPath(sqPath)
        ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.05, blue: 0.11, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to macOS squircle and draw zoomed slightly (+4%) so subject fills generously at small sizes
    ctx.saveGState()
    ctx.addPath(sqPath)
    ctx.clip()
    let zoom: CGFloat = 1.04
    let drawW = body.width * zoom
    let drawH = body.height * zoom
    let drawRect = CGRect(
        x: body.midX - drawW / 2,
        y: body.midY - drawH / 2,
        width: drawW,
        height: drawH
    )
    ctx.draw(enhancedCG, in: drawRect)

    // Subtle top specular Liquid Glass sheen inside the rim
    let sheenGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(srgbRed: 0.85, green: 0.94, blue: 1.0, alpha: 0.14),
            CGColor(srgbRed: 0.85, green: 0.94, blue: 1.0, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: body.midX, y: body.maxY),
        end: CGPoint(x: body.midX, y: body.maxY - body.height * 0.24),
        options: []
    )
    ctx.restoreGState()

    // Crisp outer Liquid Glass rim bevel
    ctx.saveGState()
    ctx.addPath(sqPath)
    ctx.setStrokeColor(CGColor(srgbRed: 0.78, green: 0.90, blue: 1.0, alpha: px >= 64 ? 0.30 : 0.22))
    ctx.setLineWidth(max(0.9, size * 0.0085))
    ctx.strokePath()
    ctx.restoreGState()

    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in specs {
    let data = renderIcon(px: px)
    try! data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}
print("Generated Visor Anti-Clippy Liquid Glass iconset at \(outDir)")
