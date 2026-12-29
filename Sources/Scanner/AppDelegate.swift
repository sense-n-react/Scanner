import AppKit
import ScannerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 開いているウインドウ。閉じたら外して、スキャン結果ごと解放する。
    private var controllers: [MainWindowController] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        installMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        // フォルダを渡されて起動したときは、すでにウインドウがある。
        if controllers.isEmpty { newWindow(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Finder や Dock アイコンへのドロップで渡されたフォルダをスキャンする。
    func application(_ application: NSApplication, open urls: [URL]) {
        openFolders(urls.filter(\.hasDirectoryPath))
    }

    // MARK: ウインドウ

    @objc func newWindow(_ sender: Any?) { makeWindow().showWindow(nil) }

    private func makeWindow() -> MainWindowController {
        let front = NSApp.orderedWindows.first { $0.windowController is MainWindowController }
        let c = MainWindowController()
        if let front, let w = c.window, !front.styleMask.contains(.fullScreen) {
            // 手前のウインドウと同じ大きさで、少しずらして置く。
            w.setFrame(front.frame, display: false)
            let next = w.cascadeTopLeft(from: NSPoint(x: front.frame.minX, y: front.frame.maxY))
            _ = w.cascadeTopLeft(from: next)
        }
        c.onClose = { [weak self] closed in
            // 閉じる処理の途中で解放しないよう、次の周回で外す。
            DispatchQueue.main.async { self?.controllers.removeAll { $0 === closed } }
        }
        controllers.append(c)
        return c
    }

    /// フォルダごとに 1 つのウインドウで開く。まだ何もスキャンしていないウインドウがあれば、それを使う。
    private func openFolders(_ urls: [URL]) {
        for url in urls {
            let c = controllers.first(where: \.isIdle) ?? makeWindow()
            c.showWindow(nil)
            c.scan(path: url.path)
        }
    }

    /// Finder の右クリックメニュー(サービス)から呼ばれる。名前は Info.plist の NSMessage と対応する。
    @objc func scanFolder(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        let folders = (urls ?? []).filter(\.hasDirectoryPath)
        guard !folders.isEmpty else {
            error.pointee = L("フォルダが選択されていません。", "No folder is selected.") as NSString
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        openFolders(folders)
    }

    /// どちらの言語が表示されていても見つけられるよう、項目名は両方の言語で出す。
    private func languageItem() -> NSMenuItem {
        let menu = NSMenu()
        let selection = AppLanguage.selection
        let choices: [(String, Language?)] = [
            (L("システムに合わせる", "Use System Language"), nil), ("日本語", .ja), ("English", .en),
        ]
        for (title, language) in choices {
            let i = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = language?.rawValue
            i.state = language == selection ? .on : .off
            menu.addItem(i)
        }
        let top = NSMenuItem(title: L("言語 (Language)", "Language (言語)"), action: nil, keyEquivalent: "")
        top.submenu = menu
        return top
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        AppLanguage.select((sender.representedObject as? String).flatMap(Language.init(rawValue:)))
        installMenu()
        controllers.forEach { $0.languageChanged() }
    }

    private func installMenu() {
        let menu = makeMenu()
        NSApp.mainMenu = menu
        // 開いているウインドウの一覧を「ウインドウ」メニューに出す。
        NSApp.windowsMenu = menu.items.last?.submenu
    }

    private func makeMenu() -> NSMenu {
        func item(_ title: String, _ action: Selector, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let top = NSMenuItem()
            top.submenu = m
            bar.addItem(top)
        }
        typealias W = MainWindowController
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        add("Scanner", [
            item(L("Scanner について", "About Scanner"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            languageItem(),
            .separator(),
            item(L("Scanner を隠す", "Hide Scanner"), #selector(NSApplication.hide(_:)), "h"),
            item(L("Scanner を終了", "Quit Scanner"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(L("ファイル", "File"), [
            item(L("新規ウインドウ", "New Window"), #selector(newWindow(_:)), "n"),
            item(L("フォルダを選択…", "Choose Folder…"), #selector(W.chooseFolder(_:)), "o"),
            item(L("再スキャン", "Rescan"), #selector(W.rescan(_:)), "r"),
            item(L("スキャンを中止", "Stop Scanning"), #selector(W.cancelScan(_:)), "."),
            .separator(),
            item(L("ウインドウを閉じる", "Close Window"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(L("編集", "Edit"), [
            item(L("コピー", "Copy"), #selector(NSText.copy(_:)), "c"),
            item(L("すべてを選択", "Select All"), #selector(NSText.selectAll(_:)), "a"),
        ])
        add(L("表示", "View"), [
            item(L("上のフォルダへ", "Enclosing Folder"), #selector(W.goUp(_:)), up),
            item(L("全ボリュームの一覧", "All Volumes"), #selector(W.showSummary(_:)), "0"),
            item(L("隠した項目をすべて戻す", "Show All Hidden Items"), #selector(W.unhideAll(_:)), "u", [.command, .shift]),
        ])
        add(L("ウインドウ", "Window"), [
            item(L("しまう", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(L("すべてを手前に移動", "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))),
        ])
        return bar
    }
}
