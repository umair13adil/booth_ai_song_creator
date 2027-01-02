import BoothOrchestra
import SwiftUI

/// Booth asks for a moment: its mark, alive, with what it's doing. The sound-wave bars breathe and the tally light
/// pulses, so a wait reads as Booth working, not as a button that doesn't work.
struct BoothLoader: View {
    var text: String
    var size: CGFloat = 44

    var body: some View {
        HStack(spacing: 14) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.28).fill(BoothColor.stage)
                    RoundedRectangle(cornerRadius: size * 0.28)
                        .strokeBorder(AngularGradient(colors: [BoothColor.lilac.opacity(0.9), BoothColor.line2, BoothColor.coral.opacity(0.7), BoothColor.line2, BoothColor.lilac.opacity(0.9)],
                                                      center: .center, angle: .degrees(t * 120)), lineWidth: max(1.5, size * 0.05))
                    HStack(spacing: size * 0.07) {
                        ForEach(0..<3, id: \.self) { k in
                            let h = 0.28 + 0.34 * (0.5 + 0.5 * sin(t * 5.2 + Double(k) * 1.3))
                            Capsule().fill(BoothColor.lilac).frame(width: size * 0.08, height: size * h)
                        }
                    }
                    .offset(x: -size * 0.1)
                    Circle().fill(BoothColor.coral)
                        .frame(width: size * 0.22, height: size * 0.22)
                        .scaleEffect(0.85 + 0.25 * (0.5 + 0.5 * sin(t * 3.1)))
                        .shadow(color: BoothColor.coral.opacity(0.7), radius: size * 0.12)
                        .offset(x: size * 0.23, y: -size * 0.23)
                }
                .frame(width: size, height: size)
            }
            Text(text + "…").font(BoothFont.body(14, .medium)).foregroundStyle(BoothColor.lilac)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Capsule().fill(BoothColor.panel))
        .overlay(Capsule().strokeBorder(BoothColor.line2))
    }
}

/// The energy knob: turn it with a drag (up or right to raise), the scroll wheel or the arrow keys.
/// The arc lights from cool to hot as the band gets louder.
struct EnergyKnob: View {
    var value: Double                  // 0...10
    var following: Bool
    var onChange: (Double) -> Void
    var size: CGFloat = 110
    @State private var dragStart: Double?
    @FocusState private var focused: Bool

    private let sweep = 270.0
    private var fraction: Double { min(max(value / 10, 0), 1) }

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [BoothColor.raised, BoothColor.panel], center: .center, startRadius: 0, endRadius: size / 2))
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
            Circle().trim(from: 0, to: sweep / 360)
                .stroke(BoothColor.line2, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(135))
                .padding(8)
            Circle().trim(from: 0, to: sweep / 360 * fraction)
                .stroke(AngularGradient(colors: [BoothColor.blue, BoothColor.lilac, BoothColor.coral], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(sweep)),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(135))
                .padding(8)
                .shadow(color: BoothColor.coral.opacity(0.25 + 0.5 * fraction), radius: 8)
            // The pointer.
            Capsule().fill(BoothColor.paper)
                .frame(width: 4, height: size * 0.16)
                .offset(y: -size * 0.24)
                .rotationEffect(.degrees(-135 + sweep * fraction))
            VStack(spacing: 0) {
                Text("\(Int(value.rounded()))").font(BoothFont.display(size * 0.26))
                Text(following ? "PLAN" : "ENERGY").font(BoothFont.body(9, .semibold)).tracking(1.2).foregroundStyle(BoothColor.haze)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .focusable()
        .focused($focused)
        .onKeyPress(.upArrow) { onChange(min(10, value.rounded() + 1)); return .handled }
        .onKeyPress(.rightArrow) { onChange(min(10, value.rounded() + 1)); return .handled }
        .onKeyPress(.downArrow) { onChange(max(0, value.rounded() - 1)); return .handled }
        .onKeyPress(.leftArrow) { onChange(max(0, value.rounded() - 1)); return .handled }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if dragStart == nil { dragStart = value; focused = true }
                let delta = (-g.translation.height + g.translation.width * 0.5) / max(80, size) * 10
                let v = min(max(((dragStart ?? value) + delta).rounded(), 0), 10)
                if v != value.rounded() { onChange(v) }
            }
            .onEnded { _ in dragStart = nil })
        .accessibilityElement()
        .accessibilityLabel("Energy")
        .accessibilityValue("\(Int(value.rounded())) of 10")
        .accessibilityAdjustableAction { d in
            switch d {
            case .increment: onChange(min(10, value.rounded() + 1))
            case .decrement: onChange(max(0, value.rounded() - 1))
            @unknown default: break
            }
        }
        .help("Turn to set the band's energy. Drag up or right for more.")
    }
}

/// Realtime Orchestra's live waveform: the last few seconds of the band, drawn from the real audio as it plays.
/// Each instrument is a soft ribbon in its colour (how loud it is, mirrored above and below the line), and the mix
/// runs over them as a fine line. It redraws 30 times a second and reads only what the band already keeps.
struct LiveWaveformView: View {
    var tap: SpectrumTap
    var running: Bool
    private let columns = 360

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
            Canvas { ctx, size in
                let d = tap.envelope(columns)
                let w = size.width, h = size.height
                let cy = h / 2
                var center = Path()
                center.move(to: CGPoint(x: 14, y: cy)); center.addLine(to: CGPoint(x: w - 14, y: cy))
                ctx.stroke(center, with: .color(BoothColor.line2), lineWidth: 1)
                let amp = h * 0.44
                let dx = (w - 28) / CGFloat(columns - 1)
                // Quieter instruments on top, so a loud part never hides them.
                let order = d.parts.indices.sorted { a, b in d.parts[a].reduce(0, +) > d.parts[b].reduce(0, +) }
                for i in order {
                    let part = d.parts[i]
                    guard part.contains(where: { $0 > 0.002 }), let inst = Instrument(rawValue: i) else { continue }
                    var p = Path()
                    p.move(to: CGPoint(x: 14, y: cy))
                    for k in 0..<part.count { p.addLine(to: CGPoint(x: 14 + CGFloat(k) * dx, y: cy - CGFloat(min(1, part[k] * 2.2)) * amp)) }
                    for k in stride(from: part.count - 1, through: 0, by: -1) { p.addLine(to: CGPoint(x: 14 + CGFloat(k) * dx, y: cy + CGFloat(min(1, part[k] * 2.2)) * amp)) }
                    p.closeSubpath()
                    let c = OrchestraLook.color(inst)
                    ctx.fill(p, with: .color(c.opacity(0.26)))
                    ctx.stroke(p, with: .color(c.opacity(0.7)), lineWidth: 0.8)
                }
                var mix = Path()
                for k in 0..<d.high.count {
                    let x = 14 + CGFloat(k) * dx
                    let top = cy - CGFloat(min(1, d.high[k])) * amp, bottom = cy - CGFloat(max(-1, d.low[k])) * amp
                    mix.move(to: CGPoint(x: x, y: top)); mix.addLine(to: CGPoint(x: x, y: bottom))
                }
                ctx.stroke(mix, with: .color(BoothColor.paper.opacity(0.35)), lineWidth: 0.7)
            }
        }
        .background(LinearGradient(colors: [Color(hex: 0x1A1620), Color(hex: 0x121016)], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line))
    }
}

/// The big round play button, over the waveform or the hero.
struct BigPlayButton: View {
    var playing: Bool
    var tip: String
    /// Shown in place of play or pause, such as a stop square while the orchestra composes.
    var icon: String? = nil
    /// A ring around the button that fills while the score is written.
    var progress: Double? = nil
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if let progress {
                    Circle().stroke(BoothColor.line2, lineWidth: 4).frame(width: 104, height: 104)
                    Circle().trim(from: 0, to: min(max(progress, 0), 1))
                        .stroke(BoothColor.lilac, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 104, height: 104)
                        .animation(.easeOut(duration: 0.3), value: progress)
                }
                Circle().fill(BoothColor.coral).frame(width: 86, height: 86)
                    .shadow(color: BoothColor.coral.opacity(hover ? 0.75 : 0.45), radius: hover ? 26 : 16)
                Image(systemName: icon ?? (playing ? "pause.fill" : "play.fill"))
                    .font(.system(size: 32, weight: .bold)).foregroundStyle(BoothColor.black)
                    .offset(x: icon == nil && !playing ? 3 : 0)
            }
            .scaleEffect(hover ? 1.05 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tip)
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityLabel(tip)
    }
}

/// The hero behind the play button before anything has played: the orchestra as rings of coloured light.
struct OrchestraHeroArt: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for (k, i) in Instrument.stage.enumerated() {
                    let r = 40 + CGFloat(k) * (min(size.width, size.height * 2) / 2 - 40) / CGFloat(Instrument.stage.count)
                    let a = t * (0.15 + 0.03 * Double(k)) + Double(k)
                    var p = Path()
                    p.addArc(center: c, radius: r, startAngle: .radians(a), endAngle: .radians(a + 1.2 + 0.2 * sin(t + Double(k))), clockwise: false)
                    g.stroke(p, with: .color(OrchestraLook.color(i).opacity(0.5)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
        }
        .background(RadialGradient(colors: [BoothColor.lilacDeep, BoothColor.black], center: .center, startRadius: 0, endRadius: 420))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BoothColor.line))
    }
}
