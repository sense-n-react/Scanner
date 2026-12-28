import Foundation

/// サンバースト図の 1 区画。角度は 12 時から時計回りの 0...1。
public struct Segment {
    public enum Kind: Equatable {
        case item          // ファイルまたはフォルダ
        case other         // 使用中だがスキャンで見えなかった領域
        case volumeUsed(Int)
        case volumeFree(Int)
    }
    public let kind: Kind
    public let node: Node?
    public let start: Double
    public let end: Double
    /// 1 が中心円のすぐ外側。
    public let depth: Int
    public var mid: Double { (start + end) / 2 }
}

public struct Sunburst {
    public private(set) var segments: [Segment] = []
    /// 中心円に描く空き容量の割合(ボリューム全体表示のときだけ 0 より大きい)。
    public private(set) var freeFraction = 0.0
    public private(set) var maxDepth = 0

    public static let depthLimit = 9
    static let minFraction = 0.0012

    public init() {}

    /// フォルダ表示。free / other はボリューム全体を表示するときに渡す。
    public init(node: Node, free: Int64 = 0, other: Int64 = 0) {
        let total = Double(node.size + free + other)
        guard total > 0 else { return }
        freeFraction = Double(free) / total
        add(node, from: 0, depth: 1, total: total)
        let used = Double(node.size) / total
        let rest = Double(other) / total
        if rest >= Self.minFraction {
            segments.append(Segment(kind: .other, node: nil, start: used, end: used + rest, depth: 1))
            maxDepth = max(maxDepth, 1)
        }
    }

    /// 全ボリュームの一覧表示。
    public init(volumes: [Volume]) {
        let total = Double(volumes.reduce(0) { $0 + $1.total })
        guard total > 0 else { return }
        var a = 0.0
        for (i, v) in volumes.enumerated() {
            let u = Double(v.used) / total, f = Double(v.free) / total
            segments.append(Segment(kind: .volumeUsed(i), node: nil, start: a, end: a + u, depth: 1))
            segments.append(Segment(kind: .volumeFree(i), node: nil, start: a + u, end: a + u + f, depth: 1))
            a += u + f
        }
        maxDepth = 1
    }

    private mutating func add(_ dir: Node, from start: Double, depth: Int, total: Double) {
        guard depth <= Self.depthLimit else { return }
        var a = start
        // children はスキャン時に大きい順。非表示操作で順が崩れても break はしない。
        for c in dir.children where !c.isHidden {
            let w = Double(c.size) / total
            if w >= Self.minFraction {
                segments.append(Segment(kind: .item, node: c, start: a, end: a + w, depth: depth))
                maxDepth = max(maxDepth, depth)
                if c.isDirectory { add(c, from: a, depth: depth + 1, total: total) }
            }
            a += w
        }
    }

    public func hit(angle: Double, depth: Int) -> Segment? {
        segments.first { $0.depth == depth && angle >= $0.start && angle < $0.end }
    }
}
