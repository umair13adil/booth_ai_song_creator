import Foundation

/// A ready-made starting point: a style, a key, a tempo, a song shape and the producer's choices, so a singer who has
/// never opened a DAW hears a finished-sounding idea at once and changes only what they want.
struct ComposerTemplate: Identifiable {
    var id: String
    var title: String
    var about: String
    var genre: Genre
    var key: MusicalKey
    var bpm: Int
    var form = "radio"
    var seconds = 180.0
    var chords = 0
    var lift = false
    var strings = false
    var stringsThroughout = false
    var heldKeys = false
    var drums: DrumStyle? = nil
    var kit: DrumKit? = nil
    var introBuild = true
    var dropBeforeChorus = false
    var master = "gentle"
    /// A few words for the card: the mood it's for.
    var mood = ""

    var family: StyleFamily { genre.recipe.family }
}

/// A port of the Windows app's ComposerTemplates.cs.
enum ComposerTemplates {
    private static func minor(_ r: Int) -> MusicalKey { MusicalKey(root: r, minor: true) }
    private static func major(_ r: Int) -> MusicalKey { MusicalKey(root: r, minor: false) }

    static let all: [ComposerTemplate] = [
        ComposerTemplate(id: "rainy-lofi", title: "Rainy night lo-fi", about: "Felt piano, dusty drums and a lazy swing.", genre: .lofi,
                         key: minor(9), bpm: 80, form: "short", seconds: 150, mood: "Mellow, late night"),
        ComposerTemplate(id: "slow-jam", title: "Late-night R&B", about: "Electric keys, a deep bass and a half-time groove.", genre: .rnb,
                         key: minor(5), bpm: 72, chords: 2, strings: true, mood: "Smooth, romantic"),
        ComposerTemplate(id: "jazz-lounge", title: "Jazz lounge", about: "Brushes, walking chords with 7ths and a swing feel.", genre: .jazz,
                         key: major(5), bpm: 104, form: "story", mood: "Classy, relaxed"),
        ComposerTemplate(id: "coffee-acoustic", title: "Coffee-shop acoustic", about: "Picked chords and a light, honest groove.", genre: .acoustic,
                         key: major(7), bpm: 96, form: "story", mood: "Warm, honest"),
        ComposerTemplate(id: "big-ballad", title: "Big piano ballad", about: "Grand piano that swells into strings for the last chorus.", genre: .ballad,
                         key: major(0), bpm: 68, seconds: 210, lift: true, strings: true, stringsThroughout: true, dropBeforeChorus: true,
                         master: "warm", mood: "Emotional, epic"),
        ComposerTemplate(id: "cinematic", title: "Cinematic strings", about: "Held chords and strings, almost no drums until the chorus.", genre: .ballad,
                         key: minor(2), bpm: 64, form: "story", seconds: 200, strings: true, stringsThroughout: true, heldKeys: true,
                         drums: .halftime, master: "warm", mood: "Dramatic, film"),
        ComposerTemplate(id: "radio-pop", title: "Radio pop", about: "Bright piano, a big lifted chorus and a drop before it.", genre: .pop,
                         key: major(2), bpm: 112, lift: true, dropBeforeChorus: true, master: "loud", mood: "Happy, catchy"),
        ComposerTemplate(id: "desi-pop", title: "Desi pop with tabla", about: "Pop chords and a pop beat with a tabla rolling through it, ready for Urdu or Hindi lyrics.",
                         genre: .desiPop, key: minor(2), bpm: 92, strings: true, kit: .tabla, mood: "Filmi, heartfelt"),
        ComposerTemplate(id: "bedroom-pop", title: "Bedroom pop", about: "Soft and a bit lazy, with dusty drums under bright chords.", genre: .pop,
                         key: major(10), bpm: 100, form: "short", drums: .lazy, kit: .dusty, mood: "Dreamy, indie"),
        ComposerTemplate(id: "stadium-rock", title: "Stadium rock", about: "Driving drums, power chords and a chorus that lifts.", genre: .rock,
                         key: major(4), bpm: 124, lift: true, dropBeforeChorus: true, master: "loud", mood: "Loud, anthem"),
        ComposerTemplate(id: "summer-afro", title: "Summer Afrobeats", about: "Bouncy keys and an Afro groove that makes people move.", genre: .afrobeats,
                         key: minor(9), bpm: 106, form: "hook", mood: "Sunny, dance"),
        ComposerTemplate(id: "funk-groove", title: "Funk groove", about: "Tight drums, a busy bass and stabbing keys.", genre: .funk,
                         key: minor(4), bpm: 104, mood: "Groovy, fun"),
        ComposerTemplate(id: "club-house", title: "Club house", about: "Four on the floor with a long intro and outro for DJs.", genre: .house,
                         key: minor(9), bpm: 124, form: "club", seconds: 270, master: "loud", mood: "Club, night out"),
        ComposerTemplate(id: "reggaeton", title: "Reggaeton party", about: "The dembow groove with dark synth chords.", genre: .reggaeton,
                         key: minor(9), bpm: 94, form: "hook", master: "loud", mood: "Party, Latin"),
        ComposerTemplate(id: "boom-bap", title: "Boom-bap story", about: "Jazzy keys over a head-nodding beat, with long verses.", genre: .hipHop,
                         key: minor(2), bpm: 90, form: "loop", mood: "Nostalgic, real"),
        ComposerTemplate(id: "dark-trap", title: "Dark trap", about: "808 bass, rolling hats and a dark synth.", genre: .trap,
                         key: minor(1), bpm: 140, form: "hook", master: "loud", mood: "Dark, hard"),
        ComposerTemplate(id: "evening-ghazal", title: "Evening ghazal", about: "Harmonium and a slow keherwa on tabla, with long verses for the poetry.", genre: .ghazal,
                         key: minor(2), bpm: 74, form: "story", seconds: 240, master: "warm", mood: "Poetic, longing"),
        ComposerTemplate(id: "wedding-bhangra", title: "Wedding bhangra", about: "A swung dhol and a tumbi hook that comes in first.", genre: .bhangra,
                         key: minor(9), bpm: 102, form: "hook", master: "loud", mood: "Party, dance"),
        ComposerTemplate(id: "shrine-qawwali", title: "Qawwali night", about: "Dholak, harmonium and clapping that gets fuller as it goes.", genre: .qawwali,
                         key: minor(0), bpm: 104, form: "loop", seconds: 300, mood: "Devotional, rising"),
        ComposerTemplate(id: "sufi-rock", title: "Sufi rock anthem", about: "Rock drums and a dholak under a chorus that opens up.", genre: .sufiRock,
                         key: minor(4), bpm: 92, seconds: 210, lift: true, strings: true, dropBeforeChorus: true, master: "loud", mood: "Soaring, spiritual"),
    ]

    static func get(_ id: String) -> ComposerTemplate? { all.first { $0.id == id } }

    /// A style with Booth's usual choices for it, the starting point for a score cue.
    static func forStyle(_ genre: Genre) -> ComposerTemplate {
        let r = genre.recipe
        let key = r.energy < 0.5 || [.trap, .hipHop, .reggaeton, .house].contains(genre) ? minor(9) : major(0)
        return ComposerTemplate(id: "style-" + String(describing: genre).lowercased(), title: r.title, about: "\(r.title) with Booth's usual choices.",
                                genre: genre, key: key, bpm: r.bpm, strings: r.energy < 0.4,
                                master: r.energy >= 0.75 ? "loud" : r.energy < 0.4 ? "warm" : "gentle")
    }

    /// The templates in the groups the style picker uses, in its order.
    static let families: [(family: StyleFamily, templates: [ComposerTemplate])] =
        Styles.families.map { f in (f.family, all.filter { $0.family == f.family }) }.filter { !$0.templates.isEmpty }
}
