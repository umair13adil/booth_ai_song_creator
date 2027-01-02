import BoothOrchestra
import SwiftUI

/// Realtime Orchestra: you decide what to compose, an orchestra of small AI players on this Mac plays it, and you conduct.
struct OrchestraView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var model = OrchestraModel()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if model.phase == .brief { BriefPanel(model: model) } else { StagePanel(model: model) }
                    notes
                }
                .padding(.horizontal, 36).padding(.vertical, 26)
                .frame(maxWidth: 1240, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(BoothColor.black)
        .overlay(alignment: .bottom) {
            if let b = model.busy { BoothLoader(text: b).padding(.bottom, 24).transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.2), value: model.busy)
        .onDisappear { model.leave() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: {
                Label("Booth", systemImage: "chevron.left")
            }
            .buttonStyle(Pill(height: 34))
            Image(systemName: "sparkles").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text("Realtime Orchestra").font(BoothFont.display(24))
                Eyebrow(text: model.eyebrow, color: model.phase == .playing ? BoothColor.coral : BoothColor.lilac)
            }
            Spacer()
            if model.phase != .brief {
                Button("New piece") { model.newPiece() }.buttonStyle(Pill(height: 34))
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    @ViewBuilder private var notes: some View {
        if let e = model.error {
            Text(e).font(BoothFont.body(13)).foregroundStyle(BoothColor.coral).onTapGesture { model.error = nil }
        }
        if !model.modelLine.isEmpty && model.phase != .brief {
            Label(model.modelLine, systemImage: "lock.fill").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 1. The brief: the Maestro (you) decides first

private struct BriefPanel: View {
    @ObservedObject var model: OrchestraModel
    private let styleColumns = [GridItem(.adaptive(minimum: 250), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("You're the Maestro.").font(BoothFont.display(36))
                Text("Pick the kind of piece. Eleven AI players on this Mac plan it with you, then play it live while you conduct.")
                    .font(BoothFont.body(15)).foregroundStyle(BoothColor.haze)
            }
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Ready-made briefs")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(OrchestraPreset.all) { p in
                            Button { model.use(p) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(p.name).font(BoothFont.body(15, .semibold)).foregroundStyle(BoothColor.paper)
                                    Text(p.line).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                .frame(width: 200, height: 74, alignment: .topLeading)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 16).fill(model.presetName == p.name ? BoothColor.lilacDeep : BoothColor.stage))
                                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(model.presetName == p.name ? BoothColor.lilac : BoothColor.line, lineWidth: model.presetName == p.name ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Style")
                LazyVGrid(columns: styleColumns, alignment: .leading, spacing: 12) {
                    ForEach(OrchestraStyle.allCases, id: \.self) { s in
                        Button { model.style = s } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(s.title).font(BoothFont.body(14, .semibold)).foregroundStyle(BoothColor.paper)
                                Text(s.blurb).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14).fill(model.style == s ? Color(hex: 0x2A1F1C) : BoothColor.stage))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(model.style == s ? BoothColor.coral : BoothColor.line, lineWidth: model.style == s ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                Menu {
                    ForEach(OrchestraKey.all, id: \.self) { k in Button(k.longName) { model.key = k } }
                } label: { Text("Key: \(model.key.longName)").font(BoothFont.mono(13)) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Capsule().strokeBorder(BoothColor.line2))
                Stepper2(text: "\(model.bpm) BPM", minus: { model.bpm = max(48, model.bpm - 4) }, plus: { model.bpm = min(160, model.bpm + 4) })
                Stepper2(text: model.barsText, minus: { model.bars = max(32, model.bars - 16) }, plus: { model.bars = min(192, model.bars + 16) })
                Spacer()
            }
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "What is it for? (optional)")
                TextField("A storm rolls in, then the hero stands", text: $model.idea)
                    .textFieldStyle(.plain)
                    .font(BoothFont.body(16))
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line2))
            }
            HStack {
                Text("The Maestro plans the sections and the motif. You can change the energy of any section before it plays.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { model.planPiece() } label: { Label("Plan the piece", systemImage: "wand.and.stars") }
                    .buttonStyle(PrimaryButton())
                    .disabled(model.isBusy)
            }
        }
    }
}

private struct Stepper2: View {
    var text: String
    var minus: () -> Void
    var plus: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Button(action: minus) { Image(systemName: "minus") }.buttonStyle(.plain)
            Text(text).font(BoothFont.mono(13)).frame(minWidth: 70)
            Button(action: plus) { Image(systemName: "plus") }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(Capsule().strokeBorder(BoothColor.line2))
    }
}

// MARK: - 2. The plan, the stage and the podium

private struct StagePanel: View {
    @ObservedObject var model: OrchestraModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text(model.sectionText).font(BoothFont.mono(12)).foregroundStyle(BoothColor.mist)
                Text(model.motifText).font(BoothFont.mono(12)).foregroundStyle(BoothColor.lilac)
                Spacer()
                if model.phase == .playing { Text(model.barText).font(BoothFont.mono(12)).foregroundStyle(BoothColor.paper) }
            }
            SectionStrip(model: model)
            hero
            if model.phase == .composing, let m = model.maestroLine { MaestroLine(text: m, detail: "\(model.composeDone) of \(model.composeTotal) phrases written") }
            if model.phase == .playing { Podium(model: model) }
            Stage(model: model)
            if model.canSave { SaveCard(model: model) }
        }
    }

    /// The waveform shows only once the band has played; the play button sits over it, big and round.
    private var hero: some View {
        ZStack {
            if model.showsWave, let band = model.band {
                LiveWaveformView(tap: band.tap, running: model.phase == .playing && !model.paused)
            } else {
                OrchestraHeroArt()
            }
            BigPlayButton(playing: model.phase == .playing && !model.paused,
                          tip: tip,
                          icon: model.phase == .composing ? "stop.fill" : nil,
                          progress: model.phase == .composing ? model.startFraction : nil,
                          action: { model.togglePlay() })
            if model.phase == .composing {
                Text("Writing the first bars · plays when bars 1–\(model.rowsToStart * 4) are ready").font(BoothFont.body(12, .semibold)).foregroundStyle(BoothColor.lilac).offset(y: 72)
            }
            if model.phase == .playing, model.paused {
                Text("Paused").font(BoothFont.body(12, .semibold)).foregroundStyle(BoothColor.haze).offset(y: 62)
            }
        }
        .frame(height: 190)
    }

    private var tip: String {
        switch model.phase {
        case .composing: return "Stop composing"
        case .playing: return model.paused ? "Carry on" : "Pause"
        case .done: return "Play it again"
        default: return "Compose and play"
        }
    }
}

/// What the Maestro is saying to the players.
private struct MaestroLine: View {
    var text: String
    var detail: String?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wand.and.stars").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(BoothFont.body(13, .semibold)).foregroundStyle(BoothColor.paper).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line))
        .animation(.easeInOut(duration: 0.25), value: text)
    }
}

/// Slim sections: the one playing now glows and fills as the band moves through it. Click to jump there.
private struct SectionStrip: View {
    @ObservedObject var model: OrchestraModel

    var body: some View {
        GeometryReader { geo in
            let total = max(1, model.sections.reduce(0) { $0 + $1.section.bars })
            let gap: CGFloat = 6
            let width = geo.size.width - gap * CGFloat(max(0, model.sections.count - 1))
            HStack(spacing: gap) {
                ForEach(model.sections) { s in
                    SectionChip(state: s, planned: model.phase == .planned || model.phase == .done,
                                go: { model.goTo(section: s.index) },
                                up: { model.nudgeSection(s.index, by: 1) }, down: { model.nudgeSection(s.index, by: -1) })
                        .frame(width: max(64, width * CGFloat(s.section.bars) / CGFloat(total)))
                }
            }
        }
        .frame(height: 44)
    }
}

private struct SectionChip: View {
    var state: SectionState
    var planned: Bool
    var go: () -> Void
    var up: () -> Void
    var down: () -> Void
    @State private var hover = false

    var body: some View {
        ZStack(alignment: .leading) {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 10).fill(BoothColor.stage)
                RoundedRectangle(cornerRadius: 10).fill(BoothColor.lilac.opacity(state.isNow ? 0.32 : 0.16))
                    .frame(width: g.size.width * CGFloat(state.isPast ? 1 : state.progress))
            }
            // Energy as a slim line along the foot.
            VStack { Spacer(); Capsule().fill(BoothColor.coral.opacity(0.5 + 0.05 * Double(state.section.energy))).frame(height: 2 + CGFloat(state.section.energy) * 0.35).padding(.horizontal, 8).padding(.bottom, 4) }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.section.name).font(BoothFont.body(12, .semibold)).lineLimit(1)
                    Text("\(state.section.bars) bars · energy \(state.section.energy)").font(BoothFont.mono(10)).foregroundStyle(BoothColor.haze).lineLimit(1)
                }
                Spacer(minLength: 0)
                if planned && hover {
                    Button(action: down) { Image(systemName: "minus") }.buttonStyle(.plain).help("Less energy")
                    Button(action: up) { Image(systemName: "plus") }.buttonStyle(.plain).help("More energy")
                }
            }
            .padding(.horizontal, 10)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(state.isNow ? BoothColor.lilac : BoothColor.line, lineWidth: state.isNow ? 1.5 : 1))
        .shadow(color: BoothColor.lilac.opacity(state.isNow ? 0.45 : 0), radius: state.isNow ? 10 : 0)
        .scaleEffect(state.isNow ? 1.02 : 1)
        .animation(.easeInOut(duration: 0.35), value: state.isNow)
        .contentShape(Rectangle())
        .onTapGesture(perform: go)
        .onHover { hover = $0 }
        .help(planned ? "Energy \(state.section.energy) of 10" : "Jump here")
    }
}

/// While it plays: the energy knob, following the plan or turned by you, and the big moves.
private struct Podium: View {
    @ObservedObject var model: OrchestraModel

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            EnergyKnob(value: model.energy, following: model.followPlan, onChange: { model.energyTurned($0) })
            VStack(alignment: .leading, spacing: 10) {
                if let m = model.maestroLine {
                    Label(m, systemImage: "wand.and.stars").font(BoothFont.body(14, .semibold)).foregroundStyle(BoothColor.paper)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Toggle2(on: model.followPlan) { model.followPlan.toggle() }
                    Text(model.followPlan ? "Energy follows the Maestro's plan" : "You're setting the energy").font(BoothFont.body(13))
                }
                HStack(spacing: 8) {
                    Button { model.nextSection() } label: { Label("Next section", systemImage: "forward.end") }.buttonStyle(Pill(height: 34))
                    Button { model.climax() } label: { Label("Go to the climax", systemImage: "flame") }.buttonStyle(Pill(height: 34))
                    Button { model.hit() } label: { Label("Everyone hit", systemImage: "bolt.fill") }.buttonStyle(Pill(height: 34))
                }
                if let c = model.cueLine { Text(c).font(BoothFont.body(12)).foregroundStyle(BoothColor.lilac) }
                Text(model.agentsText).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze)
                if let s = model.slowLine { Text(s).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line))
    }
}

/// The orchestra: dim while resting, an outline that pulses while its AI writes, a glow with every note it plays.
private struct Stage: View {
    @ObservedObject var model: OrchestraModel
    private let columns = [GridItem(.adaptive(minimum: 208), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(model.players) { p in
                PlayerCard(player: p, lights: model.lights, playing: model.phase == .playing,
                           mute: { model.toggleMute(p.instrument) }, solo: { model.toggleSolo(p.instrument) },
                           cue: { model.give(p.instrument, $0) })
            }
        }
    }
}

private struct PlayerCard: View {
    var player: PlayerState
    let lights: StageLights
    var playing: Bool
    var mute: () -> Void
    var solo: () -> Void
    var cue: (Cue) -> Void

    private var color: Color { OrchestraLook.color(player.instrument) }
    private var dim: Double { player.live && player.resting ? 0.45 : player.muted ? 0.4 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                PlayerLamp(lights: lights, instrument: player.instrument, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(player.title).font(BoothFont.body(13, .semibold)).lineLimit(1)
                        if player.holdsMotif { Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(BoothColor.lilac).help("Holds the motif") }
                    }
                    Text(player.job).font(BoothFont.body(11)).foregroundStyle(BoothColor.haze).lineLimit(1)
                }
                Spacer(minLength: 0)
                Meter(lights: lights, instrument: player.instrument, color: color)
            }
            HStack(spacing: 6) {
                Text(player.stateText).font(BoothFont.mono(10)).foregroundStyle(player.writing ? BoothColor.lilac : BoothColor.haze)
                Spacer()
                Button(action: mute) { Text("M").font(BoothFont.mono(11)) }
                    .buttonStyle(Pill(fill: player.muted ? BoothColor.coral : BoothColor.stage, text: player.muted ? BoothColor.black : BoothColor.paper, height: 22))
                    .help("Mute")
                Button(action: solo) { Text("S").font(BoothFont.mono(11)) }
                    .buttonStyle(Pill(fill: player.soloed ? BoothColor.lilac : BoothColor.stage, text: player.soloed ? BoothColor.black : BoothColor.paper, height: 22))
                    .help("Solo")
            }
            HStack(spacing: 6) {
                ForEach(Cue.allCases, id: \.self) { c in
                    Button { cue(c) } label: {
                        Image(systemName: c.symbol).font(.system(size: 10, weight: .semibold))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(player.activeCue == c ? BoothColor.lilacDeep : BoothColor.stage))
                            .overlay(Circle().strokeBorder(player.activeCue == c ? BoothColor.lilac : BoothColor.line2))
                    }
                    .buttonStyle(.plain)
                    .disabled(!playing)
                    .help(c.tip)
                }
                Spacer(minLength: 0)
                if let t = player.cueText {
                    Text(t).font(BoothFont.body(10, .semibold)).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Capsule().fill((player.cueLanded ? BoothColor.mint : BoothColor.lilac).opacity(0.18)))
                        .foregroundStyle(player.cueLanded ? BoothColor.mint : BoothColor.lilac)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(BoothColor.panel))
        .background(CardGlow(lights: lights, instrument: player.instrument, color: color, on: player.live && !player.resting))
        .overlay(WritingRing(writing: player.writing, color: BoothColor.lilac))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(BoothColor.line))
        .opacity(dim)
        .animation(.easeOut(duration: 0.25), value: player.resting)
    }
}

/// The outline that pulses while a player's AI writes its next phrase.
private struct WritingRing: View {
    var writing: Bool
    var color: Color
    var body: some View {
        if writing {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let pulse = 0.5 + 0.5 * sin(ctx.date.timeIntervalSinceReferenceDate * .pi * 1.6)
                RoundedRectangle(cornerRadius: 16).strokeBorder(color.opacity(0.35 + 0.65 * pulse), lineWidth: 1.5)
            }
        }
    }
}

/// The player's round lamp: it flashes with each note. Only this and the meter watch the lights, 30 times a second.
private struct PlayerLamp: View {
    @ObservedObject var lights: StageLights
    var instrument: Instrument
    var color: Color
    var body: some View {
        let glow = lights.glow[instrument.rawValue]
        ZStack {
            Circle().fill(color.opacity(0.14 + 0.3 * glow)).frame(width: 38, height: 38)
                .shadow(color: color.opacity(0.8 * glow), radius: 12 * glow)
            Image(systemName: OrchestraLook.symbol(instrument)).font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
                .scaleEffect(1 + 0.14 * glow)
        }
    }
}

private struct CardGlow: View {
    @ObservedObject var lights: StageLights
    var instrument: Instrument
    var color: Color
    var on: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 16).fill(color.opacity(on ? 0.03 + 0.09 * lights.glow[instrument.rawValue] : 0))
    }
}

private struct Meter: View {
    @ObservedObject var lights: StageLights
    var instrument: Instrument
    var color: Color
    var body: some View {
        let level = lights.meter[instrument.rawValue]
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<6, id: \.self) { k in
                Capsule().fill(k < level ? color : BoothColor.line2).frame(width: 3, height: 5 + CGFloat(k) * 2.4)
            }
        }
    }
}

// MARK: - 3. Keep it, or make a short

private struct SaveCard: View {
    @ObservedObject var model: OrchestraModel
    @EnvironmentObject var studio: Studio
    private func openExports() { model.leave(); studio.screen = .exports }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: model.phase == .playing ? "Keep what has played so far" : "Keep the performance", color: BoothColor.lilac)
            HStack(spacing: 8) {
                Button { model.save(.wav) } label: { Label("Save WAV", systemImage: "waveform") }.buttonStyle(Pill(height: 36))
                Button { model.save(.m4a) } label: { Label("Save M4A", systemImage: "music.note") }.buttonStyle(Pill(height: 36))
                Button { model.save(.midi) } label: { Label("Save MIDI", systemImage: "pianokeys") }.buttonStyle(Pill(height: 36))
                    .help("A track per player, to open in Logic or GarageBand with your own instruments")
            }
            .disabled(model.isBusy)
            if model.phase == .done && !model.shortChoices.isEmpty {
                Divider().overlay(BoothColor.line)
                Eyebrow(text: "Make a short for Reels, Shorts or TikTok")
                HStack(spacing: 8) {
                    Picker("Section", selection: Binding(get: { model.shortSection ?? -1 }, set: { model.shortSection = $0 })) {
                        ForEach(model.shortChoices) { c in Text(c.label).tag(c.index) }
                    }
                    .labelsHidden().frame(width: 220)
                    Button { model.makeShort(video: true) } label: { Label("Make a video short", systemImage: "film") }.buttonStyle(PrimaryButton())
                    Button { model.makeShort(video: false) } label: { Label("Audio only", systemImage: "music.note") }.buttonStyle(Pill(height: 40))
                }
                .disabled(model.isBusy)
                if model.makingShort { ProgressView(value: model.shortProgress).frame(maxWidth: 320).tint(BoothColor.lilac) }
            }
            if let s = model.savedText {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(BoothColor.mint)
                    Text(s).font(BoothFont.body(13)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open") { model.openSaved() }.buttonStyle(Pill(height: 30))
                    Button("Show in Finder") { model.showSaved() }.buttonStyle(Pill(height: 30))
                    Button("See all exports") { openExports() }.buttonStyle(Pill(height: 30))
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line))
    }
}
