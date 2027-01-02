import SwiftUI
import UniformTypeIdentifiers

/// Score a story or game: drop in the writing, see what Booth read, the feeling from start to end, every cue with its
/// own play button, and export the whole soundtrack kit. The layout follows the Windows app's soundtrack screen.
struct SoundtrackView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var model = SoundtrackModel()
    @State private var picking = false
    @State private var dragging = false

    private static let types: [UTType] = StoryReader.extensions.compactMap { UTType(filenameExtension: $0) } + [.plainText, .pdf]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = model.error { Text(e).font(BoothFont.body(15)).foregroundStyle(BoothColor.coral).fixedSize(horizontal: false, vertical: true) }
                    if let s = model.score {
                        read(s)
                        mapCard
                        cues(s)
                        kit
                    } else {
                        dropZone
                        paste
                        if !model.drafts.isEmpty { drafts }
                    }
                }
                .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 48)
                .frame(maxWidth: 1160, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(BoothColor.black)
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.types) { r in
            if case .success(let url) = r { model.use(url) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dragging) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.use(url) } } }
            return true
        }
        .onDisappear { model.leave() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "film").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: "A soundtrack from your writing", color: BoothColor.lilac)
            }
            Spacer()
            if let b = model.busy {
                BoothLoader(text: b, size: 30)
                if model.busy?.hasPrefix("Soundtrack kit") == true || model.busy == "Making the soundtrack kit" {
                    ProgressView(value: model.progress).frame(width: 120)
                    Button("Stop") { model.cancelWork() }.buttonStyle(Pill(height: 30))
                }
            }
            if model.score != nil {
                Button("New score") { model.newScore() }.buttonStyle(Pill(height: 32)).disabled(model.isBusy)
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    // MARK: - Before a score

    private var dropZone: some View {
        Button { picking = true } label: {
            VStack(spacing: 12) {
                Image(systemName: "book.pages").font(.system(size: 38)).foregroundStyle(BoothColor.coral)
                Text("Drop your story here").font(BoothFont.body(28, .semibold))
                Text("or click to choose a script, book, story, game design document or level list").font(BoothFont.body(16)).foregroundStyle(BoothColor.mist)
                Text("PDF · EPUB · Word · Excel · CSV · JSON · Fountain · Final Draft · text · Markdown").font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze)
                Text("Booth reads the feeling of every scene, chapter or level, writes a theme for the story and one for each main character, and scores it all on its own band. You get the whole soundtrack as a production kit: mastered cues, game loops, stems, MIDI and a cue sheet. Everything happens on this Mac.")
                    .font(BoothFont.body(14)).foregroundStyle(BoothColor.haze).multilineTextAlignment(.center).frame(maxWidth: 680).padding(.top, 12)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 64).padding(.horizontal, 32)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line, lineWidth: dragging ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
    }

    private var paste: some View {
        panel {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Or paste the text")
                ZStack(alignment: .topLeading) {
                    if model.pasted.isEmpty {
                        Text("Paste a scene, a chapter, a story or a list of levels. Headings like INT. KITCHEN - NIGHT, Chapter 3 or Level 2: Ice Caves split it into cues.")
                            .font(BoothFont.body(14)).foregroundStyle(BoothColor.haze).padding(.horizontal, 14).padding(.vertical, 12)
                    }
                    TextEditor(text: $model.pasted)
                        .font(BoothFont.body(14)).scrollContentBackground(.hidden)
                        .padding(8)
                }
                .frame(height: 160)
                .background(RoundedRectangle(cornerRadius: 12).fill(BoothColor.stage))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BoothColor.line2))
                Button("Score this text") { model.usePasted() }
                    .buttonStyle(PrimaryButton())
                    .disabled(model.isBusy || model.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var drafts: some View {
        panel {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Your scores")
                FlowRow(spacing: 8) {
                    ForEach(model.drafts) { d in
                        Button(d.title.isEmpty ? "Untitled score" : d.title) { model.openDraft(d) }.buttonStyle(Pill(height: 32))
                    }
                }
            }
        }
    }

    // MARK: - 1. What Booth read

    private func read(_ s: Soundtrack) -> some View {
        StepCard(number: 1, title: "What Booth read",
                 trailing: AnyView(Button("Use another story") { picking = true }.buttonStyle(Pill(height: 32)).disabled(model.isBusy))) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.readLine).font(BoothFont.mono(14)).foregroundStyle(BoothColor.paper).fixedSize(horizontal: false, vertical: true)
                    if !model.feelLine.isEmpty { Text(model.feelLine).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true) }
                    if !model.castLine.isEmpty { Text(model.castLine).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist) }
                    ForEach(model.themeLines, id: \.self) { t in
                        Text("· " + t).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                    }
                }
                let live = model.story != nil
                Eyebrow(text: "It's for")
                HStack(spacing: 10) {
                    ForEach(StoryMedium.allCases) { m in
                        choice(m.title, m.about, on: model.medium == m) { model.pick(medium: m) }.disabled(!live || model.isBusy)
                    }
                }
                Eyebrow(text: "Sound")
                FlowRow(spacing: 8) {
                    ForEach(ScorePalette.allCases) { p in
                        chip(p.title, model.palette == p) { model.pick(palette: p) }.help(p.about).disabled(!live || model.isBusy)
                    }
                }
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Cue length")
                        HStack(spacing: 8) {
                            ForEach(CueLength.allCases) { l in chip(l.title, model.length == l) { model.pick(length: l) }.disabled(!live || model.isBusy) }
                        }
                        if model.medium == .game {
                            Toggle("An explore and an intense layer for every level", isOn: Binding(get: { model.layers }, set: { model.setLayers($0) }))
                                .toggleStyle(.checkbox).font(BoothFont.body(14)).disabled(!live || model.isBusy)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Name")
                        HStack(spacing: 8) {
                            TextField("The story's own title", text: $model.scoreTitle)
                                .textFieldStyle(.plain).font(BoothFont.body(15))
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 10).fill(BoothColor.stage))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BoothColor.line2))
                                .onSubmit { model.plan() }
                            Button("Rename") { model.plan() }.buttonStyle(Pill(height: 34)).disabled(model.isBusy)
                        }
                    }
                    .frame(maxWidth: 420)
                }
                if !live {
                    Text("This score was opened from your list, so it keeps its cues. Drop the story in again to change what it's for, its sound or its length.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 2. The feeling, start to end

    private var mapCard: some View {
        StepCard(number: 2, title: "The feeling, start to end") {
            VStack(alignment: .leading, spacing: 10) {
                Text("One block per cue, as wide as it is long. Green is calm, gold is joy, pink is love, blue is sadness, lilac is mystery, grey is tension and darkness, coral is action and epic.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                GeometryReader { geo in
                    let blocks = model.map
                    let gap: CGFloat = 3
                    let usable = geo.size.width - gap * CGFloat(max(0, blocks.count - 1))
                    HStack(spacing: gap) {
                        ForEach(blocks) { b in
                            RoundedRectangle(cornerRadius: 5).fill(SoundtrackModel.color(b.cue.mood))
                                .frame(width: max(6, usable * CGFloat(b.share)), height: 44)
                                .overlay(alignment: .bottomLeading) {
                                    Text(b.cue.number).font(BoothFont.mono(10)).foregroundStyle(BoothColor.black).padding(4).lineLimit(1)
                                }
                                .help("\(b.cue.number) \(b.cue.fullTitle)\n\(b.cue.mood.title) · \(SoundtrackKit.time(b.cue.seconds))")
                        }
                    }
                }
                .frame(height: 44)
            }
        }
    }

    // MARK: - 3. The cues

    private func cues(_ s: Soundtrack) -> some View {
        StepCard(number: 3, title: "The cues") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Listen to any cue on Booth's band. Change its feeling if it's wrong for the scene, or open it in the composer to change anything and take it to Ardour.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                ForEach(s.cues) { c in row(c) }
            }
        }
    }

    private func row(_ c: ScoreCue) -> some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 3).fill(SoundtrackModel.color(c.mood)).frame(width: 6)
            Button { model.togglePlay(c) } label: {
                Image(systemName: model.playing == c.id ? "stop.fill" : "play.fill").font(.system(size: 13))
            }
            .buttonStyle(Pill(height: 34)).disabled(model.isBusy)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(c.number).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze)
                    Text(c.fullTitle).font(BoothFont.body(16, .semibold)).lineLimit(1)
                }
                Text(c.scene).font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).lineLimit(1)
                Text(model.facts(c)).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze).lineLimit(2)
                Text(c.why.joined(separator: " ")).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                Menu {
                    ForEach(Mood.allCases) { m in
                        Button { model.changeMood(c, to: m) } label: { if m == c.mood { Label(m.title, systemImage: "checkmark") } else { Text(m.title) } }
                    }
                } label: { Text(c.mood.title).font(BoothFont.body(14)) }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(model.isBusy || c.layer == .intense)
                .help(c.layer == .intense ? "The intense layer follows its explore layer, so the two still line up." : "Change this cue's feeling")
                Button("Open in composer") { model.compose(c, studio) }.buttonStyle(Pill(height: 30)).disabled(model.isBusy)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
        .padding(.leading, c.layer == .intense ? 28 : 0)
    }

    // MARK: - 4. The kit

    private var kit: some View {
        StepCard(number: 4, title: "Export the soundtrack kit") {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.exportHint).font(BoothFont.body(14)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                Toggle(model.stemsLabel, isOn: $model.withStems).toggleStyle(.checkbox).font(BoothFont.body(14)).disabled(model.isBusy)
                HStack(spacing: 12) {
                    Button("Export the soundtrack kit") { model.export() }.buttonStyle(PrimaryButton()).disabled(model.isBusy)
                    if let f = model.exported {
                        Button("Show the kit") { model.showExport() }.buttonStyle(Pill(height: 34))
                        Text(f.lastPathComponent).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze).lineLimit(1)
                    }
                }
                Text("Booth writes every note from your text and uses no recordings of other music. The audio plays on Booth's built-in instruments; the MIDI and stems are there so you or a composer can put your own instruments or sample libraries on it for the final mix.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Pieces

    private func choice(_ title: String, _ about: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(BoothFont.body(15, .semibold)).foregroundStyle(BoothColor.paper)
                Text(about).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(on ? BoothColor.lilacDeep : BoothColor.stage))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? BoothColor.lilac : BoothColor.line, lineWidth: on ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(t, action: action)
            .buttonStyle(Pill(fill: on ? BoothColor.paper : BoothColor.stage, text: on ? BoothColor.black : BoothColor.paper,
                              stroke: on ? nil : BoothColor.line2, height: 32))
    }

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
    }
}
