#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics
import ImageIO

// Package the full-bleed Figma export with the macOS icon inset and shadow.
// Usage: swift Scripts/generate_app_icon.swift <output.icns>

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_app_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let tempIconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("PopAllInOne_\(UUID().uuidString).iconset", isDirectory: true)

try FileManager.default.createDirectory(at: tempIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempIconset) }

let artworkURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.png")
guard let source = CGImageSourceCreateWithURL(artworkURL as CFURL, nil),
      let artwork = CGImageSourceCreateImageAtIndex(source, 0, nil),
      artwork.width == artwork.height, artwork.width >= 1024 else {
    fputs("Expected a square Figma PNG of at least 1024px at \(artworkURL.path)\n", stderr)
    exit(1)
}

func drawIcon(pixelSize: Int) -> CGImage? {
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

    // The artwork already contains the rounded silhouette and edge lighting.
    let inset = (s * 0.098).rounded()
    let tileRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    ctx.interpolationQuality = .high
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.036,
                  color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.draw(artwork, in: tileRect)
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
    guard let cg = drawIcon(pixelSize: item.px) else {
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

let parentDir = outputICNS.deletingLastPathComponent()
try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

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
