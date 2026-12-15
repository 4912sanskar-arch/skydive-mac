import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-app-icon.swift <iconset-directory>\n", stderr)
    exit(EXIT_FAILURE)
}

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let iconSizes: [(String, Int)] = [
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

for (name, size) in iconSizes {
    let bitmap = NSBitmapImageRep(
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
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    let side = CGFloat(size)
    let canvas = CGRect(x: 0, y: 0, width: side, height: side)
    let background = CGPath(
        roundedRect: canvas.insetBy(dx: side * 0.025, dy: side * 0.025),
        cornerWidth: side * 0.22,
        cornerHeight: side * 0.22,
        transform: nil
    )
    context.addPath(background)
    context.clip()
    let colors = [
        CGColor(red: 0.10, green: 0.20, blue: 0.39, alpha: 1),
        CGColor(red: 0.36, green: 0.22, blue: 0.72, alpha: 1)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: side, y: side),
        options: []
    )

    let white = CGColor(red: 0.94, green: 0.97, blue: 1, alpha: 1)
    context.setFillColor(white)
    let canopy = CGMutablePath()
    canopy.move(to: CGPoint(x: side * 0.19, y: side * 0.61))
    canopy.addQuadCurve(
        to: CGPoint(x: side * 0.81, y: side * 0.61),
        control: CGPoint(x: side * 0.50, y: side * 0.91)
    )
    canopy.addLine(to: CGPoint(x: side * 0.50, y: side * 0.51))
    canopy.closeSubpath()
    context.addPath(canopy)
    context.fillPath()

    context.setStrokeColor(white)
    context.setLineWidth(max(1, side * 0.035))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.beginPath()
    context.move(to: CGPoint(x: side * 0.19, y: side * 0.61))
    context.addLine(to: CGPoint(x: side * 0.47, y: side * 0.39))
    context.move(to: CGPoint(x: side * 0.50, y: side * 0.53))
    context.addLine(to: CGPoint(x: side * 0.50, y: side * 0.39))
    context.move(to: CGPoint(x: side * 0.81, y: side * 0.61))
    context.addLine(to: CGPoint(x: side * 0.53, y: side * 0.39))
    context.strokePath()

    context.fillEllipse(in: CGRect(x: side * 0.455, y: side * 0.285, width: side * 0.09, height: side * 0.09))
    context.beginPath()
    context.move(to: CGPoint(x: side * 0.50, y: side * 0.28))
    context.addLine(to: CGPoint(x: side * 0.50, y: side * 0.17))
    context.move(to: CGPoint(x: side * 0.50, y: side * 0.23))
    context.addLine(to: CGPoint(x: side * 0.41, y: side * 0.18))
    context.move(to: CGPoint(x: side * 0.50, y: side * 0.23))
    context.addLine(to: CGPoint(x: side * 0.59, y: side * 0.18))
    context.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: iconset.appendingPathComponent(name), options: .atomic)
}
