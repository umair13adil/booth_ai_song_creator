import BoothSound
import SwiftUI

/// Compose a song first: six plain steps from a starting point to a finished band, each heard at once.
/// The layout follows the Windows app's composer screen.
struct ComposerView: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var quick: QuickVocalModel
    @StateObject private var model = ComposerModel()
    @State private var title = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Build the music before you sing. Every change plays on Booth's own band, so you hear it straight away. Nothing to install.")
                        .font(BoothFont.body(17)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                    if model.drafts.count > 1 { drafts }
                    startingPoint
                    shape
                    band
                    tune
                    mix
                    finish
                }
                .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 48)
                .frame(maxWidth: 1160, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider().overlay(BoothColor.line)
            playBar
        }
        .background(BoothColor.black)
        .overlay(alignment: .bottom) {
            if let e = model.error { Toast(text: e, spinning: false).padding(.bottom, 70).onTapGesture { model.error = nil } }
        }
        .onAppear { title = model.c.title }
        .onChange(of: model.c.id) { _, _ in title = model.c.title }
        .onDisappear { model.leave() }
    }

    // MARK: - Header and play bar

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "pianokeys").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: model.styleLine, color: BoothColor.lilac)
            }
            Spacer()
            if let b = model.busy { BoothLoader(text: b, size: 30) }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    private var playBar: some View {
        HStack(spacing: 20) {
            Button { model.togglePlay() } label: {
                Label(model.playing && model.playingSection == nil ? "Stop" : "Play the whole song",
                      systemImage: model.playing && model.playingSection == nil ? "stop.fill" : "play.fill")
            }
            .buttonStyle(PrimaryButton(color: BoothColor.lilac))
            .disabled(model.isBusy)
            VStack(alignment: .leading, spacing: 2) {
                if model.playing { Text(model.nowPlaying).font(BoothFont.mono(13)) }
                Text(model.lengthText).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
            }
            Spacer()
            Toggle("Hear the guide tune", isOn: $model.withTune).toggleStyle(.checkbox).disabled(!model.c.guideTune)
        }
        .padding(.horizontal, 28).padding(.vertical, 12)
        .background(BoothColor.panel)
    }

    // MARK: - Steps

    private var drafts: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("Your compositions").font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).padding(.top, 8)
            FlowRow {
                ForEach(model.drafts) { d in
                    chip(d.title.isEmpty ? (d.templateTitle.isEmpty ? "Untitled" : d.templateTitle) : d.title, d.id == model.c.id, height: 32) { model.open(d) }
                }
            }
        }
    }

    private var startingPoint: some View {
        StepCard(number: 1, title: "Pick a starting point", trailing: AnyView(
            Button("New composition") { model.newComposition() }.buttonStyle(Pill(height: 32)).disabled(model.isBusy))) {
            TextField("Name your song (or leave it, Booth names it later)", text: $title)
                .textFieldStyle(.plain).font(BoothFont.body(15))
                .padding(.horizontal, 12).frame(width: 520, height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(BoothColor.stage))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BoothColor.line2))
                .onSubmit { model.setTitle(title) }
                .onChange(of: title) { _, t in if t != model.c.title { model.setTitle(t) } }
            hint("Templates are finished ideas: a style, a key, a tempo, a song shape and the producer's choices. Pick one and change anything.")
            ForEach(ComposerTemplates.families, id: \.family) { f in
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: f.family.title)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 300), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(f.templates) { t in TemplateCard(t: t, selected: t.id == model.c.templateId) { model.pick(t) } }
                    }
                }
                .padding(.bottom, 6)
            }
            hint("Or just change the style. Your key, length and tune stay.")
            StyleChips(picked: model.c.genre) { model.pick($0) }
        }
    }

    private var shape: some View {
        StepCard(number: 2, title: "Shape and length") {
            FlowRow {
                ForEach(ComposerForms.all) { f in chip(f.title, f.id == model.c.form) { model.pickForm(f.id) }.help(f.about) }
            }
            hint(model.c.shape.about)
            CommitSlider(title: "How long", value: model.c.targetSeconds, range: ComposerForms.shortestSeconds...ComposerForms.longestSeconds,
                         text: { "About \(model.clock(($0 / 15).rounded() * 15))" }, low: "1 minute", high: "7 minutes") { model.setLength($0) }
                .frame(maxWidth: 640)
            hint("Booth makes the verses and choruses longer or shorter to fit, and adds a chorus when it needs one. Press a section to hear just that part.")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.arrangement.sections) { s in
                    let row = model.sectionRow(s)
                    HStack(spacing: 0) {
                        Button { model.toggleSection(s) } label: {
                            Image(systemName: model.playingSection == s.startBar ? "stop.fill" : "play.fill").font(.system(size: 10))
                                .frame(width: 32, height: 28)
                                .background(Capsule().fill(model.playingSection == s.startBar ? BoothColor.lilacDeep : BoothColor.stage))
                                .overlay(Capsule().strokeBorder(model.playingSection == s.startBar ? BoothColor.lilac : BoothColor.line2))
                        }
                        .buttonStyle(.plain).help("Play this section").disabled(model.isBusy)
                        Text(s.name).font(BoothFont.body(14, .medium)).lineLimit(1).frame(width: 170, alignment: .leading).padding(.leading, 12)
                        Text(row.bars).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze).frame(width: 70, alignment: .leading)
                        Text(row.start).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze).frame(width: 60, alignment: .leading)
                        Text(row.chords).font(BoothFont.mono(13)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var band: some View {
        StepCard(number: 3, title: "Key, tempo and band") {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Key").font(BoothFont.body(15))
                    Menu {
                        ForEach(MusicalKey.all.sorted { ($0.minor ? 1 : 0, $0.root) < ($1.minor ? 1 : 0, $1.root) }, id: \.self) { k in
                            Button(k.longName) { model.setKey(k) }
                        }
                    } label: { Text(model.c.key.longName).font(BoothFont.mono(13)) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Capsule().strokeBorder(BoothColor.line2))
                    Text("Minor keys sound moodier.").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                }
                CommitSlider(title: "Tempo", value: Double(model.c.bpm), range: 50...180, text: { "\(Int($0.rounded())) BPM" }) { model.setBpm($0) }
                    .frame(maxWidth: 520)
            }
            Text(model.tempoText).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
            label("Groove")
            FlowRow { ForEach(model.grooves) { d in chip(d.rawValue, model.c.groove == nil && d == model.c.drums) { model.pickGroove(d) } } }
            label("Drum kit")
            FlowRow { ForEach(model.kits) { k in chip(k.name, k == model.c.kit) { model.pickKit(k) } } }
            label("Chords")
            FlowRow { ForEach(0..<Progressions.variantCount, id: \.self) { i in chip("Chords \(["A", "B", "C", "D"][min(i, 3)])", i == model.c.chords) { model.pickChords(i) } } }
            Text(model.chordLine).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            label("Producer's touches").padding(.top, 6)
            FlowRow(spacing: 20) {
                check("Lift the chorus", model.c.lift, help: "Brighter chords in the chorus, so it opens up.") { model.set(\.lift, $0) }
                check("Strings in the big parts", model.c.strings) { model.set(\.strings, $0) }
                check("Strings all the way through", model.c.stringsThroughout) { model.set(\.stringsThroughout, $0) }.disabled(!model.c.strings)
                check("Calm held chords", model.c.heldKeys, help: "One long chord a bar instead of the style's rhythm.") { model.set(\.heldKeys, $0) }
                check("Drums wait in the intro", model.c.introBuild, help: "The song opens on chords; drums and bass come in on bar 3.") { model.set(\.introBuild, $0) }
                check("Drop before the chorus", model.c.dropBeforeChorus, help: "The band stops on the last beat before each chorus, so it hits harder.") { model.set(\.dropBeforeChorus, $0) }
                check("End on a held chord", model.c.ending == .hold, help: "Off: the groove plays to the end.") { model.setHoldEnding($0) }
            }
            CommitSlider(title: "Drum fills", value: model.c.fills * 100, range: 0...100, text: { _ in "" }, low: "Steady", high: "Lots of fills") { model.setFills($0 / 100) }
                .frame(maxWidth: 420)
        }
    }

    private var tune: some View {
        StepCard(number: 4, title: "A tune to sing") {
            hint(model.tuneHint)
            HStack(spacing: 20) {
                check("Write a guide tune", model.c.guideTune) { model.set(\.guideTune, $0) }
                Button("Try another tune") { model.anotherTune() }.buttonStyle(Pill(height: 34)).disabled(model.isBusy)
            }
            HStack(spacing: 8) {
                Text("My voice").font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).frame(width: 72, alignment: .leading)
                ForEach(ComposerModel.voices, id: \.title) { v in
                    chip(v.title, v.low == model.c.lowNote && v.high == model.c.highNote, height: 32) { model.pickVoice(low: v.low, high: v.high) }
                }
            }
        }
    }

    private var mix: some View {
        StepCard(number: 5, title: "Mix and polish", trailing: AnyView(
            Button("Reset the mix") { model.resetMix() }.buttonStyle(Pill(height: 32)).disabled(model.isBusy))) {
            HStack(alignment: .top, spacing: 20) {
                ForEach(ComposerPart.allCases) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        check(p.title, !model.c.isMuted(p)) { model.setOn(p, $0) }
                        CommitSlider(title: nil, value: model.c.level(p), range: -30...3, text: { _ in "" }, low: "Quieter", high: "Louder") { model.setLevel(p, $0) }
                            .disabled(model.c.isMuted(p))
                    }
                    .opacity(model.available(p) ? 1 : 0.4)
                    .disabled(!model.available(p))
                }
            }
            HStack(spacing: 8) {
                Text("Mastering").font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).frame(width: 80, alignment: .leading)
                ForEach(["gentle", "loud", "warm"], id: \.self) { m in chip(Mastering.title(m), m == model.c.master, height: 32) { model.pickMaster(m) } }
            }
            hint("Change anything while the song plays: Booth plays it again from where you are. These are Booth's sketch instruments; in the studio Ardour plays the same parts. Mastering is on the files you save.")
        }
    }

    private var finish: some View {
        StepCard(number: 6, title: "When it sounds right") {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.singOnIt(quick: quick, studio: studio) } label: {
                        Label("Sing on it now", systemImage: "mic.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(model.isBusy)
                    hint("Your song becomes the beat in Quick Vocal: record, pick a vocal sound, check the mix and save a WAV or M4A.")
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                #if !APPSTORE
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.toStudio(studio) } label: { Text("Take it to the studio").frame(maxWidth: .infinity) }
                        .buttonStyle(Pill(height: 48)).disabled(model.isBusy || studio.busy != nil)
                    hint("The band you composed goes into Ardour with its instruments, ready to record on.")
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                #endif
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.exportPack() } label: { Text("Export for a producer").frame(maxWidth: .infinity) }
                        .buttonStyle(Pill(height: 48)).disabled(model.isBusy)
                    hint("One ZIP: mastered mixes, a stem for every part, MIDI for every DAW, the chord sheet and a read-me.")
                    if let f = model.exported {
                        Button { model.showExport() } label: { Label(f.lastPathComponent, systemImage: "folder").lineLimit(1) }
                            .buttonStyle(Pill(height: 30))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: - Small parts

    private func chip(_ t: String, _ on: Bool, height: CGFloat = 34, _ action: @escaping () -> Void) -> some View {
        Button(t, action: action)
            .buttonStyle(Pill(fill: on ? BoothColor.paper : BoothColor.stage, text: on ? BoothColor.black : BoothColor.paper,
                              stroke: on ? nil : BoothColor.line2, height: height))
            .disabled(model.isBusy)
    }

    private func check(_ t: String, _ on: Bool, help: String? = nil, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(t, isOn: Binding(get: { on }, set: set)).toggleStyle(.checkbox).font(BoothFont.body(14))
            .help(help ?? "").disabled(model.isBusy)
    }

    private func hint(_ t: String) -> some View {
        Text(t).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ t: String) -> some View { Text(t).font(BoothFont.body(15)) }
}

/// One numbered step of the composer.
private struct StepCard<Content: View>: View {
    var number: Int
    var title: String
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("\(number)").font(BoothFont.mono(14)).foregroundStyle(BoothColor.haze)
                Text(title).font(BoothFont.body(20, .semibold))
                Spacer()
                if let trailing { trailing }
            }
            content
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
    }
}

/// A template card: its name, what it is, its facts and its mood.
private struct TemplateCard: View {
    var t: ComposerTemplate
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(t.title).font(BoothFont.body(16, .semibold)).foregroundStyle(BoothColor.paper).multilineTextAlignment(.leading)
                Text(t.about).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("\(t.genre.title) · \(t.key.name) · \(t.bpm) BPM").font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
                Text(t.mood).font(BoothFont.body(12)).foregroundStyle(BoothColor.lilac)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(selected ? BoothColor.lilacDeep : BoothColor.stage))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? BoothColor.lilac : BoothColor.line, lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// A slider that shows its value while dragged and tells the model once it is let go, so a drag saves once.
private struct CommitSlider: View {
    var title: String?
    var value: Double
    var range: ClosedRange<Double>
    var text: (Double) -> String
    var low: String? = nil
    var high: String? = nil
    var commit: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        let shown = dragging ?? value
        VStack(alignment: .leading, spacing: 4) {
            if title != nil || !text(shown).isEmpty {
                HStack {
                    if let title { Text(title).font(BoothFont.body(15)) }
                    Spacer()
                    Text(text(shown)).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
                }
            }
            BoothSlider(value: Binding(get: { (shown - range.lowerBound) / (range.upperBound - range.lowerBound) },
                                       set: { dragging = range.lowerBound + min(max($0, 0), 1) * (range.upperBound - range.lowerBound) }),
                        onCommit: {
                            if let d = dragging { commit(d) }
                            dragging = nil
                        })
            if low != nil || high != nil {
                HStack {
                    Text(low ?? "").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                    Spacer()
                    Text(high ?? "").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                }
            }
        }
    }
}
