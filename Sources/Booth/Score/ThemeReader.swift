import Foundation

/// The feelings a score follows. Each one has its own sound (see `MoodSound`).
enum Mood: String, Codable, CaseIterable, Identifiable {
    case calm = "Calm", wonder = "Wonder", joyful = "Joyful", playful = "Playful", romantic = "Romantic", sad = "Sad"
    case mystery = "Mystery", tense = "Tense", action = "Action", dark = "Dark", epic = "Epic", triumphant = "Triumphant"
    var id: String { rawValue }
    var title: String { rawValue }
    var order: Int { Mood.allCases.firstIndex(of: self)! }

    /// How much a mood drives the music by itself, from 0 (still) to 1 (full on).
    var energy: Double {
        switch self {
        case .calm, .sad: return 0.15
        case .romantic, .mystery: return 0.3
        case .wonder: return 0.4
        case .playful, .tense: return 0.55
        case .joyful, .dark: return 0.6
        case .epic, .triumphant: return 0.8
        case .action: return 0.95
        }
    }

    var isMinor: Bool { [.sad, .mystery, .tense, .action, .dark, .epic].contains(self) }

    /// A mood from a word someone typed in a sheet ("scary", "chill", "boss fight").
    static func parse(_ text: String) -> Mood? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let m = allCases.first(where: { $0.rawValue.lowercased() == t }) { return m }
        let best = ThemeReader.score(t).max { ($0.value, -$0.key.order) < ($1.value, -$1.key.order) }
        return (best?.value ?? 0) > 0 ? best?.key : nil
    }
}

/// Where a part happens, when the words say so. It colours the instruments.
enum Setting: String, Codable, CaseIterable {
    case nowhere = "None", night = "Night", city = "City", nature = "Nature", sea = "Sea", desert = "Desert", snow = "Snow"
    case space = "Space", castle = "Castle", village = "Village", underground = "Underground", rain = "Rain"
}

/// What Booth read in one part of the writing.
struct PartReading {
    var index: Int
    var heading: String
    var mood: Mood
    var second: Mood?
    var intensity: Double
    var setting: Setting
    var characters: [String]
    /// The words that decided the mood, for the cue sheet ("battle, sword, scream").
    var evidence: [String] = []
    /// True when a sheet or level file said the mood outright.
    var given = false
    var words = 0
}

/// What Booth read in the whole writing: the feeling of each part, the story's main feeling, and its main characters,
/// who each get a theme of their own.
struct StoryReading {
    var parts: [PartReading]
    var main: Mood
    var characters: [String]
    var southAsian: Bool
    var share: [Mood: Double] = [:]
}

/// Reads the feeling of each scene, chapter or level from its words, on this Mac. It is a careful word count, not
/// an AI: every mood has words that point to it, a few words count double, and "not" or "never" just before a word
/// takes it back. A port of ThemeReader.cs: pure functions, tested.
enum ThemeReader {
    // Words that point to each mood. Stems: "fight" also counts "fights", "fighting", "fighter".
    static let lexicon: [(Mood, [String])] = [
        (.calm, ["calm", "quiet", "peace", "peaceful", "gentle", "soft", "still", "rest", "breeze", "meadow", "sleep", "dawn", "morning", "tea", "garden", "relax", "serene", "slow", "sunlit", "home", "chill", "safe", "lull", "cozy", "cosy", "tranquil", "hub", "village", "shop", "menu"]),
        (.wonder, ["wonder", "magic", "magical", "stars", "glow", "shimmer", "sparkle", "dream", "vast", "ancient", "discover", "explore", "mystic", "enchant", "awe", "light", "sky", "float", "miracle", "crystal", "secret garden", "fairy", "spirit", "aurora", "open world", "horizon"]),
        (.joyful, ["happy", "joy", "laugh", "smile", "celebrat", "party", "dance", "sunny", "bright", "cheer", "festival", "wedding", "fun", "delight", "grin", "hug", "eid", "mehndi", "baraat", "shaadi", "summer", "carnival"]),
        (.playful, ["play", "silly", "giggle", "tease", "prank", "bounce", "cartoon", "tiny", "mischief", "jump", "hop", "coin", "puzzle", "goofy", "clumsy", "wobble", "squeak", "bubbl", "candy", "toy", "pet", "kitten", "puppy"]),
        (.romantic, ["love", "kiss", "heart", "tender", "romance", "romantic", "embrace", "caress", "longing", "beloved", "darling", "sweetheart", "blush", "touch", "moonlight", "ishq", "mohabbat", "pyar", "dil", "together", "date"]),
        (.sad, ["sad", "tear", "cry", "weep", "grief", "griev", "mourn", "funeral", "loss", "lost", "lonely", "alone", "sorrow", "goodbye", "farewell", "regret", "broken", "empty", "miss", "died", "death", "grave", "ache", "pain", "hospital", "rain"]),
        (.mystery, ["mystery", "myster", "secret", "clue", "strange", "whisper", "shadow", "fog", "mist", "hidden", "unknown", "riddle", "detective", "investigat", "curious", "odd", "puzzle", "letter", "door", "creak", "candle", "attic", "maze", "cipher"]),
        (.tense, ["tense", "nervous", "wait", "silent", "sneak", "stealth", "hide", "creep", "careful", "danger", "alarm", "trap", "chase", "hunt", "pursu", "suspicious", "threat", "countdown", "clock", "heartbeat", "sweat", "trembl", "guard", "footstep", "escape", "timer"]),
        (.action, ["fight", "battle", "attack", "punch", "kick", "sword", "gun", "shoot", "explo", "crash", "run", "race", "charge", "strike", "clash", "smash", "combat", "war", "fire", "blast", "dodge", "slash", "car chase", "speed", "enemy", "enemies", "boss", "wave", "horde", "rampage", "brawl", "duel"]),
        (.dark, ["dark", "evil", "blood", "horror", "terror", "fear", "scream", "monster", "demon", "curse", "nightmare", "dread", "corpse", "rot", "crypt", "haunt", "ghost", "doom", "sinister", "wicked", "skull", "abyss", "torture", "villain", "corrupt", "void", "zombie", "witch"]),
        (.epic, ["epic", "kingdom", "empire", "army", "legend", "destiny", "fate", "throne", "dragon", "titan", "mountain", "storm", "siege", "march", "rise", "ancient war", "prophecy", "gods", "hero", "heroes", "final", "showdown", "armada", "fleet", "castle"]),
        (.triumphant, ["victory", "triumph", "win", "won", "champion", "glory", "cheer", "crowd", "medal", "trophy", "saved", "rescue", "free", "freedom", "home at last", "reunite", "succeed", "success", "proud", "finally", "celebrate", "level complete", "credits"]),
    ]

    /// Words that count three times: they decide a scene by themselves.
    static let strong: Set<String> = ["funeral", "battle", "kiss", "victory", "nightmare", "explo", "murder", "boss", "wedding", "grief", "horror", "chase", "triumph", "showdown", "mystery", "magic", "fight"]

    static let places: [(Setting, [String])] = [
        (.night, ["night", "midnight", "moon", "moonlight", "nocturn", "neon"]),
        (.city, ["city", "street", "traffic", "subway", "apartment", "office", "downtown", "rooftop", "club", "karachi", "lahore", "islamabad", "london", "new york", "cyber"]),
        (.nature, ["forest", "woods", "jungle", "meadow", "field", "river", "valley", "tree", "grove", "hills"]),
        (.sea, ["sea", "ocean", "beach", "shore", "wave", "ship", "harbour", "harbor", "island", "underwater", "boat"]),
        (.desert, ["desert", "dune", "sand", "oasis", "caravan", "thar", "cholistan"]),
        (.snow, ["snow", "ice", "frozen", "winter", "glacier", "blizzard", "frost"]),
        (.space, ["space", "planet", "galaxy", "starship", "orbit", "asteroid", "alien", "station", "nebula"]),
        (.castle, ["castle", "palace", "throne", "court", "fort", "keep", "kingdom", "haveli", "mahal"]),
        (.village, ["village", "gaon", "pind", "farm", "bazaar", "mela", "dhaba", "mosque", "masjid", "mandir", "dargah", "shrine"]),
        (.underground, ["cave", "dungeon", "tunnel", "sewer", "mine", "crypt", "basement", "catacomb"]),
        (.rain, ["rain", "storm", "thunder", "monsoon", "barish", "drizzle"]),
    ]

    /// Names and words that mean the story is set in South Asia, so the score uses its instruments and grooves.
    static let southAsianWords = [
        "pakistan", "lahore", "karachi", "islamabad", "rawalpindi", "peshawar", "punjab", "sindh", "india", "delhi", "mumbai", "bollywood", "lollywood",
        "ammi", "abbu", "nani", "dadi", "beta", "bhai", "baji", "chai", "biryani", "dupatta", "shalwar", "kameez", "mehndi", "baraat", "shaadi", "eid",
        "ramzan", "ramadan", "haveli", "dhaba", "rickshaw", "qawwali", "ghazal", "sufi", "dargah", "inshallah", "mashallah", "yaar", "jaan",
    ]

    static let negators: Set<String> = ["not", "no", "never", "without", "nor", "isn't", "wasn't", "don't", "didn't", "hardly"]

    /// Raw points for each mood in a text.
    static func score(_ text: String) -> [Mood: Double] { scoreWithEvidence(text).scores }

    /// The words of a text, lower case, letters and apostrophes.
    static func tokens(_ lower: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for ch in lower {
            if ch.isLetter || ch == "'" { cur.append(ch) } else if !cur.isEmpty { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func scoreWithEvidence(_ text: String) -> (scores: [Mood: Double], evidence: [Mood: [String]]) {
        let lower = text.lowercased()
        let words = tokens(lower)
        var scores = Dictionary(uniqueKeysWithValues: Mood.allCases.map { ($0, 0.0) })
        var evidence = Dictionary(uniqueKeysWithValues: Mood.allCases.map { ($0, [String]()) })
        for (i, w) in words.enumerated() {
            let negated = (i > 0 && negators.contains(words[i - 1])) || (i > 1 && negators.contains(words[i - 2]))
            for (mood, stems) in lexicon {
                for stem in stems {
                    if stem.contains(" ") || !matches(w, stem) { continue }
                    let points = strong.contains(stem) ? 3.0 : 1.0
                    scores[mood]! += negated ? -points * 0.5 : points
                    if !negated && evidence[mood]!.count < 6 && !evidence[mood]!.contains(w) { evidence[mood]!.append(w) }
                    break
                }
            }
        }
        // Two-word phrases ("car chase", "open world").
        for (mood, stems) in lexicon {
            for stem in stems where stem.contains(" ") {
                let n = Rx.count("\\b" + Rx.escape(stem), lower)
                if n == 0 { continue }
                scores[mood]! += 2 * Double(n)
                if evidence[mood]!.count < 6 { evidence[mood]!.append(stem) }
            }
        }
        // Exclamations make a scene faster.
        let exclaim = text.filter { $0 == "!" }.count
        if exclaim > 0 { scores[.action]! += min(3, Double(exclaim) * 0.4) }
        return (scores, evidence)
    }

    /// A stem matches its word and the word's endings ("fight", "fights", "fighting"), not other words that start the
    /// same way: a stem of four letters or fewer must be the whole word or end in s, ed, ing.
    static func matches(_ word: String, _ stem: String) -> Bool {
        if word == stem { return true }
        guard word.hasPrefix(stem) else { return false }
        let rest = word.dropFirst(stem.count)
        if stem.count <= 4 { return ["s", "es", "ed", "d", "ing", "er", "ers", "y", "ful"].contains(String(rest)) }
        return rest.count <= 5
    }

    static func placeOf(_ text: String) -> Setting {
        let lower = text.lowercased()
        var best = Setting.nowhere
        var bestCount = 0
        for (s, words) in places {
            let n = words.reduce(0) { $0 + Rx.count("\\b" + Rx.escape($1), lower) }
            if n > bestCount { bestCount = n; best = s }
        }
        return bestCount >= 1 ? best : .nowhere
    }

    /// Capitalised words that aren't people.
    static let notNames: Set<String> = [
        "the", "and", "but", "then", "when", "she", "her", "his", "him", "they", "them", "there", "this", "that", "what", "where", "who", "why", "how",
        "level", "stage", "world", "boss", "player", "players", "enemy", "enemies", "chapter", "scene", "part", "act", "book", "music", "mood", "name",
        "title", "setting", "description", "length", "tempo", "style", "notes", "goal", "cut", "fade", "continued", "later", "night", "day", "morning",
        "evening", "int", "ext", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april",
        "june", "july", "august", "september", "october", "november", "december", "god", "allah", "mr", "mrs", "miss", "dr", "sir", "lady", "lord",
        "fade in", "fade out", "cut to", "back to", "the end", "you", "your", "our", "we", "its", "not", "now", "yes", "okay", "one", "two", "after",
        "before", "suddenly", "meanwhile", "outside", "inside", "with", "from", "into", "for", "all", "some", "every", "each", "here", "while", "just",
        "still", "even", "only", "maybe", "perhaps", "once", "soon", "again", "also", "very", "too", "enemies", "coins", "checkpoint", "power",
    ]

    /// The people in the writing: in a script, the names in capitals above their lines; in a book or a game, names
    /// that appear in capitals often and in more than one part. The first few get a theme each.
    static func characters(_ doc: StoryDocument, max: Int = 4) -> [String] {
        var counts: [String: (count: Int, parts: Set<Int>)] = [:]
        func add(_ name: String, _ part: Int) {
            let key = name.prefix(1).uppercased() + name.dropFirst().lowercased()
            var v = counts[key] ?? (0, [])
            v.count += 1
            v.parts.insert(part)
            counts[key] = v
        }
        for (i, p) in doc.parts.enumerated() {
            if doc.medium == .film {
                for m in Rx.all(#"^\s*([A-Z][A-Z'\-\. ]{1,24}?)(?:\s*\((?:V\.O\.|O\.S\.|CONT'D|O\.C\.)\))?\s*$"#, p.text, [.anchorsMatchLines]) {
                    let name = m[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    if name.count < 2 || StoryText.isSlugline(name) || notNames.contains(name.lowercased()) || name.split(separator: " ").count > 3 { continue }
                    add(name, i)
                }
                continue
            }
            for m in Rx.all(#"(?<![.!?"“]\s)(?<=.)\b([A-Z][a-z]{2,14})\b"#, p.text, [.anchorsMatchLines]) {
                if notNames.contains(m[1].lowercased()) { continue }
                add(m[1], i)
            }
        }
        let need = doc.parts.count > 1 ? 2 : 1
        let least = doc.medium == .film ? 2 : 3
        return counts.filter { $0.value.count >= least && $0.value.parts.count >= min(need, doc.parts.count) }
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            .prefix(max).map(\.key)
    }

    /// Reads every part and the whole. Moods a sheet gave outright are kept as they are.
    static func read(_ doc: StoryDocument) -> StoryReading {
        let cast = characters(doc)
        let lowerAll = doc.parts.map { $0.heading + "\n" + $0.text }.joined(separator: "\n").lowercased()
        let southAsian = southAsianWords.reduce(0) { $0 + Rx.count("\\b" + Rx.escape($1) + "\\b", lowerAll) } >= 3
        var readings: [PartReading] = []
        var totals = Dictionary(uniqueKeysWithValues: Mood.allCases.map { ($0, 0.0) })

        for (i, p) in doc.parts.enumerated() {
            // The heading counts twice: "Boss: The Warden" says what the level is.
            let (scores, evidence) = scoreWithEvidence(p.heading + " " + p.heading + "\n" + p.text)
            let ranked = scores.sorted { ($0.value, -$0.key.order) > ($1.value, -$1.key.order) }
            let words = Swift.max(1, p.words)
            var mood: Mood
            var second: Mood?
            var given = false
            let said = p.hints["mood"]
            if let said, let m = Mood.parse(said) { mood = m; given = true }
            else if ranked[0].value <= 0.5 { mood = readings.last?.mood ?? (doc.medium == .game ? .wonder : .calm) }
            else { mood = ranked[0].key }
            if ranked.count > 1 && ranked[1].value > 0 && ranked[1].value >= ranked[0].value * 0.55 && ranked[1].key != mood { second = ranked[1].key }

            // Intensity: how strongly the words lean, how fast the prose runs, and the mood itself.
            let density = Swift.min(1, (ranked.map(\.value).max() ?? 0) * 100 / Double(words) / 4)
            let sentences = Swift.max(1, Rx.count("[.!?]+", p.text))
            let pace = Swift.min(1, Swift.max(0, 1 - (Double(words) / Double(sentences) - 6) / 20))
            var intensity = Swift.min(1, Swift.max(0, mood.energy * 0.55 + density * 0.3 + pace * 0.15))
            if let raw = p.hints["intensity"], let v = Double(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")) {
                intensity = Swift.min(1, Swift.max(0, v > 1 ? v / (v > 10 ? 100 : 10) : v))
            }
            if doc.medium == .game && Rx.test("\\bboss\\b", p.heading, [.caseInsensitive]) { intensity = Swift.max(intensity, 0.9) }

            let here = cast.filter { Rx.test("\\b" + Rx.escape($0) + "\\b", p.text, [.caseInsensitive]) }
                .sorted { Rx.count("\\b" + Rx.escape($0) + "\\b", p.text, [.caseInsensitive]) > Rx.count("\\b" + Rx.escape($1) + "\\b", p.text, [.caseInsensitive]) }
            var r = PartReading(index: i, heading: p.heading, mood: mood, second: second, intensity: (intensity * 100).rounded() / 100,
                                setting: placeOf(p.heading + " " + p.text), characters: here)
            r.evidence = given ? ["\"\(said!)\" in the sheet"] : evidence[mood]!
            r.given = given
            r.words = p.words
            readings.append(r)
            totals[mood]! += 1 + log10(Double(words))
        }

        let sum = Swift.max(1e-9, totals.values.reduce(0, +))
        let share = totals.mapValues { ($0 / sum * 1000).rounded() / 1000 }
        // The main theme carries the story's heart: its most common feeling, leaning to the warmer one on a tie.
        let main = readings.isEmpty ? Mood.wonder
            : share.sorted { ($0.value, $0.key.isMinor ? 0 : 1, -$0.key.order) > ($1.value, $1.key.isMinor ? 0 : 1, -$1.key.order) }.first!.key
        return StoryReading(parts: readings, main: main, characters: cast, southAsian: southAsian, share: share)
    }
}
