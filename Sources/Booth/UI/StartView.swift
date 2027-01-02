import AppKit
import SwiftUI

struct StartView: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var engine: Engine
    @State var title = ""   // empty: Booth names the song (from the vocal file, the vibe, the key...)
    @State private var renaming: UUID?
    @State var vibe = "Mellow lo-fi for a rainy night. Soft piano, lazy drums. Keep my voice close and intimate."
    @State var genre: Genre = .lofi
    @State var key = MusicalKey(root: 9, minor: true)
    @State var bpm = 85
    @State var strings = false
    @AppStorage("startMode") var mode = "band"
    @State var sheetText = ""
    @State var plan: SheetPlan?
    @State var sheetError: String?
    @State var tempoBPM: Int?
    @ObservedObject private var activity = ActivityCenter.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(BoothColor.line)
            ScrollView { main.padding(40) }
        }
        .background(BoothColor.black)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                BoothMark(size: 30)
                Text("Booth").font(BoothFont.display(24))
            }
            .padding(.top, 8)
            Button {
                title = ""; vibe = ""
            } label: {
                Label("New song", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(Pill(fill: BoothColor.raised, stroke: nil, height: 44))
            Button { studio.screen = .orchestra } label: {
                Label("Realtime Orchestra", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(Pill(fill: BoothColor.lilacDeep, text: Color(hex: 0xE4DCFF), stroke: BoothColor.lilac.opacity(0.5), height: 40))
            Button { studio.screen = .quick } label: {
                Label("Quick Vocal: sing over a beat", systemImage: "waveform").frame(maxWidth: .infinity)
            }
            .buttonStyle(Pill(height: 40))
            HStack(spacing: 8) {
                Button { studio.screen = .exports } label: {
                    Label("Exports", systemImage: "tray.full").frame(maxWidth: .infinity)
                }
                .buttonStyle(Pill(height: 36))
                Button { studio.screen = .notifications } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bell")
                        if activity.unread > 0 {
                            Text(activity.unreadText).font(BoothFont.mono(11)).foregroundStyle(BoothColor.black)
                                .padding(.horizontal, 6).frame(height: 18).background(Capsule().fill(BoothColor.coral))
                        }
                    }
                    .frame(minWidth: 40)
                }
                .buttonStyle(Pill(height: 36))
                .help("Notifications")
            }

            Eyebrow(text: "Your songs")
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if studio.songs.isEmpty {
                        Text("Songs you start show up here.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                    }
                    ForEach(studio.songs) { s in
                        Button { studio.open(s) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(BoothFont.body(14, .medium)).foregroundStyle(BoothColor.paper).lineLimit(1)
                                Text(s.subtitle).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(studio.song?.id == s.id ? BoothColor.lilacDeep : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Rename…") { renaming = s.id }
                        }
                    }
                }
            }
            .renameSong($renaming)
            Spacer(minLength: 0)
            EngineBadge()
        }
        .padding(20)
        .frame(width: 280)
        .background(BoothColor.panel)
    }

    // MARK: Main

    private var main: some View {
        VStack(alignment: .leading, spacing: 26) {
            OrchestraHeroCard { studio.screen = .orchestra }
            VStack(alignment: .leading, spacing: 8) {
                Text("What are we making?").font(BoothFont.display(40))
                Text("Describe the feel in your own words. You can change everything later.")
                    .font(BoothFont.body(16)).foregroundStyle(BoothColor.haze)
            }

            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Song name")
                TextField("Leave empty and Booth names it for you", text: $title)
                    .textFieldStyle(.plain)
                    .font(BoothFont.display(22, .semibold))
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line2))
            }

            if mode != "sheet" {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "The vibe")
                TextEditor(text: $vibe)
                    .font(BoothFont.body(17))
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(height: 96)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line2))
                HStack(spacing: 8) {
                    StyleChips(picked: genre) { g in genre = g; bpm = g.defaultBPM }
                    Spacer()
                    Menu {
                        ForEach(MusicalKey.all, id: \.self) { k in Button("Key: \(k.longName)") { key = k } }
                    } label: {
                        Text("Key: \(key.longName)").font(BoothFont.mono(13))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Capsule().strokeBorder(BoothColor.line2))
                    HStack(spacing: 4) {
                        Button { bpm = max(50, bpm - 1) } label: { Image(systemName: "minus") }.buttonStyle(.plain)
                        Text("\(bpm) BPM").font(BoothFont.mono(13)).frame(width: 70)
                        Button { bpm = min(180, bpm + 1) } label: { Image(systemName: "plus") }.buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Capsule().strokeBorder(BoothColor.line2))
                }
            }
            }

            VStack(alignment: .leading, spacing: 18) {
                Eyebrow(text: "How do you want to start?")
                StartGroup(title: "Sing and record", icon: "mic.fill") {
                    HStack(spacing: 14) {
                        StartCard(icon: "mic.fill", title: "Record my voice",
                                  text: "Sing to a click and guide chords in the key and tempo above. Booth builds the band around your take.",
                                  selected: mode == "band").onTapGesture { mode = "band" }
                        StartCard(icon: "waveform.and.mic", title: "Sing it raw",
                                  text: "No click, no chords. Sing your version first; Booth finds the tempo and chords from your voice, step by step.",
                                  selected: mode == "raw").onTapGesture { mode = "raw" }
                    }
                    HStack(spacing: 14) {
                        StartCard(icon: "music.note.list", title: "Sing over a song",
                                  text: "Drop in a backing track and record on top. Booth takes the tempo from the song.",
                                  selected: mode == "overSong").onTapGesture { mode = "overSong" }
                        StartCard(icon: "music.mic", title: "Jam live",
                                  text: "Just start singing. Booth's band finds your key and follows you live: chords, groove and energy. Keep the best part as a song.",
                                  selected: mode == "jam").onTapGesture { mode = "jam" }
                    }
                }
                StartGroup(title: "Work on a vocal", icon: "waveform") {
                    HStack(spacing: 14) {
                        StartCard(icon: "waveform", title: "Use a vocal I have",
                                  text: "Voice memo, WAV, M4A or MP3. Booth listens to it and walks you through the rest.",
                                  selected: mode == "file").onTapGesture { mode = "file" }
                        StartCard(icon: "waveform.badge.plus", title: "Quick Vocal",
                                  text: "Sing over a beat you have. Booth lines up your takes, gives your voice a sound and mixes it, all on this Mac.",
                                  selected: false).onTapGesture { studio.screen = .quick }
                        StartCard(icon: "tuningfork", title: "Tune a vocal",
                                  text: "Pitch correction, light to robotic. Drop in a vocal to put it in tune and fix single notes, or sing live through the auto-tuner. Works offline, with no AI.",
                                  selected: false).onTapGesture { studio.screen = .tune }
                    }
                    HStack(spacing: 14) {
                        StartCard(icon: "lightbulb", title: "Three ideas for my vocal",
                                  text: "Bring a vocal on its own. Booth listens to how you sing and makes three different songs around it to compare, all from the same part of your song.",
                                  selected: mode == "ideas").onTapGesture { mode = "ideas" }
                        StartCard(icon: "person.wave.2", title: "Extract a vocal",
                                  text: "Drop in a finished song (MP3, WAV or M4A). Booth takes the singing out and gives you the vocal and the music as separate files. Needs one download the first time, then works offline.",
                                  selected: false).onTapGesture { studio.screen = .acapella }
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                StartGroup(title: "Compose and produce", icon: "sparkles") {
                    HStack(spacing: 14) {
                        StartCard(icon: "pianokeys", title: "Compose a song first",
                                  text: "Build the music before you sing: pick a starting point, shape it, hear every change at once on Booth's own band. Then sing on it, take it to the studio or export it for a producer.",
                                  selected: false).onTapGesture { studio.screen = .compose }
                        StartCard(icon: "doc.text", title: "From a song sheet",
                                  text: "Paste a song sheet from Gemini, ChatGPT or Claude: key, tempo, rhythm, chords per bar, lyric cues. Booth builds the band to match, runs a sound check, and you record.",
                                  selected: mode == "sheet").onTapGesture { mode = "sheet" }
                    }
                    HStack(spacing: 14) {
                        StartCard(icon: "music.quarternote.3", title: "Realtime Orchestra",
                                  text: "You decide what to compose; eleven AI players on this Mac plan it and play it live while you conduct.",
                                  selected: false).onTapGesture { studio.screen = .orchestra }
                        StartCard(icon: "slider.horizontal.3", title: "Break down a track",
                                  text: "Drop in a finished song. Booth takes it apart like a DJ: tempo, key, the parts, the drums and bass. Then it writes a new instrumental with the same shape and feel.",
                                  selected: false).onTapGesture { studio.screen = .breakdown }
                    }
                    HStack(spacing: 14) {
                        StartCard(icon: "film", title: "Score a story or game",
                                  text: "Drop in a script, a book or a level list. Booth reads the feeling of every scene, writes themes for the story and its characters, and scores it all. Export mastered cues, game loops, stems and MIDI.",
                                  selected: false).onTapGesture { studio.screen = .soundtrack }
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }

            if mode == "sheet" { sheetPanel }

            HStack(spacing: 10) {
                if mode == "jam" {
                    Text("Headphones on. The band plays inside Booth, so it can react to you bar by bar.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                } else if mode == "sheet" {
                    Text(plan.map { "Booth will add keys (\($0.keysSound.lowercased())), bass and drums for \($0.totalBars) bars" } ?? "Paste a sheet to see the band")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                } else if mode == "ideas" {
                    Text("Booth reads your tempo, key, range and phrasing, then Ardour plays three productions of the same part of your song.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                } else if mode == "band" {
                    Text("Booth will add").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                    ForEach(["Chords", "Drums", "Bass", "Keys"], id: \.self) { t in
                        Text(t).font(BoothFont.body(13, .medium)).padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(BoothColor.lilacDeep)).foregroundStyle(Color(hex: 0xE4DCFF))
                    }
                    Button(strings ? "Strings ✓" : "+ Strings") { strings.toggle() }
                        .buttonStyle(Pill(fill: strings ? BoothColor.lilacDeep : .clear, height: 30))
                } else {
                    Text("Your audio specialist, mix engineer, producer, composer and master engineer take turns. You preview every choice.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                // While the studio engine starts, Booth's mark says so instead of a button that doesn't answer.
                if case .starting(let what) = engine.status, mode != "jam", studio.busy == nil {
                    BoothLoader(text: what, size: 28)
                }
                Button {
                    if mode == "jam" {
                        studio.screen = .jam
                    } else if mode == "sheet", let plan {
                        studio.startFromSheet(plan, tempo: chosenTempo(plan), title: title, sheetText: sheetText)
                    } else if mode == "ideas" {
                        studio.startIdeas(title: title)
                    } else if mode == "band" {
                        let v = strings && !vibe.lowercased().contains("string") ? vibe + " Add strings." : vibe
                        studio.startSong(title: title, vibe: v, genre: genre, key: key, bpm: bpm)
                    } else {
                        studio.startGuided(title: title, vibe: vibe, genre: genre, source: GuideSource(rawValue: mode) ?? .raw)
                    }
                } label: {
                    Label(mode == "jam" ? "Start jamming" : mode == "sheet" ? "Build the band" : mode == "file" || mode == "ideas" ? "Bring in my vocal" : mode == "overSong" ? "Choose the song" : "Start singing",
                          systemImage: mode == "sheet" ? "sparkles" : "mic.fill")
                }
                .buttonStyle(PrimaryButton())
                .disabled(studio.busy != nil || (!engine.ardourBuildFound && mode != "jam") || (mode == "sheet" && plan == nil))
            }
            if !engine.ardourBuildFound {
                Text("Booth can't find the Ardour build at \(engine.ardourRoot.path). Set its folder in Settings.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.coral)
            }
        }
        .frame(maxWidth: 900, alignment: .leading)
        .onChange(of: vibe) { _, v in
            let l = v.lowercased()
            if let g = Styles.fromWords(l) { genre = g }
            if let m = l.range(of: #"\d{2,3}\s*bpm"#, options: .regularExpression),
               let n = Int(l[m].filter(\.isNumber)) { bpm = n }
        }
    }
}

/// Realtime Orchestra, the start screen's top card: eleven AI players on this Mac, and you conduct.
struct OrchestraHeroCard: View {
    var open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .leading) {
                OrchestraHeroArt().frame(height: 150)
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(text: "New · Realtime Orchestra", color: BoothColor.lilac)
                        Text("Conduct an AI orchestra").font(BoothFont.display(30)).foregroundStyle(BoothColor.paper)
                        Text("Eleven players, one small AI model on this Mac. You decide what to compose; they plan it and play it live while you conduct.")
                            .font(BoothFont.body(14)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Label("Open the orchestra", systemImage: "play.fill")
                        .font(BoothFont.body(15, .semibold)).foregroundStyle(BoothColor.black)
                        .padding(.horizontal, 20).frame(height: 46)
                        .background(Capsule().fill(BoothColor.coral))
                }
                .padding(.horizontal, 26)
            }
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(hover ? BoothColor.lilac : BoothColor.line, lineWidth: hover ? 2 : 1))
            .scaleEffect(hover ? 1.005 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A group of ways to start, under its own heading.
struct StartGroup<Content: View>: View {
    var title: String
    var icon: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(BoothColor.lilac)
                Text(title).font(BoothFont.body(14, .semibold)).foregroundStyle(BoothColor.mist)
            }
            content
        }
    }
}

struct StartCard: View {
    var icon: String
    var title: String
    var text: String
    var selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(selected ? BoothColor.coral : BoothColor.haze)
            Text(title).font(BoothFont.body(16, .semibold))
            Text(text).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 16).fill(selected ? Color(hex: 0x2A1F1C) : BoothColor.stage))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? BoothColor.coral : BoothColor.line, lineWidth: selected ? 2 : 1))
        .opacity(selected ? 1 : 0.7)
    }
}

struct EngineBadge: View {
    @EnvironmentObject var engine: Engine
    var body: some View {
        if case .starting(let what) = engine.status {
            BoothLoader(text: what, size: 22)
        } else {
        HStack(spacing: 8) {
            Circle().fill(engine.status.isReady ? BoothColor.mint : (engine.status == .offline ? BoothColor.haze : BoothColor.coral))
                .frame(width: 8, height: 8)
            Text(engine.status.label).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2)
        }
        }
    }
}

extension StartView {
    func chosenTempo(_ p: SheetPlan) -> TempoOption {
        p.tempos.first { $0.bpm == tempoBPM } ?? p.tempos[0]
    }

    func reparse(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { plan = nil; sheetError = nil; return }
        do {
            let p = try SongSheet.parse(text)
            let wasSuggested = title.isEmpty || title == plan?.suggestedTitle || title == "Midnight in A minor"
            plan = p
            sheetError = nil
            if wasSuggested { title = p.suggestedTitle }
            if !p.tempos.contains(where: { $0.bpm == tempoBPM }) { tempoBPM = p.tempos.first?.bpm }
        } catch {
            plan = nil
            sheetError = error.localizedDescription
        }
    }

    var sheetPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Eyebrow(text: "Your song sheet")
                Spacer()
                Button("Paste") {
                    if let t = NSPasteboard.general.string(forType: .string) { sheetText = t }
                }
                .buttonStyle(Pill(height: 30))
            }
            TextEditor(text: $sheetText)
                .font(BoothFont.mono(12))
                .scrollContentBackground(.hidden)
                .padding(12)
                .frame(height: 200)
                .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line2))
                .onChange(of: sheetText) { _, t in reparse(t) }
            if let e = sheetError {
                Text(e).font(BoothFont.body(13)).foregroundStyle(BoothColor.coral)
            }
            if let p = plan { SheetPreview(plan: p, tempoBPM: $tempoBPM) }
        }
    }
}

/// What Booth understood from the sheet, before it builds anything.
struct SheetPreview: View {
    var plan: SheetPlan
    @Binding var tempoBPM: Int?
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Eyebrow(text: "Booth read", color: BoothColor.lilac)
                    Text("\(plan.key.longName)\(plan.keyGuessed ? " (guessed)" : "") · \(plan.timeSignature) · \(plan.totalBars) bars")
                        .font(BoothFont.mono(13))
                    Spacer()
                }
                HStack(spacing: 8) {
                    ForEach(plan.tempos) { t in
                        Button("\(t.bpm) BPM · \(t.genre.rawValue)") { tempoBPM = t.bpm }
                            .buttonStyle(Pill(fill: tempoBPM == t.bpm ? BoothColor.paper : BoothColor.stage,
                                              text: tempoBPM == t.bpm ? BoothColor.black : BoothColor.paper,
                                              stroke: tempoBPM == t.bpm ? nil : BoothColor.line2, height: 32))
                            .help(t.label)
                    }
                }
                if let g = plan.groove {
                    Text("Drums: \(g.summary)").font(BoothFont.body(13)).foregroundStyle(BoothColor.mist)
                }
                Text("Keys: \(plan.keysSound)").font(BoothFont.body(13)).foregroundStyle(BoothColor.mist)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.sections) { s in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(s.name).font(BoothFont.body(13, .medium)).foregroundStyle(s.isBig ? BoothColor.lilac : BoothColor.paper)
                                .frame(width: 180, alignment: .leading).lineLimit(1)
                            Text("\(s.bars)").font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze).frame(width: 24)
                            Text(plan.chordLine(s)).font(BoothFont.mono(12)).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(SheetPreview.cueText(s)).font(BoothFont.body(11)).foregroundStyle(BoothColor.haze).lineLimit(1)
                        }
                    }
                }
                ForEach(plan.notes, id: \.self) { n in
                    Text("• " + n).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    static func cueText(_ s: Section) -> String {
        guard let c = s.cues else { return "" }
        var parts: [String] = []
        if let b = c.bassFromBar { parts.append("bass from bar \(b)") }
        if c.sparseDrumBars > 0 { parts.append("no hats for \(c.sparseDrumBars) bars") }
        if c.dropOutBeat != nil { parts.append("band stops at the end") }
        if c.sustainEnd { parts.append("held last chord") }
        if !c.lines.isEmpty { parts.append("\(c.lines.count) lyric cue\(c.lines.count == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}
