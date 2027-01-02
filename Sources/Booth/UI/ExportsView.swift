import AppKit
import AVFoundation
import SwiftUI

/// One exported file.
struct ExportItem: Identifiable, Equatable {
    var url: URL
    var kind: ExportKind
    var source: String
    var bytes: Int64
    var modified: Date
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var meta: String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(modified) ? "'today' HH:mm" : "d MMM yyyy"
        return "\(source) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) · \(f.string(from: modified))"
    }
}

/// A song's lyrics, in the Lyrics tab.
struct LyricExport: Identifiable {
    var id: String
    var title: String
    var text: String
    var folder: URL
    var preview: String { text.split(separator: "\n").prefix(2).joined(separator: " / ") }
}

/// Exports: everything Booth has made, in one place. Songs' exports (studio and Quick Vocal), orchestra pieces and
/// shorts, and every song's lyrics. Read from the library folder each time it opens, and again when a file is saved.
@MainActor
final class ExportsModel: ObservableObject {
    @Published var all: [ExportItem] = []
    @Published var lyrics: [LyricExport] = []
    @Published var tab: ExportKind?
    @Published var search = ""
    @Published var loading = false
    @Published var playing: URL?
    private var player: AVAudioPlayer?

    var items: [ExportItem] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { (tab == nil || $0.kind == tab) && (q.isEmpty || $0.name.lowercased().contains(q) || $0.source.lowercased().contains(q)) }
    }

    var shownLyrics: [LyricExport] {
        guard tab == nil || tab == .lyrics else { return [] }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return lyrics.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.text.lowercased().contains(q) }
    }

    func refresh() {
        loading = true
        let root = Library.root
        let extra = ActivityCenter.shared.items.compactMap(\.url)
        Task {
            let (files, words) = await Task.detached(priority: .userInitiated) { Self.scan(root, extra: extra) }.value
            all = files
            lyrics = words
            loading = false
        }
    }

    nonisolated static func scan(_ root: URL, extra: [URL]) -> ([ExportItem], [LyricExport]) {
        let fm = FileManager.default
        var found: [String: ExportItem] = [:]
        var words: [LyricExport] = []
        func add(_ url: URL, _ source: String) {
            guard found[url.path] == nil, let kind = ExportKind.of(url),
                  let a = try? fm.attributesOfItem(atPath: url.path), let size = (a[.size] as? NSNumber)?.int64Value, size > 0 else { return }
            found[url.path] = ExportItem(url: url, kind: kind, source: source, bytes: size, modified: (a[.modificationDate] as? Date) ?? Date())
        }
        func walk(_ dir: URL, _ source: String, depth: Int = 3) {
            guard depth >= 0, let list = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
            for u in list {
                let n = u.lastPathComponent
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    // Stems and working files stay in their folders; the finished files are the exports.
                    if n.hasPrefix(".") || n.lowercased().hasPrefix("stems") || ["Takes", "Renders", "Cache", "Listen"].contains(n) { continue }
                    walk(u, source, depth: depth - 1)
                } else { add(u, source) }
            }
        }
        if let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for d in dirs {
                let name = d.lastPathComponent
                if name == "Orchestra" { walk(d, "Orchestra"); continue }
                if name == "Tuned vocals" { walk(d, "Tuned vocals"); continue }
                if name == "Producer packs" { walk(d, "Compose a song"); continue }
                if name == "Soundtrack kits" { walk(d, "Score a story or game"); continue }
                if name == "Acapellas" { walk(d, "Acapellas"); continue }
                if name == "_Compositions" { continue }
                if name == "Track breakdowns" || name == "_Soundtracks" { continue }
                var title = name
                if let data = try? Data(contentsOf: d.appendingPathComponent("booth.json")),
                   let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    title = (j["title"] as? String) ?? name
                    if let l = j["lyrics"] as? String, !l.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        words.append(LyricExport(id: d.path, title: title, text: l, folder: d))
                    }
                } else if let data = try? Data(contentsOf: d.appendingPathComponent("quick.json")),
                          let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    title = (j["title"] as? String) ?? name
                }
                walk(d.appendingPathComponent("Exports"), title)
            }
        }
        // Files Booth saved somewhere else (the notifications remember where).
        for u in extra where fm.fileExists(atPath: u.path) { add(u, "Saved") }
        return (found.values.sorted { $0.modified > $1.modified }, words.sorted { $0.title < $1.title })
    }

    func togglePlay(_ item: ExportItem) {
        if playing == item.url { stopPlaying(); return }
        stopPlaying()
        guard let p = try? AVAudioPlayer(contentsOf: item.url) else { return }
        p.play()
        player = p
        playing = item.url
    }

    func stopPlaying() { player?.stop(); player = nil; playing = nil }

    func saveLyrics(_ l: LyricExport) {
        let url = l.folder.appendingPathComponent("Exports").appendingPathComponent("\(l.title) lyrics.txt")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try l.text.write(to: url, atomically: true, encoding: .utf8)
            ActivityCenter.shared.saved(url, what: "Lyrics")
            refresh()
        } catch {}
    }
}

struct ExportsView: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var model = ExportsModel()
    @ObservedObject private var center = ActivityCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { model.stopPlaying(); studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }
                    .buttonStyle(Pill(height: 34))
                Text("Exports").font(BoothFont.display(24))
                Spacer()
                TextField("Search", text: $model.search)
                    .textFieldStyle(.plain).frame(width: 220)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(BoothColor.stage))
                    .overlay(Capsule().strokeBorder(BoothColor.line2))
                Button { NSWorkspace.shared.open(Library.root) } label: { Label("Open folder", systemImage: "folder") }.buttonStyle(Pill(height: 32))
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(Pill(height: 32)).help("Look again")
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
            .background(BoothColor.panel)
            HStack(spacing: 8) {
                tabButton("All", nil)
                ForEach(ExportKind.allCases, id: \.self) { k in tabButton(k == .video ? "Videos" : k.rawValue, k) }
                Spacer()
                if model.loading { BoothLoader(text: "Looking through your library", size: 26) }
            }
            .padding(.horizontal, 28).padding(.vertical, 12)
            Divider().overlay(BoothColor.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(model.items) { item in row(item) }
                    ForEach(model.shownLyrics) { l in lyricRow(l) }
                    if !model.loading && model.items.isEmpty && model.shownLyrics.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(BoothColor.haze)
                            Text("Nothing here yet").font(BoothFont.body(15, .semibold))
                            Text("Songs you export, orchestra pieces and shorts show up here as soon as they're saved.")
                                .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 18)
            }
        }
        .background(BoothColor.black)
        .onAppear { model.refresh() }
        .onChange(of: center.savedCount) { _, _ in model.refresh() }
        .onDisappear { model.stopPlaying() }
    }

    private func tabButton(_ title: String, _ k: ExportKind?) -> some View {
        Button(title) { model.tab = k }
            .buttonStyle(Pill(fill: model.tab == k ? BoothColor.paper : BoothColor.stage, text: model.tab == k ? BoothColor.black : BoothColor.paper,
                              stroke: model.tab == k ? nil : BoothColor.line2, height: 32))
    }

    private func row(_ item: ExportItem) -> some View {
        HStack(spacing: 14) {
            Image(systemName: item.kind.symbol).font(.system(size: 16)).foregroundStyle(item.kind.color)
                .frame(width: 38, height: 38).background(Circle().fill(item.kind.color.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(BoothFont.body(14, .medium)).lineLimit(1)
                Text(item.meta).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze).lineLimit(1)
            }
            Spacer()
            if item.kind == .audio {
                Button { model.togglePlay(item) } label: { Label(model.playing == item.url ? "Stop" : "Play", systemImage: model.playing == item.url ? "stop.fill" : "play.fill") }
                    .buttonStyle(Pill(height: 30))
            }
            Button("Open") { NSWorkspace.shared.open(item.url) }.buttonStyle(Pill(height: 30))
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "folder") }
                .buttonStyle(Pill(height: 30)).help("Show in Finder")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(model.playing == item.url ? item.kind.color : BoothColor.line))
    }

    private func lyricRow(_ l: LyricExport) -> some View {
        HStack(spacing: 14) {
            Image(systemName: ExportKind.lyrics.symbol).font(.system(size: 16)).foregroundStyle(BoothColor.mint)
                .frame(width: 38, height: 38).background(Circle().fill(BoothColor.mint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(l.title).font(BoothFont.body(14, .medium)).lineLimit(1)
                Text(l.preview).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(1)
            }
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(l.text, forType: .string)
            }
            .buttonStyle(Pill(height: 30))
            Button("Save as text") { model.saveLyrics(l) }.buttonStyle(Pill(height: 30))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.panel))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line))
    }
}

/// The notifications page: what Booth finished, saved or couldn't do, newest first.
struct NotificationsView: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject private var center = ActivityCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { studio.screen = .start } label: { Label("Booth", systemImage: "chevron.left") }.buttonStyle(Pill(height: 34))
                Text("Notifications").font(BoothFont.display(24))
                Spacer()
                Button { studio.screen = .exports } label: { Label("Exports", systemImage: "tray.full") }.buttonStyle(Pill(height: 32))
                Button("Clear all") { center.clear() }.buttonStyle(Pill(height: 32)).disabled(center.items.isEmpty)
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
            .background(BoothColor.panel)
            Divider().overlay(BoothColor.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(center.items) { i in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: i.symbol).font(.system(size: 16)).foregroundStyle(i.accent)
                                .frame(width: 38, height: 38).background(Circle().fill(i.accent.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(i.title).font(BoothFont.body(14, .semibold))
                                    if i.unread { Circle().fill(BoothColor.coral).frame(width: 7, height: 7) }
                                }
                                if !i.detail.isEmpty { Text(i.detail).font(BoothFont.body(12)).foregroundStyle(BoothColor.mist).fixedSize(horizontal: false, vertical: true) }
                                Text([i.when, i.tookText].filter { !$0.isEmpty }.joined(separator: " · ")).font(BoothFont.mono(11)).foregroundStyle(BoothColor.haze)
                            }
                            Spacer()
                            if let u = i.url {
                                Button("Open") { NSWorkspace.shared.open(u) }.buttonStyle(Pill(height: 30))
                                Button { NSWorkspace.shared.activateFileViewerSelecting([u]) } label: { Image(systemName: "folder") }
                                    .buttonStyle(Pill(height: 30)).help("Show in Finder")
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(BoothColor.panel))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(BoothColor.line))
                    }
                    if center.items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "bell").font(.system(size: 30)).foregroundStyle(BoothColor.haze)
                            Text("No notifications").font(BoothFont.body(15, .semibold))
                            Text("When Booth finishes something that takes a while, or saves a file, it shows up here.")
                                .font(BoothFont.body(13)).foregroundStyle(BoothColor.haze)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 18)
            }
        }
        .background(BoothColor.black)
        .onAppear { center.markRead() }
        .onDisappear { center.markRead() }
    }
}
