#!/usr/bin/env swift
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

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

    let pad = size * 0.095
    let body = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    let radius = body.width * 0.225

    // macOS continuous squircle backdrop
    let sqPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(sqPath)
    ctx.clip()

    // Deep sapphire -> twilight obsidian gradient
    let bgColors = [
        CGColor(srgbRed: 0.14, green: 0.24, blue: 0.56, alpha: 1.0),
        CGColor(srgbRed: 0.08, green: 0.11, blue: 0.24, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])

    // Soft ambient cyan radial glow near right ledge
    let glowColors = [
        CGColor(srgbRed: 0.38, green: 0.72, blue: 1.0, alpha: 0.42),
        CGColor(srgbRed: 0.38, green: 0.72, blue: 1.0, alpha: 0.0)
    ] as CFArray
    let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: body.maxX - body.width * 0.20, y: body.midY + body.height * 0.08),
        startRadius: 0,
        endCenter: CGPoint(x: body.maxX - body.width * 0.20, y: body.midY + body.height * 0.08),
        endRadius: body.width * 0.62,
        options: []
    )

    // Back stacked glass card peeking behind main tucked card
    let card2 = CGRect(x: body.minX + body.width * 0.16, y: body.minY + body.height * 0.17, width: body.width * 0.62, height: body.height * 0.66)
    let c2Path = CGPath(roundedRect: card2, cornerWidth: body.width * 0.10, cornerHeight: body.width * 0.10, transform: nil)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12))
    ctx.addPath(c2Path)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, size * 0.006))
    ctx.addPath(c2Path)
    ctx.strokePath()

    // Foreground Liquid Glass Living Desk card tucked flush to the right edge
    let card1 = CGRect(x: body.minX + body.width * 0.32, y: body.minY + body.height * 0.12, width: body.width * 0.72, height: body.height * 0.76)
    let c1Path = CGPath(roundedRect: card1, cornerWidth: body.width * 0.11, cornerHeight: body.width * 0.11, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: -size * 0.015, height: -size * 0.015), blur: size * 0.04, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38))
    let cardGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(srgbRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.34),
            CGColor(srgbRed: 0.76, green: 0.88, blue: 1.0, alpha: 0.18)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.addPath(c1Path)
    ctx.clip()
    ctx.drawLinearGradient(cardGrad, start: CGPoint(x: card1.minX, y: card1.maxY), end: CGPoint(x: card1.maxX, y: card1.minY), options: [])
    ctx.restoreGState()

    // Specular rim on foreground glass card
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.52))
    ctx.setLineWidth(max(1.2, size * 0.009))
    ctx.addPath(c1Path)
    ctx.strokePath()

    // Crisp miniature clip rows inside the tucked glass desk
    let rowX = card1.minX + body.width * 0.09
    let rowW = body.width * 0.42
    let rowH = body.height * 0.068
    let rowYs = [0.68, 0.54, 0.40]
    for (idx, frac) in rowYs.enumerated() {
        let w = idx == 0 ? rowW : (idx == 1 ? rowW * 0.78 : rowW * 0.62)
        let r = CGRect(x: rowX, y: body.minY + body.height * frac, width: w, height: rowH)
        let p = CGPath(roundedRect: r, cornerWidth: rowH / 2, cornerHeight: rowH / 2, transform: nil)
        ctx.setFillColor(idx == 0 ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.46))
        ctx.addPath(p)
        ctx.fillPath()
    }

    // Accent glowing edge-pill handle on the right rim (Tuck Me's signature!)
    let pillW = body.width * 0.048
    let pillH = body.height * 0.30
    let pill = CGRect(x: body.maxX - pillW - body.width * 0.055, y: body.midY - pillH / 2, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pill, cornerWidth: pillW / 2, cornerHeight: pillW / 2, transform: nil)
    ctx.setFillColor(CGColor(srgbRed: 0.42, green: 0.82, blue: 1.0, alpha: 0.96))
    ctx.addPath(pillPath)
    ctx.fillPath()

    ctx.restoreGState()

    // Subtle outer glass edge stroke
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(max(1, size * 0.008))
    ctx.addPath(sqPath)
    ctx.strokePath()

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
print("Generated iconset at \(outDir)")
