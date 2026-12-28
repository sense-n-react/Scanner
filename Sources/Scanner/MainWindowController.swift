import AppKit
import ScannerCore

private let byteFormatter: ByteCountFormatter = {
    let f = ByteCountFormatter()
    f.countStyle = .file
    return f
}()

private func bytes(_ n: Int64) -> String { byteFormatter.string(fromByteCount: n) }

final class MainWindowController: NSWindowController, NSMenuItemValidation, NSWindowDelegate {
    private enum Mode { case summary, scanning, tree }

    private var mode = Mode.summary
    private var volumes: [Volume] = []
    private var scanPath: String?
    private var root: Node?
    private var current: Node?
    /// スキャン対象がボリューム全体のときだけ設定する。
    private var volume: Volume?
    private var hidden: [Node] = []
    private var unreadable = 0
    private var scanner: DiskScanner?
    private var timer: Timer?

    private let chart = ChartView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let volumeStack = NSStackView()
    private let warningButton = NSButton()
    private var rescanButton: NSButton!
    private var upButton: NSButton!

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Scanner"
        w.minSize = NSSize(width: 640, height: 480)
        w.center()
        super.init(window: w)
        w.setFrameAutosaveName("Main")
        w.delegate = self
        buildUI()

        chart.onHover = { [weak self] in self?.updateInfo($0) }
        chart.onClick = { [weak self] in self?.click($0) }
        chart.menuProvider = { [weak self] in self?.contextMenu($0) }

        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                  NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(self, selector: #selector(volumesChanged), name: n, object: nil)
        }
        reloadVolumes()
        showSummary(nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 画面

    private func button(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        b.imagePosition = .imageLeading
        b.bezelStyle = .rounded
        return b
    }

    private func buildUI() {
        let content = window!.contentView!
        window!.registerForDraggedTypes([.fileURL])

        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.font = .systemFont(ofSize: 13, weight: .medium)
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for l in [sizeLabel, countLabel] {
            l.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        }

        volumeStack.orientation = .vertical
        volumeStack.alignment = .leading
        volumeStack.spacing = 6

        let left = NSStackView(views: [sizeLabel, countLabel, volumeStack])
        left.orientation = .vertical
        left.alignment = .leading
        left.setCustomSpacing(20, after: countLabel)

        let summary = button("全ボリューム", "chart.pie", #selector(showSummary(_:)))
        rescanButton = button("再スキャン", "arrow.clockwise", #selector(rescan(_:)))
        upButton = button("上へ", "arrow.up", #selector(goUp(_:)))
        upButton.toolTip = "ひとつ上のフォルダへ戻る(⌘↑)"
        upButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        upButton.setContentHuggingPriority(.required, for: .horizontal)
        let right = button("フォルダを選択…", "folder", #selector(chooseFolder(_:)))

        warningButton.isBordered = false
        warningButton.target = self
        warningButton.action = #selector(explainUnreadable(_:))
        warningButton.contentTintColor = .systemOrange
        warningButton.isHidden = true

        for v in [upButton!, pathLabel, left, right, chart, summary, rescanButton!, warningButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        let m: CGFloat = 14
        NSLayoutConstraint.activate([
            upButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            upButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            pathLabel.centerYAnchor.constraint(equalTo: upButton.centerYAnchor),
            pathLabel.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 8),
            pathLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            left.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 12),
            left.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            left.widthAnchor.constraint(equalToConstant: 150),
            right.topAnchor.constraint(equalTo: left.topAnchor),
            right.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            chart.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 10),
            chart.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 8),
            chart.trailingAnchor.constraint(equalTo: right.leadingAnchor, constant: -8),
            chart.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -36),
            summary.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            summary.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -m),
            rescanButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            rescanButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -m),
            warningButton.centerXAnchor.constraint(equalTo: chart.centerXAnchor),
            warningButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
    }

    @objc private func volumesChanged() {
        reloadVolumes()
        if mode == .summary { render() }
    }

    private func reloadVolumes() {
        volumes = Volume.mounted()
        volumeStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, v) in volumes.enumerated() {
            let symbol = !v.isLocal ? "network" : v.isInternal ? "internaldrive" : "externaldrive"
            let b = button(v.name, symbol, #selector(volumeClicked(_:)))
            b.tag = i
            b.isBordered = false
            b.lineBreakMode = .byTruncatingMiddle
            b.toolTip = "\(v.path)\n空き \(bytes(v.free)) / \(bytes(v.total))"
            b.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
            volumeStack.addArrangedSubview(b)
        }
    }

    /// 使用中なのにツリーに現れない容量(スナップショット、読めない場所など)。
    private var otherBytes: Int64 {
        guard let volume, let root else { return 0 }
        let hiddenBytes = hidden.reduce(0) { $0 + $1.size }
        return max(0, volume.used - root.size - hiddenBytes)
    }

    private var showsWholeVolume: Bool { volume != nil && current === root }

    /// ボリュームの最上位を表示しているときだけ、これ以上は上がれない。
    private var canGoUp: Bool {
        guard mode == .tree, let current else { return false }
        return current.parent != nil || (volume == nil && current.name != "/")
    }

    private func render() {
        switch mode {
        case .summary:
            let total = volumes.reduce(0) { $0 + $1.total }
            chart.show(Sunburst(volumes: volumes),
                       center: CenterText(top: "合計", main: bytes(total), bottom: "全ボリューム"))
        case .scanning:
            chart.show(Sunburst(), center: CenterText(top: "スキャン中"))
        case .tree:
            guard let current else { return }
            if showsWholeVolume, let volume {
                chart.show(Sunburst(node: current, free: volume.free, other: otherBytes),
                           center: CenterText(top: volume.name, main: bytes(volume.total),
                                              bottom: "空き \(bytes(volume.free))"))
            } else {
                chart.show(Sunburst(node: current),
                           center: CenterText(top: displayName(current), main: bytes(current.size),
                                              bottom: canGoUp ? "クリックで上へ" : ""))
            }
        }
        upButton.isEnabled = canGoUp
        warningButton.isHidden = mode != .tree || unreadable == 0
        warningButton.title = "⚠︎ 読めないフォルダが \(unreadable) 個あります"
        updateInfo(nil)
    }

    private func displayName(_ n: Node) -> String {
        n.parent == nil && n.name != "/" ? (n.name as NSString).lastPathComponent : n.name
    }

    private func setInfo(_ path: String, _ size: String, _ count: String) {
        pathLabel.stringValue = path
        sizeLabel.stringValue = size
        countLabel.stringValue = count
    }

    private func setInfo(_ n: Node) {
        setInfo(n.path, bytes(n.size), "\(n.fileCount.formatted()) ファイル")
    }

    private func updateInfo(_ target: ChartTarget?) {
        guard mode != .scanning else { return }
        if case .segment(let s)? = target {
            switch s.kind {
            case .item: setInfo(s.node!)
            case .other: setInfo("その他(スナップショット、他のシステム領域、読めない場所など)", bytes(otherBytes), "")
            case .volumeUsed(let i): setInfo("\(volumes[i].name) — 使用中", bytes(volumes[i].used), "")
            case .volumeFree(let i): setInfo("\(volumes[i].name) — 空き", bytes(volumes[i].free), "")
            }
        } else if mode == .tree, let current {
            setInfo(current)
        } else {
            setInfo("ボリュームをクリックするとスキャンします", "", "")
        }
    }

    // MARK: スキャン

    /// keepingTree を指定すると、中止したときに今の表示へ戻れる。
    func scan(path: String, restoring names: [String] = [], keepingTree: Bool = false) {
        stopScanner()
        let s = DiskScanner(path: path)
        scanner = s
        if !keepingTree { releaseTree() }
        mode = .scanning
        rescanButton.title = "中止"
        render()
        setInfo(path, "", "")

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            let p = s.progress
            self?.setInfo(p.currentPath, bytes(p.bytes), "\(p.files.formatted()) ファイル")
            self?.chart.setCenter(CenterText(top: "スキャン中", main: bytes(p.bytes),
                                             bottom: "\(p.files.formatted()) ファイル"))
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = s.run()
            DispatchQueue.main.async {
                guard let self, self.scanner === s else { return }
                self.stopScanner()
                guard let result else { return self.showSummary(nil) }
                self.finish(result, path: path, names: names)
            }
        }
    }

    private func finish(_ result: ScanResult, path: String, names: [String]) {
        reloadVolumes()
        releaseTree()
        scanPath = path
        root = result.root
        unreadable = result.unreadable
        volume = volumes.first { $0.path == path }
        current = result.root.descend(names)
        mode = .tree
        render()
        if result.root.children.isEmpty && result.unreadable > 0 {
            alert("フォルダを読めませんでした", "\(path) を開く権限がありません。")
        }
    }

    private func stopScanner() {
        scanner?.cancel()
        scanner = nil
        timer?.invalidate()
        timer = nil
        rescanButton.title = "再スキャン"
    }

    /// 数百万ノードの解放で画面が固まらないよう、裏で破棄する。
    private func releaseTree() {
        let old = (root, current, hidden)
        root = nil
        current = nil
        volume = nil
        hidden = []
        unreadable = 0
        DispatchQueue.global(qos: .utility).async { withExtendedLifetime(old) {} }
    }

    // MARK: 操作

    @objc private func volumeClicked(_ sender: NSButton) { scan(path: volumes[sender.tag].path) }

    @objc func chooseFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "スキャン"
        p.beginSheetModal(for: window!) { [weak self] r in
            if r == .OK, let url = p.url { self?.scan(path: url.path) }
        }
    }

    @objc func rescan(_ sender: Any?) {
        if mode == .scanning { return cancelScan(sender) }
        guard mode == .tree, let scanPath else { return volumesChanged() }
        scan(path: scanPath, restoring: current?.namesFromRoot() ?? [])
    }

    @objc func cancelScan(_ sender: Any?) {
        guard mode == .scanning else { return }
        guard root != nil else { return showSummary(nil) }
        stopScanner()
        mode = .tree
        render()
    }

    @objc func showSummary(_ sender: Any?) {
        stopScanner()
        releaseTree()
        reloadVolumes()
        mode = .summary
        render()
    }

    @objc func goUp(_ sender: Any?) {
        guard canGoUp, let current else { return }
        if let p = current.parent {
            self.current = p
            render()
        } else {
            // スキャンを始めたフォルダより上はまだ読んでいないので、親フォルダを読む。
            scan(path: (current.name as NSString).deletingLastPathComponent, keepingTree: true)
        }
    }

    @objc func unhideAll(_ sender: Any?) {
        hidden.forEach { $0.unhide() }
        hidden = []
        render()
    }

    @objc private func explainUnreadable(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "\(unreadable) 個のフォルダを読めませんでした"
        a.informativeText = "macOS が保護しているフォルダです。「システム設定 > プライバシーとセキュリティ > フルディスクアクセス」で Scanner を許可して起動し直すと、読める範囲が広がります。"
        a.addButton(withTitle: "設定を開く")
        a.addButton(withTitle: "閉じる")
        if a.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        }
    }

    private func click(_ target: ChartTarget) {
        switch target {
        case .center:
            goUp(nil)
        case .segment(let s):
            switch s.kind {
            case .volumeUsed(let i), .volumeFree(let i): scan(path: volumes[i].path)
            case .other: break
            case .item:
                guard let n = s.node, n.isDirectory else { return }
                current = n
                render()
            }
        }
    }

    // MARK: 右クリックメニュー

    private func contextMenu(_ target: ChartTarget) -> NSMenu? {
        guard mode == .tree else { return nil }
        var node = current
        var isCenter = true
        if case .segment(let s) = target {
            node = s.node
            isCenter = false
        }
        guard let node else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = node
            menu.addItem(i)
        }
        add("開く", #selector(openNode(_:)))
        add("Finder に表示", #selector(revealNode(_:)))
        add("パスをコピー", #selector(copyPath(_:)))
        if !isCenter {
            menu.addItem(.separator())
            add("図から隠す", #selector(hideNode(_:)))
        }
        if !hidden.isEmpty { add("隠した項目をすべて戻す", #selector(unhideAll(_:))) }
        if !isCenter {
            menu.addItem(.separator())
            add("ゴミ箱に入れる", #selector(trashNode(_:)))
            add("完全に削除…", #selector(deleteNode(_:)))
        }
        return menu
    }

    private func node(_ sender: NSMenuItem) -> Node { sender.representedObject as! Node }
    private func url(_ n: Node) -> URL { URL(fileURLWithPath: n.path, isDirectory: n.isDirectory) }

    @objc private func openNode(_ sender: NSMenuItem) { NSWorkspace.shared.open(url(node(sender))) }

    @objc private func revealNode(_ sender: NSMenuItem) {
        NSWorkspace.shared.activateFileViewerSelecting([url(node(sender))])
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node(sender).path, forType: .string)
    }

    @objc private func hideNode(_ sender: NSMenuItem) {
        let n = node(sender)
        n.hide()
        hidden.append(n)
        render()
    }

    @objc private func trashNode(_ sender: NSMenuItem) {
        remove(node(sender)) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }

    @objc private func deleteNode(_ sender: NSMenuItem) {
        let n = node(sender)
        guard confirm("「\(n.name)」を完全に削除しますか?",
                      "\(n.path)\n\(bytes(n.size))、\(n.fileCount.formatted()) ファイル\n\nゴミ箱には入らず、元に戻せません。",
                      "削除") else { return }
        remove(n) { try FileManager.default.removeItem(at: $0) }
    }

    private func remove(_ n: Node, _ action: @escaping (URL) throws -> Void) {
        let target = url(n)
        let owner = root
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let failure: Error?
            do { try action(target); failure = nil } catch { failure = error }
            DispatchQueue.main.async {
                guard let self else { return }
                if let failure { self.alert("削除できませんでした", failure.localizedDescription) }
                guard self.root === owner else { return }
                if failure == nil {
                    // 消した枝の中を表示中なら、残っている親まで戻る。
                    var c = self.current
                    while let x = c, x !== n { c = x.parent }
                    if c === n { self.current = n.parent }
                    self.hidden.removeAll { h in
                        var x: Node? = h
                        while let y = x, y !== n { x = y.parent }
                        return x === n
                    }
                    n.removeFromTree()
                    if let v = self.volume { self.volume = Volume(path: v.path) ?? v }
                    if self.mode == .tree { self.render() }
                } else if n.isDirectory && self.mode == .tree {
                    // 途中まで消えている可能性があるので読み直す。
                    self.rescan(nil)
                }
            }
        }
    }

    // MARK: フォルダのドロップ(NSWindow がデリゲートへ転送する)

    private func droppedFolder(_ info: NSDraggingInfo) -> URL? {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first { $0.hasDirectoryPath }
    }

    @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFolder(sender) == nil ? [] : .generic
    }

    @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let u = droppedFolder(sender) else { return false }
        scan(path: u.path)
        return true
    }

    // MARK: 補助

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// 既定ボタン(Return)はキャンセルにしておく。
    private func confirm(_ title: String, _ text: String, _ action: String) -> Bool {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "キャンセル")
        a.addButton(withTitle: action).hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goUp(_:)): return canGoUp
        case #selector(cancelScan(_:)): return mode == .scanning
        case #selector(rescan(_:)): return mode != .scanning
        case #selector(unhideAll(_:)): return !hidden.isEmpty
        default: return true
        }
    }
}
