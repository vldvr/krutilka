// Renders the optical dial icon. Usage: swift scripts/make-icon.swift Resources/AppIcon.png
import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let size = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let context = NSGraphicsContext.current!.cgContext
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let center = CGPoint(x: 512, y: 501)

func color(_ hex: UInt32, _ opacity: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: opacity)
}

func clipped(_ shape: CGPath, _ paint: () -> Void) {
    context.saveGState()
    context.addPath(shape)
    context.clip()
    paint()
    context.restoreGState()
}

func gradient(_ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func reflection(from origin: CGPoint, radius: CGFloat, opacity: CGFloat) {
    let colors = [color(0xE2FFE9, opacity), color(0xE2FFE9, 0)] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
    context.drawRadialGradient(gradient, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: radius, options: [])
}

func circle(_ radius: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2), transform: nil)
}

func stroke(_ path: CGPath, _ tint: CGColor, width: CGFloat) {
    context.addPath(path)
    context.setStrokeColor(tint)
    context.setLineWidth(width)
    context.strokePath()
}

let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                  cornerWidth: 188, cornerHeight: 188, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -19), blur: 30, color: color(0x091820, 0.46))
context.addPath(tile)
context.setFillColor(color(0x15353D))
context.fillPath()
context.restoreGState()

clipped(tile) {
    gradient([color(0x3D696F), color(0x143540), color(0x0F202D)],
             from: CGPoint(x: 170, y: 900), to: CGPoint(x: 884, y: 115))
    reflection(from: CGPoint(x: 244, y: 890), radius: 555, opacity: 0.28)
}
stroke(tile, color(0xC7F5E9, 0.31), width: 4)

let lens = circle(324)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -24), blur: 40, color: color(0x05161E, 0.67))
context.addPath(lens)
context.setFillColor(color(0x192F37))
context.fillPath()
context.restoreGState()

clipped(lens) {
    gradient([color(0xA7D7D1, 0.65), color(0x42737B, 0.3), color(0x162833, 0.86)],
             from: CGPoint(x: 275, y: 793), to: CGPoint(x: 751, y: 228))
    reflection(from: CGPoint(x: 315, y: 702), radius: 400, opacity: 0.41)
}
stroke(lens, color(0xC5F6ED, 0.66), width: 7)
stroke(circle(302), color(0xD5F9EE, 0.24), width: 3)

let sector = CGMutablePath()
let lower = Double.pi * 0.075
let upper = Double.pi * 0.415
sector.addArc(center: center, radius: 288, startAngle: lower, endAngle: upper, clockwise: false)
sector.addArc(center: center, radius: 132, startAngle: upper, endAngle: lower, clockwise: true)
sector.closeSubpath()
clipped(sector) {
    gradient([color(0xB6F7D9), color(0x59D3BC), color(0x237E72)],
             from: CGPoint(x: 745, y: 753), to: CGPoint(x: 561, y: 604))
}
context.setLineJoin(.round)
stroke(sector, color(0xD7FFEE, 0.75), width: 6)

let core = circle(115)
clipped(core) {
    gradient([color(0xEFFDF3), color(0xA5C8C9), color(0x769CA5)],
             from: CGPoint(x: 440, y: 596), to: CGPoint(x: 568, y: 385))
}
stroke(core, color(0xE1FFF3, 0.78), width: 5)
stroke(circle(98), color(0x365966, 0.28), width: 3)

NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
