import Foundation
import Testing
@testable import ScannerCore

private func withTree(_ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("scn-\(UUID().uuidString)")
    let fm = FileManager.default
    try fm.createDirectory(at: root.appendingPathComponent("a/日本語"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("b"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    func data(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
    try data(400_000).write(to: root.appendingPathComponent("a/日本語/big.bin"))
    try data(100_000).write(to: root.appendingPathComponent("a/small.bin"))
    try data(200_000).write(to: root.appendingPathComponent("b/orig.bin"))
    try fm.linkItem(at: root.appendingPathComponent("b/orig.bin"), to: root.appendingPathComponent("b/hard.bin"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
    try body(root)
}

private func duBytes(_ path: String) throws -> Int64 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    p.arguments = ["-sk", path]
    let pipe = Pipe()
    p.standardOutput = pipe
    try p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return Int64(out.split(separator: "\t")[0])! * 1024
}

@Test func scanMatchesDu() throws {
    try withTree { root in
        let r = try #require(DiskScanner(path: root.path).run())
        #expect(r.unreadable.isEmpty)
        #expect(r.root.fileCount == 5) // 3 ファイル + ハードリンク + シンボリックリンク
        #expect(r.root.size == (try duBytes(root.path)))
        #expect(r.root.children.first?.name == "a")
        let big = r.root.descend(["a", "日本語"]).children[0]
        #expect(FileManager.default.fileExists(atPath: big.path))
    }
}

@Test func unreadableFoldersAreListed() throws {
    try withTree { root in
        let b = root.appendingPathComponent("b").path
        chmod(b, 0)
        defer { chmod(b, 0o755) }
        #expect(DiskScanner(path: root.path).run()?.unreadable == [b])
    }
}

@Test func cancelReturnsNil() {
    let s = DiskScanner(path: "/usr")
    s.cancel()
    #expect(s.run() == nil)
}

@Test func hideAndRemoveKeepTotals() throws {
    try withTree { root in
        let r = try #require(DiskScanner(path: root.path).run()).root
        let total = r.size, files = r.fileCount
        let a = r.descend(["a"]), inner = r.descend(["a", "日本語"])
        inner.hide()
        #expect(r.size == total - inner.size)
        a.hide()
        // 祖先が非表示のまま子を戻しても、ルートの合計は変わらない。
        let hiddenTotal = r.size
        inner.unhide()
        #expect(r.size == hiddenTotal)
        a.unhide()
        #expect(r.size == total && r.fileCount == files)
        a.removeFromTree()
        #expect(r.size == total - a.size)
        #expect(!r.children.contains { $0 === a })
    }
}

@Test func sunburstLayout() throws {
    try withTree { root in
        let r = try #require(DiskScanner(path: root.path).run()).root
        let s = Sunburst(node: r)
        let top = s.segments.filter { $0.depth == 1 }
        #expect(abs((top.map(\.end).max() ?? 0) - 1) < 1e-9)
        #expect(s.maxDepth == 3)
        #expect(s.hit(angle: 0.01, depth: 3)?.node?.name == "big.bin")

        let v = Sunburst(node: r, free: r.size, other: 2 * r.size)
        #expect(abs(v.freeFraction - 0.25) < 1e-9)
        let other = try #require(v.segments.first { $0.kind == .other })
        #expect(abs(other.start - 0.25) < 1e-9 && abs(other.end - 0.75) < 1e-9)
    }
}

/// 実際のシステムフォルダ(読み取りのみ、内容が変わらない)でも du と一致すること。
@Test func systemFolderMatchesDu() throws {
    let r = try #require(DiskScanner(path: "/usr/share").run())
    #expect(r.root.fileCount > 1000)
    #expect(r.root.size == (try duBytes("/usr/share")))
}

@Test func languageResolution() {
    #expect(Language.resolve(["ja-JP", "en-JP"]) == .ja)
    #expect(Language.resolve(["en"]) == .en)
    #expect(Language.resolve(["fr-FR", "ja"]) == .ja)
    #expect(Language.resolve(["fr-FR"]) == .en)
    #expect(Language.resolve([]) == .en)
}
