import AppKit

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
            item("Scanner について", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Scanner を隠す", #selector(NSApplication.hide(_:)), "h"),
            item("Scanner を終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("ファイル", [
            item("フォルダを選択…", #selector(W.chooseFolder(_:)), "o"),
            item("再スキャン", #selector(W.rescan(_:)), "r"),
            item("スキャンを中止", #selector(W.cancelScan(_:)), "."),
            .separator(),
            item("ウインドウを閉じる", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("表示", [
            item("上のフォルダへ", #selector(W.goUp(_:)), up),
            item("全ボリュームの一覧", #selector(W.showSummary(_:)), "0"),
            item("隠した項目をすべて戻す", #selector(W.unhideAll(_:)), "u", [.command, .shift]),
        ])
        add("ウインドウ", [
            item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return bar
    }
}
