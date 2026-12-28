import AppKit
import ScannerCore

/// 中心円に出す文字。
struct CenterText {
    var top = ""
    var main = ""
    var bottom = ""
}

enum ChartTarget {
    case segment(Segment)
    case center
}

/// サンバースト図の描画とマウス操作。
final class ChartView: NSView {
    var onHover: ((ChartTarget?) -> Void)?
    var onClick: ((ChartTarget) -> Void)?
    var menuProvider: ((ChartTarget) -> NSMenu?)?

    private var chart = Sunburst()
    private var center = CenterText()
    private var hovered: Segment?
    private var tracking: NSTrackingArea?

    override var isOpaque: Bool { false }

    func show(_ chart: Sunburst, center: CenterText) {
        self.chart = chart
        self.center = center
        hovered = nil
        needsDisplay = true
        refreshHover()
    }

    func setCenter(_ text: CenterText) {
        center = text
        needsDisplay = true
    }

    /// 図を描き直したあと、マウスの下にある項目を選び直す。
    private func refreshHover() {
        guard let window else { return }
        updateHover(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    // MARK: 座標

    private var mid: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var radius: CGFloat { max(10, min(bounds.width, bounds.height) / 2 - 4) }
    private var innerRadius: CGFloat { radius * 0.34 }
    private var ring: CGFloat {
        (radius * 0.97 - innerRadius) / CGFloat(max(5, chart.maxDepth))
    }

    private func target(at p: CGPoint) -> ChartTarget? {
        let dx = p.x - mid.x, dy = p.y - mid.y
        let r = hypot(dx, dy)
        if r < innerRadius { return .center }
        var a = atan2(dx, dy) / (2 * .pi) // 12 時が 0、時計回り
        if a < 0 { a += 1 }
        let depth = Int((r - innerRadius) / ring) + 1
        return chart.hit(angle: a, depth: depth).map { .segment($0) }
    }

    private func path(_ s: Segment) -> NSBezierPath {
        let r0 = innerRadius + CGFloat(s.depth - 1) * ring
        return arc(s.start, s.end, r0, r0 + ring)
    }

    private func arc(_ start: Double, _ end: Double, _ r0: CGFloat, _ r1: CGFloat) -> NSBezierPath {
        let a0 = 90 - start * 360, a1 = 90 - end * 360
        let p = NSBezierPath()
        p.appendArc(withCenter: mid, radius: r1, startAngle: a0, endAngle: a1, clockwise: true)
        if r0 > 0 {
            p.appendArc(withCenter: mid, radius: r0, startAngle: a1, endAngle: a0, clockwise: false)
        } else {
            p.line(to: mid)
        }
        p.close()
        return p
    }

    // MARK: 描画

    private static let freeColor = NSColor(srgbRed: 0.80, green: 0.68, blue: 0.81, alpha: 1)
    private static let usedColor = NSColor(srgbRed: 0.42, green: 0.42, blue: 0.55, alpha: 1)

    private func color(_ s: Segment) -> NSColor {
        switch s.kind {
        case .other: return NSColor(white: 0.72, alpha: 1)
        case .volumeFree: return Self.freeColor
        case .volumeUsed(let i):
            return NSColor(hue: (0.62 + CGFloat(i) * 0.38).truncatingRemainder(dividingBy: 1),
                           saturation: 0.5, brightness: 0.6, alpha: 1)
        case .item:
            // 色相は角度、明るさは階層。ファイルはフォルダより淡くする。
            let level = CGFloat(min(s.depth - 1, 6)) / 6
            let isDir = s.node?.isDirectory ?? false
            return NSColor(hue: CGFloat(s.mid), saturation: isDir ? 0.62 - 0.17 * level : 0.28,
                           brightness: isDir ? 0.55 + 0.33 * level : 0.80, alpha: 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let disc = NSBezierPath(ovalIn: NSRect(x: mid.x - radius, y: mid.y - radius,
                                               width: radius * 2, height: radius * 2))
        NSColor.textBackgroundColor.setFill()
        disc.fill()
        NSColor.separatorColor.setStroke()
        disc.stroke()

        for s in chart.segments {
            let p = path(s)
            color(s).setFill()
            p.fill()
            p.lineWidth = 0.5
            NSColor(white: 0.1, alpha: 0.8).setStroke()
            p.stroke()
        }

        let inner = NSBezierPath(ovalIn: NSRect(x: mid.x - innerRadius, y: mid.y - innerRadius,
                                                width: innerRadius * 2, height: innerRadius * 2))
        Self.usedColor.setFill()
        inner.fill()
        if chart.freeFraction > 0.0001 {
            Self.freeColor.setFill()
            arc(1 - chart.freeFraction, 1, 0, innerRadius).fill()
        }
        NSColor(white: 0.1, alpha: 0.9).setStroke()
        inner.stroke()

        if let h = hovered {
            let p = path(h)
            NSColor.white.withAlphaComponent(0.35).setFill()
            p.fill()
            NSColor.controlAccentColor.setStroke()
            p.lineWidth = 2
            p.stroke()
        }
        drawCenterText()
    }

    private func drawCenterText() {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 3
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        func line(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ dy: CGFloat) {
            let h = size * 1.3
            (s as NSString).draw(
                in: NSRect(x: mid.x - innerRadius * 0.85, y: mid.y + dy - h / 2,
                           width: innerRadius * 1.7, height: h),
                withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                 .foregroundColor: NSColor.white, .shadow: shadow, .paragraphStyle: style])
        }
        let u = innerRadius
        line(center.top, max(10, u * 0.14), .regular, u * 0.32)
        line(center.main, max(13, u * 0.28), .bold, 0)
        line(center.bottom, max(10, u * 0.13), .regular, -u * 0.32)
    }

    // MARK: マウス

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self)
        addTrackingArea(t)
        tracking = t
    }

    private func updateHover(_ p: CGPoint) {
        let t = bounds.contains(p) ? target(at: p) : nil
        var seg: Segment?
        if case .segment(let s)? = t { seg = s }
        let same = seg?.kind == hovered?.kind && seg?.node === hovered?.node
        if !same {
            hovered = seg
            needsDisplay = true
        }
        onHover?(t)
    }

    override func mouseMoved(with event: NSEvent) { updateHover(convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { updateHover(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { updateHover(CGPoint(x: -1, y: -1)) }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 1, let t = target(at: convert(event.locationInWindow, from: nil)) else { return }
        onClick?(t)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        updateHover(p)
        return target(at: p).flatMap { menuProvider?($0) }
    }
}
