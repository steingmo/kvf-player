import Foundation

/// Lowercased with accents and Faroese letters flattened, so a remote with an
/// English keyboard can still find "Góðan morgun Føroyar" by typing "godan foroyar".
private func searchKey(_ text: String) -> String {
    text.lowercased()
        .replacingOccurrences(of: "ð", with: "d")
        .replacingOccurrences(of: "ø", with: "o")
        .replacingOccurrences(of: "æ", with: "ae")
        .folding(options: .diacriticInsensitive, locale: nil)
}

/// True when every word of the query occurs somewhere in the title.
public func matchesSearch(_ title: String, _ query: String) -> Bool {
    let key = searchKey(title)
    let words = searchKey(query).split(whereSeparator: \.isWhitespace)
    return !words.isEmpty && words.allSatisfy { key.contains($0) }
}
