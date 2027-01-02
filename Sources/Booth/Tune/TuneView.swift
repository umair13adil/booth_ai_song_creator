import BoothSound
import BoothTune
import SwiftUI

/// "Tune a vocal": a recording put in tune, from hardly noticeable to robotic, or the voice tuned live in the headphones.
struct TuneView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var model = TuneModel()
    @State private var picking = false
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.isLive { LiveTunePanel(live: model.live) }
                    else if model.take == nil { dropZone }
                    else { TakePanel(model: model) }
                }
                .padding(.horizontal, 36).padding(.vertical, 26)
                .frame(maxWidth: 1240, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(BoothColor.black)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { r in
            if case .success(let url) = r {
                let ok = url.startAccessingSecurityScopedResource()
                model.use(url)
                if ok { url.stopAccessingSecurityScopedResource() }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dragging) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.use(url) } } }
            return true
        }
        .overlay(alignment: .bottom) {
            if let b = model.busy { BoothLoader(text: b).padding(.bottom, 24).transition(.opacity) }
            else if let e = model.error { Toast(text: e, spinning: false).padding(.bottom, 24).onTapGesture { model.error = nil } }
        }
        .animation(.easeInOut(duration: 0.2), value: model.busy)
        .onDisappear { model.leave() }
        .onAppear {
            // A vocal from Extract a vocal.
            if let h = studio.tuneFile { studio.tuneFile = nil; model.use(h.url, name: h.name) }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "tuningfork").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.take != nil && !model.isLive ? model.name : "Tune a vocal").font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: model.isLive ? "Live · tuned as you sing" : "Pitch correction, light to robotic", color: BoothColor.lilac)
            }
            Spacer()
            HStack(spacing: 4) {
                tab("A recording", "waveform", !model.isLive) { model.live.stop(); model.isLive = false }
                tab("Live", "mic.fill", model.isLive) { model.stop(); model.isLive = true }
            }
            .padding(4)
            .background(Capsule().fill(BoothColor.stage))
            if model.take != nil && !model.isLive {
                Button { picking = true } label: { Label("Another vocal", systemImage: "plus") }.buttonStyle(Pill(height: 34))
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    private func tab(_ t: String, _ icon: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(BoothFont.body(13, .semibold))
                .padding(.horizontal, 14).frame(height: 30)
                .background(Capsule().fill(on ? BoothColor.lilacDeep : .clear))
                .overlay(Capsule().strokeBorder(on ? BoothColor.lilac : .clear))
                .foregroundStyle(on ? BoothColor.paper : BoothColor.haze)
        }
        .buttonStyle(.plain)
    }

    private var dropZone: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Put your voice in tune.").font(BoothFont.display(36))
                Text("Drop in any recording of a voice. Booth puts it in tune, from hardly noticeable to the robotic effect. Fix single notes, compare, and save it. Works offline, with no music program or AI.")
                    .font(BoothFont.body(15)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
            Button { picking = true } label: {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.badge.plus").font(.system(size: 40)).foregroundStyle(BoothColor.lilac)
                    Text("Drop a vocal here, or click to pick one").font(BoothFont.body(16, .semibold))
                    Text("MP3, WAV or M4A, up to 15 minutes. A vocal alone works best.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
                .background(RoundedRectangle(cornerRadius: 20).fill(dragging ? BoothColor.lilacDeep : BoothColor.panel))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line2, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.isLive = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "mic.fill").foregroundStyle(BoothColor.coral)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Or sing live through the tuner").font(BoothFont.body(14, .semibold))
                        Text("Hear yourself tuned in your headphones as you sing, in the key you pick.").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(BoothColor.haze)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16).fill(BoothColor.panel))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(BoothColor.line))
            }
            .buttonStyle(.plain)
        }
    }
}

/// A slider with its name and value, over any range.
struct RangeSlider: View {
    var title: String
    var text: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var tint: Color = BoothColor.lilac
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(BoothFont.body(13, .semibold))
                Spacer()
                Text(text).font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
            }
            BoothSlider(value: Binding(get: { (value - range.lowerBound) / (range.upperBound - range.lowerBound) },
                                       set: { value = range.lowerBound + min(max($0, 0), 1) * (range.upperBound - range.lowerBound) }), tint: tint)
                .frame(height: 18)
        }
    }
}

private struct TakePanel: View {
    @ObservedObject var model: TuneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Text(model.facts).font(BoothFont.mono(12)).foregroundStyle(BoothColor.mist)
                Spacer()
                Text(model.inTune).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2)
            }
            if model.notAlone {
                Label("This sounds like more than a voice alone. Tuning works best on a vocal with no music under it.", systemImage: "exclamationmark.triangle")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.coral)
            }
            map
            transport
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 18) { looks; sliders }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 18) { keyCard; notePanel }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            HStack(alignment: .top, spacing: 18) {
                harmonyCard.frame(maxWidth: .infinity, alignment: .topLeading)
                saveCard.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var map: some View {
        VStack(spacing: 8) {
            if let p = model.picture {
                PitchMapView(picture: p, from: model.viewFrom, span: model.viewSpan, position: model.position, selected: model.selected,
                             select: { model.select($0) }, move: { model.move($0, to: $1) }, seek: { model.seek($0) })
                    .frame(height: 320)
            }
            HStack(spacing: 10) {
                Label("Sung", systemImage: "circle.fill").font(BoothFont.body(11)).foregroundStyle(BoothColor.coral)
                Label("Tuned", systemImage: "circle.fill").font(BoothFont.body(11)).foregroundStyle(BoothColor.lilac)
                Text("Click a note to pick it, drag it up or down to move it, click anywhere else to listen from there.")
                    .font(BoothFont.body(11)).foregroundStyle(BoothColor.haze)
                Spacer()
                Button { model.zoom(2) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(Pill(height: 28)).help("Zoom out")
                Button { model.zoom(0.5) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(Pill(height: 28)).help("Zoom in")
            }
            if model.viewMax > 0 {
                BoothSlider(value: Binding(get: { model.viewFrom / max(0.01, model.viewMax) }, set: { model.viewFrom = $0 * model.viewMax }), tint: BoothColor.line2)
                    .frame(height: 14)
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Label(model.playing ? "Stop" : "Listen", systemImage: model.playing ? "stop.fill" : "play.fill")
            }
            .buttonStyle(PrimaryButton())
            .keyboardShortcut(.space, modifiers: [])
            HStack(spacing: 4) {
                compareTab("Tuned", !model.plain) { model.compare(plain: false) }
                compareTab("As you sang it", model.plain) { model.compare(plain: true) }
            }
            .padding(4)
            .background(Capsule().fill(BoothColor.stage))
            Text("\(timeString(model.position)) / \(timeString(model.seconds))").font(BoothFont.mono(12)).foregroundStyle(BoothColor.haze)
            Spacer()
        }
    }

    private func compareTab(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(BoothFont.body(12, .semibold)).padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(on ? BoothColor.lilacDeep : .clear))
                .foregroundStyle(on ? BoothColor.paper : BoothColor.haze)
        }
        .buttonStyle(.plain)
    }

    private var looks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Start from")
            HStack(spacing: 10) {
                ForEach(TuneLook.all) { l in
                    let on = l.matches(model.settings)
                    Button { model.pick(l) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l.name).font(BoothFont.body(14, .semibold)).foregroundStyle(BoothColor.paper)
                            Text(l.about).font(BoothFont.body(11)).foregroundStyle(BoothColor.haze).lineLimit(3).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(on ? BoothColor.lilacDeep : BoothColor.stage))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(on ? BoothColor.lilac : BoothColor.line, lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var sliders: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                RangeSlider(title: "Speed", text: model.speedText, value: $model.speed, range: 0...TuneSettings.maxSpeedMs)
                RangeSlider(title: "Amount", text: String(format: "%.0f%%", model.amount), value: $model.amount, range: 0...100)
                RangeSlider(title: "Vibrato kept", text: String(format: "%.0f%%", model.vibrato), value: $model.vibrato, range: 0...100)
                HStack(spacing: 10) {
                    Toggle2(on: model.strict) { model.strict.toggle() }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Every note to the scale").font(BoothFont.body(13, .semibold))
                        Text("Off, a note you held clearly outside it is taken as meant.").font(BoothFont.body(11)).foregroundStyle(BoothColor.haze)
                    }
                }
                HStack(spacing: 10) {
                    Toggle2(on: model.clean) { model.clean.toggle() }
                    Text("Turn down room noise first").font(BoothFont.body(13, .semibold))
                }
            }
        }
    }

    private var keyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "The notes your voice may land on")
                HStack(spacing: 10) {
                    Menu {
                        ForEach(0..<12, id: \.self) { r in Button(TuneKey.names[r]) { model.setRoot(r) } }
                    } label: { Text("Home note: \(TuneKey.names[model.settings.key.root])").font(BoothFont.mono(13)) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .padding(.horizontal, 12).frame(height: 34).background(Capsule().strokeBorder(BoothColor.line2))
                    Menu {
                        ForEach(VoiceScale.all, id: \.name) { s in Button(s.name) { model.setScale(named: s.name) } }
                    } label: { Text(model.scaleName).font(BoothFont.mono(13)) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .padding(.horizontal, 12).frame(height: 34).background(Capsule().strokeBorder(BoothColor.line2))
                }
                HStack(spacing: 4) {
                    ForEach(0..<12, id: \.self) { n in
                        let on = model.allowed[n]
                        Button { model.toggleNote(n) } label: {
                            Text(TuneKey.names[n]).font(BoothFont.mono(11)).frame(maxWidth: .infinity, minHeight: 30)
                                .background(RoundedRectangle(cornerRadius: 8).fill(on ? BoothColor.lilacDeep : BoothColor.stage))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? BoothColor.lilac : BoothColor.line))
                                .foregroundStyle(on ? BoothColor.paper : BoothColor.haze)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    Text("A =").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                    Button { model.a4 -= 1 } label: { Image(systemName: "minus") }.buttonStyle(.plain)
                    Text(String(format: "%.0f Hz", model.a4)).font(BoothFont.mono(12))
                    Button { model.a4 += 1 } label: { Image(systemName: "plus") }.buttonStyle(.plain)
                    Text("Change it only if your backing track isn't tuned to 440.").font(BoothFont.body(11)).foregroundStyle(BoothColor.haze)
                }
            }
        }
    }

    @ViewBuilder private var notePanel: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "One note")
                if model.note != nil {
                    Text(model.noteText).font(BoothFont.body(13, .semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { model.noteUp() } label: { Label("Up", systemImage: "arrow.up") }.buttonStyle(Pill(height: 30))
                        Button { model.noteDown() } label: { Label("Down", systemImage: "arrow.down") }.buttonStyle(Pill(height: 30))
                        Button { model.noteAsSung() } label: { Text("As I sang it") }.buttonStyle(Pill(height: 30))
                        if model.fix != nil { Button { model.noteReset() } label: { Text("Undo") }.buttonStyle(Pill(height: 30)) }
                    }
                } else {
                    Text("Click a note on the map to move it or leave it as you sang it.").font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                }
                if !model.settings.fixes.isEmpty {
                    Button { model.resetNotes() } label: { Text("Undo every note I changed") }.buttonStyle(Pill(height: 28))
                }
            }
        }
    }

    private var harmonyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Harmonies in your own voice")
                HStack(spacing: 6) {
                    ForEach(HarmonyStyle.allCases, id: \.self) { h in
                        let on = model.settings.harmony == h
                        Button { model.pickHarmony(h) } label: { Text(h.title) }
                            .buttonStyle(Pill(fill: on ? BoothColor.lilacDeep : BoothColor.stage, stroke: on ? BoothColor.lilac : BoothColor.line2, height: 30))
                    }
                }
                if model.settings.harmony != .none {
                    RangeSlider(title: "Harmony level", text: String(format: "%.0f%%", model.harmonyLevel), value: $model.harmonyLevel, range: 0...100)
                }
                Eyebrow(text: "Finish with a sound")
                Menu {
                    Button("None, just tuned") { model.pickFinish(nil) }
                    ForEach(QuickSound.quickPresets, id: \.name) { p in Button(p.name) { model.pickFinish(p.name) } }
                } label: { Text(model.settings.finish ?? "None, just tuned").font(BoothFont.mono(13)) }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 12).frame(height: 34).background(Capsule().strokeBorder(BoothColor.line2))
            }
        }
    }

    private var saveCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Keep it")
                HStack(spacing: 10) {
                    Button { model.save(m4a: false) } label: { Label("Save WAV", systemImage: "square.and.arrow.down") }.buttonStyle(PrimaryButton())
                    Button { model.save(m4a: true) } label: { Text("Save M4A") }.buttonStyle(Pill(height: 44))
                }
                .disabled(model.isBusy)
                Text("Your recording itself is never changed. Settings are kept, so dropping the same file in again carries on here.")
                    .font(BoothFont.body(11)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                if let f = model.saved {
                    HStack {
                        Label("Saved \(f.lastPathComponent)", systemImage: "checkmark.circle.fill").font(BoothFont.body(12)).foregroundStyle(BoothColor.mint)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([f]) } label: { Image(systemName: "folder") }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Where things sit on the pitch map: seconds across, notes up.
struct MapGeometry {
    var width: CGFloat, height: CGFloat
    var low: Int, high: Int
    var from: Double, span: Double
    static let left: CGFloat = 44
    var row: CGFloat { height / CGFloat(high - low + 1) }
    func y(_ midi: Double) -> CGFloat { CGFloat(Double(high) - midi + 0.5) * row }
    func x(_ t: Double) -> CGFloat { Self.left + CGFloat((t - from) / max(0.1, span)) * max(1, width - Self.left) }
    func t(_ px: CGFloat) -> Double { from + Double((px - Self.left) / max(1, width - Self.left)) * span }
}

/// The voice over time. Coral is what was sung, lilac where it goes; every block is one note.
struct PitchMapView: View {
    var picture: PitchPicture
    var from: Double
    var span: Double
    var position: Double
    var selected: Int?
    var select: (SungNote) -> Void
    var move: (SungNote, Int) -> Void
    var seek: (Double) -> Void
    @State private var held: SungNote?
    @State private var heldTo = 0
    @State private var grabbed: CGFloat = 0

    private var range: (low: Int, high: Int) {
        let notes = picture.notes.filter { $0.seconds >= 0.08 }
        guard !notes.isEmpty else { return (53, 67) }
        var low = Int(notes.map { min($0.centre, Double($0.target)) }.min()!.rounded(.down)) - 2
        var high = Int(notes.map { max($0.centre, Double($0.target)) }.max()!.rounded(.up)) + 2
        if high - low < 14 { let more = 14 - (high - low); low -= more / 2; high += more - more / 2 }
        return (low, high)
    }

    private func geometry(_ size: CGSize) -> MapGeometry {
        let r = range
        return MapGeometry(width: size.width, height: size.height, low: r.low, high: r.high, from: from, span: span)
    }

    var body: some View {
        GeometryReader { geo in
            let g = geometry(geo.size)
            Canvas { ctx, size in draw(&ctx, size, g) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in dragged(v, g) }
                    .onEnded { v in ended(v, g) })
        }
    }

    private func hit(_ p: CGPoint, _ g: MapGeometry) -> SungNote? {
        picture.notes.first { n in
            let x0 = g.x(n.start), x1 = max(g.x(n.end), x0 + 6)
            return x0 <= p.x && p.x <= x1 && abs(g.y(Double(n.target)) - p.y) <= max(10, g.row * 0.9)
        }
    }

    private func dragged(_ v: DragGesture.Value, _ g: MapGeometry) {
        if held == nil && v.translation == .zero {
            if let n = hit(v.startLocation, g) { held = n; heldTo = n.target; grabbed = v.startLocation.y; select(n) }
            return
        }
        guard let n = held else { return }
        let steps = Int(((v.location.y - grabbed) / g.row).rounded())
        heldTo = min(max(n.target - steps, g.low), g.high)
    }

    private func ended(_ v: DragGesture.Value, _ g: MapGeometry) {
        if let n = held {
            if heldTo != n.target { move(n, heldTo) }
            held = nil
        } else if v.startLocation.x >= MapGeometry.left {
            seek(min(max(g.t(v.startLocation.x), 0), picture.seconds))
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ g: MapGeometry) {
        let left = MapGeometry.left
        let row = g.row
        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 12), with: .color(BoothColor.stage))
        for n in g.low...g.high {
            let on = picture.allowed[((n % 12) + 12) % 12]
            let yy = g.y(Double(n))
            if on {
                let band = CGRect(x: left, y: yy - row / 2 + 0.5, width: size.width - left, height: max(1, row - 1))
                ctx.fill(Path(band), with: .color(BoothColor.lilac.opacity(0.07)))
            }
            if row >= 11 || on {
                let label = Text(SungNote.name(n)).font(BoothFont.mono(min(max(row * 0.75, 7), 11)))
                    .foregroundColor(on ? BoothColor.mist : BoothColor.haze.opacity(0.5))
                ctx.draw(label, at: CGPoint(x: 8, y: yy), anchor: .leading)
            }
        }
        var inner = ctx
        inner.clip(to: Path(CGRect(x: left, y: 0, width: size.width - left, height: size.height)))
        var sec = from.rounded(.up)
        while sec <= from + span {
            inner.fill(Path(CGRect(x: g.x(sec), y: 0, width: 1, height: size.height)), with: .color(BoothColor.line2.opacity(0.6)))
            sec += 1
        }
        for n in picture.notes where n.end >= from && n.start <= from + span {
            let moving = held?.from == n.from
            let f = picture.fixes[n.from]
            let at: Double = f?.asSung == true && !moving ? n.centre : moving ? Double(heldTo) : Double(n.target)
            let box = CGRect(x: g.x(n.start), y: g.y(at) - row * 0.45, width: max(3, g.x(n.end) - g.x(n.start) - 1), height: row * 0.9)
            let picked = selected == n.from || moving
            let path = Path(roundedRect: box, cornerRadius: 4)
            let alpha: Double = picked ? 0.5 : f != nil ? 0.36 : 0.2
            inner.fill(path, with: .color(BoothColor.lilac.opacity(alpha)))
            if picked { inner.stroke(path, with: .color(BoothColor.paper), lineWidth: 1.5) }
            else if f != nil { inner.stroke(path, with: .color(BoothColor.lilac), lineWidth: 1) }
        }
        inner.stroke(line(picture.sung, g), with: .color(BoothColor.coral.opacity(0.85)), lineWidth: 1.6)
        inner.stroke(line(picture.tuned, g), with: .color(BoothColor.lilac), lineWidth: 2)
        if position >= from && position <= from + span {
            inner.fill(Path(CGRect(x: g.x(position) - 1, y: 0, width: 2, height: size.height)), with: .color(BoothColor.paper))
        }
    }

    private func line(_ pitch: [Float], _ g: MapGeometry) -> Path {
        var path = Path()
        let a = max(0, Int(from / PitchTrack.frameSeconds)), b = min(pitch.count - 1, Int((from + span) / PitchTrack.frameSeconds) + 1)
        guard a <= b else { return path }
        var open = false
        // Long views are thinned to a few thousand points.
        let stepBy = max(1, (b - a) / 3000)
        var i = a
        while i <= b {
            let v = pitch[i]
            if v.isNaN { open = false } else {
                let p = CGPoint(x: g.x(Double(i) * PitchTrack.frameSeconds), y: g.y(Double(v)))
                if open { path.addLine(to: p) } else { path.move(to: p); open = true }
            }
            i += stepBy
        }
        return path
    }
}
