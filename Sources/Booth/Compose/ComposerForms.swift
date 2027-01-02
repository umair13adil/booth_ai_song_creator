import Foundation

/// One part of a song shape before it is fitted to a length: its kind, how long it usually is, and how far it may grow
/// or shrink when the singer asks for a longer or shorter song.
struct FormPart: Equatable {
    var name: String
    var kind: Section.Kind
    var bars: Int
    var minBars: Int
    var maxBars: Int
    var preChorus = false
}

/// A song shape the composer offers ("Radio single", "Hook first"...). The parts are in the order they play.
struct ComposerForm: Identifiable {
    var id: String
    var title: String
    var about: String
    var parts: [FormPart]
    /// The shape keeps its own length whatever length is asked for (a sting is a few seconds, not a minute).
    var fixed = false
    var bars: Int { parts.map(\.bars).reduce(0, +) }
}

/// The song shapes, and how one is stretched or shortened to the length the singer picks. A port of the Windows
/// app's ComposerForms.cs: pure functions, tested.
enum ComposerForms {
    private static func intro(_ bars: Int = 4) -> FormPart { FormPart(name: "Intro", kind: .intro, bars: bars, minBars: 2, maxBars: 8) }
    private static func verse(_ bars: Int = 8) -> FormPart { FormPart(name: "Verse", kind: .verse, bars: bars, minBars: 4, maxBars: 16) }
    private static func pre() -> FormPart { FormPart(name: "Pre-chorus", kind: .verse, bars: 4, minBars: 2, maxBars: 8, preChorus: true) }
    private static func chorus(_ bars: Int = 8, _ name: String = "Chorus") -> FormPart { FormPart(name: name, kind: .chorus, bars: bars, minBars: 4, maxBars: 16) }
    private static func bridge(_ bars: Int = 8, _ name: String = "Bridge") -> FormPart { FormPart(name: name, kind: .bridge, bars: bars, minBars: 4, maxBars: 8) }
    private static func outro(_ bars: Int = 4) -> FormPart { FormPart(name: "Outro", kind: .outro, bars: bars, minBars: 2, maxBars: 8) }

    static let all: [ComposerForm] = [
        ComposerForm(id: "radio", title: "Radio single", about: "Verse, pre-chorus, chorus twice, a bridge, then the last chorus. The shape most hits use.",
                     parts: [intro(), verse(), pre(), chorus(), verse(), pre(), chorus(), bridge(), chorus(), outro()]),
        ComposerForm(id: "short", title: "Short and sweet", about: "Verse and chorus twice. Quick to write, easy to finish.",
                     parts: [intro(), verse(), chorus(), verse(), chorus(), outro()]),
        ComposerForm(id: "hook", title: "Hook first", about: "Opens on the chorus so the catchy part comes first, like a lot of dance and rap songs.",
                     parts: [intro(2), chorus(), verse(), chorus(), verse(), chorus(), outro()]),
        ComposerForm(id: "story", title: "Story song", about: "Two verses before the first chorus, for songs with a lot to say.",
                     parts: [intro(), verse(), verse(), chorus(), verse(), chorus(), bridge(), chorus(), outro()]),
        ComposerForm(id: "loop", title: "Long verses", about: "Long verses on one groove with a short hook between them. Good for rap and freestyle.",
                     parts: [intro(), verse(16), chorus(8, "Hook"), verse(16), chorus(8, "Hook"), outro()]),
        ComposerForm(id: "club", title: "Club mix", about: "A long intro and outro for DJs, a breakdown in the middle and a double chorus at the end.",
                     parts: [intro(8), verse(), chorus(), verse(), chorus(), bridge(8, "Breakdown"), chorus(16), outro(8)]),
    ]

    /// Shapes for film, book and game music (see Score/). They aren't offered on the composer screen, but a cue opened
    /// there keeps its shape.
    static let score: [ComposerForm] = [
        ComposerForm(id: "score-cue", title: "Score cue", about: "Opens quietly, states the theme, rises, comes back to the theme and resolves.",
                     parts: [FormPart(name: "Opening", kind: .intro, bars: 4, minBars: 2, maxBars: 8), FormPart(name: "Theme", kind: .verse, bars: 8, minBars: 4, maxBars: 16),
                             FormPart(name: "Rise", kind: .chorus, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Theme", kind: .verse, bars: 8, minBars: 4, maxBars: 16),
                             FormPart(name: "Resolve", kind: .outro, bars: 4, minBars: 2, maxBars: 8)]),
        ComposerForm(id: "score-underscore", title: "Underscore", about: "Low and steady under dialogue: no big lift, the theme only hinted at.",
                     parts: [FormPart(name: "Opening", kind: .intro, bars: 4, minBars: 2, maxBars: 8), FormPart(name: "Bed", kind: .verse, bars: 8, minBars: 4, maxBars: 16),
                             FormPart(name: "Bed", kind: .verse, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Turn", kind: .bridge, bars: 8, minBars: 4, maxBars: 8),
                             FormPart(name: "Fade", kind: .outro, bars: 4, minBars: 2, maxBars: 8)]),
        ComposerForm(id: "score-suite", title: "Main title", about: "The story's theme in full: an opening, the theme twice, a big statement and a held ending.",
                     parts: [FormPart(name: "Opening", kind: .intro, bars: 4, minBars: 2, maxBars: 8), FormPart(name: "Theme", kind: .verse, bars: 8, minBars: 4, maxBars: 16),
                             FormPart(name: "Statement", kind: .chorus, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Interlude", kind: .bridge, bars: 8, minBars: 4, maxBars: 8),
                             FormPart(name: "Statement", kind: .chorus, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Finale", kind: .outro, bars: 4, minBars: 2, maxBars: 8)]),
        ComposerForm(id: "score-loop", title: "Game loop", about: "Two halves that repeat with no start or end, so a game can play it for as long as the level lasts.",
                     parts: [FormPart(name: "Loop A", kind: .verse, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Loop B", kind: .chorus, bars: 8, minBars: 4, maxBars: 16),
                             FormPart(name: "Loop A", kind: .verse, bars: 8, minBars: 4, maxBars: 16), FormPart(name: "Loop B", kind: .chorus, bars: 8, minBars: 4, maxBars: 16)]),
        ComposerForm(id: "score-sting", title: "Sting", about: "A few seconds for a moment: a win, a loss, a door opening.",
                     parts: [FormPart(name: "Hit", kind: .chorus, bars: 1, minBars: 1, maxBars: 1), FormPart(name: "Ring", kind: .outro, bars: 1, minBars: 1, maxBars: 1)],
                     fixed: true),
    ]

    static func get(_ id: String) -> ComposerForm { all.first { $0.id == id } ?? score.first { $0.id == id } ?? all[0] }

    static let shortestSeconds = 60.0, longestSeconds = 420.0

    /// How long the shape lasts at this tempo before any fitting.
    static func naturalSeconds(_ form: ComposerForm, bpm: Double) -> Double { Double(form.bars) * 240 / bpm }

    /// The shape fitted to about `targetSeconds` at `bpm`: verses and choruses grow or shrink four bars at a time
    /// (intros, outros and pre-choruses two), and a last chorus is added when even the longest parts are too short.
    /// Sections are named for the singer ("Verse 2", "Chorus 3") and placed bar after bar from bar 1.
    static func fit(_ form: ComposerForm, targetSeconds: Double, bpm: Double) -> [Section] {
        let target = min(longestSeconds, max(shortestSeconds, targetSeconds))
        var wanted = Int((target / (240 / bpm)).rounded())
        var parts = form.parts
        var bars = parts.map(\.bars)
        if form.fixed { wanted = bars.reduce(0, +) }

        func step(_ p: FormPart) -> Int { p.kind == .intro || p.kind == .outro || p.preChorus ? 2 : 4 }
        // Grow: verses first, then choruses, then the rest; each pass adds one step to one part.
        func growOrder() -> [Int] {
            func rank(_ p: FormPart) -> Int {
                switch p.kind { case .verse where !p.preChorus: return 0; case .chorus: return 1; case .bridge: return 2; default: return 3 }
            }
            return parts.indices.sorted { a, b in
                (rank(parts[a]), bars[a] - parts[a].bars, a) < (rank(parts[b]), bars[b] - parts[b].bars, b)
            }
        }
        // Shrink: intros and outros first, then pre-choruses and bridges, then verses, choruses last.
        func shrinkOrder() -> [Int] {
            func rank(_ p: FormPart) -> Int {
                switch p.kind {
                case .intro, .outro: return 0
                case .bridge: return 1
                case .verse: return p.preChorus ? 1 : 2
                default: return 3
                }
            }
            return parts.indices.sorted { a, b in
                let ra = rank(parts[a]), rb = rank(parts[b])
                if ra != rb { return ra < rb }
                let sa = bars[a] - parts[a].minBars, sb = bars[b] - parts[b].minBars
                if sa != sb { return sa > sb }
                return a > b
            }
        }

        for _ in 0..<200 {
            let total = bars.reduce(0, +)
            if total < wanted - 2 {
                if let grow = growOrder().first(where: { bars[$0] + step(parts[$0]) <= parts[$0].maxBars && total + step(parts[$0]) <= wanted + 2 }) {
                    bars[grow] += step(parts[grow]); continue
                }
                let full = growOrder().allSatisfy { bars[$0] + step(parts[$0]) > parts[$0].maxBars }
                if full, let chorus = parts.lastIndex(where: { $0.kind == .chorus }), total + 8 <= wanted + 4 {
                    // Every part is at its longest: one more chorus before the outro.
                    let at = parts.lastIndex(where: { $0.kind == .outro }) ?? parts.count
                    var c = parts[chorus]; c.bars = 8
                    parts.insert(c, at: at)
                    bars.insert(8, at: at)
                    continue
                }
                break
            }
            if total > wanted + 2 {
                guard let shrink = shrinkOrder().first(where: { bars[$0] - step(parts[$0]) >= parts[$0].minBars }) else { break }
                bars[shrink] -= step(parts[shrink])
                continue
            }
            break
        }

        var out: [Section] = []
        var counts: [String: Int] = [:]
        var bar = 1
        for (i, p) in parts.enumerated() {
            let n = (counts[p.name] ?? 0) + 1
            counts[p.name] = n
            let name = n == 1 || p.kind == .intro || p.kind == .outro ? p.name : "\(p.name) \(n)"
            out.append(Section(name: name, startBar: bar, bars: bars[i], kind: p.kind))
            bar += bars[i]
        }
        return out
    }

    static func isPreChorus(_ s: Section) -> Bool { s.kind == .verse && s.name.hasPrefix("Pre-chorus") }
}
