import Foundation

enum CueKind: String, Codable { case mainTitle = "MainTitle", scene = "Scene", endCredits = "EndCredits", menu = "Menu", level = "Level", victory = "Victory", defeat = "Defeat"
    var isSting: Bool { self == .victory || self == .defeat }
}

/// A game cue can come in two layers that line up bar for bar, so the game fades between them as the action changes.
enum CueLayer: String, Codable {
    case full = "Full", explore = "Explore", intense = "Intense"
    var title: String { self == .full ? "" : rawValue }
}

/// One piece of music in the score: where it plays, why it sounds the way it does, and the composition that plays it.
struct ScoreCue: Codable, Identifiable, Hashable {
    /// The cue's number in the score: 1M1 for film (reel 1, music 1), 01 for a book, L1 for a game level.
    var number = ""
    var title = ""
    /// The scene, chapter or level it plays under, as the writing names it.
    var scene = ""
    var kind: CueKind = .scene
    var layer: CueLayer = .full
    /// For a layer, the number of the cue it plays with.
    var layerOf: String?
    var mood: Mood = .calm
    var second: Mood?
    var intensity = 0.5
    var setting: Setting = .nowhere
    /// The theme it plays (the story's main theme or a character's).
    var theme = ""
    var loop = false
    /// Why Booth chose this sound, in plain words, for the cue sheet.
    var why: [String] = []
    var composition: Composition

    var id: String { number + "|" + layer.rawValue }
    var fullTitle: String { layer == .full ? title : "\(title) (\(layer.title))" }
    var arrangement: Arrangement { composition.arrangement() }
    var seconds: Double { let a = arrangement; return Double(a.totalBars) * a.barSeconds }

    static func == (a: ScoreCue, b: ScoreCue) -> Bool { a.id == b.id && a.composition.id == b.composition.id && a.mood == b.mood }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// A whole score for one story or game: its themes and every cue. Saved next to the songs so it can be opened again.
struct Soundtrack: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var medium: StoryMedium = .book
    var palette: ScorePalette = .auto
    var source = ""
    var sourceKind = ""
    var main: Mood = .wonder
    var homeKey = MusicalKey(root: 2, minor: true)
    var southAsian = false
    /// The story's main theme first, then one per main character.
    var themes: [Motif] = []
    var cues: [ScoreCue] = []
    var created = Date()

    var seconds: Double { cues.filter { $0.layer != .intense }.reduce(0) { $0 + $1.seconds } }

    func get(_ number: String, _ layer: CueLayer = .full) -> ScoreCue? {
        cues.first { $0.number == number && $0.layer == layer } ?? cues.first { $0.number == number }
    }

    // MARK: - Saving

    static func folder(_ root: URL = Library.root) -> URL { root.appendingPathComponent("_Soundtracks", isDirectory: true) }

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

    func json() throws -> Data { try Soundtrack.encoder.encode(self) }

    @discardableResult
    func save(_ folder: URL = Soundtrack.folder()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(id.uuidString.replacingOccurrences(of: "-", with: "").lowercased() + ".json")
        try json().write(to: file, options: .atomic)
        return file
    }

    static func load(_ file: URL) -> Soundtrack? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return try? decoder.decode(Soundtrack.self, from: d)
    }

    /// Saved scores, newest first.
    static func all(_ root: URL = Library.root) -> [Soundtrack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(root), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap(load).sorted { $0.created > $1.created }
    }
}
