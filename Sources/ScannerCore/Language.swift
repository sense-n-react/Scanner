import Foundation

public enum Language: String, CaseIterable {
    case ja, en

    /// 優先順の言語リスト("ja-JP" など)から、対応している最初の言語を選ぶ。なければ英語。
    public static func resolve(_ preferred: [String]) -> Language {
        for tag in preferred {
            if let code = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first,
               let l = Language(rawValue: code.lowercased()) { return l }
        }
        return .en
    }
}
