import Foundation
import ScannerCore

/// 表示言語。macOS 標準の AppleLanguages に保存するので、
/// 「システム設定」のアプリ別言語設定とも一致し、フォルダ選択などの標準パネルにも次回起動時から効く。
enum AppLanguage {
    private static let key = "AppleLanguages"

    private(set) static var current = effective()

    /// アプリで明示的に選んだ言語。nil ならシステムに合わせる。
    static var selection: Language? {
        guard let id = Bundle.main.bundleIdentifier,
              let tags = UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String]
        else { return nil }
        return Language.resolve(tags)
    }

    static func select(_ language: Language?) {
        if let language {
            UserDefaults.standard.set([language.rawValue], forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        current = effective()
    }

    private static func effective() -> Language {
        Language.resolve(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
}

/// 現在の表示言語の文言を返す。
func L(_ ja: String, _ en: String) -> String {
    AppLanguage.current == .ja ? ja : en
}

/// 「3 ファイル」/「3 files」
func fileCountText(_ n: Int) -> String {
    L("\(n.formatted()) ファイル", n == 1 ? "1 file" : "\(n.formatted()) files")
}
