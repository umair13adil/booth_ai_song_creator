import Foundation

// MARK: - Basic theory

/// The song styles. The first five are the Mac's first styles; the rest came from the Windows app (Theory.cs and
/// Styles.cs), with the same chords, grooves and voicings, so a song made on either plays the same.
enum Genre: String, Codable, CaseIterable, Identifiable {
    case lofi = "Lo-fi"
    case acoustic = "Acoustic"
    case rnb = "R&B"
    case ballad = "Pop ballad"
    case afrobeats = "Afrobeats"
    case jazz = "Jazz"
    case funk = "Funk"
    case rock = "Rock"
    case house = "House"
    case pop = "Pop"
    case hipHop = "Hip-hop"
    case trap = "Trap"
    case reggaeton = "Reggaeton"
    case desiPop = "Desi pop"
    case ghazal = "Ghazal"
    case bhangra = "Bhangra"
    case qawwali = "Qawwali"
    case sufiRock = "Sufi rock"
    var id: String { rawValue }

    var recipe: StyleRecipe { Styles.recipe(self) }
    var title: String { recipe.title }
    var defaultBPM: Int { recipe.bpm }
    var defaultDrums: DrumStyle { recipe.drums }
    var defaultKit: DrumKit { recipe.kit }
    var keysSound: String { recipe.keysSound }
    /// One of the Mac's first five styles, which keep the swing and feel their songs have always had.
    var isFirstFive: Bool { Genre.allCases.firstIndex(of: self)! <= Genre.allCases.firstIndex(of: .afrobeats)! }
}

enum DrumStyle: String, Codable, CaseIterable, Identifiable {
    case lazy = "Lazy", straight = "Straight", busy = "Busy", halftime = "Half-time", afro = "Afro"
    case swing = "Swing", funky = "Funky", fourFloor = "Four on the floor", boomBap = "Boom bap", trap = "Trap", dembow = "Dembow"
    case keherwa = "Keherwa", dholak = "Dholak", chaal = "Chaal", qawwali = "Qawwali", dholakRock = "Rock with dholak"
    var id: String { rawValue }
    /// The drum styles written for a hand drum.
    var usesHandDrum: Bool { [.keherwa, .dholak, .chaal, .qawwali, .dholakRock].contains(self) }
    /// How swung and how loose the style is played (swing 0...1, feel 0 robot ... 1 human).
    var timing: (swing: Double, feel: Double) {
        switch self {
        case .lazy: return (0.75, 0.85)
        case .straight: return (0.1, 0.5)
        case .halftime: return (0.45, 0.6)
        case .afro: return (0.3, 0.6)
        case .busy: return (0.35, 0.5)
        case .swing: return (1, 0.7)
        case .funky: return (0.2, 0.45)
        case .fourFloor: return (0, 0.2)
        case .boomBap: return (0.7, 0.75)
        case .trap: return (0, 0.25)
        case .dembow: return (0, 0.35)
        case .keherwa: return (0.25, 0.7)
        case .dholak: return (0, 0.5)
        case .chaal: return (0.8, 0.5)
        case .qawwali: return (0, 0.6)
        case .dholakRock: return (0, 0.5)
        }
    }
}

/// The hand drums Booth plays itself (`BoothSounds`).
enum HandDrum: String, Codable { case tabla = "Tabla", dholak = "Dholak", dhol = "Dhol" }

/// Kits of the Booth Drums Lua instrument (its "Kit" control). The Lua instrument has only the first four, so Ardour
/// plays the others as the tight kit. The last three are hand drums Booth makes itself.
enum DrumKit: Int, Codable, CaseIterable, Identifiable {
    case dusty = 0, eightOhEight = 1, tight = 2, brushed = 3, rock = 4, funk = 5, tabla = 6, dholak = 7, dhol = 8
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .dusty: return "Dusty lo-fi kit"
        case .eightOhEight: return "808 kit"
        case .tight: return "Tight pop kit"
        case .brushed: return "Brushed kit"
        case .rock: return "Rock kit"
        case .funk: return "Funk kit"
        case .tabla: return "Tabla"
        case .dholak: return "Dholak"
        case .dhol: return "Dhol"
        }
    }
    var tag: String {
        switch self {
        case .dusty: return "LO-FI"
        case .eightOhEight: return "BEATS"
        case .tight: return "POP"
        case .brushed: return "SOFT"
        case .rock: return "ROCK"
        case .funk: return "FUNK"
        case .tabla, .dholak, .dhol: return "DESI"
        }
    }
    /// The kits that are one hand drum, not a drum set.
    var isHandDrum: Bool { rawValue >= DrumKit.tabla.rawValue }
    /// The hand drum a kit plays. Beside a drum set it is a dholak.
    var handDrum: HandDrum { self == .tabla ? .tabla : self == .dhol ? .dhol : .dholak }
    /// The kit number the Booth Drums Lua instrument has for this kit.
    var luaKit: Int { rawValue <= DrumKit.brushed.rawValue ? rawValue : DrumKit.tight.rawValue }
}

struct MusicalKey: Codable, Hashable {
    var root: Int      // pitch class, 0 = C
    var minor: Bool

    static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    var name: String { MusicalKey.names[root] + (minor ? "m" : "") }
    var longName: String { MusicalKey.names[root] + (minor ? " minor" : " major") }

    static var all: [MusicalKey] {
        (0..<12).flatMap { [MusicalKey(root: $0, minor: true), MusicalKey(root: $0, minor: false)] }
    }
}

enum Quality: String, Codable {
    case maj, min, maj7, min7, dom7, sus2, sus4, dim
    var intervals: [Int] {
        switch self {
        case .maj: return [0, 4, 7]
        case .min: return [0, 3, 7]
        case .maj7: return [0, 4, 7, 11]
        case .min7: return [0, 3, 7, 10]
        case .dom7: return [0, 4, 7, 10]
        case .sus2: return [0, 2, 7]
        case .sus4: return [0, 5, 7]
        case .dim: return [0, 3, 6]
        }
    }
    var suffix: String {
        switch self {
        case .maj: return ""
        case .min: return "m"
        case .maj7: return "maj7"
        case .min7: return "m7"
        case .dom7: return "7"
        case .sus2: return "sus2"
        case .sus4: return "sus4"
        case .dim: return "dim"
        }
    }
}

struct Chord: Codable, Hashable {
    var degree: Int    // semitones above the key root
    var quality: Quality
    func root(in key: MusicalKey) -> Int { (key.root + degree) % 12 }
    func name(in key: MusicalKey) -> String { MusicalKey.names[root(in: key)] + quality.suffix }
}

enum Progressions {
    /// A style with chords of its own uses those. The first five styles share one set, and must keep it: songs store
    /// which chords they use as a number, not as names.
    static func verse(_ key: MusicalKey, variant: Int, genre: Genre = .lofi) -> [Chord] {
        pick(own[OwnKey(genre: genre, minor: key.minor)]?.verse ?? (key.minor ? minorVerse : majorVerse), variant)
    }
    static func chorus(_ key: MusicalKey, variant: Int, lift: Bool, genre: Genre = .lofi) -> [Chord] {
        let sets = lift ? (key.minor ? minorLift : majorLift)
            : own[OwnKey(genre: genre, minor: key.minor)]?.chorus ?? (key.minor ? minorChorus : majorChorus)
        return pick(sets, variant)
    }
    private static func pick(_ sets: [[Chord]], _ v: Int) -> [Chord] { sets[((v % sets.count) + sets.count) % sets.count] }

    private struct OwnKey: Hashable { var genre: Genre; var minor: Bool }

    /// "10-maj7" is a maj7 chord ten semitones above the home note; "10-" is a plain major chord.
    private static func sets(_ s: String...) -> [[Chord]] {
        s.map { set in
            set.split(separator: " ").map { one in
                let parts = one.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                let suffix = parts.count > 1 ? String(parts[1]) : ""
                let q: Quality = [.maj, .min, .maj7, .min7, .dom7, .sus2, .sus4, .dim].first { $0.suffix == suffix } ?? .maj
                return Chord(degree: Int(parts[0]) ?? 0, quality: q)
            }
        }
    }

    private static let own: [OwnKey: (verse: [[Chord]], chorus: [[Chord]])] = [
        OwnKey(genre: .jazz, minor: true): (sets("0-m7 5-m7 2-dim 7-7", "0-m7 8-maj7 2-dim 7-7", "5-m7 10-7 3-maj7 8-maj7"),
                                             sets("5-m7 10-7 3-maj7 7-7", "2-dim 7-7 0-m7 0-m7", "8-maj7 7-7 0-m7 0-m7")),
        OwnKey(genre: .jazz, minor: false): (sets("0-maj7 9-m7 2-m7 7-7", "2-m7 7-7 0-maj7 9-m7", "0-maj7 5-maj7 2-m7 7-7"),
                                              sets("2-m7 7-7 0-maj7 0-maj7", "5-maj7 7-7 4-m7 9-m7", "2-m7 7-7 4-m7 9-7")),
        OwnKey(genre: .funk, minor: true): (sets("0-m7 0-m7 5-7 5-7", "0-m7 5-7 0-m7 5-7", "0-m7 0-m7 0-m7 10-7"),
                                             sets("8-maj7 10-7 0-m7 0-m7", "5-7 5-7 0-m7 0-m7", "3-maj7 5-7 0-m7 0-m7")),
        OwnKey(genre: .funk, minor: false): (sets("0-7 0-7 5-7 5-7", "0-7 5-7 0-7 5-7", "0-7 0-7 0-7 10-7"),
                                              sets("5-7 5-7 0-7 0-7", "2-m7 7-7 0-7 0-7", "9-m7 2-7 5-7 7-7")),
        OwnKey(genre: .rock, minor: true): (sets("0-m 10- 8- 10-", "0-m 0-m 8- 10-", "0-m 3- 10- 5-"),
                                             sets("8- 10- 0-m 0-m", "3- 10- 0-m 8-", "8- 3- 10- 10-")),
        OwnKey(genre: .rock, minor: false): (sets("0- 10- 5- 0-", "0- 5- 7- 5-", "0- 0- 5- 7-"),
                                              sets("5- 7- 0- 0-", "0- 7- 5- 5-", "9-m 5- 0- 7-")),
        OwnKey(genre: .house, minor: true): (sets("0-m7 3-maj7 10- 5-m7", "0-m7 0-m7 8-maj7 10-", "0-m7 7-m7 5-m7 5-m7"),
                                              sets("8-maj7 10- 0-m7 7-m7", "5-m7 8-maj7 0-m7 10-", "8-maj7 7-m7 0-m7 0-m7")),
        OwnKey(genre: .house, minor: false): (sets("9-m7 5-maj7 0-maj7 7-", "0-maj7 4-m7 5-maj7 5-maj7", "2-m7 4-m7 5-maj7 7-"),
                                               sets("5-maj7 7- 9-m7 4-m7", "5-maj7 4-m7 2-m7 0-maj7", "5-maj7 7- 0-maj7 9-m7")),
        OwnKey(genre: .pop, minor: true): (sets("0-m 8- 3- 10-", "0-m 5-m 8- 10-", "0-m 10- 8- 8-"),
                                            sets("8- 10- 0-m 3-", "3- 10- 0-m 8-", "8- 3- 10- 0-m")),
        OwnKey(genre: .pop, minor: false): (sets("9-m 5- 0- 7-", "0- 9-m 5- 7-", "0- 4-m 5- 5-"),
                                             sets("0- 7- 9-m 5-", "5- 0- 7- 9-m", "5- 7- 0- 9-m")),
        OwnKey(genre: .hipHop, minor: true): (sets("0-m7 0-m7 5-m7 5-m7", "0-m7 8-maj7 0-m7 8-maj7", "0-m7 0-m7 8-maj7 7-7"),
                                               sets("5-m7 5-m7 0-m7 7-m7", "8-maj7 7-m7 0-m7 0-m7", "8-maj7 10-7 0-m7 7-7")),
        OwnKey(genre: .hipHop, minor: false): (sets("5-maj7 4-m7 5-maj7 4-m7", "2-m7 2-m7 0-maj7 0-maj7", "9-m7 9-m7 5-maj7 4-m7"),
                                                sets("2-m7 4-m7 5-maj7 4-m7", "5-maj7 4-m7 2-m7 0-maj7", "5-maj7 7-7 9-m7 9-m7")),
        // One chord for two bars in the verses, and the half step above home for the dark turn.
        OwnKey(genre: .trap, minor: true): (sets("0-m 0-m 8- 8-", "0-m 0-m 1- 1-", "0-m 0-m 5-m 7-m"),
                                             sets("8- 8- 0-m 0-m", "8- 7-m 0-m 0-m", "5-m 8- 0-m 0-m")),
        OwnKey(genre: .trap, minor: false): (sets("9-m 9-m 5- 5-", "0- 0- 4-m 4-m", "9-m 9-m 2-m 4-m"),
                                              sets("5- 5- 0- 7-", "5- 4-m 9-m 9-m", "5- 7- 9-m 9-m")),
        OwnKey(genre: .reggaeton, minor: true): (sets("0-m 5-m 8- 7-", "0-m 8- 5-m 7-", "0-m 5-m 10- 3-"),
                                                  sets("8- 10- 0-m 0-m", "8- 3- 10- 0-m", "5-m 10- 3- 7-")),
        OwnKey(genre: .reggaeton, minor: false): (sets("9-m 5- 0- 7-", "0- 9-m 2-m 7-", "9-m 2-m 5- 4-"),
                                                   sets("5- 7- 4-m 9-m", "5- 0- 7- 9-m", "2-m 7- 0- 9-m")),
        OwnKey(genre: .desiPop, minor: true): (sets("0-m 10- 8- 10-", "0-m 5-m 10- 0-m", "0-m 8- 10- 0-m"),
                                                sets("8- 10- 0-m 0-m", "5-m 10- 3- 0-m", "3- 10- 8- 0-m")),
        OwnKey(genre: .desiPop, minor: false): (sets("0- 9-m 5- 0-", "0- 5- 9-m 7-", "0- 2-m 7- 0-"),
                                                 sets("5- 0- 7- 0-", "9-m 5- 7- 0-", "5- 7- 9-m 0-")),
        // Few chords, always coming home: a raga's notes don't follow Western chord changes.
        OwnKey(genre: .ghazal, minor: true): (sets("0-m 0-m 10- 0-m", "0-m 5-m 5-m 0-m", "0-m 0-m 8- 0-m"),
                                               sets("5-m 10- 0-m 0-m", "8- 10- 0-m 0-m", "3- 10- 5-m 0-m")),
        OwnKey(genre: .ghazal, minor: false): (sets("0- 0- 5- 0-", "0- 5- 5- 0-", "0- 0- 2-m 0-"),
                                                sets("5- 5- 0- 0-", "9-m 5- 0- 0-", "5- 2-m 0- 0-")),
        OwnKey(genre: .bhangra, minor: true): (sets("0-m 0-m 0-m 10-", "0-m 0-m 10- 0-m", "0-m 0-m 5-m 0-m"),
                                                sets("8- 10- 0-m 10-", "0-m 10- 8- 10-", "5-m 5-m 10- 0-m")),
        OwnKey(genre: .bhangra, minor: false): (sets("0- 0- 0- 10-", "0- 0- 5- 0-", "0- 0- 10- 0-"),
                                                 sets("5- 5- 0- 0-", "0- 10- 5- 0-", "5- 10- 0- 0-")),
        OwnKey(genre: .qawwali, minor: true): (sets("0-m 0-m 0-m 0-m", "0-m 0-m 0-m 10-", "0-m 10- 0-m 0-m"),
                                                sets("10- 10- 0-m 0-m", "8- 10- 0-m 0-m", "5-m 5-m 0-m 0-m")),
        OwnKey(genre: .qawwali, minor: false): (sets("0- 0- 0- 0-", "0- 0- 0- 10-", "0- 5- 0- 0-"),
                                                 sets("5- 5- 0- 0-", "10- 5- 0- 0-", "10- 10- 0- 0-")),
        OwnKey(genre: .sufiRock, minor: true): (sets("0-m 0-m 10- 10-", "0-m 8- 0-m 10-", "0-m 0-m 5-m 10-"),
                                                 sets("8- 10- 0-m 0-m", "3- 10- 5-m 0-m", "8- 8- 10- 0-m")),
        OwnKey(genre: .sufiRock, minor: false): (sets("0- 0- 10- 5-", "0- 10- 5- 0-", "0- 0- 5- 10-"),
                                                  sets("5- 10- 0- 0-", "10- 5- 0- 0-", "9-m 5- 0- 0-")),
    ]
    static let variantCount = 3

    // i7 VImaj7 i7 v7 = Am7 Fmaj7 Am7 Em7 in A minor
    static let minorVerse: [[Chord]] = [
        [Chord(degree: 0, quality: .min7), Chord(degree: 8, quality: .maj7), Chord(degree: 0, quality: .min7), Chord(degree: 7, quality: .min7)],
        [Chord(degree: 0, quality: .min), Chord(degree: 8, quality: .maj), Chord(degree: 3, quality: .maj), Chord(degree: 10, quality: .maj)],
        [Chord(degree: 0, quality: .min7), Chord(degree: 5, quality: .min7), Chord(degree: 10, quality: .dom7), Chord(degree: 3, quality: .maj7)],
    ]
    static let minorChorus: [[Chord]] = [
        [Chord(degree: 8, quality: .maj7), Chord(degree: 10, quality: .maj), Chord(degree: 0, quality: .min7), Chord(degree: 0, quality: .min7)],
        [Chord(degree: 8, quality: .maj), Chord(degree: 3, quality: .maj), Chord(degree: 10, quality: .maj), Chord(degree: 0, quality: .min)],
        [Chord(degree: 5, quality: .min7), Chord(degree: 10, quality: .dom7), Chord(degree: 3, quality: .maj7), Chord(degree: 8, quality: .maj7)],
    ]
    // The design's "chorus lift": C G Fmaj7 Am7 in A minor
    static let minorLift: [[Chord]] = [
        [Chord(degree: 3, quality: .maj), Chord(degree: 10, quality: .maj), Chord(degree: 8, quality: .maj7), Chord(degree: 0, quality: .min7)],
        [Chord(degree: 8, quality: .maj), Chord(degree: 10, quality: .maj), Chord(degree: 3, quality: .maj), Chord(degree: 7, quality: .maj)],
        [Chord(degree: 3, quality: .maj7), Chord(degree: 10, quality: .sus2), Chord(degree: 8, quality: .maj7), Chord(degree: 7, quality: .dom7)],
    ]
    static let majorVerse: [[Chord]] = [
        [Chord(degree: 0, quality: .maj), Chord(degree: 7, quality: .maj), Chord(degree: 9, quality: .min), Chord(degree: 5, quality: .maj)],
        [Chord(degree: 0, quality: .maj7), Chord(degree: 9, quality: .min7), Chord(degree: 2, quality: .min7), Chord(degree: 7, quality: .dom7)],
        [Chord(degree: 0, quality: .maj), Chord(degree: 5, quality: .maj), Chord(degree: 9, quality: .min), Chord(degree: 7, quality: .maj)],
    ]
    static let majorChorus: [[Chord]] = [
        [Chord(degree: 5, quality: .maj), Chord(degree: 0, quality: .maj), Chord(degree: 7, quality: .maj), Chord(degree: 9, quality: .min)],
        [Chord(degree: 5, quality: .maj7), Chord(degree: 7, quality: .maj), Chord(degree: 4, quality: .min7), Chord(degree: 9, quality: .min7)],
        [Chord(degree: 9, quality: .min), Chord(degree: 5, quality: .maj), Chord(degree: 0, quality: .maj), Chord(degree: 7, quality: .maj)],
    ]
    static let majorLift: [[Chord]] = [
        [Chord(degree: 5, quality: .maj), Chord(degree: 7, quality: .maj), Chord(degree: 9, quality: .min7), Chord(degree: 0, quality: .maj)],
        [Chord(degree: 2, quality: .min7), Chord(degree: 7, quality: .sus2), Chord(degree: 5, quality: .maj7), Chord(degree: 0, quality: .maj)],
        [Chord(degree: 9, quality: .min7), Chord(degree: 5, quality: .maj7), Chord(degree: 7, quality: .maj), Chord(degree: 7, quality: .dom7)],
    ]
}

// MARK: - Song form

struct Section: Codable, Hashable, Identifiable {
    var name: String
    var startBar: Int   // 1-based, absolute
    var bars: Int
    var kind: Kind
    /// Production cues and lyric lines from a song sheet (nil for Booth's own song forms).
    var cues: SectionCues? = nil
    var id: String { "\(name)-\(startBar)" }
    enum Kind: String, Codable { case intro, verse, chorus, bridge, outro }
    var endBar: Int { startBar + bars }   // exclusive
    /// Chorus and bridge play with full energy.
    var isBig: Bool { kind == .chorus || kind == .bridge }
}

/// A line the singer sings, placed at a bar of its section.
struct LyricCue: Codable, Hashable {
    var bar: Int          // 1-based within the section
    var text: String
    var hint: String?
}

/// What a song sheet asks of one section, in bars of that section (1-based).
struct SectionCues: Codable, Hashable {
    var bassFromBar: Int?
    var drumsFromBar: Int?
    /// The first N bars keep only kick and snare (no hats or percussion).
    var sparseDrumBars = 0
    /// In the last bar the band stops on this beat (the singer holds the note).
    var dropOutBeat: Double?
    /// The last bar is one held chord.
    var sustainEnd = false
    var lift = false
    var lines: [LyricCue] = []
    var notes: [String] = []
}

/// A drum pattern written out in a song sheet ("kick on 1 and the and of 3, snare on 2 and 4").
struct Groove: Codable, Hashable {
    var kicks: [Double]          // beats in the bar, 1-based
    var backbeats: [Double]
    var backbeat: Backbeat = .snare
    /// Quiet ghost notes on the 16ths (tabla or shaker feel).
    var ghost16 = false
    var percussion: String?
    enum Backbeat: String, Codable { case snare, rim, rimInVerses }

    var summary: String {
        func beats(_ b: [Double]) -> String {
            b.map { $0 == $0.rounded() ? "\(Int($0))" : "\(Int($0))&" }.joined(separator: " ")
        }
        var s = "Kick \(beats(kicks)) · \(backbeat == .snare ? "snare" : backbeat == .rim ? "rimshot" : "rim/snare") \(beats(backbeats))"
        if ghost16 { s += " · \(percussion ?? "ghost") 16ths" }
        return s
    }
}

enum SongForm {
    static func standard() -> [Section] {
        var bar = 1
        var out: [Section] = []
        for (name, len, kind) in [("Intro", 4, Section.Kind.intro), ("Verse", 8, .verse), ("Chorus", 8, .chorus),
                                  ("Verse 2", 8, .verse), ("Chorus 2", 8, .chorus), ("Outro", 4, .outro)] {
            out.append(Section(name: name, startBar: bar, bars: len, kind: kind))
            bar += len
        }
        return out
    }
}

// MARK: - Arrangement state (everything a version needs to be rebuilt)

struct Arrangement: Codable, Equatable {
    var key: MusicalKey
    var bpm: Int
    var genre: Genre
    var sections: [Section] = SongForm.standard()
    var progressionVariant = 0
    var chorusLift = false
    var drumStyle: DrumStyle
    var kit: DrumKit
    var swing = 0.6      // 0...1
    var feel = 0.7       // 0 robot ... 1 human
    var fills = 0.3      // 0...1
    var strings = false
    var stripped = false
    /// Exact tempo when Booth measured it from a vocal (bpm is the rounded value for display).
    var tempo: Double?
    /// Chords chosen bar by bar (vocal-first songs); replaces the section progressions when set.
    var customChords: [Chord]?
    /// A drum pattern from a song sheet; replaces the drum style when set.
    var groove: Groove?
    /// One held chord per bar instead of the genre's keyboard pattern (free-time vocals, very calm ideas).
    var heldKeys = false
    /// The string pad plays in every sung part, not only the big ones.
    var padThroughout = false
    /// Lowest note of the keyboard voicings, to keep the chords out of the singer's range. Unset = Booth's usual E3.
    var keysLow: Int?
    /// Bars already played before this arrangement starts, so a band that plays one bar at a time still gets to the
    /// second half of a two-bar pattern. Not saved.
    var playedBars = 0

    /// A new arrangement in a style, with its usual drums and kit. The first five styles keep the swing and feel
    /// their songs have always had; the others take their drum style's.
    static func `for`(_ genre: Genre, key: MusicalKey, bpm: Int) -> Arrangement {
        var a = Arrangement(key: key, bpm: bpm, genre: genre, drumStyle: genre.defaultDrums, kit: genre.defaultKit)
        if !genre.isFirstFive { (a.swing, a.feel) = a.drumStyle.timing }
        return a
    }

    var totalBars: Int { sections.map(\.bars).reduce(0, +) }
    var exactBPM: Double { tempo ?? Double(bpm) }
    var barSeconds: Double { 240.0 / exactBPM }

    func chords(for section: Section) -> [Chord] {
        if let c = customChords, !c.isEmpty {
            return (section.startBar..<section.endBar).map { c[max(0, min(c.count - 1, $0 - 1))] }
        }
        switch section.kind {
        case .chorus: return Progressions.chorus(key, variant: progressionVariant, lift: chorusLift, genre: genre)
        default: return Progressions.verse(key, variant: progressionVariant, genre: genre)
        }
    }

    /// One chord per bar across the whole song.
    var chordPerBar: [Chord] {
        if let c = customChords, !c.isEmpty {
            return (0..<totalBars).map { c[min(c.count - 1, $0)] }
        }
        return sections.flatMap { s -> [Chord] in
            let prog = chords(for: s)
            return (0..<s.bars).map { prog[$0 % prog.count] }
        }
    }
}

extension Arrangement {
    enum CodingKeys: String, CodingKey {
        case key, bpm, genre, sections, progressionVariant, chorusLift, drumStyle, kit, swing, feel, fills, strings, stripped,
             tempo, customChords, groove, heldKeys, padThroughout, keysLow
    }

    /// Songs saved before the later fields existed still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(MusicalKey.self, forKey: .key)
        bpm = try c.decode(Int.self, forKey: .bpm)
        genre = try c.decode(Genre.self, forKey: .genre)
        drumStyle = try c.decode(DrumStyle.self, forKey: .drumStyle)
        kit = try c.decode(DrumKit.self, forKey: .kit)
        sections = try c.decodeIfPresent([Section].self, forKey: .sections) ?? SongForm.standard()
        progressionVariant = try c.decodeIfPresent(Int.self, forKey: .progressionVariant) ?? 0
        chorusLift = try c.decodeIfPresent(Bool.self, forKey: .chorusLift) ?? false
        swing = try c.decodeIfPresent(Double.self, forKey: .swing) ?? 0.6
        feel = try c.decodeIfPresent(Double.self, forKey: .feel) ?? 0.7
        fills = try c.decodeIfPresent(Double.self, forKey: .fills) ?? 0.3
        strings = try c.decodeIfPresent(Bool.self, forKey: .strings) ?? false
        stripped = try c.decodeIfPresent(Bool.self, forKey: .stripped) ?? false
        tempo = try c.decodeIfPresent(Double.self, forKey: .tempo)
        customChords = try c.decodeIfPresent([Chord].self, forKey: .customChords)
        groove = try c.decodeIfPresent(Groove.self, forKey: .groove)
        heldKeys = try c.decodeIfPresent(Bool.self, forKey: .heldKeys) ?? false
        padThroughout = try c.decodeIfPresent(Bool.self, forKey: .padThroughout) ?? false
        keysLow = try c.decodeIfPresent(Int.self, forKey: .keysLow)
    }
}

struct NoteEvent: Equatable {
    var bar: Int        // 1-based, relative to region start (= song bar 1)
    var beat: Double    // 1-based
    var note: Int
    var velocity: Int
    var length: Double

    /// Humanised timing never leaves the bar (Ardour wants 1 <= beat < 5 in 4/4).
    init(bar: Int, beat: Double, note: Int, velocity: Int, length: Double) {
        self.bar = bar
        self.beat = min(4.98, max(1, beat))
        self.note = note
        self.velocity = max(1, min(127, velocity))
        self.length = length
    }

    /// Absolute position in beats from the start of the song.
    var startBeats: Double { Double(bar - 1) * 4 + (beat - 1) }

    var json: [String: Any] {
        ["bar": bar, "b": (beat * 1000).rounded() / 1000, "n": note, "v": max(1, min(127, velocity)),
         "l": (length * 1000).rounded() / 1000]
    }
}

// MARK: - Part generators (pure functions, unit-tested)

enum Arranger {
    /// A deterministic pseudo-random number so the same arrangement always renders the same notes.
    static func jitter(_ seed: Int, _ amount: Double) -> Double {
        var x = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 97)
        x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
        return (Double(x % 10_000) / 10_000.0 - 0.5) * 2 * amount
    }

    static func voicing(_ chord: Chord, key: MusicalKey, low: Int = 52) -> [Int] {
        let r = chord.root(in: key)
        var base = 48 + r
        while base < low { base += 12 }
        while base >= low + 12 { base -= 12 }
        return chord.quality.intervals.map { base + $0 }
    }

    static func sectionAt(_ bar: Int, _ a: Arrangement) -> Section {
        a.sections.first { bar >= $0.startBar && bar < $0.endBar } ?? a.sections[0]
    }

    /// Trap is written in four-beat steps that last one bar at its usual 125 to 170 BPM. At half that count (70 for 140)
    /// two steps share a bar, so the drums sound the same whichever way the tempo was counted.
    /// Each step gives its number in the phrase, its scale, and where one of its beats (1-based) falls in the bar.
    static func trapSteps(_ a: Arrangement, _ sec: Section, _ bar: Int) -> [(step: Int, scale: Double, at: (Double) -> Double)] {
        if a.exactBPM >= 100 { return [((bar - sec.startBar + a.playedBars) % 2, 1, { $0 })] }
        return (0..<2).map { half in
            let from = 1 + Double(half) * 2
            return (half, 0.5, { from + ($0 - 1) * 0.5 })
        }
    }

    /// Where the second eighth of a beat falls: 0.5 is straight, 0.67 is a full triplet swing.
    static func swingOffset(_ a: Arrangement) -> Double { 0.5 + 0.17 * a.swing }

    static func keys(_ a: Arrangement) -> [NoteEvent] {
        var ev: [NoteEvent] = []
        func add(_ bar: Int, _ beat: Double, _ n: Int, _ v: Int, _ l: Double) { ev.append(NoteEvent(bar: bar, beat: beat, note: n, velocity: v, length: l)) }
        let chords = a.chordPerBar
        for (i, chord) in chords.enumerated() {
            let bar = i + 1
            let sec = sectionAt(bar, a)
            let energy = sec.isBig ? 1.0 : (sec.kind == .verse ? 0.75 : 0.6)
            let vel = Int(70 * energy + 20)
            let notes = voicing(chord, key: a.key, low: a.keysLow ?? 52)
            let human = a.feel * 0.03
            // The song's home note, held under the chord as a tanpura would, unless it would rub against one of its notes.
            func drone(_ lowest: Int, _ velocity: Int) {
                let tones = chord.quality.intervals.map { (chord.root(in: a.key) + $0) % 12 }
                if tones.contains(where: { [0, 1, 11].contains(($0 - a.key.root + 12) % 12) }) { return }
                let home = lowest - 12 + ((a.key.root - lowest) % 12 + 12) % 12
                add(bar, 1, home, velocity, 3.9)
            }
            if a.heldKeys {
                for (j, n) in notes.enumerated() { add(bar, 1 + Double(j) * 0.03, n, vel - 8 - j * 4, 3.9) }
                continue
            }
            switch a.genre {
            case .lofi, .ballad:
                for (j, n) in notes.enumerated() {
                    add(bar, 1 + Double(j) * 0.02 + jitter(bar * 31 + j, human), n, vel - j * 4, 2.4)
                }
                if sec.kind != .intro && !a.stripped {
                    for (j, n) in notes.prefix(3).enumerated() { add(bar, 3.5 + Double(j) * 0.02, n, vel - 18, 1.3) }
                }
            case .acoustic:
                let pattern = notes + [notes[1] + 12, notes[0] + 12, notes[2], notes[1]]
                for k in 0..<8 {
                    add(bar, 1 + Double(k) * 0.5 + jitter(bar * 17 + k, human), pattern[k % pattern.count], vel - (k % 2) * 12, 0.9)
                }
            case .rnb:
                for (j, n) in notes.enumerated() {
                    add(bar, 1 + jitter(bar * 7 + j, human), n, vel, 1.4)
                    add(bar, 2.75 + jitter(bar * 9 + j, human), n, vel - 10, 1.0)
                    add(bar, 4 + jitter(bar * 11 + j, human), n + (j == 0 ? 12 : 0), vel - 16, 0.9)
                }
            case .afrobeats:
                for pos in [1.0, 1.75, 2.5, 3.5, 4.25] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 13 + j + Int(pos * 4), human), n + 12, vel - (pos == 1 ? 0 : 14), 0.4)
                    }
                }
            case .jazz:
                // Comping: a chord on the beat, answered on a swung offbeat that moves from bar to bar.
                for (pos, len) in [(1.0, 1.3), (Double(bar % 2 == 1 ? 2 : 3) + swingOffset(a), 0.5)] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 19 + j + Int(pos * 4), human), n, vel - (pos == 1 ? 0 : 12), len)
                    }
                }
            case .funk:
                for pos in [1.0, 1.75, 2.5, 3.75, 4.5] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 23 + j + Int(pos * 4), human * 0.5), n, vel - (pos == 1 ? 0 : 12), 0.2)
                    }
                }
            case .rock:
                for k in 0..<4 {
                    for (j, n) in notes.enumerated() {
                        add(bar, 1 + Double(k) + jitter(bar * 29 + j + k * 4, human * 0.5), n, vel - (k == 0 ? 0 : 10), 0.9)
                    }
                }
            case .house:
                // Offbeat stabs, with the first beat kept so the singer hears each chord arrive.
                for pos in [1.0, 1.5, 2.5, 3.5, 4.5] {
                    for n in notes { add(bar, pos, n, vel - (pos == 1 ? 6 : 0), 0.3) }
                }
            case .pop:
                // Three long pushes across the bar.
                for (pos, len) in [(1.0, 1.4), (2.5, 1.4), (4.0, 0.9)] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 37 + j + Int(pos * 4), human * 0.5), n, vel - (pos == 1 ? 0 : 8), len)
                    }
                }
            case .hipHop:
                // A sampled-sounding loop: the chord rings, then two short answers.
                for (pos, len, soft) in [(1.0, 1.6, 0), (2.75, 0.5, 14), (4.5, 0.4, 20)] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 41 + j + Int(pos * 4), human), n, vel - soft, len)
                    }
                }
            case .trap:
                // A slow broken chord high up, over one held low note.
                add(bar, 1, notes[0], vel - 14, 3.9)
                for (step, scale, at) in trapSteps(a, sec, bar) {
                    let line = [notes[0] + 12, notes[2], notes[1] + 12, step == 0 ? notes[2] : notes[1]]
                    let on: [Double] = [1, 2.5, 3, 4.5]
                    for k in 0..<line.count { add(bar, at(on[k]), line[k], vel - (k == 0 ? 0 : 10), 0.9 * scale) }
                }
            case .reggaeton:
                // Short chords between the kicks, with the first beat kept so the singer hears each chord arrive.
                for pos in [1.0, 1.75, 2.5, 3.75, 4.5] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 43 + j + Int(pos * 4), human * 0.5), n, vel - (pos == 1 ? 0 : 10), pos == 1 ? 0.6 : 0.3)
                    }
                }
            case .desiPop:
                // The chord, then its notes one by one like a santoor.
                for (j, n) in notes.enumerated() { add(bar, 1 + jitter(bar * 47 + j, human * 0.5), n, vel, 1.8) }
                for (pos, n) in [(2.5, notes[1] + 12), (2.75, notes[2] + 12), (3.0, notes[0] + 24), (3.5, notes[2] + 12), (4.0, notes[1] + 12), (4.5, notes[0] + 12)] {
                    add(bar, pos, n, vel - 14, 0.6)
                }
            case .ghazal:
                // The harmonium holds the chord over the home note and answers at the end of the bar.
                for n in notes { add(bar, 1, n, vel - 14, 3.9) }
                drone(notes[0], vel - 22)
                add(bar, 4, notes[bar % 2 == 0 ? 0 : 1] + 12, vel - 16, 0.9)
            case .bhangra:
                // A tumbi plays one short riff over and over, high up, with the dhol's swing. The chord marks each bar.
                let off = swingOffset(a)
                for n in notes.dropFirst() { add(bar, 1, n, vel - 16, 0.9) }
                let riff: [Int?] = [0, 0, 1, 0, 2, 1, 0, nil]
                for (k, r) in riff.enumerated() {
                    if let r { add(bar, 1 + Double(k / 2) + (k % 2 == 1 ? off : 0), notes[r] + 12, vel - (k % 2) * 10, 0.4) }
                }
            case .qawwali:
                // Pumped with the claps, over the home note.
                for (pos, len, soft) in [(1.0, 1.4, 0), (2.5, 0.45, 12), (3.0, 1.4, 4), (4.5, 0.45, 12)] {
                    for n in notes { add(bar, pos, n, vel - 10 - soft, len) }
                }
                drone(notes[0], vel - 20)
            case .sufiRock:
                for (pos, len, soft) in [(1.0, 1.9, 0), (3.0, 0.9, 6), (4.0, 0.45, 10), (4.5, 0.45, 8)] {
                    for (j, n) in notes.enumerated() {
                        add(bar, pos + jitter(bar * 53 + j + Int(pos * 4), human * 0.5), n, vel - soft, len)
                    }
                }
            }
        }
        return shape(ev, a, .keys)
    }

    static func bass(_ a: Arrangement) -> [NoteEvent] {
        var ev: [NoteEvent] = []
        func add(_ bar: Int, _ beat: Double, _ n: Int, _ v: Int, _ l: Double) { ev.append(NoteEvent(bar: bar, beat: beat, note: n, velocity: v, length: l)) }
        let chords = a.chordPerBar
        for (i, chord) in chords.enumerated() {
            let bar = i + 1
            let sec = sectionAt(bar, a)
            let inSection = bar - sec.startBar + 1
            if let from = sec.cues?.bassFromBar {
                if inSection < from { continue }
            } else if sec.kind == .intro { continue }
            var root = 36 + chord.root(in: a.key)
            if root > 43 { root -= 12 }
            let fifth = root + 7
            let vel = sec.isBig ? 100 : 88
            switch a.genre {
            case .lofi, .ballad:
                add(bar, 1, root, vel, 1.8)
                add(bar, 3.5, a.genre == .lofi ? fifth : root, vel - 12, 1.2)
            case .acoustic:
                add(bar, 1, root, vel, 1.5)
                add(bar, 3, fifth, vel - 8, 1.5)
            case .rnb:
                add(bar, 1, root, vel, 1.6)
                add(bar, 2.75, root, vel - 10, 0.5)
                add(bar, 3.5, root + 12, vel - 14, 0.4)
                add(bar, 4, fifth, vel - 10, 0.9)
            case .afrobeats:
                for (pos, n) in [(1.0, root), (2.5, root), (3.0, fifth), (3.75, root + 12), (4.5, fifth)] {
                    add(bar, pos, n, vel - (pos == 1 ? 0 : 10), 0.45)
                }
            case .jazz:
                // Walking: up the chord, then a step below the next root.
                var next = 36 + chords[min(i + 1, chords.count - 1)].root(in: a.key)
                if next > 43 { next -= 12 }
                let tones = chord.quality.intervals
                let walk = [root, root + tones[1], root + tones[2], next - 1]
                for k in 0..<4 { add(bar, 1 + Double(k), walk[k], vel - (k % 2) * 6, 0.9) }
            case .funk:
                for (pos, n) in [(1.0, root), (1.75, root), (2.5, root + 12), (3.5, root), (4.25, fifth), (4.75, root + 12)] {
                    add(bar, pos, n, vel - (pos == 1 ? 0 : 12), 0.3)
                }
            case .rock:
                for k in 0..<8 { add(bar, 1 + Double(k) * 0.5, root, vel - (k % 2) * 10, 0.45) }
            case .house:
                // On the offbeats, between the kicks; the first beat is soft so the chord still has its root.
                add(bar, 1, root, vel - 18, 0.4)
                for k in 0..<4 { add(bar, 1.5 + Double(k), k == 3 ? root + 12 : root, vel, 0.4) }
            case .pop:
                // Room for the words in the verses, driving in the choruses.
                if sec.isBig {
                    for k in 0..<8 { add(bar, 1 + Double(k) * 0.5, k == 7 ? root + 12 : root, vel - (k % 2) * 10, 0.45) }
                } else {
                    add(bar, 1, root, vel, 1.4); add(bar, 2.5, root, vel - 8, 1.4); add(bar, 4, root, vel - 8, 0.9)
                }
            case .hipHop:
                add(bar, 1, root, vel, 1.3)
                add(bar, 3.5, root, vel - 8, 0.7)
                if (bar - sec.startBar + a.playedBars) % 2 == 1 { add(bar, 4.5, fifth, vel - 14, 0.4) }
            case .trap:
                // The long 808 follows the kicks. The first note of each bar is always there, because the chord may have changed.
                for (step, scale, at) in trapSteps(a, sec, bar) {
                    for (pos, len) in step == 0 ? [(1.0, 2.8), (4.0, 0.9)] : [(1.0, 0.9), (2.0, 2.8)] {
                        add(bar, at(pos), root, vel - (pos == 1 ? 0 : 6), len * scale)
                    }
                }
            case .reggaeton:
                for (pos, n, len) in [(1.0, root, 0.7), (1.75, root, 0.6), (2.5, fifth, 0.4), (3.0, root, 0.7), (3.75, root, 0.6), (4.5, fifth, 0.4)] {
                    add(bar, pos, n, vel - (pos == 1 || pos == 3 ? 0 : 10), len)
                }
            case .desiPop:
                for (pos, n, len) in [(1.0, root, 1.3), (2.75, root, 0.6), (3.5, fifth, 0.4), (4.0, root, 0.8)] {
                    add(bar, pos, n, vel - (pos == 1 ? 0 : 8), len)
                }
            case .ghazal:
                add(bar, 1, root, vel - 4, 2.8)
                if bar % 2 == 0 { add(bar, 4, fifth, vel - 16, 0.9) }
            case .bhangra:
                // With the dhol's bass side.
                for (pos, n, len) in [(1.0, root, 0.9), (3 + swingOffset(a), root, 0.4), (4.0, root + 12, 0.7)] {
                    add(bar, pos, n, vel - (pos == 1 ? 0 : 6), len)
                }
            case .qawwali:
                add(bar, 1, root, vel, 1.4); add(bar, 2.5, root, vel - 12, 0.4)
                add(bar, 3, root, vel - 6, 1.4); add(bar, 4.5, fifth, vel - 12, 0.4)
            case .sufiRock:
                // Long notes under the verses, eighths in the choruses.
                if sec.isBig {
                    for k in 0..<8 { add(bar, 1 + Double(k) * 0.5, k == 7 ? fifth : root, vel - (k % 2) * 10, 0.45) }
                } else {
                    add(bar, 1, root, vel, 1.9); add(bar, 3, root, vel - 6, 1.4); add(bar, 4.5, fifth, vel - 10, 0.4)
                }
            }
        }
        return shape(a.stripped ? ev.filter { $0.beat == 1 } : ev, a, .bass)
    }

    static let kick = 36, rim = 37, snare = 38, clap = 39, closedHat = 42, openHat = 46, crash = 49, ride = 51
    static let toms = [50, 47, 45, 43]
    /// The strokes of a hand drum, on General MIDI's bongo and conga notes: the open low side (ge), the ringing edge of the
    /// high side (na), its softer middle (tin), and a flat closed slap (ka).
    static let handOpen = 60, handSlap = 61, handRing = 62, handBass = 64
    static func isHandStroke(_ note: Int) -> Bool { [handOpen, handSlap, handRing, handBass].contains(note) }

    /// A beat written for a drum set, played on a hand drum. In a hand-drum style the kick, clap and crash are written to
    /// sound beside the drum, so they stay.
    static func onHandDrum(_ ev: [NoteEvent], beside: Bool) -> [NoteEvent] {
        var out: [NoteEvent] = []
        var at: [String: Int] = [:]
        for e in ev where beside || e.note != crash {
            var x = e
            if !(isHandStroke(e.note) || beside && [kick, clap, crash].contains(e.note)) {
                let (note, level): (Int, Double) = {
                    switch e.note {
                    case kick, 43: return (handBass, 1.0)
                    case rim, 45: return (handSlap, 1.0)
                    case closedHat, ride: return (handOpen, 0.75)
                    default: return (handRing, 0.95)
                    }
                }()
                x = NoteEvent(bar: e.bar, beat: e.beat, note: note, velocity: Int(Double(e.velocity) * level), length: e.length)
            }
            // One stroke per place: the loudest.
            let k = "\(x.bar)|\(x.beat)|\(x.note)"
            if let i = at[k] { if x.velocity > out[i].velocity { out[i] = x } } else { at[k] = out.count; out.append(x) }
        }
        return out
    }

    /// For a drum set that has no hand drum (Ardour's Booth Drums): the nearest thing it has.
    static func withoutHandDrum(_ ev: [NoteEvent]) -> [NoteEvent] {
        ev.map { e in
            guard isHandStroke(e.note) else { return e }
            return NoteEvent(bar: e.bar, beat: e.beat, note: e.note == handBass ? kick : e.note == handOpen ? closedHat : rim, velocity: e.velocity, length: e.length)
        }
    }

    /// The drums as Ardour's Booth Drums plays them: it has no hand drums.
    static func drumsForArdour(_ a: Arrangement) -> [NoteEvent] { withoutHandDrum(drums(a)) }

    static func drums(_ a: Arrangement) -> [NoteEvent] {
        var ev: [NoteEvent] = []
        let human = a.feel * 6
        func hit(_ bar: Int, _ beat: Double, _ n: Int, _ v: Int) {
            let vv = Int(Double(v) + jitter(bar * 101 + Int(beat * 16) + n, human))
            ev.append(NoteEvent(bar: bar, beat: beat, note: n, velocity: vv, length: 0.1))
        }
        guard a.totalBars >= 1 else { return [] }
        for bar in 1...a.totalBars {
            let sec = sectionAt(bar, a)
            let lastOfSection = bar == sec.endBar - 1
            let chorus = sec.isBig
            let inSection = bar - sec.startBar + 1
            let drumsFrom = sec.cues?.drumsFromBar
            let waiting = drumsFrom.map { inSection < $0 } ?? false
            if waiting || (sec.kind == .intro && drumsFrom == nil) {
                // soft hats so the singer hears the time
                if sec.kind == .intro || !waiting {
                    for k in 0..<4 { hit(bar, 1 + Double(k), closedHat, 55) }
                    if bar == sec.endBar - 1 { hit(bar, 4, snare, 70); hit(bar, 4.5, snare, 80) }
                }
                continue
            }
            let barStart = ev.count
            if a.stripped && !chorus {
                hit(bar, 1, kick, 80); hit(bar, 3, rim, 60)
                continue
            }
            let acoustic = a.groove == nil && (a.drumStyle == .keherwa || a.drumStyle == .qawwali)   // no cymbals beside a harmonium
            if bar == sec.startBar && chorus && !acoustic { hit(bar, 1, crash, 100) }
            let swing = swingOffset(a)
            let second = (inSection - 1 + a.playedBars) % 2 == 1
            if let g = a.groove {
                for (i, k) in g.kicks.enumerated() { hit(bar, k, kick, i == 0 ? 104 : 90) }
                let useRim = g.backbeat == .rim || (g.backbeat == .rimInVerses && !chorus)
                for b in g.backbeats { hit(bar, b, useRim ? rim : snare, useRim ? 90 : 100) }
                for k in 0..<8 {
                    hit(bar, 1 + Double(k) * 0.5 + (k % 2 == 1 ? swing - 0.5 : 0), closedHat, k % 2 == 0 ? 70 : 52)
                }
                if g.ghost16 {
                    // tabla / shaker ghost notes on the "e" and "a" of each beat
                    for k in 0..<4 {
                        hit(bar, 1.25 + Double(k), k % 2 == 0 ? closedHat : rim, 34)
                        hit(bar, 1.75 + Double(k) + (swing - 0.5) * 0.5, rim, 38)
                    }
                }
            } else {
                switch a.drumStyle {
                case .lazy:
                    hit(bar, 1, kick, 100); hit(bar, 2.75, kick, 80); if bar % 2 == 0 { hit(bar, 3.5, kick, 70) }
                    hit(bar, 2, snare, 92); hit(bar, 4, snare, 95)
                    for k in 0..<4 { hit(bar, 1 + Double(k), closedHat, 70); hit(bar, Double(k) + 1 + swing, closedHat, 52) }
                case .straight:
                    hit(bar, 1, kick, 104); hit(bar, 3, kick, 96)
                    hit(bar, 2, snare, 100); hit(bar, 4, snare, 100)
                    for k in 0..<8 { hit(bar, 1 + Double(k) * 0.5, closedHat, k % 2 == 0 ? 78 : 58) }
                case .busy:
                    hit(bar, 1, kick, 108); hit(bar, 1.75, kick, 84); hit(bar, 3, kick, 100); hit(bar, 3.5, kick, 86)
                    hit(bar, 2, snare, 104); hit(bar, 4, snare, 104); hit(bar, 4.75, snare, 45)
                    for k in 0..<16 { hit(bar, 1 + Double(k) * 0.25, closedHat, k % 4 == 0 ? 80 : (k % 2 == 0 ? 64 : 48)) }
                case .halftime:
                    hit(bar, 1, kick, 104); hit(bar, 2.75, kick, 78)
                    hit(bar, 3, snare, 102)
                    for k in 0..<8 { hit(bar, 1 + Double(k) * 0.5 + (k % 2 == 1 ? swing - 0.5 : 0), closedHat, k % 2 == 0 ? 72 : 54) }
                case .afro:
                    hit(bar, 1, kick, 104); hit(bar, 2.75, kick, 86); hit(bar, 3.5, kick, 92)
                    hit(bar, 1.75, rim, 76); hit(bar, 2.5, rim, 70); hit(bar, 4, rim, 80)
                    hit(bar, 3, snare, 90)
                    for k in 0..<8 { hit(bar, 1 + Double(k) * 0.5, k == 7 ? openHat : closedHat, k % 2 == 0 ? 74 : 60) }
                case .swing:
                    // Time on the hats in the verses and on the ride in the choruses.
                    let time = chorus ? ride : closedHat
                    for k in 0..<4 { hit(bar, 1 + Double(k), time, k % 2 == 0 ? 74 : 84) }
                    hit(bar, 2 + swing, time, 60); hit(bar, 4 + swing, time, 60)
                    if chorus { hit(bar, 2, closedHat, 60); hit(bar, 4, closedHat, 60) }
                    hit(bar, 1, kick, 72); hit(bar, 3, kick, 62)
                    hit(bar, 4, rim, 66); if bar % 2 == 0 { hit(bar, 2 + swing, snare, 48) }
                case .funky:
                    hit(bar, 1, kick, 108); hit(bar, 1.5, kick, 84); hit(bar, 3.5, kick, 98); if bar % 2 == 0 { hit(bar, 3.75, kick, 82) }
                    hit(bar, 2, snare, 106); hit(bar, 4, snare, 106)
                    hit(bar, 2.75, snare, 42); hit(bar, 3.25, snare, 40)
                    for k in 0..<16 { hit(bar, 1 + Double(k) * 0.25, closedHat, k % 4 == 0 ? 78 : (k % 2 == 0 ? 64 : 46)) }
                case .fourFloor:
                    for k in 0..<4 {
                        let b = Double(k)
                        hit(bar, 1 + b, kick, 108)
                        hit(bar, 1.5 + b, openHat, 76)
                        hit(bar, 1.25 + b, closedHat, 44); hit(bar, 1.75 + b, closedHat, 48)
                    }
                    hit(bar, 2, clap, 98); hit(bar, 4, clap, 98)
                case .boomBap:
                    // Kicks around the snare, with the sixteenths leaning late.
                    let late = (swing - 0.5) * 0.5
                    hit(bar, 1, kick, 108); hit(bar, 3.5, kick, 98); hit(bar, (second ? 2.75 : 1.75) + late, kick, 76)
                    hit(bar, 2, snare, 104); hit(bar, 4, snare, 106); if second { hit(bar, 4.75 + late, snare, 46) }
                    for k in 0..<8 { hit(bar, 1 + Double(k) * 0.5, closedHat, k % 2 == 0 ? 76 : 56) }
                case .trap:
                    for (step, _, at) in trapSteps(a, sec, bar) {
                        for k in step == 0 ? [1.0, 4] : [2.0] { hit(bar, at(k), kick, 108) }
                        hit(bar, at(3), clap, 104)
                        for k in 0..<8 where k != 3 { hit(bar, at(1 + Double(k) * 0.5), closedHat, k % 2 == 0 ? 76 : 60) }
                        // The roll fills the fourth hat's place, getting louder into the clap.
                        for k in 0..<4 { hit(bar, at(2.5 + Double(k) * 0.125), closedHat, 48 + k * 8) }
                    }
                case .dembow:
                    for k in 0..<4 { let b = Double(k); hit(bar, 1 + b, kick, 98); hit(bar, 1 + b, closedHat, 58); hit(bar, 1.5 + b, closedHat, 66) }
                    // Three, three, two: the snares that make it reggaeton.
                    for b in [1.75, 2.5, 3.75, 4.5] { hit(bar, b, snare, b == 1.75 || b == 3.75 ? 90 : 96) }
                case .keherwa:
                    // Dha ge na ti, na ka dhi na: eight strokes, the second half lighter.
                    func on(_ k: Int) -> Double { 1 + Double(k / 2) + (k % 2 == 1 ? swing : 0) }
                    hit(bar, on(0), handBass, 94); hit(bar, on(0), handRing, 88)
                    hit(bar, on(1), handBass, 66); hit(bar, on(2), handRing, 82); hit(bar, on(3), handOpen, 58)
                    hit(bar, on(4), handRing, 72); hit(bar, on(5), handSlap, 58)
                    hit(bar, on(6), handBass, 82); hit(bar, on(6), handOpen, 78); hit(bar, on(7), handRing, 70)
                    if second { hit(bar, 4.75 + (swing - 0.5) * 0.5, handOpen, 50) }
                    if chorus { for b in [1.25, 2.25, 2.75, 3.25] { hit(bar, b, b == 2.75 ? handSlap : handOpen, 42) } }
                case .dholak:
                    // A pop beat with the dholak rolling through it.
                    hit(bar, 1, kick, 100); hit(bar, 3, kick, 90); hit(bar, 2, clap, 84); hit(bar, 4, clap, 86)
                    for b in [1, 2.75, 3.5] { hit(bar, b, handBass, b == 1 ? 92 : 84) }
                    for b in [1, 1.75, 2.5, 3.5, 4] { hit(bar, b, handRing, b == 1 ? 90 : 80) }
                    for b in [1.5, 2, 3, 3.25, 4.5] { hit(bar, b, handOpen, 58) }
                    if chorus { hit(bar, 3.75, handRing, 66); hit(bar, 4.25, handSlap, 60) }
                    if second { hit(bar, 4.75, handRing, 74) }
                case .chaal:
                    // Dha na na na, na dha dha na, swung: the bass side on 1, 6 and 7 of the eight.
                    for k in 0..<8 {
                        let at = 1 + Double(k / 2) + (k % 2 == 1 ? swing : 0)
                        let low = k == 0 || k == 5 || k == 6
                        if low { hit(bar, at, handBass, k == 0 ? 106 : 98) }
                        hit(bar, at, handRing, low ? 90 : k % 2 == 0 ? 82 : 68)
                    }
                    if chorus { for k in 0..<4 { hit(bar, 1 + Double(k), kick, 92); if k % 2 == 1 { hit(bar, 1 + Double(k), clap, 88) } } }
                case .qawwali:
                    // Keherwa driven harder, with the group clapping: every other beat, then every beat.
                    hit(bar, 1, handBass, 100); hit(bar, 1.5, handBass, 72); hit(bar, 3.5, handBass, 76); hit(bar, 4, handBass, 92)
                    for b in [1, 2, 3, 4, 4.5] { hit(bar, b, handRing, b == 1 ? 92 : 80) }
                    hit(bar, 2.5, handOpen, 64); hit(bar, 2.75, handOpen, 56)
                    if chorus {
                        for b in [1.25, 1.75, 3.25, 3.75, 4.25] { hit(bar, b, handOpen, 56) }
                        hit(bar, 4.75, handRing, 66); hit(bar, 3, handBass, 84)
                    }
                    for k in 0..<4 where chorus || k % 2 == 0 { hit(bar, 1 + Double(k), clap, k % 2 == 0 ? 88 : 80) }
                case .dholakRock:
                    hit(bar, 1, kick, 106); hit(bar, 3, kick, 94); if chorus { hit(bar, 3.5, kick, 88) }
                    hit(bar, 2, snare, 100); hit(bar, 4, snare, 102)
                    for k in 0..<8 { hit(bar, 1 + Double(k) * 0.5, closedHat, k % 2 == 0 ? 74 : 54) }
                    for b in [1, 2.75, 3.5] { hit(bar, b, handBass, 80) }
                    for b in [1.5, 1.75, 2.5, 3.25, 4.5, 4.75] { hit(bar, b, handRing, (b * 2).truncatingRemainder(dividingBy: 1) == 0 ? 82 : 68) }
                }
            }
            // Four on the floor already has an open hat there.
            if chorus && bar % 2 == 0 && (a.groove != nil || a.drumStyle != .fourFloor && (a.drumStyle == .dholakRock || !a.drumStyle.usesHandDrum)) {
                hit(bar, 4.5, openHat, 70)
            }
            if lastOfSection && a.fills > 0.15 && sec.kind != .outro {
                let n = a.fills > 0.6 ? 4 : 2
                for k in 0..<n { hit(bar, 4 + Double(k) * (1.0 / Double(n)), toms[k % toms.count], 90) }
            }
            // "strip back the hats": only kick and snare in the first bars of the section
            if inSection <= (sec.cues?.sparseDrumBars ?? 0) {
                let kept = ev[barStart...].filter { ![closedHat, 44, openHat, ride].contains($0.note) && !($0.note == rim && $0.velocity < 50) }
                ev.removeSubrange(barStart...)
                ev.append(contentsOf: kept)
            }
        }
        if a.kit.isHandDrum { ev = onHandDrum(ev, beside: a.groove == nil && a.drumStyle.usesHandDrum) }
        return shape(ev, a, .drums)
    }

    static func pad(_ a: Arrangement) -> [NoteEvent] {
        guard a.strings else { return [] }
        var ev: [NoteEvent] = []
        for (i, chord) in a.chordPerBar.enumerated() {
            let bar = i + 1
            let sec = sectionAt(bar, a)
            guard sec.isBig || (a.padThroughout && sec.kind != .intro) else { continue }
            for (j, n) in voicing(chord, key: a.key, low: 60).enumerated() {
                ev.append(NoteEvent(bar: bar, beat: 1, note: n, velocity: (sec.isBig ? 62 : 50) - j * 3, length: 3.95))
            }
        }
        return shape(ev, a, .pad)
    }

    enum Part { case keys, bass, drums, pad }

    /// Applies song-sheet cues that touch every part: the band dropping out under a held note,
    /// and a last bar that is one sustained chord.
    static func shape(_ ev: [NoteEvent], _ a: Arrangement, _ part: Part) -> [NoteEvent] {
        guard a.sections.contains(where: { $0.cues != nil }) else { return ev }
        var out: [NoteEvent] = []
        for e in ev {
            let sec = sectionAt(e.bar, a)
            guard let c = sec.cues, e.bar == sec.endBar - 1 else { out.append(e); continue }
            if c.sustainEnd { continue }
            if let b = c.dropOutBeat {
                if e.beat >= b - 0.01 { continue }
                var cut = e
                cut.length = min(e.length, b - e.beat)
                out.append(cut)
                continue
            }
            out.append(e)
        }
        let chords = a.chordPerBar
        for sec in a.sections where sec.cues?.sustainEnd == true {
            let bar = sec.endBar - 1
            guard bar >= 1, bar <= chords.count else { continue }
            let chord = chords[bar - 1]
            switch part {
            case .keys:
                for (j, n) in voicing(chord, key: a.key).enumerated() {
                    out.append(NoteEvent(bar: bar, beat: 1 + Double(j) * 0.03, note: n, velocity: 84 - j * 4, length: 3.9))
                }
            case .pad:
                guard a.strings else { break }
                for (j, n) in voicing(chord, key: a.key, low: 60).enumerated() {
                    out.append(NoteEvent(bar: bar, beat: 1, note: n, velocity: 60 - j * 3, length: 3.95))
                }
            case .bass:
                var root = 36 + chord.root(in: a.key)
                if root > 43 { root -= 12 }
                out.append(NoteEvent(bar: bar, beat: 1, note: root, velocity: 92, length: 3.9))
            case .drums:
                if a.kit.isHandDrum {
                    out.append(NoteEvent(bar: bar, beat: 1, note: handBass, velocity: 100, length: 0.1))
                    out.append(NoteEvent(bar: bar, beat: 1, note: handRing, velocity: 92, length: 0.1))
                    break
                }
                out.append(NoteEvent(bar: bar, beat: 1, note: 36, velocity: 100, length: 0.1))
                out.append(NoteEvent(bar: bar, beat: 1, note: 49, velocity: 92, length: 0.1))
            }
        }
        return out
    }

    /// Guide click: rim on every beat, accent on beat 1.
    static func click(_ a: Arrangement) -> [NoteEvent] {
        (1...a.totalBars).flatMap { bar in
            (0..<4).map { k in NoteEvent(bar: bar, beat: 1 + Double(k), note: k == 0 ? 39 : 37, velocity: k == 0 ? 110 : 80, length: 0.1) }
        }
    }
}
