import Foundation

/// Suggests an artist and title from a file name such as "Artist - Title". Always shown for confirmation.
func guessDetails(fromFileName name: String) -> (title: String, artist: String) {
    let whole = name.replacing(/[\s_]+/, with: " ").trimmed
    // Credits such as "Produced by ..." are neither artist nor title.
    let text = whole.replacing(/(?i)\s*[\(\[]?\b(produced|prod\.?)\s+by\b.*$/, with: "").trimmed
    guard !text.isEmpty else { return (whole, "") }
    guard let dash = text.range(of: " - ") else { return (text, "") }
    let left = String(text[..<dash.lowerBound]).trimmed
    let right = String(text[dash.upperBound...]).trimmed
    guard !left.isEmpty, !right.isEmpty else { return (text, "") }
    // "01 - Song" starts with a track number, not an artist.
    if left.wholeMatch(of: /\d{1,3}\.?/) != nil { return (right, "") }
    return (right, left)
}
