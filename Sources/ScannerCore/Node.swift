import Foundation

/// スキャン結果の 1 ファイルまたは 1 フォルダ。
public final class Node {
    public let name: String
    public let isDirectory: Bool
    public internal(set) weak var parent: Node?
    public internal(set) var children: [Node] = []
    /// ディスク上の割り当てサイズ。フォルダは配下の合計(非表示の項目を除く)。
    public internal(set) var size: Int64
    public internal(set) var fileCount: Int
    public internal(set) var isHidden = false

    init(name: String, isDirectory: Bool, size: Int64 = 0, parent: Node? = nil) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.fileCount = isDirectory ? 0 : 1
        self.parent = parent
    }

    /// ルートの name は絶対パス。
    public var path: String {
        var parts: [String] = []
        var top = self
        while let p = top.parent {
            parts.append(top.name)
            top = p
        }
        if parts.isEmpty { return top.name }
        let base = top.name == "/" ? "" : top.name
        return base + "/" + parts.reversed().joined(separator: "/")
    }

    /// 配下を集計し、大きい順に並べ替える。
    func aggregate() {
        guard isDirectory else { return }
        size = 0
        fileCount = 0
        for c in children {
            c.aggregate()
            size += c.size
            fileCount += c.fileCount
        }
        children.sort { $0.size != $1.size ? $0.size > $1.size : $0.name < $1.name }
    }

    /// 非表示の祖先より上は、すでにこの枝の分が引かれているので触らない。
    private func adjustAncestors(size ds: Int64, files df: Int) {
        var p = parent
        while let n = p {
            n.size += ds
            n.fileCount += df
            if n.isHidden { break }
            p = n.parent
        }
    }

    public func hide() {
        guard !isHidden, parent != nil else { return }
        isHidden = true
        adjustAncestors(size: -size, files: -fileCount)
    }

    public func unhide() {
        guard isHidden else { return }
        isHidden = false
        adjustAncestors(size: size, files: fileCount)
    }

    public func removeFromTree() {
        guard let p = parent else { return }
        if !isHidden { adjustAncestors(size: -size, files: -fileCount) }
        p.children.removeAll { $0 === self }
        parent = nil
    }

    /// 相対パスの各要素をたどる。見つからなければ最後に見つかった祖先を返す。
    public func descend(_ names: [String]) -> Node {
        var n = self
        for name in names {
            guard let c = n.children.first(where: { $0.name == name && $0.isDirectory }) else { break }
            n = c
        }
        return n
    }

    public func namesFromRoot() -> [String] {
        var names: [String] = []
        var n = self
        while let p = n.parent {
            names.append(n.name)
            n = p
        }
        return names.reversed()
    }
}
