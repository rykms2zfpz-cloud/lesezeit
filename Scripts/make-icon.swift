// Draws the 1024px app icon: an open book with sound waves on a warm gradient.
import AppKit
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let rect = CGRect(x: 0, y: 0, width: size, height: size)
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
    colors: [NSColor(calibratedRed: 0.98, green: 0.62, blue: 0.24, alpha: 1).cgColor,
             NSColor(calibratedRed: 0.86, green: 0.33, blue: 0.16, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
// open book
ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.97).cgColor)
func page(_ left: Bool) {
    let p = CGMutablePath()
    let cx = size / 2, top: CGFloat = 690, bottom: CGFloat = 300, w: CGFloat = 300
    let s: CGFloat = left ? -1 : 1
    p.move(to: CGPoint(x: cx, y: bottom + 20))
    p.addCurve(to: CGPoint(x: cx + s * w, y: bottom), control1: CGPoint(x: cx + s * 90, y: bottom + 70), control2: CGPoint(x: cx + s * 200, y: bottom - 10))
    p.addLine(to: CGPoint(x: cx + s * w, y: top))
    p.addCurve(to: CGPoint(x: cx, y: top + 10), control1: CGPoint(x: cx + s * 200, y: top + 20), control2: CGPoint(x: cx + s * 90, y: top + 70))
    p.closeSubpath()
    ctx.addPath(p); ctx.fillPath()
}
page(true); page(false)
// lines of text on pages
ctx.setFillColor(NSColor(calibratedRed: 0.86, green: 0.40, blue: 0.18, alpha: 0.35).cgColor)
for i in 0..<5 {
    let y = 600 - CGFloat(i) * 56
    ctx.fill(CGRect(x: 262, y: y, width: 200, height: 14))
    ctx.fill(CGRect(x: 562, y: y, width: 200, height: 14))
}
// sound waves above the book
ctx.setStrokeColor(NSColor.white.cgColor)
ctx.setLineCap(.round)
for (i, r) in [CGFloat(70), 130, 190].enumerated() {
    ctx.setLineWidth(30 - CGFloat(i) * 4)
    ctx.addArc(center: CGPoint(x: size / 2, y: 700), radius: r, startAngle: .pi * 0.28, endAngle: .pi * 0.72, clockwise: false)
    ctx.strokePath()
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
