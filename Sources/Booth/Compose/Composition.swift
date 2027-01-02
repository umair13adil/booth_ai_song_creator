import Foundation

/// The parts a composed song has. Melody is the guide tune: a simple tune Booth writes over the chords for the singer
/// to learn, change and replace with their own.
enum ComposerPart: String, Codable, CaseIterable, Identifiable {
    case drums, bass, keys, strings, melody
    var id: String { rawValue }
    var title: String {
        switch self {
        case .drums: return "Drums"
        case .bass: return "Bass"
        case .keys: return "Keys"
        case .strings: return "Strings"
        case .melody: return "Guide tune"
        }
    }
    /// Where the part sits in a mix Booth starts from, in dB.
    var defaultLevel: Double {
        switch self {
        case .drums: return -4
        case .bass: return -6
        case .keys: return -7
        case .strings: return -12
        case .melody: return -8
        }
    }
}

/// How the song ends.
enum ComposerEnding: String, Codable { case hold, groove }

/// A song being composed before anyone sings: everything the composer screen lets the singer choose. It turns into an
/// ordinary Booth arrangement, so the band it plays is the one Ardour plays once the singer takes it on.
/// A port of the Windows app's Composition.cs.
struct Composition: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    var templateId = ""
    var templateTitle = ""
    var genre: Genre = .pop
    var key = MusicalKey(root: 0, minor: false)
    var bpm = 100
    var form = "radio"
    var targetSeconds = 180.0
    var chords = 0
    var lift = false
    var drums: DrumStyle = .straight
    var kit: DrumKit = .tight
    var groove: Groove?
    var fills = 0.3
    var strings = false
    var stringsThroughout = false
    var heldKeys = false
    /// Drums wait two bars in the intro, so the song opens on the chords.
    var introBuild = true
    /// The band stops on the last beat before each chorus, so the chorus hits harder.
    var dropBeforeChorus = false
    var ending: ComposerEnding = .hold
    var guideTune = true
    var tuneVariant = 0
    /// The singer's range for the guide tune (MIDI notes). G to C an octave and a half up suits most voices.
    var lowNote = 55
    var highNote = 72
    var levels: [String: Double] = Dictionary(uniqueKeysWithValues: ComposerPart.allCases.map { ($0.rawValue, $0.defaultLevel) })
    var muted: Set<String> = []
    var master = "gentle"
    /// A score cue's theme: the guide tune plays the story's or a character's motif instead of a new tune.
    var theme: CueTheme?
    var created = Date()
    var changed = Date()

    init() {}

    static func from(_ t: ComposerTemplate) -> Composition {
        let r = t.genre.recipe
        var c = Composition()
        c.templateId = t.id
        c.templateTitle = t.title
        c.genre = t.genre
        c.key = t.key
        c.bpm = t.bpm
        c.form = t.form
        c.targetSeconds = t.seconds
        c.chords = t.chords
        c.lift = t.lift
        c.drums = t.drums ?? r.drums
        c.kit = t.kit ?? r.kit
        c.strings = t.strings
        c.stringsThroughout = t.stringsThroughout
        c.heldKeys = t.heldKeys
        c.introBuild = t.introBuild
        c.dropBeforeChorus = t.dropBeforeChorus
        c.master = t.master
        return c
    }

    /// Takes on a new style but keeps what the singer chose about the song itself (key, length, shape, tune).
    mutating func useStyle(_ g: Genre) {
        let r = g.recipe
        genre = g
        bpm = min(Int(r.tempo.high), max(Int(r.tempo.low), bpm))
        if !r.grooves.contains(drums) || groove != nil { drums = r.drums }
        groove = nil
        kit = r.kit
    }

    var shape: ComposerForm { ComposerForms.get(form) }

    func sections() -> [Section] {
        var sections = ComposerForms.fit(shape, targetSeconds: targetSeconds, bpm: Double(bpm))
        for i in sections.indices {
            let s = sections[i]
            let next = i + 1 < sections.count ? sections[i + 1] : nil
            var cues: SectionCues?
            if s.kind == .intro && introBuild && s.bars >= 4 { cues = SectionCues(bassFromBar: 3, drumsFromBar: 3) }
            if dropBeforeChorus && next?.kind == .chorus && s.kind != .intro {
                var c = cues ?? SectionCues(); c.dropOutBeat = 4; cues = c
            }
            if s.kind == .outro && ending == .hold {
                var c = cues ?? SectionCues(); c.sustainEnd = true; cues = c
            }
            if let cues { sections[i].cues = cues }
        }
        return sections
    }

    func arrangement() -> Arrangement {
        var a = Arrangement.for(genre, key: key, bpm: bpm)
        a.sections = sections()
        a.progressionVariant = chords
        a.chorusLift = lift
        a.drumStyle = drums
        a.kit = kit
        a.groove = groove
        a.fills = fills
        a.strings = strings
        a.padThroughout = strings && stringsThroughout
        a.heldKeys = heldKeys
        if drums != genre.defaultDrums || !genre.isFirstFive { (a.swing, a.feel) = drums.timing }
        return a
    }

    var seconds: Double { Double(arrangement().totalBars) * 240 / Double(bpm) }

    func level(_ p: ComposerPart) -> Double { levels[p.rawValue] ?? p.defaultLevel }
    func isMuted(_ p: ComposerPart) -> Bool { muted.contains(p.rawValue) }

    /// Whether the part is heard: muted parts, strings when there are none and the guide tune when it's off are not.
    func plays(_ p: ComposerPart) -> Bool {
        guard !isMuted(p) else { return false }
        switch p {
        case .strings: return strings
        case .melody: return guideTune
        default: return true
        }
    }

    /// The notes of each part, as Booth's arranger writes them for this composition.
    func notes(_ a: Arrangement? = nil) -> [ComposerPart: [NoteEvent]] {
        let a = a ?? arrangement()
        return [
            .drums: Arranger.drums(a),
            .bass: Arranger.bass(a),
            .keys: Arranger.keys(a),
            .strings: Arranger.pad(a),
            .melody: theme.map { Leitmotif.write(a, $0, low: lowNote, high: highNote) } ?? GuideMelody.write(a, low: lowNote, high: highNote, variant: tuneVariant),
        ]
    }

    // MARK: - Saving

    static let fileName = "composition.json"

    /// Unfinished compositions live next to the songs, in a folder the song list doesn't read.
    static func draftsFolder(_ root: URL = Library.root) -> URL { root.appendingPathComponent("_Compositions", isDirectory: true) }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func json() throws -> Data { try Composition.encoder.encode(self) }

    @discardableResult
    mutating func save(_ folder: URL = Composition.draftsFolder()) throws -> URL {
        changed = Date()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(id.uuidString.replacingOccurrences(of: "-", with: "").lowercased() + ".json")
        try json().write(to: file, options: .atomic)
        return file
    }

    static func load(_ file: URL) -> Composition? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return try? decoder.decode(Composition.self, from: d)
    }

    /// The singer's unfinished compositions, newest first.
    static func drafts(_ root: URL = Library.root) -> [Composition] {
        let folder = draftsFolder(root)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap(load).sorted { $0.changed > $1.changed }
    }
}

extension Composition {
    enum CodingKeys: String, CodingKey {
        case id, title, templateId, templateTitle, genre, key, bpm, form, targetSeconds, chords, lift, drums, kit, groove, fills,
             strings, stringsThroughout, heldKeys, introBuild, dropBeforeChorus, ending, guideTune, tuneVariant, lowNote, highNote,
             levels, muted, master, theme, created, changed
    }

    /// Anything missing keeps Booth's starting value, so older or hand-written compositions still open.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ into: inout T) { if let v = try? c.decode(T.self, forKey: k) { into = v } }
        get(.id, &id); get(.title, &title); get(.templateId, &templateId); get(.templateTitle, &templateTitle)
        get(.genre, &genre); get(.key, &key); get(.bpm, &bpm); get(.form, &form); get(.targetSeconds, &targetSeconds)
        get(.chords, &chords); get(.lift, &lift); get(.drums, &drums); get(.kit, &kit); groove = try? c.decode(Groove.self, forKey: .groove)
        get(.fills, &fills); get(.strings, &strings); get(.stringsThroughout, &stringsThroughout); get(.heldKeys, &heldKeys)
        get(.introBuild, &introBuild); get(.dropBeforeChorus, &dropBeforeChorus); get(.ending, &ending); get(.guideTune, &guideTune)
        get(.tuneVariant, &tuneVariant); get(.lowNote, &lowNote); get(.highNote, &highNote); get(.levels, &levels)
        get(.muted, &muted); get(.master, &master); theme = try? c.decode(CueTheme.self, forKey: .theme); get(.created, &created); get(.changed, &changed)
    }
}
