import BoothTune
import SwiftUI

/// The live tuner: pick a sound and a key, press Start, and hear yourself tuned in your headphones as you sing.
struct LiveTunePanel: View {
    @ObservedObject var live: LiveTuneModel
    private let columns = [GridItem(.adaptive(minimum: 200), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 22) {
                Button { live.toggle() } label: {
                    ZStack {
                        Circle().fill(live.running ? BoothColor.coral : BoothColor.lilac).frame(width: 96, height: 96)
                            .shadow(color: (live.running ? BoothColor.coral : BoothColor.lilac).opacity(0.5), radius: 18)
                        Image(systemName: live.running ? "stop.fill" : "mic.fill").font(.system(size: 34, weight: .bold)).foregroundStyle(BoothColor.black)
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])
                .help(live.running ? "Stop" : "Start singing")
                VStack(alignment: .leading, spacing: 8) {
                    Text(live.running ? "You're live" : "Sing through the tuner").font(BoothFont.display(26))
                    HStack(spacing: 18) {
                        note("You sing", live.sungNote, BoothColor.coral)
                        Image(systemName: "arrow.right").foregroundStyle(BoothColor.haze)
                        note("You hear", live.heardNote, BoothColor.lilac)
                        level
                    }
                    if live.running {
                        Text(live.delayText).font(BoothFont.mono(12)).foregroundStyle(BoothColor.mist)
                        Text(live.delayHint).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("Wear headphones: through speakers the mic hears itself and howls.", systemImage: "headphones")
                            .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                    }
                }
                Spacer()
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 20).fill(BoothColor.panel))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(live.running ? BoothColor.coral.opacity(0.6) : BoothColor.line))
            if let e = live.error {
                Text(e).font(BoothFont.body(13)).foregroundStyle(BoothColor.coral).onTapGesture { live.error = nil }
            }
            HStack(alignment: .top, spacing: 18) {
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow(text: "Tuning")
                        RangeSlider(title: "Auto-tune", text: live.tuneText, value: $live.tune, range: 0...100, tint: BoothColor.coral)
                        keyRow
                        if live.needsKey {
                            Text("Pick your song's key: tuned to every note, your voice can land on a wrong one.").font(BoothFont.body(12)).foregroundStyle(BoothColor.coral)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow(text: "Sound")
                        if live.canAmount { RangeSlider(title: "How much of the sound", text: String(format: "%.0f%%", live.amount), value: $live.amount, range: 0...100) }
                        if live.canSpace { RangeSlider(title: "Echo and room", text: String(format: "%.0f%%", live.space), value: $live.space, range: 0...200) }
                        RangeSlider(title: "Headphone level", text: live.volume < 1 ? "Off" : String(format: "%.0f%%", live.volume), value: $live.volume, range: 0...100, tint: BoothColor.mint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            sounds("Voices", LiveSound.voices)
            sounds("Styles", LiveSound.styles)
            takeCard
        }
    }

    private func note(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(BoothFont.body(11)).foregroundStyle(BoothColor.haze)
            Text(value.isEmpty ? "–" : value).font(BoothFont.mono(22)).foregroundStyle(color).frame(minWidth: 52, alignment: .leading)
        }
    }

    private var level: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<10, id: \.self) { k in
                Capsule().fill(Double(k) < live.level * 10 ? (k > 7 ? BoothColor.coral : BoothColor.mint) : BoothColor.line2)
                    .frame(width: 4, height: 8 + CGFloat(k) * 2.2)
            }
        }
        .animation(.linear(duration: 0.05), value: live.level)
    }

    private var keyRow: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(0..<12, id: \.self) { r in Button(TuneKey.names[r]) { live.setRoot(r) } }
            } label: { Text("Key: \(TuneKey.names[live.root])").font(BoothFont.mono(13)) }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 12).frame(height: 34).background(Capsule().strokeBorder(BoothColor.line2))
            Menu {
                ForEach(VoiceScale.all, id: \.name) { s in Button(s.name) { live.setScale(s.name) } }
            } label: { Text(live.scale).font(BoothFont.mono(13)) }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 12).frame(height: 34).background(Capsule().strokeBorder(BoothColor.line2))
        }
    }

    private func sounds(_ title: String, _ list: [LiveSound]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(list) { s in
                    let on = live.settings.sound.name == s.name
                    Button { live.pick(s) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(BoothFont.body(14, .semibold)).foregroundStyle(BoothColor.paper)
                            Text(s.about).font(BoothFont.body(11)).foregroundStyle(BoothColor.haze).lineLimit(2).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(on ? BoothColor.lilacDeep : BoothColor.stage))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(on ? BoothColor.lilac : BoothColor.line, lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var takeCard: some View {
        Card {
            HStack(spacing: 12) {
                Button { live.record() } label: {
                    Label(live.recording ? "Stop recording" : "Record a take", systemImage: live.recording ? "stop.circle.fill" : "record.circle")
                }
                .buttonStyle(Pill(fill: live.recording ? BoothColor.coral : BoothColor.stage, text: live.recording ? BoothColor.black : BoothColor.paper, height: 38))
                if live.recording { Text(live.recordedTime).font(BoothFont.mono(13)).foregroundStyle(BoothColor.coral) }
                if !live.recording, let h = live.heardFile {
                    Button { live.play(h) } label: { Label(live.playing == h ? "Stop" : "As you heard it", systemImage: live.playing == h ? "stop.fill" : "play.fill") }
                        .buttonStyle(Pill(height: 34))
                    Button { live.play(live.sungFile) } label: { Label(live.playing == live.sungFile && live.sungFile != nil ? "Stop" : "As you sang it", systemImage: "play") }
                        .buttonStyle(Pill(height: 34))
                    Button { NSWorkspace.shared.activateFileViewerSelecting([h]) } label: { Image(systemName: "folder") }.buttonStyle(.plain).help("Show in Finder")
                }
                Spacer()
                Text("Takes are saved in Tuned vocals › Live, as you heard them and as you sang them.").font(BoothFont.body(11)).foregroundStyle(BoothColor.haze)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}
