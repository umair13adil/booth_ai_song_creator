import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Plays the three auditions from the same spot, so the same bar can be compared. Keys 1, 2 and 3 switch.
@MainActor
final class IdeasPlayer: ObservableObject {
    @Published var playing: String?
    @Published var position = 0.0
    private var player: AVAudioPlayer?
    private var ticker: Timer?

    func toggle(_ idea: Idea, length: Double) {
        if playing == idea.id { stop(); return }
        guard let f = idea.clip, FileManager.default.fileExists(atPath: f) else { return }
        let at = position >= length - 0.5 ? 0 : position
        stop()
        do {
            let p = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: f))
            p.currentTime = at
            p.play()
            player = p
            playing = idea.id
            position = at
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.player else { return }
                    if p.isPlaying { self.position = p.currentTime } else { self.stop(); self.position = 0 }
                }
            }
        } catch { stop() }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        player?.stop()
        player = nil
        playing = nil
    }

    func reset() { stop(); position = 0 }
}

/// "Three ideas for my vocal": bring a vocal, check what Booth heard, say what you want (or don't), compare three.
/// The layout follows the Windows app's ideas screen.
struct IdeasView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var player = IdeasPlayer()
    @State private var choices = IdeaChoices()
    @State private var picking = false
    @State private var loadedFor: UUID?

    private var state: IdeasState? { studio.ideasState }
    private var heard: Bool { studio.ideasHeard }
    private var cards: [Idea] { heard ? (state?.ideas ?? []).filter { $0.clip.map { FileManager.default.fileExists(atPath: $0) } ?? false } : [] }
    private var fromStudio: Bool { !(studio.song?.versions.isEmpty ?? true) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = studio.error { Text(e).font(BoothFont.body(15)).foregroundStyle(BoothColor.coral).fixedSize(horizontal: false, vertical: true) }
                    Text(intro).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                    if !heard { vocalCard } else {
                        heardCard
                        choicesCard
                        HStack(spacing: 12) {
                            Button(makeLabel) { player.reset(); studio.makeIdeas(choices) }
                                .buttonStyle(PrimaryButton()).disabled(studio.busy != nil)
                            Text("Ardour plays each idea on its own instruments, the same stretch of your song three ways.")
                                .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                        }
                        if !cards.isEmpty {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(Array(cards.enumerated()), id: \.element.id) { n, idea in card(idea, n + 1) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 48)
                .frame(maxWidth: 1160, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(BoothColor.black)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { r in
            if case .success(let url) = r { player.reset(); studio.ideasBringIn(url) }
        }
        .onAppear(perform: load)
        .onChange(of: studio.song?.id) { _, _ in load() }
        .onDisappear { player.stop() }
    }

    private func load() {
        guard loadedFor != studio.song?.id else { return }
        loadedFor = studio.song?.id
        choices = state?.choices ?? IdeaChoices()
        player.reset()
    }

    private var title: String { !cards.isEmpty ? "Which one is your song?" : heard ? "What should it become?" : "Bring your vocal" }

    private var intro: String {
        if !cards.isEmpty { return "The same \(Int((state?.clipSeconds ?? 0).rounded())) seconds of your song, three ways, all equally loud. Switch while it plays and it keeps your place. Keys 1, 2 and 3 work too." }
        if heard { return "Check what Booth heard, pick what you already know you want, and leave the rest to Booth. You get three different ideas to compare." }
        return "Just your voice: no music behind it. Booth listens for your tempo, key, range and phrasing, then makes three different songs around it."
    }

    private var makeLabel: String {
        guard !cards.isEmpty, let s = state else { return "Make three ideas" }
        return choices.same(as: s.choices) ? "Three new ideas" : "Make three ideas again"
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { player.stop(); studio.closeIdeas() } label: { Label(fromStudio ? "Studio" : "Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "lightbulb").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: "Three ideas for my vocal", color: BoothColor.lilac)
            }
            Spacer()
            if let b = studio.busy { BoothLoader(text: b, size: 30) }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    // MARK: - The vocal

    private var vocalCard: some View {
        panel {
            VStack(alignment: .leading, spacing: 12) {
                if let t = studio.song?.takes.last {
                    Text(t.note.isEmpty ? "Take \(t.number)" : t.note).font(BoothFont.body(17, .semibold))
                    HStack(spacing: 10) {
                        Button("Use this vocal") { studio.listenForIdeas() }.buttonStyle(PrimaryButton()).disabled(studio.busy != nil)
                        Button("Use a different vocal") { picking = true }.buttonStyle(Pill(height: 38)).disabled(studio.busy != nil || fromStudio)
                    }
                } else {
                    Button { picking = true } label: { Label("Choose a vocal file", systemImage: "waveform") }
                        .buttonStyle(PrimaryButton()).disabled(studio.busy != nil || studio.song == nil)
                    Text("Voice memo, WAV, M4A or MP3 of your voice alone.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                }
            }
        }
    }

    private var heardLine: String {
        guard let t = state?.traits else { return "" }
        let pace = t.notesPerSecond > 3.5 ? "lots of notes" : t.longNotes > 0.5 ? "long, held notes" : "an even pace"
        var parts = ["\(t.phrases.count) \(t.phrases.count == 1 ? "line" : "lines")", "\(noteName(t.lowNote)) to \(noteName(t.highNote))", pace]
        if let b = t.brightness { parts.append(b > 0.6 ? "a bright tone" : b < 0.3 ? "a dark tone" : "a warm tone") }
        if t.dynamicsDb > 14 { parts.append("big swells") }
        return parts.joined(separator: " · ")
    }

    private func noteName(_ midi: Double) -> String {
        let n = Int(midi.rounded())
        return ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][((n % 12) + 12) % 12] + "\(n / 12 - 1)"
    }

    private var heardCard: some View {
        panel {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "What Booth heard")
                Text(heardLine).font(BoothFont.mono(14))
                if state?.traits?.noisy == true {
                    Text("There's a lot of room noise or music behind your voice. A cleaner recording gives better ideas.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.coral).fixedSize(horizontal: false, vertical: true)
                }
                if let s = state, !s.freeTime {
                    Text(s.partsFound ? "Booth found the chorus: the tune that comes back." : "No tune came back clearly, so the parts are every 8 bars.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                }
                if state?.gridFixed == true, let a = studio.song?.arrangement {
                    Text("\(Int(a.exactBPM.rounded())) BPM · \(a.key.longName) · from your song").font(BoothFont.body(14)).foregroundStyle(BoothColor.mist)
                } else {
                    HStack(spacing: 8) {
                        ForEach(studio.ideaTempos) { o in
                            let bpm = Double(o.id.dropFirst(2)) ?? 0
                            chip(o.title, abs(bpm - (studio.song?.arrangement.exactBPM ?? 0)) < 0.01) { player.reset(); studio.setIdeaTempo(bpm) }
                                .help(o.detail).disabled(studio.busy != nil || state?.freeTime == true)
                        }
                        Menu {
                            ForEach(studio.ideaKeys, id: \.self) { k in Button(k.longName) { player.reset(); studio.setIdeaKey(k) } }
                        } label: { Text(studio.song?.arrangement.key.longName ?? "Key").font(BoothFont.body(14)) }
                        .menuStyle(.borderlessButton).fixedSize().help("The key").disabled(studio.busy != nil)
                    }
                }
                HStack(spacing: 16) {
                    Toggle("I sang without a beat", isOn: Binding(get: { state?.freeTime ?? false }, set: { player.reset(); studio.setIdeaFreeTime($0) }))
                        .toggleStyle(.checkbox).font(BoothFont.body(14)).disabled(studio.busy != nil)
                        .help("For a vocal sung freely, without a beat: held chords follow you, and there are no drums")
                    if !fromStudio {
                        Button("Use a different vocal") { picking = true }.buttonStyle(Pill(height: 30)).disabled(studio.busy != nil)
                    }
                }
            }
        }
    }

    // MARK: - What it should become

    private var choicesCard: some View {
        panel {
            VStack(alignment: .leading, spacing: 14) {
                row(.mood, "How it should feel", IdeaMood.allCases.map { ($0.rawValue, $0.title) }, state?.heard?.mood.title)
                row(.type, "How big the production is", Production.allCases.map { ($0.rawValue, $0.title) }, state?.heard?.type.title)
                row(.ambience, "The space around your voice", Ambience.allCases.map { ($0.rawValue, $0.title) }, state?.heard?.ambience.title)
                row(.style, "How the band plays", IdeaFeel.allCases.map { ($0.rawValue, $0.title) }, state?.heard?.style.title)
                row(.genre, choices.genre == nil ? "The kind of song it becomes" : choices.isLocked(.genre) ? "All three ideas stay in it" : "The surprise idea may leave it",
                    Genre.allCases.map { ($0.rawValue, $0.title) }, state?.heard?.genre.title)
            }
        }
    }

    private func value(_ f: IdeaField) -> String? {
        switch f {
        case .mood: return choices.mood?.rawValue
        case .type: return choices.type?.rawValue
        case .ambience: return choices.ambience?.rawValue
        case .style: return choices.style?.rawValue
        case .genre: return choices.genre?.rawValue
        }
    }

    private func set(_ f: IdeaField, _ v: String?) {
        switch f {
        case .mood: choices.mood = v.flatMap(IdeaMood.init(rawValue:))
        case .type: choices.type = v.flatMap(Production.init(rawValue:))
        case .ambience: choices.ambience = v.flatMap(Ambience.init(rawValue:))
        case .style: choices.style = v.flatMap(IdeaFeel.init(rawValue:))
        case .genre: choices.genre = v.flatMap(Genre.init(rawValue:))
        }
        if v == nil { choices.locked.removeAll { $0 == f } }
    }

    private func row(_ f: IdeaField, _ about: String, _ answers: [(String, String)], _ hears: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(f.rawValue).font(BoothFont.body(15, .semibold))
                Text(about).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                if value(f) == nil, let hears { Text("Booth hears: \(hears)").font(BoothFont.body(13)).foregroundStyle(BoothColor.lilac) }
                Spacer()
                let locked = choices.isLocked(f)
                Button { if locked { choices.locked.removeAll { $0 == f } } else if value(f) != nil { choices.locked.append(f) } } label: {
                    Label(locked ? "Locked" : "Lock", systemImage: locked ? "lock.fill" : "lock.open")
                }
                .buttonStyle(Pill(height: 28)).disabled(value(f) == nil)
                .help(locked ? "All three ideas keep this \(f.rawValue.lowercased()). Click to let two of them try something else."
                      : "Lock it to keep this \(f.rawValue.lowercased()) in all three ideas")
            }
            FlowRow(spacing: 6) {
                chip("Let Booth decide", value(f) == nil) { set(f, nil) }
                ForEach(answers, id: \.0) { a in chip(a.1, value(f) == a.0) { set(f, a.0) } }
            }
        }
    }

    // MARK: - The three ideas

    private func card(_ idea: Idea, _ n: Int) -> some View {
        let chosen = state?.chosen == idea.id
        let length = state?.clipSeconds ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(text: "\(n). \(idea.role.title)", color: BoothColor.lilac)
                Spacer()
                if chosen { Text("Your song now").font(BoothFont.body(12, .semibold)).foregroundStyle(BoothColor.mint) }
            }
            Text(idea.title).font(BoothFont.body(19, .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(idea.why).font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
            Text(idea.chordNames).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze).lineLimit(2)
            Text(idea.lanes.filter { !$0.muted && $0.role != .click }.map(\.sound).joined(separator: " · ")).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
            Text([idea.spec.groove.map { "\($0.rawValue) drums" } ?? "No drums", idea.spec.ambience.title, "\(Int((studio.song?.arrangement.exactBPM ?? 0).rounded())) BPM"].joined(separator: " · "))
                .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
            HStack(spacing: 8) {
                Button { player.toggle(idea, length: length) } label: {
                    Image(systemName: player.playing == idea.id ? "stop.fill" : "play.fill")
                }
                .buttonStyle(Pill(height: 34)).keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [])
                .help(player.playing == idea.id ? "Stop" : "Play from the same spot (key \(n))")
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(BoothColor.line)
                        Capsule().fill(BoothColor.lilac).frame(width: g.size.width * CGFloat(length > 0 ? min(1, player.position / length) : 0))
                    }
                }
                .frame(height: 6)
            }
            HStack(spacing: 8) {
                Button("Use this one") { player.stop(); studio.useIdea(idea) }.buttonStyle(PrimaryButton()).disabled(studio.busy != nil)
                Button("More like this") { player.reset(); studio.makeIdeas(choices, like: idea) }.buttonStyle(Pill(height: 34)).disabled(studio.busy != nil)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(chosen ? BoothColor.mint : player.playing == idea.id ? BoothColor.lilac : BoothColor.line, lineWidth: chosen || player.playing == idea.id ? 2 : 1))
    }

    // MARK: - Pieces

    private func chip(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(t, action: action)
            .buttonStyle(Pill(fill: on ? BoothColor.paper : BoothColor.stage, text: on ? BoothColor.black : BoothColor.paper,
                              stroke: on ? nil : BoothColor.line2, height: 30))
    }

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
    }
}
