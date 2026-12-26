#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

func renderIconPNG(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colors = [
        CGColor(red: 0.07, green: 0.12, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.05, green: 0.34, blue: 0.38, alpha: 1.0),
        CGColor(red: 0.06, green: 0.58, blue: 0.54, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY),
        options: []
    )

    // Timeline clips
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    let trackHeight = rect.height * 0.085
    let clips = [
        CGRect(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.19, width: rect.width * 0.44, height: trackHeight),
        CGRect(x: rect.minX + rect.width * 0.60, y: rect.minY + rect.height * 0.19, width: rect.width * 0.28, height: trackHeight),
        CGRect(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.32, width: rect.width * 0.58, height: trackHeight)
    ]
    for clipRect in clips {
        let path = CGPath(roundedRect: clipRect, cornerWidth: trackHeight * 0.38, cornerHeight: trackHeight * 0.38, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
    }

    // Playhead line
    let playheadX = rect.minX + rect.width * 0.50
    ctx.setStrokeColor(CGColor(red: 1.0, green: 0.42, blue: 0.29, alpha: 0.96))
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.move(to: CGPoint(x: playheadX, y: rect.minY + rect.height * 0.13))
    ctx.addLine(to: CGPoint(x: playheadX, y: rect.minY + rect.height * 0.47))
    ctx.strokePath()

    // Opposing zoom arrows
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.setLineWidth(max(1.8, s * 0.055))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let centerY = rect.minY + rect.height * 0.67
    let centerX = rect.midX
    let span = rect.width * 0.22
    let head = rect.width * 0.11

    let leftTip = CGPoint(x: centerX - span, y: centerY)
    ctx.move(to: CGPoint(x: centerX - span * 0.22, y: centerY))
    ctx.addLine(to: leftTip)
    ctx.move(to: CGPoint(x: leftTip.x + head, y: leftTip.y + head * 0.85))
    ctx.addLine(to: leftTip)
    ctx.addLine(to: CGPoint(x: leftTip.x + head, y: leftTip.y - head * 0.85))
    ctx.strokePath()

    let rightTip = CGPoint(x: centerX + span, y: centerY)
    ctx.move(to: CGPoint(x: centerX + span * 0.22, y: centerY))
    ctx.addLine(to: rightTip)
    ctx.move(to: CGPoint(x: rightTip.x - head, y: rightTip.y + head * 0.85))
    ctx.addLine(to: rightTip)
    ctx.addLine(to: CGPoint(x: rightTip.x - head, y: rightTip.y - head * 0.85))
    ctx.strokePath()

    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()
    ctx.restoreGState()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

// Let iconutil build the container. The 16 and 32 px entries need Apple's ARGB encoding: PNG data
// in those chunks shows up as colored noise in small icons on non-Retina displays.
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("ResolveTrackpad-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    try renderIconPNG(size: points)
        .write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try renderIconPNG(size: points * 2)
        .write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["--convert", "icns", "--output", outputURL.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else {
    fputs("iconutil failed to create \(outputURL.path)\n", stderr)
    exit(1)
}
