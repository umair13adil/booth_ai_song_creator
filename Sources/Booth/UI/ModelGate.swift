import SwiftUI

/// Booth's AI on this Mac, checked for you: at launch Booth looks for models it can use (Ollama, LM Studio, llama.cpp,
/// Jan, the Hugging Face cache and its own downloads) and picks one. When it finds none, it shows the models that fit
/// this Mac with a Download button. Each time a feature opens, it checks again, so nothing starts without a model
/// unless you chose to go on without one.
struct ModelGate: ViewModifier {
    @EnvironmentObject var studio: Studio
    @ObservedObject private var store = LocalAIStore.shared
    @State private var showing = false
    @State private var launched = false

    /// Screens that use Booth's AI: the Orchestra's players, Ask Booth in the studio, the guide and the live band.
    static func needsModel(_ s: Screen) -> Bool {
        switch s {
        case .orchestra, .studio, .guide, .jam, .soundcheck, .record: return true
        default: return false
        }
    }

    func body(content: Content) -> some View {
        content
            .task {
                guard !launched else { return }
                launched = true
                await check(showIfMissing: true)
            }
            .onChange(of: studio.screen) { _, s in
                guard Self.needsModel(s) else { return }
                Task { await check(showIfMissing: true) }
            }
            .sheet(isPresented: $showing) {
                ModelPickerSheet(close: { showing = false })
            }
    }

    /// Looks again (a server may have started or a download finished since) and keeps or picks a model.
    @MainActor private func check(showIfMissing: Bool) async {
        if store.detecting || store.downloading { if showIfMissing && !store.hasModel { showing = true }; return }
        await store.detect()
        if store.hasModel { store.useLocalIfNoCloud() } else if showIfMissing { showing = true }
    }
}

extension View {
    /// Checks for an AI model at launch and whenever a feature that uses one opens.
    func checksForModel() -> some View { modifier(ModelGate()) }
}

extension LocalAIStore {
    /// A model is picked and it's still on this Mac.
    var hasModel: Bool {
        guard let id = Self.pickedId else { return false }
        return models.contains { $0.id == id }
    }

    /// Booth found and picked a model: use it, unless you chose Claude and gave Booth an API key.
    func useLocalIfNoCloud() {
        let mode = UserDefaults.standard.string(forKey: "aiMode")
        let hasKey = !(Keychain.read() ?? "").isEmpty || !(ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? "").isEmpty
        if mode == nil || (mode == "cloud" && !hasKey) { UserDefaults.standard.set("local", forKey: "aiMode") }
    }
}

/// Pick a model on this Mac, or download one that fits it.
struct ModelPickerSheet: View {
    @ObservedObject private var store = LocalAIStore.shared
    @AppStorage("localModelId") private var pickedId = ""
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BoothMark(size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.hasModel ? "Booth's AI is ready" : "Pick Booth's AI model").font(BoothFont.display(24))
                    Text("It runs on this Mac, free and private. Nothing you make leaves this Mac.").font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                }
                Spacer()
            }

            if store.detecting {
                BoothLoader(text: "Looking for AI models on this Mac", size: 28)
            } else if !store.models.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Found on this Mac")
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(store.models) { m in
                                Button { store.pick(m); store.useLocalIfNoCloud() } label: {
                                    HStack {
                                        Image(systemName: pickedId == m.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(pickedId == m.id ? BoothColor.mint : BoothColor.haze)
                                        Text(m.label).font(BoothFont.body(13)).lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(pickedId == m.id ? BoothColor.lilacDeep : BoothColor.stage))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 150)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Recommended for this Mac")
                Text(store.machineText).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze)
                ForEach(store.offers) { o in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(o.model.name).font(BoothFont.body(14, .semibold))
                                if o.recommended {
                                    Text("Best for this Mac").font(BoothFont.body(10, .semibold)).foregroundStyle(BoothColor.black)
                                        .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(BoothColor.mint))
                                }
                            }
                            Text("\(o.model.sizeText) · \(o.installed ? "already on this Mac" : o.fits ? o.model.blurb : o.why)")
                                .font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2)
                        }
                        Spacer()
                        Button(o.installed ? "Use it" : "Download") { store.download(o) }
                            .buttonStyle(Pill(fill: o.recommended ? BoothColor.coral : BoothColor.stage, text: o.recommended ? BoothColor.black : BoothColor.paper,
                                              stroke: o.recommended ? nil : BoothColor.line2, height: 30))
                            .disabled(store.downloading || !(o.fits || o.installed))
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(BoothColor.panel))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BoothColor.line))
                }
            }

            if store.downloading {
                HStack(spacing: 10) {
                    if store.downloadFraction >= 0 { ProgressView(value: store.downloadFraction).tint(BoothColor.lilac) } else { ProgressView().controlSize(.small) }
                    Button("Stop") { store.cancelDownload() }.buttonStyle(Pill(height: 28))
                }
            }
            if let t = store.downloadText { Text(t).font(BoothFont.body(12)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true) }
            if let n = store.note, !store.detecting { Text(n).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).fixedSize(horizontal: false, vertical: true) }

            HStack {
                Button("Look again") { Task { await store.detect() } }.buttonStyle(Pill(height: 32)).disabled(store.detecting)
                Spacer()
                if store.hasModel {
                    Button("Done") { store.useLocalIfNoCloud(); close() }.buttonStyle(PrimaryButton())
                } else {
                    Button("Go on without AI") { close() }.buttonStyle(Pill(height: 36))
                        .help("Features still open; the Orchestra plays its built-in parts and Ask Booth uses Claude if you set it up")
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(BoothColor.black)
        .preferredColorScheme(.dark)
        .task { if store.offers.isEmpty { store.refreshOffers() } }
    }
}
