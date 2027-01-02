import SwiftUI

/// Extract a vocal: drop in a finished song, say yes to the one download the first time, then listen to the vocal, the
/// music and the song, and save them. The layout follows the Windows app's acapella screen.
struct AcapellaView: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject private var model = AcapellaModel.shared
    @State private var picking = false
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = model.error {
                        Text(e).font(BoothFont.body(15)).foregroundStyle(BoothColor.coral).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.asksSong { dropZone }
                    if model.asksDownload { downloadCard }
                    if model.isBusy { working }
                    if model.hasSplit { result }
                }
                .padding(.horizontal, 40).padding(.top, 24).padding(.bottom, 40)
                .frame(maxWidth: 1160, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            if model.hasSplit { bottomBar }
        }
        .background(BoothColor.black)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { r in
            if case .success(let url) = r { model.use(url) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dragging) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.use(url) } } }
            return true
        }
        .onAppear { if !model.isBusy { model.error = nil } }
        .onDisappear { model.leave() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "person.wave.2").foregroundStyle(BoothColor.coral)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: "The singing on its own, from a finished song", color: BoothColor.lilac)
            }
            Spacer()
            if model.hasSplit { Button("Another song") { picking = true }.buttonStyle(Pill(height: 34)) }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    private var dropZone: some View {
        Button { picking = true } label: {
            VStack(spacing: 12) {
                Image(systemName: "waveform.and.mic").font(.system(size: 38)).foregroundStyle(BoothColor.coral)
                Text("Drop a finished song here").font(BoothFont.body(28, .semibold))
                Text("or click to choose an MP3, WAV or M4A").font(BoothFont.body(16)).foregroundStyle(BoothColor.mist)
                Text("Booth takes the singing out and gives you the vocal and the music as separate files. Backing singers and the echo on the voice come along with it. Your file isn't changed. Use songs that are yours, or that you may use.")
                    .font(BoothFont.body(14)).foregroundStyle(BoothColor.haze).multilineTextAlignment(.center).frame(maxWidth: 640).padding(.top, 12)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 80).padding(.horizontal, 32)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line, lineWidth: dragging ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    /// The first time: ask before a big download.
    private var downloadCard: some View {
        VStack(spacing: 16) {
            Text("One download first").font(BoothFont.body(24, .semibold))
            Text(model.downloadText).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Not now") { model.notNow() }.buttonStyle(Pill(height: 48))
                Button("Download and start") { model.download() }.buttonStyle(PrimaryButton())
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56).padding(.horizontal, 32)
        .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                BoothLoader(text: model.busy ?? "", size: 44)
                Spacer()
                Text(model.percentText).font(BoothFont.mono(18))
            }
            if model.percent >= 0 {
                ProgressView(value: min(100, model.percent), total: 100).tint(BoothColor.lilac)
            } else {
                ProgressView().progressViewStyle(.linear).tint(BoothColor.lilac)
            }
            if let d = model.busyDetail { Text(d).font(BoothFont.body(14)).foregroundStyle(BoothColor.mist) }
            Text("This takes a few minutes for a whole song. You can go back to your songs meanwhile: Booth carries on.")
                .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            Button("Cancel") { model.cancel() }.buttonStyle(Pill(height: 34))
        }
        .frame(width: 520)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56).padding(.horizontal, 32)
        .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.noVoice {
                Text("Booth heard no singing in this song, so there's hardly anything in the vocal.")
                    .font(BoothFont.body(14)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.panel))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.coral, lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(model.facts).font(BoothFont.mono(15))
                    Spacer()
                    key(BoothColor.coral, "Vocal")
                    key(BoothColor.haze, "Whole song")
                }
                VoiceWave(picture: model.picture, position: model.position) { model.seek($0) }
                    .frame(height: 200)
                    .accessibilityLabel("The vocal inside the song. Click to listen from there.")
                HStack(spacing: 12) {
                    Text("Listen to").font(BoothFont.body(14)).foregroundStyle(BoothColor.haze)
                    HStack(spacing: 2) {
                        ForEach(SongPart.allCases, id: \.self) { p in
                            let on = model.hearing == p
                            Button(p.rawValue) { model.pick(p) }
                                .buttonStyle(Pill(fill: on ? BoothColor.paper : .clear, text: on ? BoothColor.black : BoothColor.paper, stroke: nil, height: 36))
                        }
                    }
                    .padding(4)
                    .background(Capsule().fill(BoothColor.stage))
                    .overlay(Capsule().strokeBorder(BoothColor.line, lineWidth: 1))
                }
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line, lineWidth: 1))

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Carry on with this vocal").font(BoothFont.body(17, .semibold))
                    Text("Put it in tune, or start a new song with it.").font(BoothFont.body(14)).foregroundStyle(BoothColor.haze)
                }
                Spacer()
                Button("Tune it") { model.tune(studio) }.buttonStyle(Pill(height: 48))
                Button("Build a song around it") { model.build(studio) }.buttonStyle(Pill(height: 48))
                    .disabled(!studio.engine.status.isReady || studio.busy != nil)
                    .help(studio.engine.status.isReady ? "Starts a new song with this vocal in it." : "The studio isn't ready: \(studio.engine.status.label).")
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line, lineWidth: 1))
        }
    }

    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 16, height: 3)
            Text(t).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
        }
    }

    /// Listening and saving stay in view.
    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Label(model.playing ? "Stop" : "Listen", systemImage: model.playing ? "stop.fill" : "play.fill")
            }
            .buttonStyle(Pill(height: 48))
            .keyboardShortcut(.space, modifiers: [])
            Text(model.timeText).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze)
            Spacer()
            if let f = model.saved {
                Button { model.showSaved() } label: {
                    Label("Saved \(f.lastPathComponent)", systemImage: "checkmark").foregroundStyle(BoothColor.mint).lineLimit(1)
                }
                .buttonStyle(.plain).frame(maxWidth: 300).help("Show it in Finder")
            }
            Button("Save the music") { model.saveMusic() }.buttonStyle(Pill(height: 48)).help("The song without the vocal, as a WAV")
            Button("Save M4A") { model.saveM4a() }.buttonStyle(Pill(height: 48)).help("The vocal as an M4A")
            Button("Save acapella") { model.saveVocal() }.buttonStyle(PrimaryButton()).help("The vocal as a 24-bit WAV")
        }
        .padding(.horizontal, 40).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(BoothColor.panel)
        .overlay(alignment: .top) { Divider().overlay(BoothColor.line) }
    }
}

/// The whole song as a wave, with the voice that was in it in coral. Click to listen from there.
struct VoiceWave: View {
    var picture: WavePicture?
    var position: Double
    var seek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in
                guard let p = picture, !p.song.isEmpty else { return }
                let step: CGFloat = 4, bar: CGFloat = 2.5, middle = size.height / 2
                var x: CGFloat = 0
                while x + bar <= size.width {
                    let from = Int(x / size.width * CGFloat(p.song.count))
                    let to = min(p.song.count, max(from + 1, Int((x + step) / size.width * CGFloat(p.song.count))))
                    for (of, color) in [(p.song, BoothColor.haze.opacity(0.35)), (p.voice, BoothColor.coral)] {
                        var top: Float = 0
                        for i in from..<to { top = max(top, of[i]) }
                        let h = max(1, CGFloat(top) * (size.height - 8))
                        ctx.fill(Path(roundedRect: CGRect(x: x, y: middle - h / 2, width: bar, height: h), cornerRadius: 1.2), with: .color(color))
                    }
                    x += step
                }
                if p.seconds > 0 {
                    let px = CGFloat(position / p.seconds) * size.width
                    ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(BoothColor.paper))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                guard let p = picture, g.size.width > 0 else { return }
                seek(max(0, min(1, v.location.x / g.size.width)) * p.seconds)
            })
        }
    }
}
