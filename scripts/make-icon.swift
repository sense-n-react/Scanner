// アイコン(サンバースト図)を iconset として書き出す。引数: 出力先 .iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let c = CGPoint(x: 512 * s, y: 512 * s)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                 xRadius: 185 * s, yRadius: 185 * s).fill()
    func arc(_ a: CGFloat, _ b: CGFloat, _ r0: CGFloat, _ r1: CGFloat, _ color: NSColor) {
        let p = NSBezierPath()
        p.appendArc(withCenter: c, radius: r1 * s, startAngle: 90 - a * 360, endAngle: 90 - b * 360, clockwise: true)
        p.appendArc(withCenter: c, radius: r0 * s, startAngle: 90 - b * 360, endAngle: 90 - a * 360, clockwise: false)
        p.close()
        color.setFill(); p.fill()
        NSColor.white.setStroke(); p.lineWidth = 5 * s; p.stroke()
    }
    let rings: [[(CGFloat, CGFloat)]] = [
        [(0, 0.34), (0.34, 0.55), (0.55, 0.72), (0.72, 0.84)],
        [(0, 0.2), (0.2, 0.3), (0.36, 0.5), (0.55, 0.66), (0.73, 0.79)],
        [(0.02, 0.12), (0.2, 0.26), (0.4, 0.47), (0.57, 0.61)],
    ]
    for (d, ring) in rings.enumerated() {
        for (a, b) in ring {
            arc(a, b, 150 + CGFloat(d) * 70, 220 + CGFloat(d) * 70,
                NSColor(hue: (a + b) / 2, saturation: 0.62, brightness: 0.62 + 0.12 * CGFloat(d), alpha: 1))
        }
    }
    arc(0, 0.84, 0, 150, NSColor(srgbRed: 0.42, green: 0.42, blue: 0.55, alpha: 1))
    arc(0.84, 1, 0, 150, NSColor(srgbRed: 0.80, green: 0.68, blue: 0.81, alpha: 1))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
