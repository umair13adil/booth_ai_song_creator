import Foundation

extension Studio {
    /// A new song: Booth's own band playing an instrumental shaped like the track. It is a normal studio song, so the
    /// singer can change it, record on it, master and export it. The track itself never goes into it.
    func startFromTrack(_ track: TrackProfile, choice: InspirationChoice, title: String) {
        let plan = InspirationPlan.from(track, choice)
        perform("Writing your instrumental") {
            let (songTitle, auto) = self.nameFor(title) { plan.title }
            let name = Library.slug(songTitle)
            let folder = Library.root.appendingPathComponent(name)
            let a = plan.arrangement
            let file = try self.engine.createSession(in: folder, name: name, bpm: a.bpm)
            self.step("session_new", "\(name) · \(a.bpm) BPM · \(a.key.longName)")
            try await self.engine.open(file)
            var s = Song(title: songTitle, vibe: "\(choice.distance.title), inspired by \(track.name)", folder: folder.path, sessionName: name,
                         arrangement: a, vocal: VocalSound.preset(a.genre.recipe.vocal))
            s.autoNamed = auto
            s.bandBuilt = true   // the band comes first here; reopening the song must not build it again
            self.song = s
            self.steps = []
            try await self.addMarkers()
            let vocal = try await self.addTrack(.vocal, audio: true)
            self.song?.lanes.append(Lane(role: .vocal, trackId: vocal, sound: "Mic take", levelDb: 0))
            try await self.addMidiLane(.click, sound: "Click", events: Arranger.click(a), drum: true, level: -14)
            if let click = self.song?.lane(.click) {
                _ = try? await self.mcp.call("track_set_mute", ["id": click.trackId, "value": true])
                if let i = self.song?.lanes.firstIndex(where: { $0.role == .click }) { self.song?.lanes[i].muted = true }
            }
            for l in plan.lanes {
                let events: [NoteEvent]
                switch l.role {
                case .keys: events = Arranger.keys(a)
                case .bass: events = Arranger.bass(a)
                case .drums: events = Arranger.drumsForArdour(a)
                default: events = Arranger.pad(a)
                }
                try await self.addMidiLane(l.role, sound: l.sound, events: events, drum: l.role == .drums, level: l.levelDb)
            }
            try await self.applyVocalChain()
            // What it was made from, in numbers only: the track stays where it was.
            let booth = folder.appendingPathComponent("Booth", isDirectory: true)
            try FileManager.default.createDirectory(at: booth, withIntermediateDirectories: true)
            struct Made: Encodable { var track: TrackProfile; var choice: InspirationChoice; var taken: [String]; var own: [String] }
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(Made(track: track, choice: choice, taken: plan.taken, own: plan.own)).write(to: booth.appendingPathComponent("inspiration.json"))
            _ = try await self.mcp.call("session_save")
            self.step("session_save", "inspired instrumental")
            self.save()
            self.lastSummary = "Your instrumental: \(a.genre.title.lowercased()) in \(a.key.longName) at \(a.bpm) BPM, shaped like \(track.name). "
                + "Every note is Booth's own. Record over it, change it, or master and export it."
            self.screen = .soundcheck
            await self.refreshTransport()
        }
    }
}
