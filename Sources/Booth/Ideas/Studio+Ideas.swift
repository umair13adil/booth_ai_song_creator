import AVFoundation
import BoothSound
import Foundation

/// "Three ideas for my vocal": Booth listens to a take, and offers three different productions of it to compare.
/// Each idea is put in the Ardour session in turn and the same stretch of the song is exported, so the three are heard
/// on the studio's own instruments; a song that already had a version gets it back afterwards. Nothing in the song is
/// kept until the singer picks one. A port of the Windows app's Producer.Ideas.cs.
extension Studio {
    var ideasState: IdeasState? { song?.ideas }

    /// Booth has listened to the take that's in the song now.
    var ideasHeard: Bool { ideasState?.traits != nil && ideasState?.take == song?.takes.last?.number }

    /// Whether a song can be given ideas: it needs a take, and no backing track (that already is the arrangement).
    var canHaveIdeas: Bool { song?.takes.isEmpty == false && song?.lane(.backing) == nil }

    /// Start screen → a song waiting for a vocal file, on the ideas screen.
    func startIdeas(title: String) {
        startGuided(title: title, vibe: "", genre: .lofi, source: .file, forIdeas: true)
    }

    /// Studio → three ideas for the take in this song. The song stays as it is until one of them is kept.
    func openIdeas() {
        guard busy == nil, canHaveIdeas else { return }
        stopPreview()
        if song?.ideas == nil { song?.ideas = IdeasState() }
        screen = .ideas
        if !ideasHeard { listenForIdeas() }
    }

    /// Back to the finished song, exactly as it was left; a song with no version yet goes back to the start.
    func closeIdeas() {
        stopPreview()
        screen = (song?.versions.isEmpty ?? true) ? .start : .studio
    }

    /// A vocal file for the ideas: it goes on the vocal track, then Booth listens to it.
    func ideasBringIn(_ url: URL) {
        perform("Bringing in your vocal") {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try await self.importFile(url, backing: false)
            self.busy = "Booth is listening closely to your vocal"
            try await self.listenNow()
        }
    }

    func listenForIdeas() {
        perform("Booth is listening closely to your vocal") { try await self.listenNow() }
    }

    /// The analysis with its pitch frames: kept in memory, and made again from the file when Booth was restarted.
    func ideasAnalysis() async throws -> VocalAnalysis {
        if let a = guideAnalysis, !a.pitch.isEmpty { return a }
        guard let f = song?.guide?.vocalFile else { throw MCPError(message: "Bring in a vocal first.") }
        let url = URL(fileURLWithPath: f)
        var a = try await Task.detached(priority: .userInitiated) { try VocalAnalyzer.analyze(url) }.value
        // Keep the tempo and key guesses the song was made from.
        if let g = song?.guide?.analysis { a.tempos = g.tempos; a.keys = g.keys }
        guideAnalysis = a
        return a
    }

    /// Listens closely to the take: tempo, key, parts, and how it's sung. A song that already has a band keeps its
    /// tempo, key and parts, since the take was sung or lined up to them.
    func listenNow() async throws {
        guard song != nil else { return }
        if song?.takes.isEmpty ?? true { await collectTakes() }
        guard var g = song?.guide else { throw MCPError(message: "Bring in a vocal first.") }
        var state = song?.ideas ?? IdeasState()
        state.gridFixed = !(song?.versions.isEmpty ?? true) || g.finished
        let region = try await vocalRegion()

        // What to listen to: the vocal file as it is, or the recorded take exported on its own.
        var url: URL
        if let f = g.vocalFile, song?.takes.last?.note == URL(fileURLWithPath: f).lastPathComponent {
            url = URL(fileURLWithPath: f)
        } else {
            let folder = song!.folderURL.appendingPathComponent("Booth previews", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let r = try await atUnityMaster { try await self.mcp.dict("session_export", [
                "format": "wav", "sampleFormat": "int16", "folder": folder.path, "name": "take",
                "startSample": region.start, "endSample": region.end, "normalize": false,
            ]) }
            url = URL(fileURLWithPath: (r["path"] as? String) ?? folder.appendingPathComponent("take.wav").path)
            g.vocalFile = url.path
        }
        let file = url
        let (analysis, traits) = try await Task.detached(priority: .userInitiated) { () throws -> (VocalAnalysis, VocalTraits) in
            let a = try VocalAnalyzer.analyze(file)
            guard a.pitch.contains(where: { $0 != nil }) else { throw MCPError(message: "Booth couldn't hear any singing in this file. Try another one.") }
            let (mono, rate) = try IdeasAudio.mono(file, seconds: 600)
            return (a, VocalTraitsAnalyzer.measure(a, original: mono, rate: rate))
        }.value
        guideAnalysis = analysis
        if !state.gridFixed {
            g.analysis = analysis
            g.regionStart = Double(region.start) / max(sampleRate, 1)
            g.marks[GuideStep.capture.rawValue] = .accepted
            g.finding = "I heard \(analysis.summary)"
        }
        song?.guide = g
        state.traits = traits
        state.take = song?.takes.last?.number
        state.ideas = []
        state.shown = []
        state.chosen = nil
        song?.ideas = state
        if state.gridFixed {
            song?.ideas?.freeTime = g.mark(.tempo) == .skipped
            setIdeaWindow(analysis)
        } else {
            song?.ideas?.freeTime = traits.freeTime
            if let k = analysis.keys.first?.key { song?.arrangement.key = k }
            try await guideApply(.cleanup, "rumble")
            try await lineUp(bpm: analysis.tempos.first?.bpm ?? 80, analysis)
        }
        step("listen", "\(traits.phrases.count) lines · \(String(format: "%.1f", traits.notesPerSecond)) notes a second · \(song?.ideas?.partsFound == true ? "found the chorus" : "no repeated chorus")\((song?.ideas?.freeTime ?? false) ? " · free time" : "")")
        _ = try? await mcp.call("session_save")
        save()
    }

    /// Tempos to choose from, best first, with half or double time when it could be that.
    var ideaTempos: [GuideOption] { ideasState?.gridFixed == false && ideasHeard ? guideOptions(.tempo) : [] }

    var ideaKeys: [MusicalKey] {
        guard ideasState?.gridFixed == false, let a = guideAnalysis ?? song?.guide?.analysis else { return song.map { [$0.arrangement.key] } ?? [] }
        var keys = a.keys.map(\.key)
        if let k = song?.arrangement.key, !keys.contains(k) { keys.insert(k, at: 0) }
        return keys
    }

    /// The singer fixes the tempo: the take slides onto the new grid and the parts are found again.
    func setIdeaTempo(_ bpm: Double) {
        guard ideasState?.gridFixed == false else { return }
        stopPreview()
        perform("Lining your vocal up at \(Int(bpm.rounded())) BPM") {
            try await self.lineUp(bpm: bpm, try await self.ideasAnalysis())
            self.save()
        }
    }

    private func lineUp(bpm: Double, _ a: VocalAnalysis) async throws {
        try await alignTake(bpm: bpm)
        guard let g = song?.guide, var arr = song?.arrangement else { return }
        let lead = g.leadBars ?? 1
        let offset = g.regionStart ?? 0
        let last = Int(((offset + a.voiceEnd) / arr.barSeconds).rounded(.up))
        let parts = VocalParts.find(a, barSeconds: arr.barSeconds, offset: offset, lead: lead, lastSungBar: max(lead + 1, last))
        arr.sections = parts.sections
        song?.arrangement = arr
        song?.ideas?.partsFound = parts.found
        try await replaceLane(.click, Arranger.click(arr), drum: true, sound: "Click", level: -8)
        try await setMute(.click, true)
        setIdeaWindow(a)
        forgetIdeas()
    }

    func setIdeaKey(_ key: MusicalKey) {
        guard ideasState?.gridFixed == false, key != song?.arrangement.key else { return }
        stopPreview()
        song?.arrangement.key = key
        forgetIdeas()
        save()
    }

    /// "No steady beat": held chords that follow the singer, and no drums.
    func setIdeaFreeTime(_ on: Bool) {
        guard song?.ideas != nil else { return }
        stopPreview()
        song?.ideas?.freeTime = on
        forgetIdeas()
        save()
    }

    /// Tempo, key or beat changed: the ideas made so far no longer fit the vocal.
    private func forgetIdeas() {
        guard var s = song?.ideas, let arr = song?.arrangement else { return }
        s.ideas = []
        s.shown = []
        s.chosen = nil
        if let t = s.traits {
            var heardFrom = t
            if s.freeTime { heardFrom.beatStrength = 0 }
            s.heard = IdeaBrief.heard(heardFrom, key: arr.key, bpm: arr.exactBPM)
        }
        song?.ideas = s
    }

    private func setIdeaWindow(_ a: VocalAnalysis) {
        guard let arr = song?.arrangement else { return }
        let w = VocalParts.strongest(a, arr.sections, barSeconds: arr.barSeconds, offset: song?.guide?.regionStart ?? 0)
        song?.ideas?.clipStart = w.start
        song?.ideas?.clipSeconds = w.length
        if let t = song?.ideas?.traits { song?.ideas?.heard = IdeaBrief.heard(t, key: arr.key, bpm: arr.exactBPM) }
    }

    func ideaInput(_ a: VocalAnalysis) -> IdeaInput? {
        guard let state = song?.ideas, let traits = state.traits, let arr = song?.arrangement else { return nil }
        let offset = song?.guide?.regionStart ?? 0
        let profiles = ChordFinder.barProfiles(a, bars: arr.totalBars, barStart: { Double($0) * arr.barSeconds - offset }, barSeconds: arr.barSeconds)
        var chords: [ChordFinder.Style: [Chord]] = [:]
        for s in ChordFinder.Style.allCases { chords[s] = ChordFinder.chords(profiles, key: arr.key, style: s) }
        let sung = profiles.indices.filter { profiles[$0].reduce(0, +) > 0 }
        var fit: [ChordFinder.Style: Double] = [:]
        for (s, c) in chords {
            fit[s] = sung.isEmpty ? 0 : sung.reduce(0) { $0 + ChordFinder.fit(profiles[$1], c[$1], key: arr.key) } / Double(sung.count)
        }
        return IdeaInput(traits: traits, song: arr, chords: chords, chordFit: fit, sounds: [], freeTime: state.freeTime)
    }

    /// Three ideas for the choices, or three close variations of one of them. Renders the same part of the song for
    /// each, and matches them in loudness so the loudest doesn't win by default.
    func makeIdeas(_ choices: IdeaChoices, like: Idea? = nil) {
        let what = like.map { "Making three more like “\($0.title)”" } ?? "Making three ideas"
        stopPreview()
        perform(what) {
            if !self.ideasHeard { try await self.listenNow() }
            guard var state = self.song?.ideas, let song = self.song else { return }
            // New choices start afresh; the same choices again mean "show me something else".
            if !choices.same(as: state.choices) { state.shown = [] }
            let a = try await self.ideasAnalysis()
            guard let input = self.ideaInput(a) else { return }
            var ideas = like.map { IdeaRecommender.moreLike(input, choices, $0.spec, shown: state.shown) } ?? IdeaRecommender.three(input, choices, shown: state.shown)
            if ideas.isEmpty { throw MCPError(message: "Booth has no more ideas like that one. Unlock a choice, or ask for three new ideas.") }
            for i in ideas { self.step("idea", "\(i.title) · \(i.chordNames)") }

            let before = (arrangement: song.arrangement, vocal: song.vocal, lanes: song.lanes)
            let folder = song.folderURL.appendingPathComponent("Booth previews/ideas", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sr = max(self.sampleRate, 1)
            let start = Int(state.clipStart * sr), end = Int((state.clipStart + state.clipSeconds) * sr)
            do {
                for n in ideas.indices {
                    self.busy = "\(what) · \(n) of \(ideas.count) rendered"
                    try await self.applyIdea(ideas[n])
                    let r = try await self.atUnityMaster { try await self.mcp.dict("session_export", [
                        "format": "wav", "sampleFormat": "int16", "folder": folder.path, "name": ideas[n].id,
                        "startSample": start, "endSample": end, "normalize": false,
                    ]) }
                    ideas[n].clip = (r["path"] as? String) ?? folder.appendingPathComponent("\(ideas[n].id).wav").path
                    self.step("session_export", "idea · \(ideas[n].title)")
                }
            } catch {
                if !song.versions.isEmpty { try? await self.putBack(before.arrangement, before.vocal, before.lanes) }
                throw error
            }
            // A song that already plays gets its own band back; a new one keeps the last idea until one is picked.
            if !song.versions.isEmpty { try await self.putBack(before.arrangement, before.vocal, before.lanes) }

            self.busy = "\(what) · matching how loud they are"
            let clips = ideas.compactMap(\.clip)
            let titles = ideas.map(\.title)
            let lufs = try await Task.detached(priority: .userInitiated) { () throws -> Double in
                var buffers = try clips.map { try WAVFile.read(URL(fileURLWithPath: $0)) }
                for (i, b) in buffers.enumerated() where b.peak() < 1e-4 {
                    throw MCPError(message: "“\(titles[i])” came out silent, so Booth didn't keep these ideas. Try again.")
                }
                let reach = Loudness.match(&buffers)
                for (i, b) in buffers.enumerated() { try WAVFile.write(URL(fileURLWithPath: clips[i]), b, bits: 24) }
                return reach
            }.value
            self.step("loudness", "All \(clips.count) matched at \(String(format: "%.1f", lufs)) LUFS")

            // Only now, with everything rendered, do the new ideas replace the old ones.
            state = self.song?.ideas ?? state
            state.choices = choices
            state.ideas = ideas
            for i in ideas where !state.shown.contains(i.spec.signature) { state.shown.append(i.spec.signature) }
            self.song?.ideas = state
            self.save()
        }
    }

    /// Puts an idea in the session: the band's parts, their sounds and levels, and the vocal's sound.
    func applyIdea(_ idea: Idea) async throws {
        song?.arrangement = idea.arrangement
        song?.vocal = idea.vocal
        let a = idea.arrangement
        for l in idea.lanes {
            switch l.role {
            case .keys: try await replaceLane(.keys, Arranger.keys(a), drum: false, sound: l.sound, level: l.levelDb)
            case .bass: try await replaceLane(.bass, Arranger.bass(a), drum: false, sound: l.sound, level: l.levelDb)
            case .drums:
                try await replaceLane(.drums, Arranger.drumsForArdour(a), drum: true, sound: l.sound, level: l.levelDb)
                try await setKit(a.kit)
            case .pad: try await replaceLane(.pad, Arranger.pad(a), drum: false, sound: l.sound, level: l.levelDb)
            case .click: if song?.lane(.click) == nil { try await replaceLane(.click, Arranger.click(a), drum: true, sound: "Click", level: -8) }
            default: break
            }
            setLane(l.role) { $0.sound = l.sound }
            try await fader(l.role, l.levelDb)
            try await setMute(l.role, l.muted)
        }
        if !idea.lanes.contains(where: { $0.role == .pad }) { try await setMute(.pad, true) }
        try await fader(.vocal, idea.vocalDb)
        try await setMute(.vocal, false)
        try await applyVocalChain()
    }

    /// The song's own band back, as it was before the ideas were auditioned.
    private func putBack(_ a: Arrangement, _ vocal: VocalSound, _ lanes: [Lane]) async throws {
        song?.arrangement = a
        song?.vocal = vocal
        try await rewrite(.keys, Arranger.keys(a))
        try await rewrite(.bass, Arranger.bass(a))
        try await rewrite(.drums, Arranger.drumsForArdour(a))
        if song?.lane(.pad) != nil { try await rewrite(.pad, Arranger.pad(a)) }
        try await setKit(a.kit)
        try await applyVocalChain()
        for lane in lanes {
            try await fader(lane.role, lane.levelDb)
            try await setMute(lane.role, lane.muted)
            setLane(lane.role) { $0.sound = lane.sound }
        }
    }

    private func fader(_ role: LaneRole, _ db: Double) async throws {
        guard let lane = song?.lane(role) else { return }
        _ = try await mcp.call("track_set_fader_db", ["id": lane.trackId, "db": db])
        setLane(role) { $0.levelDb = db }
    }

    /// "Use this one": the idea becomes the song, as a new version. If that fails, the song goes back as it was.
    func useIdea(_ idea: Idea) {
        stopPreview()
        perform("Making “\(idea.title)” your song") {
            guard let song = self.song else { return }
            let before = (arrangement: song.arrangement, vocal: song.vocal, bandBuilt: song.bandBuilt, lanes: song.lanes)
            do {
                try await self.applyIdea(idea)
                self.song?.bandBuilt = true
                try await self.commitVersion(label: idea.title.lowercased())
            } catch {
                self.song?.arrangement = before.arrangement
                self.song?.vocal = before.vocal
                self.song?.bandBuilt = before.bandBuilt
                if !song.versions.isEmpty { try? await self.putBack(before.arrangement, before.vocal, before.lanes) }
                throw error
            }
            self.song?.ideas?.chosen = idea.id
            self.song?.ideas?.gridFixed = true   // a rendered song plays at this tempo, so more ideas keep it
            if var g = self.song?.guide, !g.finished {
                for st in GuideStep.allCases { g.marks[st.rawValue] = .accepted }
                g.marks[GuideStep.master.rawValue] = .skipped
                let key = idea.arrangement.key
                if self.song?.ideas?.freeTime == true { g.marks[GuideStep.tempo.rawValue] = .skipped }
                g.applied[GuideStep.tempo.rawValue] = self.song?.ideas?.freeTime == true ? "skip" : "t:\(idea.arrangement.exactBPM)"
                g.applied[GuideStep.chords.rawValue] = "c:\(key.root):\(key.minor ? 1 : 0):\(idea.spec.chords.rawValue)"
                g.applied[GuideStep.band.rawValue] = "g:\(idea.spec.genre.rawValue)"
                g.step = .band
                g.finished = true
                self.song?.guide = g
            }
            if let a = self.song?.arrangement {
                for s in a.sections { _ = try? await self.mcp.call("markers_add", ["name": s.name, "type": "section", "bar": s.startBar, "beat": 1]) }
            }
            _ = try? await self.mcp.call("session_save")
            self.lastSummary = "“\(idea.title)” is your song now. \(idea.why)"
            self.save()
            self.screen = .studio
        }
    }
}

/// Reading a take at its own sample rate, mixed to mono, for the brightness and breath of the voice.
enum IdeasAudio {
    static func mono(_ url: URL, seconds: Double) throws -> ([Float], Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), seconds * format.sampleRate))
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return ([], format.sampleRate) }
        try file.read(into: buf, frameCount: frames)
        guard let data = buf.floatChannelData else { return ([], format.sampleRate) }
        let n = Int(buf.frameLength), channels = Int(format.channelCount)
        var out = [Float](repeating: 0, count: n)
        for c in 0..<channels {
            let p = data[c]
            for i in 0..<n { out[i] += p[i] / Float(channels) }
        }
        return (out, format.sampleRate)
    }
}
