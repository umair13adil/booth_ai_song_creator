import SwiftUI

/// Break down a track: what Booth heard, the parts on a timeline, a DJ's notes, the layers, and a new instrumental
/// shaped like it. The layout follows the Windows app's breakdown screen.
struct BreakdownView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var model = BreakdownModel()
    @State private var picking = false
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(BoothColor.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = model.error { Text(e).font(BoothFont.body(15)).foregroundStyle(BoothColor.coral).fixedSize(horizontal: false, vertical: true) }
                    if let t = model.track {
                        heard
                        parts(t)
                        HStack(alignment: .top, spacing: 16) {
                            notes.frame(maxWidth: .infinity)
                            layers(t).frame(width: 420)
                        }
                        instrumental
                    } else { dropZone }
                }
                .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 48)
                .frame(maxWidth: 1160, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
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
        .onDisappear { model.leave() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { model.leave(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                .buttonStyle(Pill(height: 34))
            Image(systemName: "slider.horizontal.3").foregroundStyle(BoothColor.lilac)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(BoothFont.display(24)).lineLimit(1)
                Eyebrow(text: "Taken apart like a DJ would", color: BoothColor.lilac)
            }
            Spacer()
            if let b = model.busy { BoothLoader(text: b, size: 30) }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(BoothColor.panel)
    }

    private var dropZone: some View {
        Button { picking = true } label: {
            VStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 38)).foregroundStyle(BoothColor.coral)
                Text("Drop a finished track here").font(BoothFont.body(28, .semibold))
                Text("or click to choose an MP3, WAV or M4A").font(BoothFont.body(16)).foregroundStyle(BoothColor.mist)
                Text("Booth takes it apart like a DJ: tempo, key, the parts and where they hit, the drums and the bass. Then it writes a new instrumental with the same shape and feel. It's for inspiration: Booth never copies the melody, the chords or the sound.")
                    .font(BoothFont.body(14)).foregroundStyle(BoothColor.haze).multilineTextAlignment(.center).frame(maxWidth: 640).padding(.top, 12)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 80).padding(.horizontal, 32)
            .background(RoundedRectangle(cornerRadius: 18).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(dragging ? BoothColor.lilac : BoothColor.line, lineWidth: dragging ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
    }

    private var heard: some View {
        panel {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.facts).font(BoothFont.mono(16))
                    Text(model.styleLine).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                    Text(model.grooveLine).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 10) {
                    Button { model.togglePlayTrack() } label: {
                        let on = model.playing == "track" || model.playing?.hasPrefix("part:") == true
                        Label(on ? "Stop" : "Play the track", systemImage: on ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(Pill(height: 40)).disabled(model.isBusy)
                    Text(model.timeText).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze)
                    Button("Use another track") { picking = true }.buttonStyle(Pill(height: 32)).disabled(model.isBusy)
                }
            }
        }
    }

    private func parts(_ t: TrackProfile) -> some View {
        panel {
            VStack(alignment: .leading, spacing: 14) {
                Text("Wider parts last longer, taller ones are louder. Click a part to hear it.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                GeometryReader { geo in
                    let total = CGFloat(max(1, t.sections.map(\.bars).reduce(0, +)))
                    let gap: CGFloat = 4
                    let usable = geo.size.width - gap * CGFloat(max(0, t.sections.count - 1))
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(t.sections) { s in
                            PartBlock(s: s, width: max(24, usable * CGFloat(s.bars) / total), playing: model.playing == "part:\(s.startBar)") { model.togglePart(s) }
                        }
                    }
                    .frame(width: geo.size.width, height: 112, alignment: .bottomLeading)
                }
                .frame(height: 112)
                Text(model.shape).font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notes: some View {
        panel {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "What a DJ would tell you")
                ForEach(model.notes, id: \.self) { n in
                    HStack(alignment: .top, spacing: 10) {
                        Text("·").foregroundStyle(BoothColor.haze)
                        Text(n).font(BoothFont.body(15)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func layers(_ t: TrackProfile) -> some View {
        panel {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Layers")
                ForEach(0..<3, id: \.self) { i in
                    let share = [t.layers.drums, t.layers.bass, t.layers.music][i]
                    HStack(spacing: 10) {
                        Text(StemSplitter.names[i]).font(BoothFont.body(15)).frame(width: 60, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(BoothColor.line)
                                Capsule().fill(BoothColor.lilac).frame(width: g.size.width * CGFloat(max(0.02, min(1, share))))
                            }
                        }
                        .frame(height: 8)
                        Text("\(Int((share * 100).rounded()))%").font(BoothFont.mono(13)).foregroundStyle(BoothColor.haze).frame(width: 44, alignment: .trailing)
                        Button { model.toggleLayer(i) } label: {
                            Image(systemName: model.playing == StemSplitter.names[i] ? "stop.fill" : "play.fill").font(.system(size: 11))
                        }
                        .buttonStyle(Pill(height: 28)).disabled(model.layerFiles.count <= i)
                        .help("Play this layer on its own")
                    }
                }
                Button("Split into drums, bass and music") { model.splitLayers() }
                    .buttonStyle(Pill(height: 34)).disabled(model.isBusy || !model.layerFiles.isEmpty)
                if !model.layerFiles.isEmpty { Button("Show the files") { model.showLayers() }.buttonStyle(Pill(height: 32)) }
                Text("Rough splits made on your Mac, to loop and learn from, the way a DJ would. They aren't studio stems, and they never go into a song Booth makes. The voice stays with the music.")
                    .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var instrumental: some View {
        panel {
            VStack(alignment: .leading, spacing: 16) {
                Text("Booth's band writes a new song with no vocals, shaped like this track. It borrows the measurements, not the music.")
                    .font(BoothFont.body(15)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    ForEach(InspirationDistance.allCases, id: \.self) { d in
                        Button { model.distance = d } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.title).font(BoothFont.body(16, .semibold)).foregroundStyle(BoothColor.paper)
                                Text(d.about).font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 14).fill(model.distance == d ? BoothColor.lilacDeep : BoothColor.stage))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(model.distance == d ? BoothColor.lilac : BoothColor.line, lineWidth: model.distance == d ? 2 : 1))
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Eyebrow(text: "Style")
                HStack(spacing: 8) {
                    chip(model.pickLabel, model.genre == nil) { model.genre = nil }
                    StyleChips(picked: model.genre ?? model.track?.bestStyle?.genre ?? .pop, height: 32) { model.genre = $0 }
                        .opacity(model.genre == nil ? 0.75 : 1)
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Length")
                        HStack(spacing: 8) { ForEach(InspirationLength.allCases, id: \.self) { l in chip(l.title, model.length == l) { model.length = l } } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Name")
                        TextField("Leave empty and Booth names it", text: $model.newTitle)
                            .textFieldStyle(.plain).font(BoothFont.body(15))
                            .padding(.horizontal, 12).frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10).fill(BoothColor.stage))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BoothColor.line2))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .top, spacing: 16) {
                    list("From the track", model.taken)
                    list("Booth's own", model.own)
                }
                HStack(spacing: 16) {
                    #if !APPSTORE
                    Button("Write my instrumental") { model.makeInstrumental(studio) }
                        .buttonStyle(PrimaryButton()).disabled(model.isBusy || studio.busy != nil)
                    Text("Booth's band plays it through Ardour. The track itself stays out of your song.")
                        .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                    #endif
                }
            }
        }
    }

    private func list(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(text: title)
            ForEach(lines, id: \.self) { l in Text(l).font(BoothFont.body(13)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.stage))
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

/// One part of the track on the timeline, as wide as it is long and as tall as it is loud.
private struct PartBlock: View {
    var s: TrackSection
    var width: CGFloat
    var playing: Bool
    var action: () -> Void

    var color: Color {
        switch s.part {
        case .chorus, .drop: return BoothColor.coral
        case .build: return Color(hex: 0xE8C27A)
        case .breakdown, .bridge: return BoothColor.mint
        case .verse: return BoothColor.lilac
        default: return BoothColor.haze
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text(s.name).font(BoothFont.body(13, .semibold)).lineLimit(1)
                Text("\(s.bars) bars").font(BoothFont.body(11)).lineLimit(1)
            }
            .foregroundStyle(BoothColor.black)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(width: width, height: 36 + 64 * CGFloat(s.energy), alignment: .bottomLeading)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(playing ? 1 : 0.85)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(playing ? BoothColor.paper : .clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("\(s.name) · bar \(s.startBar) · \(TrackNotes.time(s.startSeconds)) · \(s.bars) bars\n\(s.part.about)")
    }
}
