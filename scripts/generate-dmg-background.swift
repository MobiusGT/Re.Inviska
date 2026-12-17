#!/usr/bin/env swift

// Renders the Re:Inviska drag-to-Applications DMG background (dark #26211B / teal #5E9A8E palette).
//
// Usage: generate-dmg-background.swift <output-dir>
//
// Writes <output-dir>/dmg-background.png (600x400 px, 72 dpi) and <output-dir>/dmg-background@2x.png
// (1200x800 px, 144 dpi). dmgbuild merges the pair into one HiDPI TIFF, so Finder stays crisp on Retina.
// Layout constants mirror `window_rect`, `icon_size`, and `icon_locations` in scripts/dmgbuild-settings.py.

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-dmg-background.swift <output-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

/// Artwork size in points (top-left origin, y grows downward like Finder icon coordinates).
let canvasSize = CGSize(width: 600, height: 400)
/// `window_rect` is the whole 600x400 window frame, so Finder's ~32 pt title bar hides the bottom strip:
/// keep all content inside the top `visibleHeight` points.
let visibleHeight: CGFloat = 368
/// Finder `icon_size` in points.
let iconSize: CGFloat = 128
/// Icon centers in points; keep in sync with `icon_locations` in dmgbuild-settings.py.
let appIconCenter = CGPoint(x: 150, y: 200)
let applicationsIconCenter = CGPoint(x: 450, y: 200)
/// Finder draws icon labels in black over picture backgrounds (even in Dark Mode), so each label sits on a
/// light plate. Center measured for `icon_size` 128 / `text_size` 13 on macOS 26+.
let labelCenterOffsetY: CGFloat = 83
let labelPlateSize = CGSize(width: 120, height: 22)

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: srgb,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255,
            CGFloat((hex >> 8) & 0xFF) / 255,
            CGFloat(hex & 0xFF) / 255,
            alpha
        ]
    )!
}

let tealHex: UInt32 = 0x5E9A8E
let backdropTop = color(0x2C261F)
let backdropBottom = color(0x1F1B16)
let primaryText = NSColor(cgColor: color(0xF3EFE9))!
let secondaryText = NSColor(cgColor: color(0xBDB5AA))!
let footnoteText = NSColor(cgColor: color(0x938A7F))!
let accentText = NSColor(cgColor: color(tealHex))!

func gradient(_ colors: [CGColor], locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: locations)!
}

func drawBackdrop(in ctx: CGContext) {
    ctx.drawLinearGradient(
        gradient([backdropTop, backdropBottom], locations: [0, 1]),
        start: .zero,
        end: CGPoint(x: 0, y: canvasSize.height),
        options: []
    )

    // Soft teal bloom behind the arrow, echoing the icon's glow.
    let bloomCenter = CGPoint(x: canvasSize.width / 2, y: appIconCenter.y)
    ctx.drawRadialGradient(
        gradient([color(tealHex, alpha: 0.16), color(tealHex, alpha: 0)], locations: [0, 1]),
        startCenter: bloomCenter,
        startRadius: 0,
        endCenter: bloomCenter,
        endRadius: 250,
        options: []
    )

    // Gentle vignette keeps the edges calm under Finder's window chrome.
    let center = CGPoint(x: canvasSize.width / 2, y: visibleHeight / 2)
    ctx.drawRadialGradient(
        gradient([color(0x000000, alpha: 0), color(0x000000, alpha: 0.28)], locations: [0, 1]),
        startCenter: center,
        startRadius: 220,
        endCenter: center,
        endRadius: 430,
        options: [.drawsAfterEndLocation]
    )
}

/// Faint halo that seats each Finder icon on the background.
func drawIconWell(in ctx: CGContext, at center: CGPoint) {
    ctx.drawRadialGradient(
        gradient([color(0xFFFFFF, alpha: 0.07), color(0xFFFFFF, alpha: 0)], locations: [0, 1]),
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: iconSize * 0.72,
        options: []
    )
}

/// Light rounded plate under a Finder icon label, so Finder's black label text stays legible.
func drawLabelPlate(in ctx: CGContext, under iconCenter: CGPoint) {
    let rect = CGRect(
        x: iconCenter.x - labelPlateSize.width / 2,
        y: iconCenter.y + labelCenterOffsetY - labelPlateSize.height / 2,
        width: labelPlateSize.width,
        height: labelPlateSize.height
    )
    let radius = labelPlateSize.height / 2
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 6, color: color(0x000000, alpha: 0.35))
    ctx.setFillColor(color(0xE9E4DC))
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()
}

/// Teal arrow from the app slot to the Applications slot: a shaft that fades in, then a rounded chevron head.
func drawArrow(in ctx: CGContext) {
    let y = appIconCenter.y
    let gap: CGFloat = 26
    let startX = appIconCenter.x + iconSize / 2 + gap
    let tipX = applicationsIconCenter.x - iconSize / 2 - gap
    let lineWidth: CGFloat = 4
    let headLength: CGFloat = 15
    let headHalfHeight: CGFloat = 14

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 10, color: color(tealHex, alpha: 0.55))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    ctx.saveGState()
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: startX, y: y))
    ctx.addLine(to: CGPoint(x: tipX - lineWidth / 2, y: y))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(tealHex, alpha: 0.2), color(tealHex, alpha: 1)], locations: [0, 0.85]),
        start: CGPoint(x: startX, y: y),
        end: CGPoint(x: tipX, y: y),
        options: [.drawsAfterEndLocation]
    )
    ctx.restoreGState()

    ctx.setStrokeColor(color(tealHex))
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: tipX - headLength, y: y - headHalfHeight))
    ctx.addLine(to: CGPoint(x: tipX, y: y))
    ctx.addLine(to: CGPoint(x: tipX - headLength, y: y + headHalfHeight))
    ctx.strokePath()

    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

/// Draws `text` horizontally centered on the canvas with its line box centered on `centerY`.
func drawCentered(_ text: NSAttributedString, centerY: CGFloat) {
    let size = text.size()
    text.draw(at: CGPoint(x: (canvasSize.width - size.width) / 2, y: centerY - size.height / 2))
}

func drawText() {
    let headlineFont = NSFont.systemFont(ofSize: 24, weight: .bold)
    let headline = NSMutableAttributedString(
        string: "Install ",
        attributes: [.font: headlineFont, .foregroundColor: primaryText]
    )
    headline.append(NSAttributedString(
        string: "Re:Inviska",
        attributes: [.font: headlineFont, .foregroundColor: accentText]
    ))
    drawCentered(headline, centerY: 58)

    let bodyFont = NSFont.systemFont(ofSize: 14, weight: .regular)
    let emphasisFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    let instruction = NSMutableAttributedString()
    for (fragment, emphasized) in [
        ("Drag ", false), ("Re.Inviska.app", true), (" into the ", false), ("Applications", true), (" folder", false)
    ] {
        instruction.append(NSAttributedString(
            string: fragment,
            attributes: [
                .font: emphasized ? emphasisFont : bodyFont,
                .foregroundColor: emphasized ? primaryText : secondaryText
            ]
        ))
    }
    drawCentered(instruction, centerY: 88)

    let footnote = NSAttributedString(
        string: "First launch blocked? System Settings \u{2192} Privacy & Security \u{2192} Open Anyway",
        attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: footnoteText]
    )
    drawCentered(footnote, centerY: 344)
}

func renderBackground(scale: CGFloat) -> CGImage? {
    let pixelWidth = Int(canvasSize.width * scale)
    let pixelHeight = Int(canvasSize.height * scale)
    guard let ctx = CGContext(
        data: nil,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: pixelWidth * 4,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        return nil
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Top-left origin in points, matching Finder's icon coordinate space.
    ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
    ctx.scaleBy(x: scale, y: -scale)

    drawBackdrop(in: ctx)
    drawIconWell(in: ctx, at: appIconCenter)
    drawIconWell(in: ctx, at: applicationsIconCenter)
    drawLabelPlate(in: ctx, under: appIconCenter)
    drawLabelPlate(in: ctx, under: applicationsIconCenter)
    drawArrow(in: ctx)

    let previousContext = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    drawText()
    NSGraphicsContext.current = previousContext

    return ctx.makeImage()
}

func pngData(for image: CGImage) -> Data? {
    let rep = NSBitmapImageRep(cgImage: image)
    // Point size fixes the DPI: 72 for 1x, 144 for 2x.
    rep.size = NSSize(width: canvasSize.width, height: canvasSize.height)
    return rep.representation(using: .png, properties: [:])
}

do {
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    for (name, scale) in [("dmg-background.png", CGFloat(1)), ("dmg-background@2x.png", CGFloat(2))] {
        guard let image = renderBackground(scale: scale), let data = pngData(for: image) else {
            fputs("Failed to render \(name)\n", stderr)
            exit(1)
        }
        try data.write(to: outputDir.appendingPathComponent(name), options: .atomic)
    }
} catch {
    fputs("Failed to write DMG background: \(error)\n", stderr)
    exit(1)
}
