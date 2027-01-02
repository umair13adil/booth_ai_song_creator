import Foundation

extension Studio {
    /// Composer → studio: the composed song becomes an ordinary Booth song with its band already built in Ardour,
    /// ready to record on. The guide the singer hears while recording is the whole band and a quiet click.
    /// The composition goes with it (composition.json and the guide tune as MIDI), so nothing chosen is lost.
    func startComposed(_ composed: Composition) {
        var c = composed
        perform("Booth is building the band you composed") {
            let (songTitle, auto) = self.nameFor(c.title) {
                c.templateTitle.isEmpty ? SongNamer.provisional(mode: "band", vibe: "", genre: c.genre, key: c.key) : c.templateTitle
            }
            let name = Library.slug(songTitle)
            let folder = Library.root.appendingPathComponent(name)
            let a = c.arrangement()
            let file = try self.engine.createSession(in: folder, name: name, bpm: c.bpm)
            self.step("session_new", "\(name) · \(c.bpm) BPM · \(a.key.longName)")
            try await self.engine.open(file)
            var s = Song(title: songTitle, vibe: c.templateTitle.isEmpty ? "Composed \(c.genre.title)" : "Composed from \(c.templateTitle)",
                         folder: folder.path, sessionName: name, arrangement: a, vocal: VocalSound.preset(c.genre.recipe.vocal))
            s.autoNamed = auto
            s.masterStyle = c.master
            s.bandBuilt = true   // the band comes first here; reopening the song must not build it again
            self.song = s
            self.steps = []
            try await self.addMarkers()
            let vocal = try await self.addTrack(.vocal, audio: true)
            self.song?.lanes.append(Lane(role: .vocal, trackId: vocal, sound: "Mic take", levelDb: 0))
            func level(_ p: ComposerPart) -> Double { min(6, max(-40, c.level(p))) }
            try await self.addMidiLane(.click, sound: "Click", events: Arranger.click(a), drum: true, level: -16)
            try await self.addMidiLane(.keys, sound: c.genre.keysSound, events: Arranger.keys(a), drum: false, level: level(.keys))
            try await self.addMidiLane(.bass, sound: "Warm sub", events: Arranger.bass(a), drum: false, level: level(.bass))
            try await self.addMidiLane(.drums, sound: a.kit.name, events: Arranger.drumsForArdour(a), drum: true, level: level(.drums))
            if a.strings { try await self.addMidiLane(.pad, sound: "Soft strings", events: Arranger.pad(a), drum: false, level: level(.strings)) }
            for p in [ComposerPart.keys, .bass, .drums, .strings] where c.isMuted(p) {
                let role: LaneRole = p == .keys ? .keys : p == .bass ? .bass : p == .drums ? .drums : .pad
                if let lane = self.song?.lane(role) {
                    _ = try? await self.mcp.call("track_set_mute", ["id": lane.trackId, "value": true])
                    if let i = self.song?.lanes.firstIndex(where: { $0.role == role }) { self.song?.lanes[i].muted = true }
                }
            }
            try await self.applyVocalChain()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            c.title = songTitle
            try c.json().write(to: folder.appendingPathComponent(Composition.fileName), options: .atomic)
            if c.guideTune, let tune = ProducerPack.tracks(c).first(where: { $0.name == "Guide tune" }) {
                try MidiFile.write("Guide tune", a, [tune]).write(to: folder.appendingPathComponent("Guide tune.mid"))
            }
            _ = try await self.mcp.call("session_save")
            self.step("session_save", "band you composed")
            self.save()
            self.lastSummary = "Your \(c.genre.title.lowercased()) song is set up with the band you composed. Sing when you're ready."
            self.screen = .soundcheck
            await self.refreshTransport()
        }
    }
}
