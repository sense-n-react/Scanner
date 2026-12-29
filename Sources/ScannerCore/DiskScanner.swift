import Darwin
import Foundation

public struct ScanProgress {
    public var files = 0
    public var bytes: Int64 = 0
    public var currentPath = ""
}

public struct ScanResult {
    public let root: Node
    /// 権限などの理由で読めなかったフォルダのパス(名前順)。
    public let unreadable: [String]
}

/// getattrlistbulk を複数スレッドで回してフォルダツリーを読む。
/// シンボリックリンクはたどらず、別ボリュームには入らず、ハードリンクは 1 回だけ数える。
public final class DiskScanner {
    private struct FileKey: Hashable { let dev: Int32; let ino: UInt64 }
    private struct Entry {
        var name = ""
        var isDir = false
        var isMountPoint = false
        var size: Int64 = 0
        var links: UInt32 = 1
        var dev: Int32 = 0
        var ino: UInt64 = 0
    }

    private static let dataVolume = "/System/Volumes/Data"

    private let rootPath: String
    private let cond = NSCondition()
    // 以下はすべて cond で保護する。
    private var stack: [Node] = []
    private var active = 0
    private var cancelled = false
    private var seenLinks = Set<FileKey>()
    private var state = ScanProgress()
    private var unreadable: [String] = []
    private var allowedDevices = Set<Int32>()

    public init(path: String) { rootPath = path }

    public var progress: ScanProgress {
        cond.lock(); defer { cond.unlock() }
        return state
    }

    public func cancel() {
        cond.lock()
        cancelled = true
        cond.broadcast()
        cond.unlock()
    }

    /// 完了まで呼び出しスレッドをブロックする。中止されたら nil。
    public func run() -> ScanResult? {
        // iCloud の未ダウンロード項目を、読むだけで実体化させない。
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        let root = Node(name: rootPath, isDirectory: true)
        var st = stat()
        if stat(rootPath, &st) == 0 { allowedDevices.insert(st.st_dev) }
        // 起動ディスクはシステムとデータの 2 ボリュームに分かれ、firmlink でつながっている。
        var sys = stat(), data = stat()
        if stat("/", &sys) == 0, stat(Self.dataVolume, &data) == 0, st.st_dev == sys.st_dev {
            allowedDevices.insert(data.st_dev)
        }

        stack = [root]
        let workers = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        let group = DispatchGroup()
        for _ in 0..<workers {
            group.enter()
            let t = Thread { [self] in
                work()
                group.leave()
            }
            t.qualityOfService = .userInitiated
            t.start()
        }
        group.wait()
        if cancelled { return nil }
        root.aggregate()
        return ScanResult(root: root, unreadable: unreadable.sorted())
    }

    private func work() {
        let bufSize = 256 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 16)
        defer { buf.deallocate() }
        while true {
            cond.lock()
            while stack.isEmpty && active > 0 && !cancelled { cond.wait() }
            if cancelled || stack.isEmpty {
                cond.broadcast()
                cond.unlock()
                return
            }
            let dir = stack.removeLast()
            active += 1
            cond.unlock()

            let path = dir.path
            let entries = read(path, buf, bufSize)

            cond.lock()
            if let entries {
                var subdirs: [Node] = []
                dir.children.reserveCapacity(entries.count)
                for e in entries {
                    var size = e.size
                    if !e.isDir && e.links > 1 && !seenLinks.insert(FileKey(dev: e.dev, ino: e.ino)).inserted {
                        size = 0
                    }
                    let n = Node(name: e.name, isDirectory: e.isDir, size: size, parent: dir)
                    dir.children.append(n)
                    if e.isDir {
                        let isData = e.name == "Data" && path == "/System/Volumes"
                        if !e.isMountPoint && !isData { subdirs.append(n) }
                    } else {
                        state.files += 1
                        state.bytes += size
                    }
                }
                stack.append(contentsOf: subdirs)
            } else {
                unreadable.append(path)
            }
            state.currentPath = path
            active -= 1
            cond.broadcast()
            cond.unlock()
        }
    }

    /// 読めなければ nil。別ボリュームなら空配列。
    private func read(_ path: String, _ buf: UnsafeMutableRawPointer, _ bufSize: Int) -> [Entry]? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        guard allowedDevices.contains(st.st_dev) else { return [] }

        let cReturned: UInt32 = 0x8000_0000, cError: UInt32 = 0x2000_0000
        let cName: UInt32 = 0x1, cDev: UInt32 = 0x2, cType: UInt32 = 0x8, cFileID: UInt32 = 0x0200_0000
        let dMount: UInt32 = 0x4
        let fLinks: UInt32 = 0x1, fAlloc: UInt32 = 0x4

        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = cReturned | cError | cName | cDev | cType | cFileID
        al.dirattr = dMount
        al.fileattr = fLinks | fAlloc

        var out: [Entry] = []
        while true {
            let count = getattrlistbulk(fd, &al, buf, bufSize, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return out.isEmpty ? nil : out
            }
            if count == 0 { return out }
            var entry = UnsafeRawPointer(buf)
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                var p = entry + 4
                func take<T>(_ type: T.Type) -> T {
                    defer { p += MemoryLayout<T>.size }
                    return p.loadUnaligned(as: type)
                }
                let common = take(UInt32.self)
                _ = take(UInt32.self) // volattr
                let dirA = take(UInt32.self)
                let fileA = take(UInt32.self)
                _ = take(UInt32.self) // forkattr

                var e = Entry()
                var failed = false
                if common & cError != 0 { failed = take(UInt32.self) != 0 }
                if common & cName != 0 {
                    let refBase = p
                    let offset = take(Int32.self)
                    _ = take(UInt32.self)
                    e.name = String(cString: (refBase + Int(offset)).assumingMemoryBound(to: CChar.self))
                }
                if common & cDev != 0 { e.dev = take(Int32.self) }
                if common & cType != 0 { e.isDir = take(UInt32.self) == 2 /* VDIR */ }
                if common & cFileID != 0 { e.ino = take(UInt64.self) }
                if dirA & dMount != 0 { e.isMountPoint = take(UInt32.self) & 1 != 0 }
                if fileA & fLinks != 0 { e.links = take(UInt32.self) }
                if fileA & fAlloc != 0 { e.size = take(Int64.self) }
                if !failed && !e.name.isEmpty { out.append(e) }
                entry += length
            }
        }
    }
}
