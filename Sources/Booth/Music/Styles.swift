import Foundation

/// The groups the song styles are listed in.
enum StyleFamily: String, CaseIterable, Codable {
    case chillAndSoul, popAndBand, hipHop, danceAndGroove, southAsian
    var title: String {
        switch self {
        case .chillAndSoul: return "Chill and soul"
        case .popAndBand: return "Pop and band"
        case .hipHop: return "Hip-hop"
        case .danceAndGroove: return "Dance and groove"
        case .southAsian: return "South Asian"
        }
    }
}

/// Everything Booth knows about one song style, apart from the notes (`Arranger`) and the chords (`Progressions`).
/// A port of Styles.cs in the Windows app: keep the two in step.
struct StyleRecipe {
    var genre: Genre
    var title: String
    var family: StyleFamily
    var bpm: Int
    /// The tempos the style is usually felt at.
    var tempo: (low: Double, high: Double)
    /// How much drive it has, 0...1.
    var energy: Double
    var drums: DrumStyle
    var kit: DrumKit
    /// A second kit that also works.
    var otherKit: DrumKit
    var keysSound: String
    /// The vocal sound the guided steps suggest.
    var vocal: String
    /// The drum styles that suit it.
    var grooves: [DrumStyle]
    /// Styles a singer would find a small step away.
    var neighbours: [Genre]
    /// Counted at either of two speeds, one twice the other (trap is written at 140 and felt at 70).
    var twoSpeeds = false
}

enum Styles {
    private static let anyGroove: [DrumStyle] = [.lazy, .straight, .busy, .halftime, .afro]

    private static let recipes: [Genre: StyleRecipe] = {
        let all: [StyleRecipe] = [
            StyleRecipe(genre: .lofi, title: "Lo-fi", family: .chillAndSoul, bpm: 85, tempo: (68, 96), energy: 0.35, drums: .lazy, kit: .dusty,
                        otherKit: .brushed, keysSound: "Felt piano", vocal: "Lo-fi intimate", grooves: anyGroove, neighbours: [.rnb, .acoustic, .jazz]),
            StyleRecipe(genre: .acoustic, title: "Acoustic", family: .popAndBand, bpm: 96, tempo: (72, 128), energy: 0.5, drums: .straight, kit: .brushed,
                        otherKit: .dusty, keysSound: "Soft pluck", vocal: "Warm", grooves: anyGroove, neighbours: [.ballad, .lofi, .rock]),
            StyleRecipe(genre: .rnb, title: "R&B", family: .chillAndSoul, bpm: 78, tempo: (60, 100), energy: 0.5, drums: .halftime, kit: .eightOhEight,
                        otherKit: .dusty, keysSound: "Electric keys", vocal: "Pop shine", grooves: anyGroove, neighbours: [.lofi, .afrobeats, .funk]),
            StyleRecipe(genre: .ballad, title: "Pop ballad", family: .popAndBand, bpm: 72, tempo: (54, 88), energy: 0.3, drums: .straight, kit: .tight,
                        otherKit: .brushed, keysSound: "Grand keys", vocal: "Big Room", grooves: anyGroove, neighbours: [.acoustic, .rnb, .jazz]),
            StyleRecipe(genre: .afrobeats, title: "Afrobeats", family: .danceAndGroove, bpm: 104, tempo: (94, 122), energy: 0.8, drums: .afro, kit: .eightOhEight,
                        otherKit: .tight, keysSound: "Bright keys", vocal: "Pop shine", grooves: anyGroove, neighbours: [.rnb, .house, .lofi]),
            StyleRecipe(genre: .jazz, title: "Jazz", family: .chillAndSoul, bpm: 110, tempo: (70, 160), energy: 0.45, drums: .swing, kit: .brushed,
                        otherKit: .dusty, keysSound: "Jazz keys", vocal: "Warm", grooves: [.swing, .straight, .halftime, .funky], neighbours: [.lofi, .rnb, .funk]),
            StyleRecipe(genre: .funk, title: "Funk", family: .danceAndGroove, bpm: 106, tempo: (88, 120), energy: 0.75, drums: .funky, kit: .funk,
                        otherKit: .tight, keysSound: "Funk keys", vocal: "Pop shine", grooves: [.funky, .straight, .halftime, .lazy], neighbours: [.rnb, .house, .jazz]),
            StyleRecipe(genre: .rock, title: "Rock", family: .popAndBand, bpm: 120, tempo: (92, 160), energy: 0.8, drums: .straight, kit: .rock,
                        otherKit: .tight, keysSound: "Rock keys", vocal: "Pop shine", grooves: [.straight, .busy, .halftime, .lazy], neighbours: [.acoustic, .funk, .ballad]),
            StyleRecipe(genre: .house, title: "House", family: .danceAndGroove, bpm: 122, tempo: (114, 130), energy: 0.85, drums: .fourFloor, kit: .tight,
                        otherKit: .eightOhEight, keysSound: "House stabs", vocal: "Pop shine", grooves: [.fourFloor, .afro, .halftime, .lazy], neighbours: [.afrobeats, .funk, .rnb]),
            StyleRecipe(genre: .pop, title: "Pop", family: .popAndBand, bpm: 112, tempo: (98, 130), energy: 0.65, drums: .straight, kit: .tight,
                        otherKit: .eightOhEight, keysSound: "Bright piano", vocal: "Pop shine", grooves: [.straight, .fourFloor, .busy, .halftime, .lazy], neighbours: [.ballad, .acoustic, .house]),
            StyleRecipe(genre: .hipHop, title: "Hip-hop", family: .hipHop, bpm: 90, tempo: (80, 100), energy: 0.55, drums: .boomBap, kit: .dusty,
                        otherKit: .eightOhEight, keysSound: "Jazz keys", vocal: "Pop shine", grooves: [.boomBap, .straight, .halftime, .funky], neighbours: [.lofi, .rnb, .trap]),
            StyleRecipe(genre: .trap, title: "Trap", family: .hipHop, bpm: 140, tempo: (125, 170), energy: 0.65, drums: .trap, kit: .eightOhEight,
                        otherKit: .tight, keysSound: "Dark synth", vocal: "Pop shine", grooves: [.trap, .straight, .lazy, .busy], neighbours: [.hipHop, .rnb, .reggaeton], twoSpeeds: true),
            StyleRecipe(genre: .reggaeton, title: "Reggaeton", family: .danceAndGroove, bpm: 94, tempo: (85, 110), energy: 0.8, drums: .dembow, kit: .eightOhEight,
                        otherKit: .tight, keysSound: "Bright synth", vocal: "Pop shine", grooves: [.dembow, .straight, .halftime, .lazy], neighbours: [.afrobeats, .trap, .pop]),
            StyleRecipe(genre: .desiPop, title: "Desi pop", family: .southAsian, bpm: 98, tempo: (85, 112), energy: 0.65, drums: .dholak, kit: .dholak,
                        otherKit: .tabla, keysSound: "Bright piano", vocal: "Pop shine", grooves: [.dholak, .straight, .halftime, .lazy], neighbours: [.pop, .bhangra, .sufiRock]),
            StyleRecipe(genre: .ghazal, title: "Ghazal", family: .southAsian, bpm: 76, tempo: (62, 92), energy: 0.3, drums: .keherwa, kit: .tabla,
                        otherKit: .dholak, keysSound: "Harmonium", vocal: "Warm", grooves: [.keherwa, .straight, .halftime, .qawwali], neighbours: [.qawwali, .ballad, .lofi]),
            StyleRecipe(genre: .bhangra, title: "Bhangra", family: .southAsian, bpm: 100, tempo: (88, 112), energy: 0.85, drums: .chaal, kit: .dhol,
                        otherKit: .dholak, keysSound: "Tumbi", vocal: "Pop shine", grooves: [.chaal, .straight, .halftime, .lazy], neighbours: [.desiPop, .reggaeton, .afrobeats]),
            StyleRecipe(genre: .qawwali, title: "Qawwali", family: .southAsian, bpm: 108, tempo: (80, 132), energy: 0.7, drums: .qawwali, kit: .dholak,
                        otherKit: .tabla, keysSound: "Harmonium", vocal: "Big Room", grooves: [.qawwali, .straight, .halftime, .keherwa], neighbours: [.ghazal, .sufiRock, .desiPop]),
            StyleRecipe(genre: .sufiRock, title: "Sufi rock", family: .southAsian, bpm: 92, tempo: (75, 112), energy: 0.75, drums: .dholakRock, kit: .rock,
                        otherKit: .dholak, keysSound: "Rock keys", vocal: "Big Room", grooves: [.dholakRock, .busy, .halftime, .lazy], neighbours: [.rock, .qawwali, .desiPop]),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.genre, $0) })
    }()

    static func recipe(_ g: Genre) -> StyleRecipe { recipes[g]! }

    /// Every style in its group, in the order the screens list them.
    static let families: [(family: StyleFamily, genres: [Genre])] = StyleFamily.allCases.map { f in
        (f, Genre.allCases.filter { recipe($0).family == f })
    }

    // The first match wins, so the telling words come before the loose ones ("lo-fi hip-hop" is lo-fi, "pop rock" is rock).
    private static let names: [(NSRegularExpression, Genre)] = [
        (#"\bghazals?\b"#, Genre.ghazal),
        (#"\bqaww?al+i"#, .qawwali),
        (#"\bbhangra"#, .bhangra),
        (#"lo-?\s?fi"#, .lofi),
        (#"reggaeton|dembow"#, .reggaeton),
        (#"(?<!\b(a|the|your|my|this) )\btrap\b"#, .trap),
        (#"hip-?\s?hop|boom-?\s?bap|\brap\b"#, .hipHop),
        (#"\bsufi"#, .sufiRock),
        (#"\bdesi\b|bollywood"#, .desiPop),
        (#"(?<!\b(a|an|the|your|my|our|his|her|their|this|that|old|empty|coffee) )\bhouse\b"#, .house),
        (#"afro"#, .afrobeats),
        (#"\br\s?&\s?b\b|\brnb\b|soul|\bneo\b"#, .rnb),
        (#"\bjazz"#, .jazz),
        (#"\bfunk"#, .funk),
        (#"ballad"#, .ballad),
        (#"acoustic"#, .acoustic),
        (#"\brock\b"#, .rock),
        (#"\bindie\b|\bfolk"#, .acoustic),
        (#"\bpop\b"#, .pop),
        (#"\bchill"#, .lofi),
        (#"groove"#, .acoustic),
    ].compactMap { p, g in (try? NSRegularExpression(pattern: p, options: [.caseInsensitive])).map { ($0, g) } }

    /// The style a description asks for ("mellow lo-fi", "112 BPM, pop"), or nil when it names none.
    static func fromWords(_ text: String) -> Genre? {
        let r = NSRange(text.startIndex..., in: text)
        return names.first { $0.0.firstMatch(in: text, range: r) != nil }?.1
    }
}

extension Styles {
    private static let common: [Genre] = [.lofi, .acoustic, .rnb, .pop, .hipHop, .afrobeats]

    /// The few styles shown before "More styles": the singer's usual one first, and always the one that is picked.
    static func short(picked: Genre, usual: Genre? = nil) -> [Genre] {
        var o = common
        if let u = usual { o.removeAll { $0 == u }; o.insert(u, at: 0) }
        o = Array(o.prefix(common.count))
        if !o.contains(picked) { o[o.count - 1] = picked }
        return o
    }
}
