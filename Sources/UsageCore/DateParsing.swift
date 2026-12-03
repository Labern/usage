import Foundation

/// Parses the timestamps in Claude Code transcripts and claude.ai's usage API:
/// "2026-06-18T00:37:42.925Z", "2026-06-18T03:39:59.404516+00:00",
/// "2026-12-10T22:00:00+00:00" (whole seconds). Any number of fraction digits,
/// Z or ±HH:MM.
///
/// Read by hand, not with a DateFormatter: this runs once per turn over the
/// whole history, and building two or three ICU formatters per call made dates
/// a large share of Usage's launch cost (2026-12-03). Anything that doesn't fit
/// the shape falls back to shared formatters.
public func parseUsageDate(_ string: String) -> Date? {
    if let fast = fastISO8601(string) { return fast }
    return DateFallback.parse(string)
}

private func fastISO8601(_ string: String) -> Date? {
    var s = string
    return s.withUTF8 { b -> Date? in
        let n = b.count
        guard n >= 20, b[4] == 0x2D, b[7] == 0x2D, b[10] == 0x54 || b[10] == 0x20, b[13] == 0x3A, b[16] == 0x3A
        else { return nil }
        func num(_ i: Int, _ len: Int) -> Int? {
            var v = 0
            for k in i..<(i + len) {
                let c = b[k]
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2),
              let h = num(11, 2), let mi = num(14, 2), let sec = num(17, 2),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, sec < 61 else { return nil }
        var i = 19
        var fraction = 0.0
        if i < n, b[i] == 0x2E {                       // "." then any number of digits
            i += 1
            var scale = 0.1
            let startDigits = i
            while i < n, b[i] >= 0x30, b[i] <= 0x39 { fraction += Double(b[i] - 0x30) * scale; scale /= 10; i += 1 }
            guard i > startDigits else { return nil }
        }
        guard i < n else { return nil }
        var offset = 0
        if b[i] == 0x5A {                              // Z
            i += 1
        } else if b[i] == 0x2B || b[i] == 0x2D {       // +HH:MM / -HH:MM
            guard i + 6 == n, b[i + 3] == 0x3A, let oh = num(i + 1, 2), let om = num(i + 4, 2) else { return nil }
            offset = (oh * 3600 + om * 60) * (b[i] == 0x2D ? -1 : 1)
            i += 6
        } else { return nil }
        guard i == n else { return nil }

        // Days since 1970-01-01 (Howard Hinnant's days_from_civil).
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = (mo + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        let seconds = Double(days * 86_400 + h * 3600 + mi * 60 + sec - offset) + fraction
        return Date(timeIntervalSince1970: seconds)
    }
}

/// Formatters built once and shared (parsing with them is thread-safe).
private enum DateFallback {
    static let micro: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX"
        return f
    }()
    static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static func parse(_ s: String) -> Date? {
        micro.date(from: s) ?? isoFraction.date(from: s) ?? iso.date(from: s)
    }
}
