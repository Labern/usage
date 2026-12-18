import Foundation

// MARK: - Fast JSONL scanning
//
// Claude Code's transcripts run to hundreds of MB (730 MB on Labern's Mac,
// 2026-12-03), and only ~2% of lines carry a turn. Turning whole files into
// Swift Strings, splitting them and searching each line with String.contains
// (Unicode-aware, character by character) cost ~10 s of CPU and ~770 MB of
// memory at every launch. Here files are memory-mapped, lines are found with
// memchr, the cheap tests are memmem on raw bytes, and only a line that passes
// them is ever decoded.

public enum JSONL {
    /// The file's bytes, mapped rather than read: pages load as they're
    /// touched and don't count against the app's memory.
    public static func mapped(_ url: URL) -> Data? {
        try? Data(contentsOf: url, options: .alwaysMapped)
    }

    /// Calls `body` with every complete line of `data` from `start` on (the
    /// newline excluded). Returns how many bytes were consumed: up to and
    /// including the last newline, so a line still being written is left for
    /// the next read instead of being lost.
    @discardableResult
    public static func forEachLine(in data: Data, from start: Int = 0,
                                   _ body: (UnsafeRawBufferPointer) -> Void) -> Int {
        guard start < data.count else { return 0 }
        return data.withUnsafeBytes { (all: UnsafeRawBufferPointer) -> Int in
            guard let base = all.baseAddress else { return 0 }
            var pos = start
            let end = all.count
            while pos < end {
                let rest = end - pos
                guard let nl = memchr(base + pos, 0x0A, rest) else { break }
                let len = base.distance(to: UnsafeRawPointer(nl)) - pos
                if len > 0 { body(UnsafeRawBufferPointer(start: base + pos, count: len)) }
                pos += len + 1
            }
            return pos - start
        }
    }

    /// Byte search: does `line` contain `needle`?
    public static func contains(_ line: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = line.baseAddress, line.count >= needle.count, !needle.isEmpty else { return false }
        return needle.withUnsafeBytes { n in memmem(base, line.count, n.baseAddress, n.count) != nil }
    }

    /// Decodes one line as a JSON object.
    public static func object(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        guard let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Runs `body` over a String's UTF-8 bytes without copying when possible.
    public static func withBytes<T>(_ line: String, _ body: (UnsafeRawBufferPointer) -> T) -> T {
        var s = line
        return s.withUTF8 { body(UnsafeRawBufferPointer($0)) }
    }

    static let usageKey = Array("\"usage\"".utf8)
    static let assistant = Array("\"assistant\"".utf8)
    static let typeAssistant = Array("\"type\":\"assistant\"".utf8)
    static let limitNote = Array("usageLimitNote".utf8)
    static let limitReached = Array("usage_limit_reached".utf8)

    /// A line Claude Code wrote for an assistant message (format check for Sentinel).
    public static func isAssistantLine(_ line: UnsafeRawBufferPointer) -> Bool { contains(line, typeAssistant) }
}
