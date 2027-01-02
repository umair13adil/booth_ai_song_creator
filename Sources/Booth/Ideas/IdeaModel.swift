import Foundation

/// The five things a singer can ask of the three ideas, and what Booth suggests from the voice alone. A port of
/// IdeaChoices.cs, IdeaRules.cs and Idea.cs.
enum IdeaMood: String, Codable, CaseIterable, Identifiable {
    case happy = "Happy", romantic = "Romantic", calm = "Calm", sad = "Sad", dark = "Dark", energetic = "Energetic"
    var id: String { rawValue }
    var title: String { rawValue }
}

/// "Type" on screen: what kind of production it is.
enum Production: String, Codable, CaseIterable, Identifiable {
    case fullBand = "FullBand", stripped = "Stripped", beatLed = "BeatLed", cinematic = "Cinematic"
    var id: String { rawValue }
    var title: String {
        switch self { case .fullBand: return "Full band"; case .stripped: return "Stripped back"; case .beatLed: return "Beat-led"; case .cinematic: return "Cinematic" }
    }
}

enum Ambience: String, Codable, CaseIterable, Identifiable {
    case close = "Close", warmRoom = "WarmRoom", bigHall = "BigHall", dreamy = "Dreamy"
    var id: String { rawValue }
    var title: String {
        switch self { case .close: return "Close and dry"; case .warmRoom: return "Warm room"; case .bigHall: return "Big hall"; case .dreamy: return "Dreamy echo" }
    }
}

/// "Style" on screen: how the band plays.
enum IdeaFeel: String, Codable, CaseIterable, Identifiable {
    case laidBack = "LaidBack", straight = "Straight", groovy = "Groovy", halfTime = "HalfTime"
    var id: String { rawValue }
    var title: String {
        switch self { case .laidBack: return "Laid-back"; case .straight: return "Straight"; case .groovy: return "Groovy"; case .halfTime: return "Half-time" }
    }
}

enum IdeaField: String, Codable, CaseIterable, Comparable, Identifiable {
    case mood = "Mood", type = "Type", ambience = "Ambience", style = "Style", genre = "Genre"
    var id: String { rawValue }
    var order: Int { IdeaField.allCases.firstIndex(of: self)! }
    static func < (a: IdeaField, b: IdeaField) -> Bool { a.order < b.order }
}

/// What the singer wants. Nil = "Let Booth decide". A locked choice holds for all three ideas; one that is only
/// picked holds for the closest match, and the other two may bend it.
struct IdeaChoices: Codable, Equatable {
    var mood: IdeaMood?
    var type: Production?
    var ambience: Ambience?
    var style: IdeaFeel?
    var genre: Genre?
    var locked: [IdeaField] = []

    /// Only a choice that was made can be locked.
    func isLocked(_ f: IdeaField) -> Bool {
        guard locked.contains(f) else { return false }
        switch f {
        case .mood: return mood != nil
        case .type: return type != nil
        case .ambience: return ambience != nil
        case .style: return style != nil
        case .genre: return genre != nil
        }
    }

    /// The same answers, whatever order the locks were set in.
    func same(as o: IdeaChoices) -> Bool {
        mood == o.mood && type == o.type && ambience == o.ambience && style == o.style && genre == o.genre && locked.sorted() == o.locked.sorted()
    }
}

/// The five choices with every gap filled in.
struct IdeaBrief: Codable, Equatable {
    var mood: IdeaMood
    var type: Production
    var ambience: Ambience
    var style: IdeaFeel
    var genre: Genre

    static func from(_ c: IdeaChoices, _ heard: IdeaBrief) -> IdeaBrief {
        IdeaBrief(mood: c.mood ?? heard.mood, type: c.type ?? heard.type, ambience: c.ambience ?? heard.ambience, style: c.style ?? heard.style,
                  genre: c.genre ?? heard.genre)
    }

    /// What Booth suggests from the voice alone. Mood is a hint, never a verdict: a voice says little about what the
    /// words mean, so the screen shows it as a suggestion and the singer's choice always wins.
    static func heard(_ t: VocalTraits, key: MusicalKey, bpm: Double) -> IdeaBrief {
        let e = energy(t, bpm: bpm)
        let mood: IdeaMood = e > 0.72 ? (key.minor && bpm < 100 ? .dark : .energetic)
            : key.minor ? (e < 0.42 ? .sad : .romantic)
            : e < 0.42 ? .calm : .happy
        let type: Production = t.freeTime ? .stripped : e < 0.3 ? .stripped : t.longNotes > 0.6 ? .cinematic : .fullBand
        let ambience: Ambience = t.notesPerSecond > 3.5 ? .close : t.longNotes > 0.6 ? .bigHall : .warmRoom
        let style: IdeaFeel = e > 0.68 ? .groovy : t.longNotes > 0.55 || bpm > 125 ? .halfTime : bpm < 96 ? .laidBack : .straight
        let genre = Genre.allCases.enumerated().min { a, b in
            let sa = GenreFit.tempoGap(a.element, bpm) * 2 + abs(GenreFit.energy(a.element) - e)
            let sb = GenreFit.tempoGap(b.element, bpm) * 2 + abs(GenreFit.energy(b.element) - e)
            return (sa, a.offset) < (sb, b.offset)
        }!.element
        return IdeaBrief(mood: mood, type: type, ambience: ambience, style: style, genre: genre)
    }

    /// 0..1: how much drive there is in the singing (tempo, how many notes, how much it swells).
    static func energy(_ t: VocalTraits, bpm: Double) -> Double {
        func c(_ x: Double) -> Double { min(1, max(0, x)) }
        return c(0.45 * c((bpm - 60) / 80) + 0.4 * c((t.notesPerSecond - 1) / 3.5) + 0.15 * c(t.dynamicsDb / 18))
    }
}

/// What Booth knows about each genre when it chooses between them.
enum GenreFit {
    /// Octaves outside the genre's tempo range (0 = inside).
    static func tempoGap(_ g: Genre, _ bpm: Double) -> Double {
        let r = g.recipe
        let (lo, hi) = (r.tempo.low, r.tempo.high)
        func gap(_ b: Double) -> Double { b < lo ? log2(lo / b) : b > hi ? log2(b / hi) : 0 }
        return r.twoSpeeds ? min(gap(bpm), gap(bpm * 2)) : gap(bpm)
    }
    static func energy(_ g: Genre) -> Double { g.recipe.energy }
    static func neighbours(_ g: Genre) -> [Genre] { g.recipe.neighbours }
}

/// The musical meaning of each choice, as numbers the recommender can weigh. Energy and brightness are 0..1.
enum IdeaRules {
    static func energy(_ m: IdeaMood) -> Double {
        switch m { case .happy: return 0.65; case .romantic: return 0.4; case .calm: return 0.15; case .sad: return 0.28; case .dark: return 0.5; case .energetic: return 0.95 }
    }

    static func brightness(_ m: IdeaMood) -> Double {
        switch m { case .happy: return 0.75; case .romantic: return 0.45; case .calm: return 0.4; case .sad: return 0.25; case .dark: return 0.1; case .energetic: return 0.65 }
    }

    static func chords(_ m: IdeaMood) -> ChordFinder.Style {
        switch m { case .romantic, .calm: return .rich; case .happy, .energetic: return .simple; default: return .follow }
    }

    static func grooveEnergy(_ d: DrumStyle?) -> Double {
        guard let d else { return 0.05 }
        switch d {
        case .halftime: return 0.35
        case .lazy: return 0.42
        case .swing: return 0.48
        case .straight: return 0.58
        case .afro: return 0.75
        case .fourFloor: return 0.82
        case .funky: return 0.85
        case .boomBap: return 0.52
        case .trap: return 0.62
        case .dembow: return 0.8
        case .keherwa: return 0.4
        case .dholak: return 0.72
        case .chaal: return 0.85
        case .qawwali: return 0.78
        case .dholakRock: return 0.74
        case .busy: return 0.92
        }
    }

    static func feel(of d: DrumStyle?) -> IdeaFeel? {
        guard let d else { return nil }
        switch d {
        case .lazy, .swing, .boomBap, .keherwa: return .laidBack
        case .straight, .fourFloor, .dholakRock: return .straight
        case .halftime, .trap: return .halfTime
        default: return .groovy
        }
    }

    static func timing(_ d: DrumStyle?) -> (swing: Double, human: Double) {
        guard let d else { return (0.3, 0.7) }
        switch d {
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

    static func grooves(_ g: Genre) -> [DrumStyle] { g.recipe.grooves }
    static func otherKit(_ g: Genre) -> DrumKit { g.recipe.otherKit }

    /// The vocal's own sound for an idea: the room comes from the ambience, the tone from the mood and from how
    /// bright the voice already is, the compression from how much the take swells.
    static func vocal(_ ambience: Ambience, _ mood: IdeaMood, _ t: VocalTraits) -> VocalSound {
        let (echo, space): (Double, Double)
        switch ambience {
        case .close: (echo, space) = (0, 0.08)
        case .warmRoom: (echo, space) = (0, 0.28)
        case .bigHall: (echo, space) = (0.08, 0.72)
        case .dreamy: (echo, space) = (0.42, 0.45)
        }
        let tone = 0.5 + (brightness(mood) - 0.4) * 0.5 - ((t.brightness ?? 0.5) - 0.5) * 0.35
        let smooth = 0.4 + min(1, max(0, t.dynamicsDb / 18)) * 0.35
        func r2(_ x: Double) -> Double { (x * 100).rounded(.toNearestOrEven) / 100 }
        return VocalSound(name: ambience.title, tone: r2(min(0.85, max(0.2, tone))), smooth: r2(smooth), echo: echo, space: space)
    }

    /// Where the keyboard's chords sit so they stay clear of the middle of the singer's range.
    static func keysLow(_ midNote: Double) -> Int {
        if midNote <= 0 { return 52 }
        // The chords span about 14 notes up from the lowest one.
        return [52, 55, 48, 60, 45].first { abs(Double($0 + 7) - midNote) >= 6 } ?? 52
    }
}

enum IdeaRole: String, Codable { case closest = "Closest", differentFeel = "DifferentFeel", surprise = "Surprise", variation = "Variation"
    var title: String {
        switch self { case .closest: return "CLOSEST MATCH"; case .differentFeel: return "DIFFERENT FEEL"; case .surprise: return "SURPRISE"; case .variation: return "MORE LIKE THAT" }
    }
}

/// An instrument the recommender can pick, with what it suits and how much louder or quieter it needs to be.
struct IdeaSound: Codable, Equatable {
    var id: String
    var name: String
    var role: LaneRole
    var suits: [Genre]
    var brightness: Double
    var trimDb = 0.0
    static func kitId(_ k: DrumKit) -> String { "kit:\(k.rawValue)" }
}

/// The musical decisions behind an idea; everything else follows from these and the vocal. Groove nil = no drums.
struct IdeaSpec: Codable, Equatable {
    var genre: Genre
    var groove: DrumStyle?
    var kit: DrumKit
    var chords: ChordFinder.Style
    var type: Production
    var keys: String?
    var mood: IdeaMood
    var ambience: Ambience

    var signature: String {
        "\(genre.rawValue)|\(groove?.rawValue ?? "")|\(groove == nil ? "" : String(kit.rawValue))|\(chords.rawValue)|\(type.rawValue)|\(keys ?? "")|\(mood.rawValue)|\(ambience.rawValue)"
    }

    var energy: Double {
        let lift: Double
        switch type { case .stripped: lift = -0.2; case .beatLed: lift = 0.12; case .fullBand: lift = 0.05; case .cinematic: lift = 0 }
        return min(1, max(0, IdeaRules.grooveEnergy(groove) + lift))
    }
}

/// One part of the band in an idea: its sound, level and whether it plays.
struct IdeaLane: Codable, Equatable {
    var role: LaneRole
    var sound: String
    var levelDb: Double
    var muted = false
}

/// One of the three cards: a whole production of the vocal, ready to put in the song.
struct Idea: Codable, Equatable, Identifiable {
    var id: String
    var role: IdeaRole
    var title: String
    /// Why it suits this vocal, from the rules that chose it.
    var why: String
    var chordNames: String
    var spec: IdeaSpec
    var arrangement: Arrangement
    var vocal: VocalSound
    var vocalDb = 1.0
    /// Every lane but the vocal.
    var lanes: [IdeaLane] = []
    /// The rendered audition, matched in loudness with the ideas it was made with.
    var clip: String?
}

/// The ideas screen's state, kept in booth.json with the song.
struct IdeasState: Codable, Equatable {
    var choices = IdeaChoices()
    var traits: VocalTraits?
    var heard: IdeaBrief?
    /// The take these were measured from.
    var take: Int?
    /// The song's chorus was found in the vocal, rather than assumed every 8 bars.
    var partsFound = false
    /// Sung without a beat: ideas have held chords and no drums.
    var freeTime = false
    /// The song already had a tempo and key (a studio song asking for ideas), so Booth keeps them.
    var gridFixed = false
    var clipStart = 0.0
    var clipSeconds = 0.0
    var ideas: [Idea] = []
    /// Every idea shown so far, so "Three new ideas" brings new ones.
    var shown: [String] = []
    var chosen: String?
}
