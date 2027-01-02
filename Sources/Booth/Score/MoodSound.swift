import Foundation

/// The kind of band a whole score uses. Booth picks cinematic unless the story is set in South Asia.
enum ScorePalette: String, Codable, CaseIterable, Identifiable {
    case auto = "Auto", cinematic = "Cinematic", southAsian = "SouthAsian", electronic = "Electronic", band = "Band", chill = "Chill"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Let Booth pick"
        case .cinematic: return "Cinematic"
        case .southAsian: return "South Asian"
        case .electronic: return "Electronic"
        case .band: return "Live band"
        case .chill: return "Lo-fi and chill"
        }
    }
    var about: String {
        switch self {
        case .auto: return "Cinematic, with tabla, dholak and South Asian styles when the story is set there."
        case .cinematic: return "Piano, strings and big drums: the sound of film and TV scores."
        case .southAsian: return "Ghazal, Sufi rock, Bhangra and desi pop, with tabla and dholak."
        case .electronic: return "Synths, 808s and four-on-the-floor: games, thrillers and sci-fi."
        case .band: return "Drums, bass, keys and guitar-like parts: indie films and YouTube."
        case .chill: return "Dusty drums and soft keys: cosy games, vlogs and study videos."
        }
    }
}

/// How a mood sounds in one palette: Booth's composer choices for a cue.
struct MoodRecipe {
    var genre: Genre
    var bpm: Int
    var drums: DrumStyle?
    var kit: DrumKit?
    var strings = true
    var stringsThroughout = true
    var heldKeys = false
    var noDrums = false
    var lift = false
    var master = "gentle"
    /// "cue" or "underscore": whether the cue rises to a statement or stays under the scene.
    var form = "cue"
}

/// How each mood is played, per palette. A table, so it can be read and tuned in one place. A port of MoodSound.cs.
enum MoodSound {
    private static func r(_ g: Genre, _ bpm: Int, drums: DrumStyle? = nil, kit: DrumKit? = nil, strings: Bool = true, throughout: Bool = true,
                          held: Bool = false, noDrums: Bool = false, lift: Bool = false, master: String = "gentle", form: String = "cue") -> MoodRecipe {
        MoodRecipe(genre: g, bpm: bpm, drums: drums, kit: kit, strings: strings, stringsThroughout: throughout, heldKeys: held, noDrums: noDrums,
                   lift: lift, master: master, form: form)
    }

    static func cinematic(_ m: Mood) -> MoodRecipe {
        switch m {
        case .calm: return r(.ballad, 66, held: true, noDrums: true, master: "warm", form: "underscore")
        case .wonder: return r(.ballad, 74, drums: .halftime, kit: .brushed, master: "warm")
        case .joyful: return r(.pop, 108, throughout: false, lift: true)
        case .playful: return r(.acoustic, 104, drums: .busy, kit: .brushed, strings: false, throughout: false)
        case .romantic: return r(.ballad, 70, drums: .lazy, kit: .brushed, master: "warm")
        case .sad: return r(.ballad, 60, held: true, noDrums: true, master: "warm", form: "underscore")
        case .mystery: return r(.jazz, 84, drums: .swing, kit: .brushed, held: true, form: "underscore")
        case .tense: return r(.trap, 132, drums: .halftime, kit: .tight, held: true, master: "warm", form: "underscore")
        case .action: return r(.rock, 146, drums: .busy, kit: .rock, lift: true, master: "loud")
        case .dark: return r(.trap, 140, drums: .trap, kit: .eightOhEight, held: true, master: "loud")
        case .epic: return r(.rock, 96, drums: .halftime, kit: .rock, lift: true, master: "loud")
        case .triumphant: return r(.pop, 116, kit: .rock, lift: true, master: "loud")
        }
    }

    static func southAsian(_ m: Mood) -> MoodRecipe? {
        switch m {
        case .calm: return r(.ghazal, 70, master: "warm", form: "underscore")
        case .romantic: return r(.ghazal, 74, master: "warm")
        case .sad: return r(.ghazal, 64, held: true, master: "warm", form: "underscore")
        case .wonder: return r(.qawwali, 96, master: "warm")
        case .joyful: return r(.bhangra, 100, throughout: false, lift: true)
        case .playful: return r(.desiPop, 98, strings: false, throughout: false)
        case .epic: return r(.sufiRock, 92, lift: true, master: "loud")
        case .action: return r(.sufiRock, 108, lift: true, master: "loud")
        case .triumphant: return r(.bhangra, 104, lift: true, master: "loud")
        case .mystery: return r(.ghazal, 72, held: true, form: "underscore")
        default: return nil   // tense and dark keep the cinematic sound
        }
    }

    static func electronic(_ m: Mood) -> MoodRecipe {
        switch m {
        case .calm: return r(.lofi, 76, held: true, form: "underscore")
        case .sad: return r(.lofi, 70, held: true, master: "warm", form: "underscore")
        case .wonder: return r(.house, 118, throughout: false)
        case .joyful, .triumphant: return r(.house, 124, throughout: false, lift: true, master: "loud")
        case .playful: return r(.afrobeats, 104, strings: false, throughout: false)
        case .romantic: return r(.rnb, 72, throughout: false)
        case .mystery: return r(.lofi, 82, held: true, form: "underscore")
        case .tense: return r(.trap, 136, drums: .halftime, held: true, form: "underscore")
        case .action: return r(.house, 128, lift: true, master: "loud")
        case .dark: return r(.trap, 140, held: true, master: "loud")
        case .epic: return r(.trap, 150, lift: true, master: "loud")
        }
    }

    static func band(_ m: Mood) -> MoodRecipe {
        switch m {
        case .calm, .sad: return r(.acoustic, m == .sad ? 72 : 80, drums: .lazy, throughout: false, held: true, form: "underscore")
        case .romantic: return r(.acoustic, 84, throughout: false)
        case .wonder: return r(.acoustic, 92)
        case .joyful, .playful: return r(.funk, 106, strings: false, throughout: false)
        case .mystery: return r(.jazz, 96, strings: false, throughout: false, form: "underscore")
        case .tense: return r(.rock, 112, drums: .halftime, held: true, form: "underscore")
        case .action, .dark: return r(.rock, 150, drums: .busy, lift: true, master: "loud")
        default: return r(.rock, 124, lift: true, master: "loud")
        }
    }

    static func chill(_ m: Mood) -> MoodRecipe {
        switch m {
        case .joyful, .playful, .triumphant: return r(.lofi, 92, strings: false, throughout: false)
        case .romantic: return r(.rnb, 74, throughout: false)
        case .mystery, .tense, .dark: return r(.jazz, 86, held: true, form: "underscore")
        case .action, .epic: return r(.hipHop, 92, strings: false, throughout: false)
        default: return r(.lofi, 78, strings: m == .sad || m == .wonder, throughout: false)
        }
    }

    static func recipe(_ mood: Mood, _ palette: ScorePalette, southAsianStory: Bool) -> MoodRecipe {
        switch palette {
        case .southAsian: return southAsian(mood) ?? cinematic(mood)
        case .electronic: return electronic(mood)
        case .band: return band(mood)
        case .chill: return chill(mood)
        case .auto where southAsianStory: return southAsian(mood) ?? cinematic(mood)
        default: return cinematic(mood)
        }
    }

    /// The General MIDI instrument the theme is written for in the MIDI files: what a composer would give the tune.
    static func themeProgram(_ m: Mood) -> Int {
        switch m {
        case .calm, .wonder: return 73        // flute
        case .romantic, .sad: return 40       // violin
        case .mystery: return 71              // clarinet
        case .joyful, .playful: return 9      // glockenspiel
        case .tense, .dark: return 42         // cello
        default: return 60                    // French horn: epic, action, triumphant
        }
    }

    static func themeInstrument(_ m: Mood) -> String {
        switch themeProgram(m) {
        case 73: return "flute"
        case 40: return "violin"
        case 71: return "clarinet"
        case 9: return "glockenspiel"
        case 42: return "cello"
        default: return "French horn"
        }
    }

    /// The range the theme is played in (MIDI notes), for its instrument.
    static func themeRange(_ m: Mood) -> (low: Int, high: Int) {
        switch themeProgram(m) {
        case 42: return (43, 62)
        case 60: return (53, 72)
        case 40: return (60, 81)
        case 9: return (72, 91)
        default: return (62, 82)
        }
    }

    /// A composition for a cue (`form` is cue, underscore, suite, loop or sting): the mood's sound, pushed harder or
    /// held back by how intense the scene is.
    static func compose(_ mood: Mood, intensity: Double, palette: ScorePalette, southAsian: Bool, key: MusicalKey, seconds: Double, form: String) -> Composition {
        let rc = recipe(mood, palette, southAsianStory: southAsian)
        let style = rc.genre.recipe
        var c = Composition.from(ComposerTemplates.forStyle(rc.genre))
        c.key = key
        // The score's own shapes (cue, underscore, suite, loop, sting) live beside the composer's song shapes.
        c.form = "score-" + form
        c.targetSeconds = seconds
        let bpm = rc.bpm + Int(((intensity - 0.5) * 12).rounded(.toNearestOrEven))
        c.bpm = min(Int(style.tempo.high), max(Int(style.tempo.low), bpm))
        if let d = rc.drums { c.drums = d; c.groove = nil }
        if let k = rc.kit { c.kit = k }
        c.strings = rc.strings
        c.stringsThroughout = rc.strings && rc.stringsThroughout
        c.heldKeys = rc.heldKeys
        c.lift = rc.lift
        c.master = intensity > 0.85 && mood.energy >= 0.55 ? "loud" : rc.master
        c.fills = (min(1, max(0, 0.1 + intensity * 0.6)) * 100).rounded(.toNearestOrEven) / 100
        c.dropBeforeChorus = intensity > 0.7 && form == "cue"
        c.introBuild = form != "loop"
        c.ending = form == "loop" ? .groove : .hold
        c.guideTune = true
        (c.lowNote, c.highNote) = themeRange(mood)
        if rc.noDrums && intensity < 0.6 { c.muted.insert(ComposerPart.drums.rawValue) }
        // The theme sits a little forward in a score: it is the tune people remember.
        c.levels[ComposerPart.melody.rawValue] = -9
        c.levels[ComposerPart.strings.rawValue] = c.stringsThroughout ? -10 : -12
        return c
    }
}
