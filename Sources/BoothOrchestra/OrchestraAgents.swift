import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One answer from an agent, with what it cost.
public struct AgentAnswer<T: Sendable>: Sendable {
    public var value: T?
    public var seconds: Double
    public var tokensOut: Int
    public var error: String?
    public init(value: T?, seconds: Double, tokensOut: Int, error: String?) {
        self.value = value; self.seconds = seconds; self.tokensOut = tokensOut; self.error = error
    }
}

/// Writes an instrument's next phrase.
public protocol PhraseWriter: Sendable {
    func write(_ instrument: Instrument, palette: OrchestraPalette, board: String, bars: Int) async -> AgentAnswer<Phrase>
}

/// Turns the person's brief into the Maestro's plan.
public protocol PlanWriter: Sendable {
    func plan(_ brief: OrchestraBrief) async -> AgentAnswer<ScorePlan>
}

/// The agents' prompts and answer shapes. One small model on this computer plays every part: each agent is a
/// different system prompt on the same model, and each keeps its own slot in llama-server so its fixed
/// instructions stay cached and only the board is read each time.
public enum OrchestraPrompts {
    public static func system(_ i: Instrument, _ palette: OrchestraPalette = .hybrid) -> String {
        let p = palette
        var s = """
        You are the \(p.title(i)) player in a small AI film-score orchestra. Your job: \(p.job(i)).
        Each turn you write only your next phrase, as JSON. A synth plays it; you never make sound.
        Rhythm: 16 steps per bar, bars joined with no spaces. 'x' = a note, 'X' = an accented note, '-' = hold the note before, '.' = rest.
        Degrees: one number per 'x' or 'X', counted from the chord's root: 1 root, 3 third, 5 fifth, 8 root an octave up, 2 4 6 7 passing notes.

        """
        if i.isDrums {
            s += "For percussion the degrees are drums: 1 the low \(p.title(i).lowercased()) stroke, 2 the high stroke, 3 a fill stroke, 4 an ensemble hit, 5 a cymbal swell.\n"
        }
        s += """
        Octave: 1 to 5 (4 is middle C). Dynamic: 0.1 soft to 1.0 full.
        Play as part of a band: listen to what the others just played. Leave room when others are busy, fill in when the band is thin.
        Match the energy: low energy means few, long notes; high energy means driving repeated notes.
        Repeating a strong figure is good in this style. Change it a little each phrase.
        Signals (optional): offer_motif names the instrument you hand the motif to; answer_me names who may answer in your gaps; push_energy is -1, 0 or 1.
        Instruments (use these names in signals): \(Instrument.allCases.map(\.id).joined(separator: ", ")).
        """
        return s
    }

    public static func phraseSchema(bars: Int) -> [String: Any] {
        let steps = bars * 16
        let names: [String] = Instrument.allCases.map(\.id) + ["none"]
        return [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "rhythm": ["type": "string", "pattern": "^[xX.\\-]{\(steps)}$"] as [String: Any],
                "degrees": ["type": "array", "maxItems": steps, "items": ["type": "integer", "minimum": 1, "maximum": 15] as [String: Any]] as [String: Any],
                "octave": ["type": "integer", "minimum": 1, "maximum": 5] as [String: Any],
                "dynamic": ["type": "number", "minimum": 0.1, "maximum": 1] as [String: Any],
                "offer_motif": ["type": "string", "enum": names] as [String: Any],
                "answer_me": ["type": "string", "enum": names] as [String: Any],
                "push_energy": ["type": "integer", "minimum": -1, "maximum": 1] as [String: Any],
            ] as [String: Any],
            "required": ["rhythm", "degrees", "octave", "dynamic", "offer_motif", "answer_me", "push_energy"],
        ]
    }

    static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func object(_ json: String) -> [String: Any]? {
        guard let data = trim(json).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// A model can answer any number: keep it finite and small before it becomes an Int, so a wild answer can't stop the app.
    static func round(_ d: Double) -> Int { d.isFinite ? Int(min(max(d, -1_000_000), 1_000_000).rounded(.toNearestOrEven)) : 0 }

    public static func parsePhrase(_ json: String, bars: Int) -> Phrase? {
        guard let o = object(json) else { return nil }
        func name(_ k: String) -> String? { (o[k] as? String).flatMap { $0 == "none" ? nil : $0 } }
        let push = number(o["push_energy"]).map { round($0) } ?? 0
        return Phrase(
            bars: bars,
            rhythm: o["rhythm"] as? String ?? "",
            degrees: (o["degrees"] as? [Any] ?? []).map { number($0).map { round($0) } ?? 1 },
            octave: number(o["octave"]).map { round($0) } ?? 0,
            dynamic: number(o["dynamic"]) ?? 0.7,
            signals: PhraseSignals(offerMotif: name("offer_motif"), answerMe: name("answer_me"), pushEnergy: push > 0 ? 1 : push < 0 ? -1 : 0))
    }

    public static let maestroSystem = """
        You are the Maestro of an AI film-score orchestra: strings, cellos and basses, horns, low brass, woodwinds, timpani, percussion, harp, choir, a hybrid synth and a piano (or the style's own lead).
        The person gives you a brief. Plan the piece as JSON: its sections, in order.
        Each section: a short name, its length in bars (a multiple of 4), its energy 0 to 10, its chords (one scale degree 1 to 7 per bar of the key's own chords), and which instruments lead and which rest. Players you don't name follow the style's usual parts for that energy.
        Leave most players resting when it is quiet; bring the whole orchestra in only at the peak.
        Shape the energy like a film cue: start low, build in steps, one clear peak, then release.
        Slow harmony suits this style: the same chord for one or two bars. Minor keys like i VI III VII; major keys like I V vi IV.
        The motif: 3 to 6 scale degrees of the key (1 is the tonic), simple and singable.
        """

    public static func planSchema() -> [String: Any] {
        let instruments = Instrument.allCases.map(\.id)
        func list() -> [String: Any] { ["type": "array", "items": ["type": "string", "enum": instruments] as [String: Any]] }
        let section: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "name": ["type": "string", "maxLength": 24] as [String: Any],
                "bars": ["type": "integer", "minimum": 4, "maximum": 64] as [String: Any],
                "energy": ["type": "integer", "minimum": 0, "maximum": 10] as [String: Any],
                "chords": ["type": "array", "minItems": 1, "maxItems": 16, "items": ["type": "integer", "minimum": 1, "maximum": 7] as [String: Any]] as [String: Any],
                "lead": list(),
                "rest": list(),
            ] as [String: Any],
            "required": ["name", "bars", "energy", "chords", "lead", "rest"],
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "sections": ["type": "array", "minItems": 3, "maxItems": 8, "items": section] as [String: Any],
                "motif": ["type": "array", "minItems": 3, "maxItems": 6, "items": ["type": "integer", "minimum": 1, "maximum": 8] as [String: Any]] as [String: Any],
            ] as [String: Any],
            "required": ["sections", "motif"],
        ]
    }

    public static func planPrompt(_ b: OrchestraBrief) -> String {
        var lines = [
            "Style: \(b.style.title) (\(b.style.sound)).",
            "Key: \(b.key.longName). Tempo: \(b.bpm) BPM. Length: about \(b.bars) bars.",
            "Band: " + b.band.map { "\($0.id) (the \(b.palette.title($0).lowercased()))" }.joined(separator: ", ") + ".",
        ]
        if !b.idea.isEmpty { lines.append("What it is for: " + b.idea) }
        if !b.motif.isEmpty { lines.append("Use this motif: " + b.motif.map(String.init).joined(separator: ",")) }
        return lines.joined(separator: "\n")
    }

    /// Reads the Maestro's JSON into a plan, holding it to the brief: whole phrases, the right length, the person's motif.
    public static func parsePlan(_ json: String, brief: OrchestraBrief) -> ScorePlan? {
        guard let o = object(json), let arr = o["sections"] as? [Any], !arr.isEmpty else { return nil }
        var sections: [PlanSection] = []
        for case let s as [String: Any] in arr {
            let bars = min(max(round((number(s["bars"]) ?? 8) / 4) * 4, 4), 64)
            var chords = (s["chords"] as? [Any] ?? []).map { min(max(round(number($0) ?? 1), 1), 7) }
            if chords.isEmpty { chords = [1] }
            let energy = min(max(round(number(s["energy"]) ?? 5), 0), 10)
            let lead = names(s["lead"]), rest = names(s["rest"])
            let usual = RulePlanner.rolesFor(brief.style, energy, brief.band)
            var roles: [Instrument: PartRole] = [:]
            for i in brief.band { roles[i] = rest.contains(i) ? .rest : lead.contains(i) ? .lead : (usual[i] ?? .support) }
            let name = ((s["name"] as? String) ?? "Part \(sections.count + 1)").trimmingCharacters(in: .whitespaces)
            let c = chords
            sections.append(PlanSection(name: name, bars: bars, energy: energy, chords: (0..<bars).map { c[$0 % c.count] }, roles: roles))
        }
        if sections.isEmpty { return nil }
        // Keep the length near what the person asked for: stretch or cut the last sections.
        let want = min(max(round(Double(brief.bars) / 4) * 4, 16), 256)
        let total = sections.reduce(0) { $0 + $1.bars }
        if Double(total) > Double(want) * 1.5 || Double(total) < Double(want) * 0.6 {
            let scale = Double(want) / Double(total)
            sections = sections.map { x in
                var y = x
                let bars = max(4, round(Double(x.bars) * scale / 4) * 4)
                y.bars = bars
                y.chords = (0..<bars).map { x.chords[$0 % x.chords.count] }
                return y
            }
        }
        var motif = !brief.motif.isEmpty ? brief.motif
            : (o["motif"] as? [Any] ?? []).map { min(max(round(number($0) ?? 1), 1), 8) }
        if motif.count < 2 { motif = RulePlanner.defaultMotif(brief.style) }
        return ScorePlan(brief: brief, sections: sections, motif: motif)
    }

    static func names(_ n: Any?) -> Set<Instrument> {
        Set((n as? [Any] ?? []).compactMap { Instrument.parse($0 as? String) })
    }

    /// Some models wrap JSON in a code fence or add words around it.
    static func trim(_ s: String) -> String {
        guard let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b else { return s }
        return String(s[a...b])
    }
}

/// The agents, backed by one llama-server (or any OpenAI-compatible server) on this computer.
/// Each instrument gets its own slot number, so llama.cpp keeps that agent's instructions cached.
public final class LocalOrchestraAgents: PhraseWriter, PlanWriter, @unchecked Sendable {
    /// Players share at most this many model slots, so memory stays small with the whole orchestra: each slot keeps
    /// its own cache, and llama-server queues a player whose slot is busy.
    public static let maxPlayerSlots = 6

    /// Slots the server needs for a band: one for the Maestro, and one per player up to maxPlayerSlots.
    public static func slots(band: Int) -> Int { min(max(band, 1), maxPlayerSlots) + 1 }

    let endpoint: String
    let model: String
    let temperature: Double
    let players: Int
    let session: URLSession

    public init(endpoint: String, model: String, temperature: Double = 0.8, players: Int = LocalOrchestraAgents.maxPlayerSlots) {
        self.endpoint = endpoint
        self.model = model
        self.temperature = temperature
        self.players = players
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpMaximumConnectionsPerHost = 16
        session = URLSession(configuration: c)
    }

    public struct Failure: Error, CustomStringConvertible { public var description: String }

    /// Orchestra agents only ever talk to a model on this computer.
    public static func isThisComputer(_ endpoint: String) -> Bool {
        guard let host = URL(string: endpoint)?.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    public func write(_ instrument: Instrument, palette: OrchestraPalette, board: String, bars: Int) async -> AgentAnswer<Phrase> {
        let start = Date()
        do {
            // "/no_think" keeps Qwen3 from writing its reasoning first, on any server (Ollama ignores the template switch).
            let (json, out) = try await ask(OrchestraPrompts.system(instrument, palette), board + "\n/no_think", OrchestraPrompts.phraseSchema(bars: bars),
                                            slot: 1 + instrument.rawValue % min(max(players, 1), Self.maxPlayerSlots), room: 90 + bars * 60)
            let p = OrchestraPrompts.parsePhrase(json, bars: bars)
            return AgentAnswer(value: p, seconds: Date().timeIntervalSince(start), tokensOut: out, error: p == nil ? "unreadable answer" : nil)
        } catch {
            return AgentAnswer(value: nil, seconds: Date().timeIntervalSince(start), tokensOut: 0, error: "\(error)")
        }
    }

    public func plan(_ brief: OrchestraBrief) async -> AgentAnswer<ScorePlan> {
        let start = Date()
        do {
            let (json, out) = try await ask(OrchestraPrompts.maestroSystem, OrchestraPrompts.planPrompt(brief) + "\n/no_think", OrchestraPrompts.planSchema(), slot: 0, room: 900)
            let plan = OrchestraPrompts.parsePlan(json, brief: brief)
            return AgentAnswer(value: plan, seconds: Date().timeIntervalSince(start), tokensOut: out, error: plan == nil ? "unreadable plan" : nil)
        } catch {
            return AgentAnswer(value: nil, seconds: Date().timeIntervalSince(start), tokensOut: 0, error: "\(error)")
        }
    }

    /// Sends a JSON request, stepping down to a simpler answer format when the server doesn't take the first one.
    func ask(_ system: String, _ prompt: String, _ schema: [String: Any], slot: Int, room: Int) async throws -> (String, Int) {
        guard Self.isThisComputer(endpoint), let url = URL(string: endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions") else {
            throw Failure(description: "The orchestra only uses a model on this Mac.")
        }
        for format in ["json_schema", "json_object", "text"] {
            try Task.checkCancellation()
            var body: [String: Any] = [
                "model": model,
                "messages": [
                    ["role": "system", "content": format == "json_schema" ? system : system + "\nThe JSON must match this schema: " + Self.text(schema)],
                    ["role": "user", "content": prompt],
                ],
                "temperature": temperature,
                "max_tokens": room,
                "stream": false,
                "chat_template_kwargs": ["enable_thinking": false],
                // llama.cpp: keep each agent on its own slot so its instructions stay in the cache.
                "id_slot": slot,
                "cache_prompt": true,
            ]
            if format == "json_schema" {
                body["response_format"] = ["type": "json_schema", "json_schema": ["name": "booth_answer", "strict": true, "schema": schema] as [String: Any]] as [String: Any]
            } else if format == "json_object" {
                body["response_format"] = ["type": "json_object"]
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (status == 400 || status == 422) && format != "text" { continue }
            guard status == 200 else { throw Failure(description: "The local AI answered \(status)") }
            let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let choice = (j?["choices"] as? [Any])?.first as? [String: Any]
            let content = (choice?["message"] as? [String: Any])?["content"] as? String ?? ""
            let out = OrchestraPrompts.number((j?["usage"] as? [String: Any])?["completion_tokens"]).map { OrchestraPrompts.round($0) } ?? 0
            return (content, out)
        }
        throw Failure(description: "The local AI didn't accept Booth's request.")
    }

    static func text(_ o: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }
}
