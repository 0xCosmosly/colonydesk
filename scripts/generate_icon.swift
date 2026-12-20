import AppKit
import CoreGraphics
import Foundation

// Usage: swift generate_icon.swift <output-1024-png> <output-iconset-dir>
guard CommandLine.arguments.count == 3 else {
    fputs("Usage: swift generate_icon.swift <output.png> <output.iconset>\n", stderr)
    exit(1)
}

let outputPNG = CommandLine.arguments[1]
let iconsetDir = CommandLine.arguments[2]

func hexPath(center: CGPoint, radius: CGFloat, cornerRadius: CGFloat = 0) -> CGPath {
    var pts: [CGPoint] = []
    for i in 0..<6 {
        // Pointy-top hexagon
        let angle = CGFloat(i) * (.pi / 3.0) - (.pi / 2.0)
        pts.append(CGPoint(
            x: center.x + radius * cos(angle),
            y: center.y + radius * sin(angle)
        ))
    }
    let path = CGMutablePath()
    if cornerRadius <= 0 {
        path.move(to: pts[0])
        for i in 1..<6 { path.addLine(to: pts[i]) }
        path.closeSubpath()
        return path
    }
    for i in 0..<6 {
        let prev = pts[(i + 5) % 6]
        let curr = pts[i]
        let next = pts[(i + 1) % 6]
        let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let l1 = hypot(v1.x, v1.y)
        let l2 = hypot(v2.x, v2.y)
        let p1 = CGPoint(x: curr.x + v1.x / l1 * cornerRadius, y: curr.y + v1.y / l1 * cornerRadius)
        let p2 = CGPoint(x: curr.x + v2.x / l2 * cornerRadius, y: curr.y + v2.y / l2 * cornerRadius)
        if i == 0 {
            path.move(to: p1)
        } else {
            path.addLine(to: p1)
        }
        path.addQuadCurve(to: p2, control: curr)
    }
    path.closeSubpath()
    return path
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func renderIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS HIG icon safe-margin squircle
    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squircleRadius = rect.width * 0.2237
    let squircle = CGPath(roundedRect: rect, cornerWidth: squircleRadius, cornerHeight: squircleRadius, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.032, color: color(0, 0, 0, 0.28))
    ctx.addPath(squircle)
    ctx.setFillColor(color(22, 82, 132))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for interior artwork
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep ocean gradient background
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(28, 128, 178), color(16, 76, 124), color(12, 48, 86)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: s * 0.5, y: rect.maxY),
        end: CGPoint(x: s * 0.5, y: rect.minY),
        options: []
    )

    // Subtle radial light behind the hex island
    let glowGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(130, 215, 245, 0.32), color(28, 128, 178, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: s * 0.5, y: s * 0.54),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.54),
        endRadius: s * 0.42,
        options: []
    )

    // Cluster of 7 pointy-top hexagonal tiles (center + 6 neighbors at 0/60/120/180/240/300°)
    let cx = s * 0.5
    let cy = s * 0.505
    let hexR = s * 0.118
    let gap = s * 0.014
    let dist = sqrt(3.0) * hexR + gap
    let dx60 = dist * 0.5
    let dy60 = dist * (sqrt(3.0) / 2.0)

    // (dx, dy, topColor, bottomColor)
    let tileSpecs: [(CGFloat, CGFloat, CGColor, CGColor)] = [
        // Top-left: golden wheat
        (-dx60, dy60, color(248, 206, 98), color(214, 158, 52)),
        // Top-right: forest green
        (dx60, dy60, color(82, 168, 92), color(46, 118, 60)),
        // Left: slate stone
        (-dist, 0, color(178, 186, 194), color(120, 130, 140)),
        // Right: terracotta brick
        (dist, 0, color(220, 108, 76), color(172, 68, 44)),
        // Bottom-left: meadow pasture
        (-dx60, -dy60, color(146, 202, 92), color(96, 148, 52)),
        // Bottom-right: warm desert sand
        (dx60, -dy60, color(238, 198, 132), color(194, 148, 86)),
        // Center: warm ivory-gold focal hex
        (0, 0, color(255, 224, 140), color(232, 174, 72))
    ]

    // Draw subtle coastal border under cluster
    for spec in tileSpecs {
        let p = CGPoint(x: cx + spec.0, y: cy + spec.1 - s * 0.014)
        let shadowHex = hexPath(center: p, radius: hexR * 1.03, cornerRadius: s * 0.014)
        ctx.addPath(shadowHex)
        ctx.setFillColor(color(8, 36, 66, 0.36))
        ctx.fillPath()
    }

    // Draw each tile with subtle 3D rim + gradient fill
    for spec in tileSpecs {
        let p = CGPoint(x: cx + spec.0, y: cy + spec.1)
        let baseHex = hexPath(center: CGPoint(x: p.x, y: p.y - s * 0.008), radius: hexR, cornerRadius: s * 0.012)
        ctx.addPath(baseHex)
        ctx.setFillColor(color(0, 0, 0, 0.20))
        ctx.fillPath()

        let topHex = hexPath(center: p, radius: hexR, cornerRadius: s * 0.012)
        ctx.saveGState()
        ctx.addPath(topHex)
        ctx.clip()
        let g = CGGradient(colorsSpace: cs, colors: [spec.2, spec.3] as CFArray, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(
            g,
            start: CGPoint(x: p.x, y: p.y + hexR),
            end: CGPoint(x: p.x, y: p.y - hexR),
            options: []
        )
        ctx.restoreGState()

        ctx.addPath(topHex)
        ctx.setStrokeColor(color(255, 255, 255, 0.32))
        ctx.setLineWidth(max(1.0, s * 0.004))
        ctx.strokePath()
    }

    // Minimalist cream wooden house silhouette on the center hex
    let hW = s * 0.092
    let hBodyH = s * 0.056
    let hRoofH = s * 0.046
    let hBaseY = cy - s * 0.036

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.014, color: color(70, 42, 10, 0.45))

    let housePath = CGMutablePath()
    housePath.move(to: CGPoint(x: cx - hW / 2, y: hBaseY))
    housePath.addLine(to: CGPoint(x: cx + hW / 2, y: hBaseY))
    housePath.addLine(to: CGPoint(x: cx + hW / 2, y: hBaseY + hBodyH))
    housePath.addLine(to: CGPoint(x: cx + hW / 2 + s * 0.010, y: hBaseY + hBodyH))
    housePath.addLine(to: CGPoint(x: cx, y: hBaseY + hBodyH + hRoofH))
    housePath.addLine(to: CGPoint(x: cx - hW / 2 - s * 0.010, y: hBaseY + hBodyH))
    housePath.addLine(to: CGPoint(x: cx - hW / 2, y: hBaseY + hBodyH))
    housePath.closeSubpath()

    ctx.addPath(housePath)
    let houseGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(255, 252, 244), color(236, 224, 198)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.clip()
    ctx.drawLinearGradient(
        houseGrad,
        start: CGPoint(x: cx, y: hBaseY + hBodyH + hRoofH),
        end: CGPoint(x: cx, y: hBaseY),
        options: []
    )
    ctx.restoreGState()

    // Tiny arched doorway cutout (no shadow)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    let doorW = hW * 0.26
    let doorH = hBodyH * 0.56
    let doorRect = CGRect(x: cx - doorW / 2, y: hBaseY, width: doorW, height: doorH)
    let doorPath = CGPath(roundedRect: doorRect, cornerWidth: doorW * 0.4, cornerHeight: doorW * 0.4, transform: nil)
    ctx.addPath(doorPath)
    ctx.setFillColor(color(156, 98, 42, 0.92))
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle top glossy rim highlight inside squircle
    ctx.restoreGState()
    ctx.addPath(squircle)
    ctx.setStrokeColor(color(255, 255, 255, 0.22))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to path: String) {
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: path))
}

let fm = FileManager.default
try? fm.createDirectory(atPath: (outputPNG as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
try? fm.removeItem(atPath: iconsetDir)
try! fm.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let master = renderIcon(size: 1024)
savePNG(master, to: outputPNG)

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    let rep = renderIcon(size: px)
    savePNG(rep, to: (iconsetDir as NSString).appendingPathComponent(name))
}

print("Generated \(outputPNG) and \(iconsetDir)")
