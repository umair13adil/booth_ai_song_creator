import BoothSound
import SwiftUI
import UniformTypeIdentifiers

/// Quick Vocal, top to bottom: your beat, sing, your vocal sound, mix check, save.
struct QuickVocalView: View {
    @EnvironmentObject var quick: QuickVocalModel
    /// Leaves for the rest of Booth. Nil where Quick Vocal is all there is (the App Store version).
    var onLeave: (() -> Void)?
    @State private var picking = false
    @State private var dragging = false
    @State private var renaming: QuickSong?
    @State private var newTitle = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(BoothColor.line)
            ScrollView { main.padding(40).frame(maxWidth: 980, alignment: .leading) }
                .frame(maxWidth: .infinity)
        }
        .background(BoothColor.black)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { quick.useBeat(url) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dragging) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in quick.useBeat(url) } }
            }
            return true
        }
        .overlay(alignment: .bottom) {
            if let b = quick.busy {
                Toast(text: b, spinning: true)
            } else if let e = quick.error {
                Toast(text: e, spinning: false).onTapGesture { quick.error = nil }
            }
        }
        .alert("Rename the song", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Song name", text: $newTitle)
            Button("Rename") { if let s = renaming { quick.rename(s, to: newTitle) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .onDisappear { quick.stop() }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                BoothMark(size: 30)
                Text("Booth Studio").font(BoothFont.display(22))
            }
            .padding(.top, 8)
            Button { quick.open(nil) } label: {
                Label("New song", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(Pill(fill: BoothColor.raised, stroke: nil, height: 44))
            .disabled(!quick.canUse)

            Eyebrow(text: "Your songs")
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if quick.songs.isEmpty {
                        Text("Songs you make show up here.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                    }
                    ForEach(quick.songs) { s in
                        Button { quick.open(s) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(BoothFont.body(14, .medium)).foregroundStyle(BoothColor.paper).lineLimit(1)
                                Text("\(Int(s.bpm.rounded())) BPM · \(s.takes.count) \(s.takes.count == 1 ? "take" : "takes")")
                                    .font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(quick.song?.id == s.id ? BoothColor.lilacDeep : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .disabled(!quick.canUse)
                        .contextMenu {
                            Button("Rename…") { newTitle = s.title; renaming = s }
                            Button("Move to Trash", role: .destructive) { quick.delete(s) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if let onLeave {
                Button { quick.stop(); onLeave() } label: {
                    Label("Booth's studio", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                }
                .buttonStyle(Pill(height: 40))
            }
            Text("Nothing here uses the internet or an AI.").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
        }
        .padding(20)
        .frame(width: 280)
        .background(BoothColor.panel)
    }

    // MARK: - Main

    private var main: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(quick.song?.title ?? "Quick Vocal").font(BoothFont.display(40))
            Text("From a beat to a finished song, on one screen.").font(BoothFont.body(16)).foregroundStyle(BoothColor.haze)
            if quick.song == nil {
                dropZone
            } else {
                beatCard
                singCard
                soundCard.disabled(!quick.canShape).opacity(quick.canShape ? 1 : 0.45)
                mixCard.disabled(!quick.hasTakes || quick.recording).opacity(quick.hasTakes ? 1 : 0.45)
                saveCard.disabled(!quick.canMix).opacity(quick.hasTakes ? 1 : 0.45)
            }
        }
    }

    private var dropZone: some View {
        Button { picking = true } label: {
            VStack(spacing: 10) {
                Image(systemName: "music.note.list").font(.system(size: 34)).foregroundStyle(BoothColor.lilac)
                Text("Drop your beat here").font(BoothFont.display(24))
                Text("or click to choose an MP3, WAV or M4A").font(BoothFont.body(14)).foregroundStyle(BoothColor.haze)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
            .background(RoundedRectangle(cornerRadius: 22).fill(dragging ? BoothColor.lilacDeep : BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line2, style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!quick.canUse)
    }

    // 1. The beat
    private var beatCard: some View {
        Step(number: 1, title: "Your beat") {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(quick.song?.beatName ?? "").font(BoothFont.body(15, .medium)).lineLimit(1)
                    Text(quick.beatLine).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
                }
                Spacer()
                HStack(spacing: 8) {
                    Text("\(Int((quick.song?.bpm ?? 100).rounded())) BPM").font(BoothFont.mono(14))
                    Stepper("", value: Binding(get: { (quick.song?.bpm ?? 100).rounded() }, set: { quick.setBpm($0) }), in: 50...200, step: 1)
                        .labelsHidden()
                }
                Button(quick.hasTakes ? "New song with another beat" : "Use another beat") {
                    if quick.hasTakes { quick.open(nil) }
                    picking = true
                }
                .buttonStyle(Pill())
                .disabled(!quick.canUse)
            }
            Text("Echoes follow this tempo. Correct it if Booth heard it wrong.").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
        }
    }

    // 2. Sing
    private var singCard: some View {
        Step(number: 2, title: "Sing") {
            HStack(spacing: 16) {
                Button { quick.toggleRecord() } label: {
                    Label(quick.recordLabel, systemImage: quick.recording ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(PrimaryButton())
                .disabled(!quick.canRecord && !quick.recording)
                if quick.recording {
                    Text(quick.timeText).font(BoothFont.mono(14))
                    Capsule().fill(BoothColor.line2).frame(width: 120, height: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(BoothColor.coral).frame(width: max(4, 120 * CGFloat(quick.micLevel)), height: 6)
                        }
                }
            }
            Text(quick.recordHint).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
            if let s = quick.song, !s.takes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(s.takes) { t in
                        Button { quick.choose(t) } label: {
                            VStack(spacing: 2) {
                                Text("Take \(t.number)").font(BoothFont.body(13, .medium))
                                Text(timeString(t.seconds)).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 12).fill(s.currentTake?.number == t.number ? BoothColor.lilacDeep : BoothColor.stage))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(s.currentTake?.number == t.number ? BoothColor.lilac : BoothColor.line))
                        }
                        .buttonStyle(.plain)
                        .disabled(!quick.canUse)
                    }
                }
            }
        }
    }

    // 3. The sound
    private var soundCard: some View {
        Step(number: 3, title: "Your vocal sound") {
            let sound = quick.song?.sound ?? QuickSound.quickPresets[0]
            HStack(spacing: 8) {
                ForEach(QuickSound.quickPresets, id: \.name) { p in
                    Button(p.name) { quick.pick(p) }
                        .buttonStyle(Pill(fill: sound.name == p.name ? BoothColor.paper : BoothColor.stage,
                                          text: sound.name == p.name ? BoothColor.black : BoothColor.paper, height: 36))
                }
            }
            VStack(spacing: 10) {
                QuickSlider(title: "Clarity", low: "Soft", high: "Clear", value: sound.tone) { v in quick.shape { $0.tone = v } }
                QuickSlider(title: "Warmth", low: "Thin", high: "Full", value: sound.warmth) { v in quick.shape { $0.warmth = v } }
                QuickSlider(title: "Smoothness", low: "Dynamic", high: "Even", value: sound.smooth) { v in quick.shape { $0.smooth = v } }
                QuickSlider(title: "Echo", low: "Off", high: "Dreamy", value: sound.echo) { v in quick.shape { $0.echo = v } }
                QuickSlider(title: "Space", low: "Dry", high: "Cathedral", value: sound.space) { v in quick.shape { $0.space = v } }
            }
            Toggle("Clean up room noise (hiss, fans, hum)", isOn: Binding(get: { quick.song?.cleanRoom ?? false }, set: { quick.setCleanRoom($0) }))
                .toggleStyle(.checkbox).font(BoothFont.body(13))
            Text("Clean-up learns the noise from the pauses in your take, so leave a second or two of silence.")
                .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
        }
    }

    // 4. Mix check
    private var mixCard: some View {
        Step(number: 4, title: "Mix check") {
            HStack(spacing: 16) {
                Button { quick.togglePlay() } label: {
                    Label(quick.playing ? "Stop" : "Listen to the mix", systemImage: quick.playing ? "stop.fill" : "play.fill")
                }
                .buttonStyle(PrimaryButton(color: BoothColor.lilac))
                .disabled(!quick.canMix && !quick.playing)
                Text(quick.timeText).font(BoothFont.mono(14))
                ProgressView(value: min(1, quick.position / max(1, quick.beatSeconds))).tint(BoothColor.lilac).frame(maxWidth: 220)
            }
            HStack(spacing: 18) {
                HStack(spacing: 8) {
                    Text("Your voice").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                    choice("With sound", on: !quick.plain) { quick.compare(plain: false) }
                    choice("As sung", on: quick.plain) { quick.compare(plain: true) }
                }
                HStack(spacing: 8) {
                    Text("Hear it on").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                    ForEach(Speakers.allCases, id: \.self) { s in
                        choice(s.title, on: quick.speakers == s) { quick.hear(on: s) }
                    }
                }
            }
            Text("With sound and As sung play at the same loudness. Phone, Earbuds and Car are typical curves, only for listening; they never change a saved song.")
                .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
            QuickSlider(title: "Voice against the beat", low: "More beat", high: "More voice",
                        value: ((quick.song?.balanceDb ?? 0) + QuickSong.balanceRange) / (2 * QuickSong.balanceRange),
                        caption: quick.balanceText) { v in quick.setBalance(v * 2 * QuickSong.balanceRange - QuickSong.balanceRange) }
            QuickSlider(title: "Timing", low: "Voice earlier", high: "Voice later",
                        value: (quick.timingMs + 250) / 500, caption: quick.timingText) { v in quick.setTiming((v * 500 - 250).rounded()) }
        }
    }

    // 5. Save
    private var saveCard: some View {
        Step(number: 5, title: "Save your song") {
            Text("Mastered, and as loud as songs on streaming services.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
            HStack(spacing: 10) {
                Button("Save the song (WAV)") { quick.saveWAV() }.buttonStyle(PrimaryButton())
                Button("Save an M4A") { quick.saveM4A() }.buttonStyle(Pill(height: 48))
                Button("Save the stems") { quick.saveStems() }.buttonStyle(Pill(height: 48))
            }
            if let f = quick.exported {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(BoothColor.mint)
                    Text("Saved \(f.lastPathComponent)").font(BoothFont.body(13))
                    Button("Show in Finder") { quick.showExport() }.buttonStyle(Pill(height: 32))
                }
            }
            Text("Stems are the beat, your voice with its sound and your voice as recorded, all starting together, for any music program.")
                .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
        }
    }

    private func choice(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(Pill(fill: on ? BoothColor.lilacDeep : BoothColor.stage, stroke: on ? BoothColor.lilac : BoothColor.line2, height: 32))
    }
}

/// One numbered part of the screen.
private struct Step<Content: View>: View {
    var number: Int
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("\(number)").font(BoothFont.mono(14)).foregroundStyle(BoothColor.black)
                        .frame(width: 28, height: 28).background(Circle().fill(BoothColor.lilac))
                    Text(title).font(BoothFont.display(20))
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A 0...1 control with its two ends named in singer words.
private struct QuickSlider: View {
    var title: String
    var low: String
    var high: String
    var value: Double
    var caption: String?
    var set: (Double) -> Void

    init(title: String, low: String, high: String, value: Double, caption: String? = nil, set: @escaping (Double) -> Void) {
        self.title = title; self.low = low; self.high = high; self.value = value; self.caption = caption; self.set = set
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(BoothFont.body(13, .medium))
                if let caption { Text(caption).font(BoothFont.mono(11)).foregroundStyle(BoothColor.lilac) }
            }
            .frame(width: 170, alignment: .leading)
            Text(low).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).frame(width: 90, alignment: .trailing)
            Slider(value: Binding(get: { min(1, max(0, value)) }, set: { set($0) }), in: 0...1).tint(BoothColor.lilac)
            Text(high).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).frame(width: 90, alignment: .leading)
        }
    }
}
