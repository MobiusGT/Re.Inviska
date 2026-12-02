#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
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

// Exact vector contours of the "Re" typography (outer + inner counter loops for R and e)
private let reContours: [[(Double, Double)]] = [
    // R outer contour
    [
        (57.3, 153.9), (55.4, 156.0), (57.8, 158.7), (70.8, 159.8), (75.2, 162.3), (81.7, 163.9),
        (95.0, 173.4), (96.0, 179.6), (99.1, 184.3), (99.7, 193.9), (102.8, 203.0), (102.8, 445.0),
        (99.6, 457.0), (99.2, 477.9), (96.4, 482.0), (96.0, 492.6), (101.0, 493.7), (158.0, 493.5),
        (161.2, 492.7), (163.2, 490.8), (163.1, 488.4), (159.8, 484.8), (158.1, 478.5), (157.7, 462.0),
        (155.4, 454.0), (155.2, 349.0), (155.9, 346.4), (158.9, 345.0), (183.5, 346.0), (190.5, 349.0),
        (192.6, 350.9), (198.4, 352.1), (201.7, 354.8), (206.7, 356.8), (208.7, 360.8), (217.3, 368.2),
        (219.3, 371.3), (222.7, 373.7), (224.5, 377.0), (233.2, 384.3), (235.6, 387.9), (238.7, 389.7),
        (240.3, 395.2), (247.1, 400.3), (255.9, 414.6), (258.4, 416.2), (268.0, 430.5), (271.0, 432.4),
        (272.0, 437.5), (280.2, 448.3), (284.1, 455.4), (287.1, 458.3), (288.0, 462.6), (294.3, 469.2),
        (296.0, 473.5), (302.2, 480.3), (304.9, 485.7), (307.1, 487.3), (308.3, 492.3), (311.0, 493.3),
        (371.0, 493.5), (381.8, 493.1), (383.1, 491.8), (378.3, 485.2), (374.5, 483.0), (372.5, 480.1),
        (369.1, 478.4), (366.8, 473.7), (359.0, 466.5), (341.3, 440.2), (336.3, 435.2), (334.9, 429.5),
        (330.9, 426.5), (328.6, 421.8), (324.7, 417.8), (316.4, 405.1), (314.1, 400.4), (311.2, 398.3),
        (307.4, 391.1), (304.2, 388.3), (303.2, 384.3), (297.0, 377.5), (294.8, 372.7), (287.9, 366.7),
        (286.9, 362.6), (277.9, 352.6), (272.4, 351.0), (271.2, 348.3), (267.4, 346.1), (266.4, 344.0),
        (266.8, 341.3), (268.4, 340.0), (292.6, 331.0), (297.9, 327.4), (302.4, 325.8), (304.5, 323.0),
        (311.7, 319.2), (314.9, 315.4), (318.8, 313.3), (334.9, 295.4), (336.2, 289.7), (343.1, 278.7),
        (346.6, 263.0), (347.2, 237.1), (344.8, 227.9), (344.5, 221.1), (340.8, 214.7), (338.8, 208.8),
        (336.2, 206.3), (334.9, 199.6), (331.6, 196.9), (329.2, 192.4), (326.6, 190.9), (324.3, 187.2),
        (320.2, 184.3), (318.5, 181.0), (313.9, 178.6), (307.8, 173.6), (292.2, 165.3), (279.3, 160.2),
        (268.2, 159.1), (261.9, 155.8), (253.0, 156.2), (241.2, 155.1), (237.9, 153.9), (221.0, 153.3)
    ],
    // R inner counter
    [
        (161.1, 159.8), (159.7, 161.1), (158.2, 168.0), (158.0, 190.7), (155.4, 206.0), (155.5, 336.9),
        (160.0, 339.3), (182.0, 339.2), (194.0, 336.8), (205.8, 336.1), (215.0, 333.5), (222.0, 332.8),
        (238.7, 327.2), (241.2, 324.6), (247.3, 322.9), (251.2, 319.8), (254.7, 319.1), (256.6, 316.1),
        (259.6, 314.1), (276.5, 296.9), (286.6, 277.0), (290.2, 260.9), (291.5, 253.0), (290.8, 235.9),
        (288.1, 227.3), (286.9, 217.7), (281.2, 205.3), (276.0, 197.5), (272.4, 195.1), (270.7, 191.8),
        (268.0, 190.5), (259.4, 181.1), (253.9, 176.5), (240.6, 170.9), (238.0, 168.3), (222.7, 162.9),
        (215.0, 162.7), (207.0, 159.7)
    ],
    // e outer contour
    [
        (474.3, 272.0), (461.9, 275.2), (451.6, 276.1), (448.0, 278.7), (443.1, 279.6), (432.6, 284.1),
        (430.7, 287.1), (426.2, 287.8), (422.6, 291.1), (417.2, 293.8), (414.6, 297.1), (410.9, 299.4),
        (409.0, 302.5), (405.7, 304.2), (403.2, 307.7), (400.2, 309.6), (399.0, 314.6), (393.1, 320.6),
        (383.8, 336.2), (383.0, 341.5), (380.0, 346.5), (375.8, 361.1), (375.3, 369.0), (372.9, 380.0),
        (372.2, 402.0), (375.8, 412.9), (376.0, 422.6), (378.2, 428.2), (379.6, 435.9), (383.0, 441.4),
        (384.1, 447.5), (394.4, 467.2), (399.0, 470.4), (400.6, 477.8), (405.2, 480.3), (417.1, 493.2),
        (541.0, 493.6), (545.2, 492.8), (559.0, 481.6), (568.8, 467.3), (575.1, 453.7), (575.6, 448.1),
        (578.1, 444.7), (578.6, 440.0), (577.0, 437.8), (572.8, 449.2), (568.3, 452.8), (565.7, 458.2),
        (559.4, 464.9), (554.1, 467.6), (550.0, 471.5), (544.7, 473.2), (536.3, 478.8), (529.1, 479.7),
        (526.0, 481.5), (506.0, 482.8), (488.0, 481.7), (476.5, 479.0), (471.4, 476.1), (464.3, 474.2),
        (448.2, 463.4), (440.8, 453.7), (433.2, 446.3), (424.1, 430.4), (420.2, 420.2), (418.6, 413.0),
        (416.1, 408.5), (415.5, 401.1), (413.7, 397.9), (413.6, 361.0), (415.0, 354.3), (563.0, 354.5),
        (573.8, 354.2), (575.2, 352.9), (573.9, 349.8), (573.1, 337.0), (567.7, 321.0), (564.9, 318.6),
        (563.2, 314.2), (560.2, 310.3), (559.0, 304.4), (555.9, 302.6), (545.4, 292.1), (541.0, 290.5),
        (538.4, 288.1), (526.8, 281.8), (513.0, 277.7), (509.9, 275.8), (497.1, 275.2), (487.0, 272.3)
    ],
    // e inner counter
    [
        (476.2, 279.9), (465.1, 281.7), (458.0, 284.5), (455.3, 287.8), (444.4, 294.9), (438.7, 302.2),
        (435.8, 304.3), (431.0, 313.6), (425.0, 320.5), (423.8, 325.2), (417.5, 337.1), (415.9, 342.2),
        (416.8, 346.7), (421.1, 348.2), (465.0, 347.7), (513.0, 347.7), (522.0, 343.0), (527.3, 334.9),
        (526.9, 313.6), (524.1, 309.4), (522.9, 304.6), (520.1, 302.4), (517.8, 297.7), (510.6, 288.8),
        (504.2, 287.2), (501.3, 284.2), (493.9, 281.7)
    ]
]

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let greenColor = CGColor(colorSpace: srgb, components: [94.0 / 255.0, 154.0 / 255.0, 142.0 / 255.0, 1.0])!
let darkBgColor = CGColor(colorSpace: srgb, components: [38.0 / 255.0, 33.0 / 255.0, 27.0 / 255.0, 1.0])!
let whiteColor = CGColor(colorSpace: srgb, components: [1.0, 1.0, 1.0, 1.0])!

// Normalized layout coordinates inside the 1024x1024 icon canvas
let reMinX = 55.4
let iCenterX = 798.0
let iHalfSerifW = 94.0
let totalW = (iCenterX + iHalfSerifW) - reMinX
let topY = 153.3
let botY = 493.7
let totalH = botY - topY

let targetW = 656.0
let glyphScale = targetW / totalW
let scaledH = totalH * glyphScale
let originX = 512.0 - targetW / 2.0
let originY = 512.0 - scaledH / 2.0

func mapPt(_ mx: Double, _ my: Double) -> CGPoint {
    CGPoint(
        x: originX + (mx - reMinX) * glyphScale,
        y: originY + (botY - my) * glyphScale
    )
}

func makeRePath() -> CGPath {
    let path = CGMutablePath()
    for loop in reContours {
        guard loop.count >= 3 else { continue }
        let pts = loop.map { mapPt($0.0, $0.1) }
        path.move(to: pts[0])
        for i in 1..<pts.count {
            path.addLine(to: pts[i])
        }
        path.closeSubpath()
    }
    return path
}

func makeColonPath() -> CGPath {
    let path = CGMutablePath()
    let topCenter = mapPt(642.0, 312.0)
    let botCenter = mapPt(642.0, 467.0)
    let rTop = 27.5 * glyphScale
    let rBot = 26.5 * glyphScale
    path.addEllipse(in: CGRect(x: topCenter.x - rTop, y: topCenter.y - rTop, width: rTop * 2, height: rTop * 2))
    path.addEllipse(in: CGRect(x: botCenter.x - rBot, y: botCenter.y - rBot, width: rBot * 2, height: rBot * 2))
    return path
}

/// Option A capital "I" with sharp pointed triangle-shaped serifs matching the mockup aesthetic.
func makeTriangleSerifIPath() -> CGPath {
    let path = CGMutablePath()
    let cx = iCenterX
    let yTop = 166.0
    let yBot = 493.5
    let stemHalfW = 31.0
    let serifHalfW = 94.0
    let tipThick = 4.0
    let barThick = 20.0
    let bracketDrop = 48.0

    path.move(to: mapPt(cx - serifHalfW, yTop))
    path.addLine(to: mapPt(cx + serifHalfW, yTop))
    path.addLine(to: mapPt(cx + serifHalfW, yTop + tipThick))
    path.addQuadCurve(
        to: mapPt(cx + stemHalfW, yTop + bracketDrop),
        control: mapPt(cx + stemHalfW + 22.0, yTop + barThick)
    )
    path.addLine(to: mapPt(cx + stemHalfW, yBot - bracketDrop))
    path.addQuadCurve(
        to: mapPt(cx + serifHalfW, yBot - tipThick),
        control: mapPt(cx + stemHalfW + 22.0, yBot - barThick)
    )
    path.addLine(to: mapPt(cx + serifHalfW, yBot))
    path.addLine(to: mapPt(cx - serifHalfW, yBot))
    path.addLine(to: mapPt(cx - serifHalfW, yBot - tipThick))
    path.addQuadCurve(
        to: mapPt(cx - stemHalfW, yBot - bracketDrop),
        control: mapPt(cx - stemHalfW - 22.0, yBot - barThick)
    )
    path.addLine(to: mapPt(cx - stemHalfW, yTop + bracketDrop))
    path.addQuadCurve(
        to: mapPt(cx - serifHalfW, yTop + tipThick),
        control: mapPt(cx - stemHalfW - 22.0, yTop + barThick)
    )
    path.closeSubpath()
    return path
}

func renderMaster1024() -> CGImage? {
    let pixels = 1024
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: pixels * 4,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 186
    let outerPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle macOS icon outer drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14),
        blur: 28,
        color: CGColor(colorSpace: srgb, components: [0, 0, 0, 0.34])!
    )
    ctx.setFillColor(greenColor)
    ctx.addPath(outerPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to macOS squircle
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    // Solid green outer frame + dark greyish-black interior
    let borderWidth: CGFloat = 28
    ctx.setFillColor(greenColor)
    ctx.fill(iconRect)

    let innerRect = iconRect.insetBy(dx: borderWidth, dy: borderWidth)
    let innerRadius = cornerRadius - borderWidth
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)
    ctx.setFillColor(darkBgColor)
    ctx.addPath(innerPath)
    ctx.fillPath()

    ctx.addPath(innerPath)
    ctx.clip()

    let rePath = makeRePath()
    let colonPath = makeColonPath()
    let iPath = makeTriangleSerifIPath()

    // Soft pure-white multi-pass outer glow behind each glyph (zero character outline)
    func drawWhiteGlow(for path: CGPath, evenOdd: Bool) {
        let passes: [(blur: CGFloat, alpha: CGFloat)] = [
            (52, 0.72),
            (32, 0.90),
            (18, 1.00),
            (9,  1.00),
            (4,  0.90)
        ]
        for pass in passes {
            ctx.saveGState()
            let glowColor = CGColor(colorSpace: srgb, components: [1, 1, 1, pass.alpha])!
            ctx.setShadow(offset: .zero, blur: pass.blur, color: glowColor)
            ctx.setFillColor(whiteColor)
            ctx.addPath(path)
            if evenOdd {
                ctx.fillPath(using: .evenOdd)
            } else {
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
    }

    drawWhiteGlow(for: rePath, evenOdd: true)
    drawWhiteGlow(for: colonPath, evenOdd: false)
    drawWhiteGlow(for: iPath, evenOdd: false)

    // Solid foreground glyphs on top with no stroke/outline
    ctx.setFillColor(greenColor)
    ctx.addPath(rePath)
    ctx.fillPath(using: .evenOdd)

    ctx.setFillColor(darkBgColor)
    ctx.addPath(colonPath)
    ctx.fillPath()

    ctx.setFillColor(darkBgColor)
    ctx.addPath(iPath)
    ctx.fillPath()

    ctx.restoreGState()
    return ctx.makeImage()
}

func downscale(_ master: CGImage, to pixels: Int) -> Data? {
    if pixels == master.width && pixels == master.height {
        let rep = NSBitmapImageRep(cgImage: master)
        rep.size = NSSize(width: pixels, height: pixels)
        return rep.representation(using: .png, properties: [:])
    }
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: pixels * 4,
        space: srgb,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    guard let scaled = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: scaled)
    rep.size = NSSize(width: pixels, height: pixels)
    return rep.representation(using: .png, properties: [:])
}

guard let master = renderMaster1024() else {
    fputs("Failed to render master 1024x1024 icon\n", stderr)
    exit(1)
}

for spec in specs {
    guard let pngData = downscale(master, to: spec.pixels) else {
        fputs("Failed to render \(spec.name)\n", stderr)
        exit(1)
    }
    let fileURL = outputDir.appendingPathComponent(spec.name)
    try pngData.write(to: fileURL)
}
