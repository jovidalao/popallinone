#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

// Generate a native macOS document icon (`PluginIcon.icns`) for `.paio` packages.
// Usage: swift Scripts/generate_plugin_icon.swift <output.icns>

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_plugin_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tempIconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("PopPluginIcon_\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: tempIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempIconset) }

func drawDocumentIcon(pixelSize: Int) -> CGImage? {
    let s = CGFloat(pixelSize)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: pixelSize,
              height: pixelSize,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        return nil
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Sheet geometry (AppKit-style upright macOS document with folded top-right dog-ear)
    let pageW = s * 0.72
    let pageH = s * 0.86
    let pageX = (s - pageW) * 0.5
    let pageY = s * 0.075
    let corner = s * 0.065
    let fold = s * 0.175

    let minX = pageX
    let maxX = pageX + pageW
    let minY = pageY
    let maxY = pageY + pageH

    let sheetPath = CGMutablePath()
    sheetPath.move(to: CGPoint(x: minX + corner, y: minY))
    sheetPath.addLine(to: CGPoint(x: maxX - corner, y: minY))
    sheetPath.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + corner), radius: corner)
    sheetPath.addLine(to: CGPoint(x: maxX, y: maxY - fold))
    sheetPath.addLine(to: CGPoint(x: maxX - fold, y: maxY))
    sheetPath.addLine(to: CGPoint(x: minX + corner, y: maxY))
    sheetPath.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - corner), radius: corner)
    sheetPath.addLine(to: CGPoint(x: minX, y: minY + corner))
    sheetPath.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + corner, y: minY), radius: corner)
    sheetPath.closeSubpath()

    // Soft macOS drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.042,
        color: NSColor.black.withAlphaComponent(0.24).cgColor
    )
    ctx.addPath(sheetPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.985, green: 0.988, blue: 0.996, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle vertical luminance gradient on the paper surface
    ctx.saveGState()
    ctx.addPath(sheetPath)
    ctx.clip()
    let bgColors = [
        NSColor(calibratedRed: 0.995, green: 0.997, blue: 1.0, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.935, green: 0.947, blue: 0.972, alpha: 1).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: maxY), end: CGPoint(x: 0, y: minY), options: [])
    }

    // Bottom brand footer band
    let bandH = pageH * 0.25
    let bandRect = CGRect(x: minX, y: minY, width: pageW, height: bandH)
    let brandColors = [
        NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.92, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.30, blue: 0.78, alpha: 1).cgColor
    ] as CFArray
    if let brandGrad = CGGradient(colorsSpace: colorSpace, colors: brandColors, locations: [0, 1]) {
        ctx.saveGState()
        ctx.clip(to: bandRect)
        ctx.drawLinearGradient(brandGrad, start: CGPoint(x: minX, y: minY + bandH), end: CGPoint(x: maxX, y: minY), options: [])
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // Crisp hairline border around sheet
    ctx.saveGState()
    ctx.addPath(sheetPath)
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.12).cgColor)
    ctx.setLineWidth(max(1, s * 0.006))
    ctx.strokePath()
    ctx.restoreGState()

    // Folded dog-ear corner
    let foldPath = CGMutablePath()
    foldPath.move(to: CGPoint(x: maxX - fold, y: maxY))
    foldPath.addLine(to: CGPoint(x: maxX - fold, y: maxY - fold + corner * 0.45))
    foldPath.addArc(
        tangent1End: CGPoint(x: maxX - fold, y: maxY - fold),
        tangent2End: CGPoint(x: maxX - fold + corner * 0.45, y: maxY - fold),
        radius: corner * 0.45
    )
    foldPath.addLine(to: CGPoint(x: maxX, y: maxY - fold))
    foldPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: -s * 0.008, height: -s * 0.010),
        blur: s * 0.018,
        color: NSColor.black.withAlphaComponent(0.14).cgColor
    )
    ctx.addPath(foldPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.90, green: 0.92, blue: 0.96, alpha: 1).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Center emblem: PopAllInOne blue puzzle-tile badge
    let emblemSize = pageW * 0.46
    let emblemX = minX + (pageW - emblemSize) * 0.5
    let emblemY = minY + bandH + (pageH - bandH - emblemSize) * 0.48
    let emblemRect = CGRect(x: emblemX, y: emblemY, width: emblemSize, height: emblemSize)

    let emblemBg = CGPath(roundedRect: emblemRect, cornerWidth: emblemSize * 0.26, cornerHeight: emblemSize * 0.26, transform: nil)
    ctx.saveGState()
    ctx.addPath(emblemBg)
    ctx.setFillColor(NSColor(calibratedRed: 0.14, green: 0.38, blue: 0.88, alpha: 0.12).cgColor)
    ctx.fillPath()
    ctx.addPath(emblemBg)
    ctx.setStrokeColor(NSColor(calibratedRed: 0.14, green: 0.38, blue: 0.88, alpha: 0.24).cgColor)
    ctx.setLineWidth(max(1, s * 0.006))
    ctx.strokePath()
    ctx.restoreGState()

    // Draw crisp puzzle symbol inside emblem (at >= 32px)
    if pixelSize >= 32,
       let sym = NSImage(systemSymbolName: "puzzlepiece.extension.fill", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: emblemSize * 0.48, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(calibratedRed: 0.13, green: 0.34, blue: 0.84, alpha: 1)]))
        let styled = sym.withSymbolConfiguration(cfg) ?? sym
        let symSize = styled.size
        let aspect = symSize.width / max(1, symSize.height)
        let targetH = emblemSize * 0.54
        let targetW = targetH * aspect
        let symRect = CGRect(
            x: emblemRect.midX - targetW * 0.5,
            y: emblemRect.midY - targetH * 0.5,
            width: targetW,
            height: targetH
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        styled.draw(in: symRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Crisp "PLUGIN" label in the bottom footer band (at >= 64px)
    if pixelSize >= 64 {
        let label = "PLUGIN" as NSString
        let font = NSFont.systemFont(ofSize: bandH * 0.42, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: bandH * 0.07
        ]
        let textSize = label.size(withAttributes: attrs)
        let textPoint = CGPoint(
            x: minX + (pageW - textSize.width) * 0.5,
            y: minY + (bandH - textSize.height) * 0.5
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        label.draw(at: textPoint, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    return ctx.makeImage()
}

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    guard let cg = drawDocumentIcon(pixelSize: item.px) else {
        fputs("Failed to draw \(item.name)\n", stderr)
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(item.name)\n", stderr)
        exit(1)
    }
    try png.write(to: tempIconset.appendingPathComponent(item.name))
}

try FileManager.default.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempIconset.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
print("Generated \(outputICNS.path)")
