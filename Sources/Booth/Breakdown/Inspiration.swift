import Foundation

/// How far the new instrumental moves from the track that inspired it.
enum InspirationDistance: String, Codable, CaseIterable {
    /// Its tempo, key, shape and groove, in the style it sounds like.
    case close
    /// Its tempo, key and shape, in a neighbouring style.
    case twist
    /// Half or double time and the other side of the key: how a DJ flips a record.
    case flip

    var title: String {
        switch self { case .close: return "Close to its vibe"; case .twist: return "Same shape, new style"; case .flip: return "Flip it" }
    }
    var about: String {
        switch self {
        case .close: return "Same tempo, key, parts and groove, played by Booth's own band."
        case .twist: return "Same tempo, key and parts, in a style next door."
        case .flip: return "Half or double time, and the brighter or darker side of the key."
        }
    }
    var index: Int { InspirationDistance.allCases.firstIndex(of: self)! }
}

enum InspirationLength: String, Codable, CaseIterable {
    case full, short
    var title: String { self == .full ? "As long as the track" : "Shorter: up to the first big part" }
}

struct InspirationChoice: Codable, Equatable {
    var distance: InspirationDistance = .close
    /// Nil: Booth picks from what it heard.
    var genre: Genre?
    var length: InspirationLength = .full
}

/// A lane of the new band, before it is a song's.
struct PlannedLane: Equatable {
    var role: LaneRole
    var sound: String
    var levelDb: Double
}

/// A new instrumental, worked out from a track's profile. It takes the track's measurements (tempo, key, the length and
/// energy of each part, the feel of its drums) and nothing it plays: the chords come from Booth's own progressions,
/// every note from Booth's arranger, and no audio of the track goes into it. A port of the Windows app's Inspiration.cs.
struct InspirationPlan {
    var arrangement: Arrangement
    var lanes: [PlannedLane]
    var title: String
    /// What came from the track.
    var taken: [String]
    /// What is Booth's own.
    var own: [String]

    static func from(_ t: TrackProfile, _ choice: InspirationChoice) -> InspirationPlan {
        var key = t.key ?? MusicalKey(root: 9, minor: true)
        var bpm = t.bpm
        var scale = 1.0
        if choice.distance == .flip {
            scale = bpm >= 110 ? 0.5 : 2
            if bpm * scale < 55 || bpm * scale > 180 { scale = 1 }
            key = key.minor ? MusicalKey(root: (key.root + 3) % 12, minor: false) : MusicalKey(root: (key.root + 9) % 12, minor: true)
        }
        bpm *= scale
        let genre = choice.genre ?? pickGenre(t, choice.distance, bpm)
        bpm = fitTempo(bpm, genre)
        let recipe = genre.recipe

        let drums = drumsFor(t.groove, genre, choice.distance)
        var (swing, feel) = drums.timing
        if choice.distance == .close && t.groove.swing > 0.15 { swing = max(0, min(1, t.groove.swing)) }

        var sections = sectionsFor(t, scale)
        if choice.length == .short { sections = shorter(sections, 240 / bpm) }
        let choruses = t.sections.filter { $0.part == .chorus || $0.part == .drop }
        let verses = t.sections.filter { $0.part == .verse }
        let chorusEnergy = choruses.isEmpty ? 1 : choruses.map(\.energy).reduce(0, +) / Double(choruses.count)
        let verseEnergy = verses.isEmpty ? chorusEnergy : verses.map(\.energy).reduce(0, +) / Double(verses.count)
        var h: Int32 = 17
        for c in t.name.utf16 { h = h &* 31 &+ Int32(c) }
        let seed = Int(h & 0x7fff_ffff)

        var a = Arrangement.for(genre, key: key, bpm: Int(bpm.rounded()))
        a.tempo = (bpm * 100).rounded() / 100
        a.sections = sections
        a.drumStyle = drums
        a.kit = choice.distance == .flip ? recipe.otherKit : recipe.kit
        a.swing = swing
        a.feel = feel
        a.fills = t.groove.busyness >= 2.5 ? 0.55 : 0.3
        a.progressionVariant = (seed + choice.distance.index) % Progressions.variantCount
        a.chorusLift = chorusEnergy - verseEnergy >= 0.3
        a.stripped = !verses.isEmpty && verseEnergy < 0.55 * chorusEnergy && verses.allSatisfy { !$0.drums }
        a.strings = t.layers.music >= 0.55 && t.groove.busyness < 3
        a.padThroughout = t.layers.drums < 0.15
        a.heldKeys = t.layers.drums < 0.12 && t.barsPerChord >= 2

        var lanes = [
            PlannedLane(role: .keys, sound: recipe.keysSound, levelDb: -6),
            PlannedLane(role: .bass, sound: "Warm sub", levelDb: t.layers.bass >= 0.3 ? -5 : -7),
            PlannedLane(role: .drums, sound: a.kit.name, levelDb: t.layers.drums >= 0.35 ? -4 : -6),
        ]
        if a.strings { lanes.append(PlannedLane(role: .pad, sound: "Soft strings", levelDb: -12)) }

        let shape = sections.map { "\($0.name) \($0.bars)" }.joined(separator: " · ")
        var taken = [
            scale == 1 ? "Tempo: \(Int(t.bpm.rounded())) BPM" : "Tempo: \(Int(t.bpm.rounded())) BPM, felt at \(Int(bpm.rounded()))",
            choice.distance == .flip && t.key != nil ? "Key: \(key.longName), the other side of \(t.key!.longName)"
                : "Key: \(key.longName)" + (t.key == nil ? " (Booth couldn't hear one, so it chose)" : ""),
            "Shape in bars: \(shape)",
            "Energy: the same quiet and loud parts, in the same places",
        ]
        if choice.distance == .close { taken.append("Groove: \(t.groove.summary)") }
        var styleLine = "Style: \(genre.title)"
        if choice.genre == nil, let g = t.styles.first(where: { $0.genre == genre }), !g.why.isEmpty {
            styleLine += " (\(g.why.prefix(1).lowercased() + g.why.dropFirst()))"
        }
        let own = [
            styleLine,
            "Chords: Booth's own \(genre == .rnb ? "R&B" : genre.title.lowercased()) progressions in \(key.name), not the track's",
            "Melody and sounds: none from the track. Booth's band writes every note.",
        ]
        let name = t.name.count <= 40 ? t.name : String(t.name.prefix(38)).trimmingCharacters(in: .whitespaces) + "…"
        return InspirationPlan(arrangement: a, lanes: lanes, title: "Inspired by \(name)", taken: taken, own: own)
    }

    private static func pickGenre(_ t: TrackProfile, _ d: InspirationDistance, _ bpm: Double) -> Genre {
        let best = t.bestStyle?.genre ?? .pop
        if d == .close { return best }
        var others: [Genre] = []
        for g in t.styles.dropFirst().map(\.genre) + best.recipe.neighbours where g != best && !others.contains(g) { others.append(g) }
        if d == .twist { return others.first { best.recipe.neighbours.contains($0) } ?? others.first ?? best }
        // A flip moves the tempo, so it goes to a style that lives there.
        return (others + Genre.allCases).first { $0 != best && inRange(bpm, $0) } ?? others.first ?? best
    }

    private static func inRange(_ bpm: Double, _ g: Genre) -> Bool {
        let r = g.recipe
        func within(_ b: Double) -> Bool { b >= r.tempo.low && b <= r.tempo.high }
        return within(bpm) || (r.twoSpeeds && (within(bpm * 2) || within(bpm / 2)))
    }

    /// A style with two speeds keeps the count it is written at (trap at 140, not 70).
    private static func fitTempo(_ bpm: Double, _ g: Genre) -> Double {
        let r = g.recipe
        var b = bpm
        if r.twoSpeeds && b < r.tempo.low && b * 2 <= r.tempo.high + 10 { b *= 2 }
        return max(50, min(200, b))
    }

    private static func drumsFor(_ g: TrackGroove, _ genre: Genre, _ d: InspirationDistance) -> DrumStyle {
        let fits = genre.recipe.grooves
        let heard: DrumStyle? = g.fourOnTheFloor ? .fourFloor : g.halfTime ? .halftime : g.swing >= 0.5 ? .swing : g.hatsPerBeat >= 3 ? .busy : nil
        if d != .flip, let h = heard, fits.contains(h) { return h }
        if d == .flip { return fits.first { $0 != genre.defaultDrums && $0 != heard } ?? genre.defaultDrums }
        return genre.defaultDrums
    }

    /// The track's parts as the band's song form. `scale` is the tempo change: at half time each part has half the bars,
    /// so it lasts as long as before.
    private static func sectionsFor(_ t: TrackProfile, _ scale: Double) -> [Section] {
        var out: [Section] = []
        var bar = 1
        for s in t.sections {
            let bars = scale == 1 ? s.bars : max(2, Int((Double(s.bars) * scale / 2).rounded()) * 2)
            var cues: SectionCues?
            switch s.part {
            case .intro: cues = SectionCues(bassFromBar: s.bass ? 1 : nil, drumsFromBar: s.drums ? 1 : nil)
            case .build: cues = SectionCues(drumsFromBar: s.drums ? nil : bars / 2 + 1, sparseDrumBars: bars / 2)
            case .breakdown: cues = SectionCues(bassFromBar: s.bass ? nil : bars + 1, drumsFromBar: s.drums ? nil : bars + 1)
            default:
                if !s.drums || !s.bass { cues = SectionCues(bassFromBar: s.bass ? nil : bars + 1, drumsFromBar: s.drums ? nil : bars + 1) }
            }
            if let c = cues, c.drumsFromBar == nil, c.bassFromBar == nil, c.sparseDrumBars == 0 { cues = nil }
            out.append(Section(name: s.name, startBar: bar, bars: bars, kind: s.part.kind, cues: cues))
            bar += bars
        }
        return out.isEmpty ? SongForm.standard() : out
    }

    /// The intro, everything up to the first big part (and the next one too while it is still short), and a short outro.
    private static func shorter(_ sections: [Section], _ barSeconds: Double) -> [Section] {
        var keep: [Section] = []
        var seconds = 0.0
        for s in sections {
            if s.kind == .outro { break }
            var k = s
            k.bars = s.kind == .intro ? min(s.bars, 4) : s.bars
            keep.append(k)
            seconds += Double(k.bars) * barSeconds
            if s.kind == .chorus && seconds >= 75 { break }
        }
        if var o = sections.last(where: { $0.kind == .outro }) { o.bars = min(o.bars, 4); keep.append(o) }
        else { keep.append(Section(name: "Outro", startBar: 1, bars: 4, kind: .outro)) }
        var bar = 1
        return keep.map { s in var p = s; p.startBar = bar; bar += s.bars; return p }
    }
}
