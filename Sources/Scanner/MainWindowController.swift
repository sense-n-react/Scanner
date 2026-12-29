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
    private var unreadable: [String] = []
    private var scanner: DiskScanner?
    private var timer: Timer?

    var onClose: ((MainWindowController) -> Void)?

    /// まだ何もスキャンしていない(全ボリュームの一覧を表示している)。
    var isIdle: Bool { mode == .summary && window?.attachedSheet == nil }

    private let chart = ChartView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let volumeStack = NSStackView()
    private let warningButton = NSButton()
    private var rescanButton: NSButton!
    private var upButton: NSButton!
    private var chooseButton: NSButton!
    private var summaryButton: NSButton!

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 640, height: 480)
        w.center()
        super.init(window: w)
        // 同じ名前は 1 つのウインドウしか使えない。2 つ目以降は AppDelegate が位置を決める。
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

    func windowWillClose(_ notification: Notification) {
        stopScanner()
        releaseTree()
        mode = .summary
        window?.setFrameAutosaveName("")
        onClose?(self)
    }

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

        summaryButton = button("", "chart.pie", #selector(showSummary(_:)))
        rescanButton = button("", "arrow.clockwise", #selector(rescan(_:)))
        upButton = button("", "arrow.up", #selector(goUp(_:)))
        upButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        upButton.setContentHuggingPriority(.required, for: .horizontal)
        chooseButton = button("", "folder", #selector(chooseFolder(_:)))

        warningButton.isBordered = false
        warningButton.target = self
        warningButton.action = #selector(explainUnreadable(_:))
        warningButton.contentTintColor = .systemOrange
        warningButton.isHidden = true

        for v in [upButton!, pathLabel, left, chooseButton!, chart, summaryButton!, rescanButton!, warningButton] as [NSView] {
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
            chooseButton.topAnchor.constraint(equalTo: left.topAnchor),
            chooseButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -m),
            chart.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 10),
            chart.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 8),
            chart.trailingAnchor.constraint(equalTo: chooseButton.leadingAnchor, constant: -8),
            chart.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -36),
            summaryButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: m),
            summaryButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -m),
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
            b.toolTip = "\(v.path)\n" + L("空き \(bytes(v.free)) / \(bytes(v.total))",
                                              "\(bytes(v.free)) free of \(bytes(v.total))")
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

    private func updateTitles() {
        summaryButton.title = L("全ボリューム", "All Volumes")
        rescanButton.title = mode == .scanning ? L("中止", "Stop") : L("再スキャン", "Rescan")
        upButton.title = L("上へ", "Up")
        upButton.toolTip = L("ひとつ上のフォルダへ戻る(⌘↑)", "Go up one folder (⌘↑)")
        chooseButton.title = L("フォルダを選択…", "Choose Folder…")
        warningButton.title = L("⚠︎ 読めないフォルダが \(unreadable.count) 個あります",
                                "⚠︎ \(unreadable.count) unreadable folder\(unreadable.count == 1 ? "" : "s")")
    }

    /// 表示言語を切り替えたあとに呼ぶ。スキャン結果や表示中のフォルダはそのまま残る。
    func languageChanged() {
        reloadVolumes()
        render()
    }

    private func render() {
        updateTitles()
        switch mode {
        case .summary:
            window?.title = "Scanner"
            let total = volumes.reduce(0) { $0 + $1.total }
            chart.show(Sunburst(volumes: volumes),
                       center: CenterText(top: L("合計", "Total"), main: bytes(total), bottom: L("全ボリューム", "All Volumes")))
        case .scanning:
            chart.show(Sunburst(), center: CenterText(top: L("スキャン中", "Scanning")))
        case .tree:
            guard let current else { return }
            window?.title = showsWholeVolume ? volume!.name : displayName(current)
            if showsWholeVolume, let volume {
                chart.show(Sunburst(node: current, free: volume.free, other: otherBytes),
                           center: CenterText(top: volume.name, main: bytes(volume.total),
                                              bottom: L("空き \(bytes(volume.free))", "\(bytes(volume.free)) free")))
            } else {
                chart.show(Sunburst(node: current),
                           center: CenterText(top: displayName(current), main: bytes(current.size),
                                              bottom: canGoUp ? L("クリックで上へ", "Click to go up") : ""))
            }
        }
        upButton.isEnabled = canGoUp
        warningButton.isHidden = mode != .tree || unreadable.isEmpty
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
        setInfo(n.path, bytes(n.size), fileCountText(n.fileCount))
    }

    private func updateInfo(_ target: ChartTarget?) {
        guard mode != .scanning else { return }
        if case .segment(let s)? = target {
            switch s.kind {
            case .item: setInfo(s.node!)
            case .other: setInfo(L("その他(スナップショット、他のシステム領域、読めない場所など)", "Other (snapshots, other system areas, unreadable locations, etc.)"), bytes(otherBytes), "")
            case .volumeUsed(let i): setInfo("\(volumes[i].name) — " + L("使用中", "used"), bytes(volumes[i].used), "")
            case .volumeFree(let i): setInfo("\(volumes[i].name) — " + L("空き", "free"), bytes(volumes[i].free), "")
            }
        } else if mode == .tree, let current {
            setInfo(current)
        } else {
            setInfo(L("ボリュームをクリックするとスキャンします", "Click a volume to scan it"), "", "")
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
        render()
        window?.title = volumes.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
        setInfo(path, "", "")

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            let p = s.progress
            self?.setInfo(p.currentPath, bytes(p.bytes), fileCountText(p.files))
            self?.chart.setCenter(CenterText(top: L("スキャン中", "Scanning"), main: bytes(p.bytes),
                                             bottom: fileCountText(p.files)))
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
        if result.root.children.isEmpty && !result.unreadable.isEmpty {
            alert(L("フォルダを読めませんでした", "Could not read the folder"), L("\(path) を開く権限がありません。", "You do not have permission to open \(path)."))
        }
    }

    private func stopScanner() {
        scanner?.cancel()
        scanner = nil
        timer?.invalidate()
        timer = nil
    }

    /// 数百万ノードの解放で画面が固まらないよう、裏で破棄する。
    private func releaseTree() {
        let old = (root, current, hidden)
        root = nil
        current = nil
        volume = nil
        hidden = []
        unreadable = []
        DispatchQueue.global(qos: .utility).async { withExtendedLifetime(old) {} }
    }

    // MARK: 操作

    @objc private func volumeClicked(_ sender: NSButton) { scan(path: volumes[sender.tag].path) }

    @objc func chooseFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = L("スキャン", "Scan")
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
        let n = unreadable.count
        let a = NSAlert()
        a.messageText = L("\(n) 個のフォルダを読めませんでした", "Could not read \(n) folder\(n == 1 ? "" : "s")")
        a.informativeText = L(
            "中のサイズは合計に含まれていません。「システム設定 > プライバシーとセキュリティ > フルディスクアクセス」で Scanner を許可して起動し直すと、読める範囲が広がります。",
            "Their contents are not included in the totals. To read more of them, allow Scanner in System Settings > Privacy & Security > Full Disk Access, then reopen it.")
        let list = pathList(unreadable)
        let text = list.documentView as! NSTextView
        a.accessoryView = list
        a.addButton(withTitle: L("閉じる", "Close"))
        a.addButton(withTitle: L("設定を開く", "Open Settings"))
        // 開くときに一覧へフォーカスが移ると中央までスクロールするので、開いてから選択できるようにする。
        text.isSelectable = false
        a.beginSheetModal(for: window!) { response in
            guard response == .alertSecondButtonReturn else { return }
            NSWorkspace.shared.open(URL(string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        }
        text.isSelectable = true
    }

    /// 1 行に 1 つのパスを並べる。選択してコピーでき、長いパスは横にスクロールする。
    private func pathList(_ paths: [String]) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 220)
        scroll.borderType = .bezelBorder
        scroll.hasHorizontalScroller = true
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        let unlimited = CGFloat.greatestFiniteMagnitude
        text.isHorizontallyResizable = true
        text.maxSize = NSSize(width: unlimited, height: unlimited)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.size = NSSize(width: unlimited, height: unlimited)
        text.string = paths.joined(separator: "\n")
        return scroll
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
        add(L("開く", "Open"), #selector(openNode(_:)))
        add(L("Finder に表示", "Show in Finder"), #selector(revealNode(_:)))
        add(L("パスをコピー", "Copy Path"), #selector(copyPath(_:)))
        if !isCenter {
            menu.addItem(.separator())
            add(L("図から隠す", "Hide from Chart"), #selector(hideNode(_:)))
        }
        if !hidden.isEmpty { add(L("隠した項目をすべて戻す", "Show All Hidden Items"), #selector(unhideAll(_:))) }
        if !isCenter {
            menu.addItem(.separator())
            add(L("ゴミ箱に入れる", "Move to Trash"), #selector(trashNode(_:)))
            add(L("完全に削除…", "Delete Permanently…"), #selector(deleteNode(_:)))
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
        guard confirm(L("「\(n.name)」を完全に削除しますか?", "Permanently delete “\(n.name)”?"),
                      "\(n.path)\n\(bytes(n.size)), \(fileCountText(n.fileCount))\n\n"
                          + L("ゴミ箱には入らず、元に戻せません。", "It will not go to the Trash, and this cannot be undone."),
                      L("削除", "Delete")) else { return }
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
                if let failure { self.alert(L("削除できませんでした", "Could not delete the item"), failure.localizedDescription) }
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
        a.addButton(withTitle: L("キャンセル", "Cancel"))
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
