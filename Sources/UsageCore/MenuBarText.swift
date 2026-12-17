import Foundation

/// The menu bar text, then the same text with parts left off the end, longest first:
/// "75% › Resets Tue 11:00 › Fable out" → "75% › Resets Tue 11:00" → "75%".
public func menuBarCandidates(_ text: String, separator: String) -> [String] {
    let parts = text.components(separatedBy: separator)
    return (1...parts.count).reversed().map { parts.prefix($0).joined(separator: separator) }
}
