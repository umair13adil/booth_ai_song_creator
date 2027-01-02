import Foundation

/// Small helpers around NSRegularExpression for the score's text reading, which leans on regular expressions the way
/// the Windows app does. Patterns are compiled once and kept.
enum Rx {
    private static let lock = NSLock()
    private static var cache: [String: NSRegularExpression] = [:]

    static func rx(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        let key = "\(options.rawValue)|\(pattern)"
        lock.lock(); defer { lock.unlock() }
        if let r = cache[key] { return r }
        let r = try! NSRegularExpression(pattern: pattern, options: options)
        cache[key] = r
        return r
    }

    static func test(_ pattern: String, _ s: String, _ o: NSRegularExpression.Options = []) -> Bool {
        rx(pattern, o).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func count(_ pattern: String, _ s: String, _ o: NSRegularExpression.Options = []) -> Int {
        rx(pattern, o).numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
    }

    /// Every match, each as its whole text then its groups ("" for a group that didn't take part).
    static func all(_ pattern: String, _ s: String, _ o: NSRegularExpression.Options = []) -> [[String]] {
        rx(pattern, o).matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
        }
    }

    static func first(_ pattern: String, _ s: String, _ o: NSRegularExpression.Options = []) -> [String]? {
        guard let m = rx(pattern, o).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    static func replace(_ pattern: String, _ s: String, _ with: String, _ o: NSRegularExpression.Options = []) -> String {
        rx(pattern, o).stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }

    /// Replaces each match with what `f` makes of its groups.
    static func replace(_ pattern: String, _ s: String, _ o: NSRegularExpression.Options = [], _ f: ([String]) -> String) -> String {
        let ms = rx(pattern, o).matches(in: s, range: NSRange(s.startIndex..., in: s))
        var out = ""
        var at = s.startIndex
        for m in ms {
            guard let r = Range(m.range, in: s) else { continue }
            out += s[at..<r.lowerBound]
            out += f((0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" })
            at = r.upperBound
        }
        return out + s[at...]
    }

    static func split(_ pattern: String, _ s: String) -> [String] {
        var out: [String] = []
        var at = s.startIndex
        for m in rx(pattern).matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out.append(String(s[at..<r.lowerBound]))
            at = r.upperBound
        }
        out.append(String(s[at...]))
        return out
    }

    static func escape(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
}
