import AppKit
import Foundation

// Reproducible source artwork for the macOS icon. Coordinates use a 1024-point canvas.
let output = CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.iconset"
let directory = URL(fileURLWithPath: output, isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func drawIcon(size: Int) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedRed: 0.02, green: 0.16, blue: 0.30, alpha: 0.24)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.set()
    NSColor.white.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colorsAndLocations:
        (NSColor(calibratedRed: 0.10, green: 0.76, blue: 0.95, alpha: 1), 0),
        (NSColor(calibratedRed: 0.03, green: 0.48, blue: 0.94, alpha: 1), 0.52),
        (NSColor(calibratedRed: 0.13, green: 0.33, blue: 0.83, alpha: 1), 1)
    )!.draw(in: tile, angle: -60)

    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    let glow = NSBezierPath(ovalIn: NSRect(x: 260, y: 580, width: 840, height: 460))
    NSColor.white.withAlphaComponent(0.09).setFill()
    glow.fill()
    NSGraphicsContext.restoreGraphicsState()
    tile.lineWidth = 3
    NSColor.white.withAlphaComponent(0.33).setStroke()
    tile.stroke()

    let bubble = NSBezierPath()
    bubble.move(to: NSPoint(x: 366, y: 313))
    bubble.curve(to: NSPoint(x: 242, y: 502), controlPoint1: NSPoint(x: 283, y: 350), controlPoint2: NSPoint(x: 242, y: 416))
    bubble.curve(to: NSPoint(x: 512, y: 738), controlPoint1: NSPoint(x: 242, y: 637), controlPoint2: NSPoint(x: 362, y: 738))
    bubble.curve(to: NSPoint(x: 782, y: 502), controlPoint1: NSPoint(x: 662, y: 738), controlPoint2: NSPoint(x: 782, y: 637))
    bubble.curve(to: NSPoint(x: 512, y: 275), controlPoint1: NSPoint(x: 782, y: 366), controlPoint2: NSPoint(x: 662, y: 275))
    bubble.curve(to: NSPoint(x: 430, y: 285), controlPoint1: NSPoint(x: 482, y: 275), controlPoint2: NSPoint(x: 455, y: 278))
    bubble.curve(to: NSPoint(x: 298, y: 231), controlPoint1: NSPoint(x: 389, y: 248), controlPoint2: NSPoint(x: 340, y: 229))
    bubble.curve(to: NSPoint(x: 366, y: 313), controlPoint1: NSPoint(x: 331, y: 249), controlPoint2: NSPoint(x: 354, y: 280))
    bubble.close()
    NSGraphicsContext.saveGraphicsState()
    let bubbleShadow = NSShadow()
    bubbleShadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.12)
    bubbleShadow.shadowBlurRadius = 18
    bubbleShadow.shadowOffset = NSSize(width: 0, height: -12)
    bubbleShadow.set()
    NSColor.white.setFill()
    bubble.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: .white, ending: NSColor(calibratedRed: 0.87, green: 0.95, blue: 1, alpha: 1))!.draw(in: bubble, angle: -90)

    let heights: [CGFloat] = [108, 175, 245]
    for (index, height) in heights.enumerated() {
        let bar = NSBezierPath(roundedRect: NSRect(x: 367 + CGFloat(index) * 102, y: 412, width: 72, height: height), xRadius: 22, yRadius: 22)
        NSGradient(starting: NSColor(calibratedRed: 0.07, green: 0.61, blue: 0.96, alpha: 1), ending: NSColor(calibratedRed: 0.12, green: 0.40, blue: 0.86, alpha: 1))!.draw(in: bar, angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()
    let data = bitmap.representation(using: .png, properties: [:])!
    let filename: String
    switch size {
    case 16: filename = "icon_16x16.png"
    case 32: filename = "icon_16x16@2x.png"
    case 64: filename = "icon_32x32@2x.png"
    case 128: filename = "icon_128x128.png"
    case 256: filename = "icon_128x128@2x.png"
    case 512: filename = "icon_256x256@2x.png"
    default: filename = "icon_512x512@2x.png"
    }
    try data.write(to: directory.appendingPathComponent(filename))
    if size == 32 || size == 256 || size == 512 {
        try data.write(to: directory.appendingPathComponent("icon_\(size)x\(size).png"))
    }
}

for size in [16, 32, 64, 128, 256, 512, 1024] { try drawIcon(size: size) }
