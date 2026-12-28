import AppKit
import ScannerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let main = MainWindowController()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Finder や Dock アイコンへのドロップで渡されたフォルダをスキャンする。
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: { $0.hasDirectoryPath }) { main.scan(path: url.path) }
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
        NSApp.mainMenu = makeMenu()
        main.languageChanged()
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
            item(L("フォルダを選択…", "Choose Folder…"), #selector(W.chooseFolder(_:)), "o"),
            item(L("再スキャン", "Rescan"), #selector(W.rescan(_:)), "r"),
            item(L("スキャンを中止", "Stop Scanning"), #selector(W.cancelScan(_:)), "."),
            .separator(),
            item(L("ウインドウを閉じる", "Close Window"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        add(L("表示", "View"), [
            item(L("上のフォルダへ", "Enclosing Folder"), #selector(W.goUp(_:)), up),
            item(L("全ボリュームの一覧", "All Volumes"), #selector(W.showSummary(_:)), "0"),
            item(L("隠した項目をすべて戻す", "Show All Hidden Items"), #selector(W.unhideAll(_:)), "u", [.command, .shift]),
        ])
        add(L("ウインドウ", "Window"), [
            item(L("しまう", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return bar
    }
}
