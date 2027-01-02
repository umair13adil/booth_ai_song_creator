import AppKit
import Foundation
import SwiftUI

enum ActivityKind: String, Codable { case done, saved, failed }

/// One line in the notifications history: something Booth finished, saved or couldn't do.
struct ActivityItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ActivityKind
    var title: String
    var detail: String = ""
    var at = Date()
    var path: String?
    var seconds: Double = 0
    var unread = true

    var url: URL? { path.map { URL(fileURLWithPath: $0) } }
    var when: String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(at) ? "HH:mm" : "d MMM, HH:mm"
        return f.string(from: at)
    }
    var tookText: String { seconds >= 1 ? "took \(timeString(seconds))" : "" }
    var accent: Color { kind == .failed ? BoothColor.coral : kind == .saved ? BoothColor.mint : BoothColor.lilac }
    var symbol: String { kind == .failed ? "exclamationmark.triangle.fill" : kind == .saved ? "doc.badge.checkmark" : "checkmark.circle.fill" }
}

/// What kind of export a file is, by its extension; nil for files that aren't exports.
enum ExportKind: String, CaseIterable {
    case audio = "Audio", video = "Video", midi = "MIDI", lyrics = "Lyrics", kits = "Kits"

    static func of(_ url: URL) -> ExportKind? {
        switch url.pathExtension.lowercased() {
        case "wav", "mp3", "m4a", "flac", "ogg", "aif", "aiff", "caf": return .audio
        case "mp4", "mov", "m4v": return .video
        case "mid", "midi": return .midi
        case "txt", "lrc", "md": return .lyrics
        case "zip": return .kits
        default: return nil
        }
    }

    var symbol: String {
        switch self {
        case .audio: return "waveform"
        case .video: return "film"
        case .midi: return "pianokeys"
        case .lyrics: return "text.alignleft"
        case .kits: return "shippingbox"
        }
    }

    var color: Color {
        switch self {
        case .audio: return BoothColor.lilac
        case .video: return BoothColor.coral
        case .midi: return BoothColor.blue
        case .lyrics: return BoothColor.mint
        case .kits: return BoothColor.mist
        }
    }
}

/// Notifications: the history of what Booth finished, and a toast in the corner when something long or a saved file
/// is ready. Kept in Booth's Application Support folder so the history outlasts a restart.
@MainActor
final class ActivityCenter: ObservableObject {
    static let shared = ActivityCenter()
    static let keep = 200
    /// Work that took at least this long gets a toast when it's done.
    static let long: TimeInterval = 8

    @Published private(set) var items: [ActivityItem] = []
    @Published private(set) var toasts: [ActivityItem] = []
    /// Bumped whenever a file is saved, so the Exports screen reads the library again.
    @Published private(set) var savedCount = 0

    var unread: Int { items.filter(\.unread).count }
    var unreadText: String { unread > 9 ? "9+" : "\(unread)" }

    private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Booth")
        return dir.appendingPathComponent("activity.json")
    }()

    init() { load() }

    /// A file is ready: it goes in the history and in Exports, and a toast says so with buttons to open it.
    func saved(_ url: URL, what: String? = nil) {
        var seconds = 0.0
        // The work that made it was just logged as done: the saved file takes its place.
        if let last = items.first, last.kind == .done, last.path == nil, Date().timeIntervalSince(last.at) < 3 {
            seconds = last.seconds
            remove(last.id)
        }
        let kind = what ?? {
            switch ExportKind.of(url) { case .video: return "Video"; case .midi: return "MIDI"; case .kits: return "Kit"; case .lyrics: return "Lyrics"; default: return "Audio" }
        }()
        add(ActivityItem(kind: .saved, title: "\(kind) ready", detail: url.lastPathComponent, path: url.path, seconds: seconds), toast: true)
        savedCount += 1
    }

    /// Work finished: logged always, shown as a toast when it took a while.
    func finished(_ label: String, seconds: Double) {
        guard seconds >= Self.long else { return }
        add(ActivityItem(kind: .done, title: "\(Self.sentence(label)) is done", seconds: seconds), toast: true)
    }

    func failed(_ label: String, _ message: String, seconds: Double) {
        add(ActivityItem(kind: .failed, title: "\(Self.sentence(label)) didn't finish", detail: message, seconds: seconds), toast: seconds >= Self.long)
    }

    static func sentence(_ label: String) -> String {
        let l = label.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".…"))
        return l.isEmpty ? "Booth's work" : l
    }

    private func add(_ item: ActivityItem, toast: Bool) {
        items.insert(item, at: 0)
        if items.count > Self.keep { items.removeLast(items.count - Self.keep) }
        save()
        guard toast else { return }
        toasts.insert(item, at: 0)
        if toasts.count > 3 { toasts.removeLast(toasts.count - 3) }
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + (item.kind == .failed ? 12 : 9)) { [weak self] in
            MainActor.assumeIsolated { self?.dismiss(id) }
        }
        // When Booth isn't the app in front, its Dock icon bounces once.
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    private func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        toasts.removeAll { $0.id == id }
    }

    func dismiss(_ id: UUID) { toasts.removeAll { $0.id == id } }

    func markRead() {
        guard items.contains(where: \.unread) else { return }
        for k in items.indices { items[k].unread = false }
        save()
    }

    func clear() {
        items = []
        toasts = []
        save()
    }

    // MARK: - Kept between runs

    private func load() {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([ActivityItem].self, from: data) else { return }
        items = Array(list.prefix(Self.keep))
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: file, options: .atomic) }
    }
}

/// Watches a screen's `busy` text: when it clears after a long wait, the work is logged as done (or failed).
struct BusyWatcher: ViewModifier {
    var busy: String?
    var error: String?
    @State private var label: String?
    @State private var started = Date()

    func body(content: Content) -> some View {
        content
            .onChange(of: busy) { old, new in
                if old == nil, let n = new { label = n; started = Date() } else if new == nil, let l = label ?? old {
                    let took = Date().timeIntervalSince(started)
                    if let e = error, !e.isEmpty { ActivityCenter.shared.failed(l, e, seconds: took) } else { ActivityCenter.shared.finished(l, seconds: took) }
                    label = nil
                }
            }
    }
}

extension View {
    func logsLongWork(busy: String?, error: String?) -> some View { modifier(BusyWatcher(busy: busy, error: error)) }
}

/// The toasts in the corner: what just finished, with a button to open it.
struct ActivityToasts: View {
    @ObservedObject var center = ActivityCenter.shared
    var openNotifications: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(center.toasts) { t in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: t.symbol).foregroundStyle(t.accent).font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(BoothFont.body(13, .semibold))
                        if !t.detail.isEmpty { Text(t.detail).font(BoothFont.body(12)).foregroundStyle(BoothColor.haze).lineLimit(2) }
                        HStack(spacing: 6) {
                            if let u = t.url {
                                Button("Open") { NSWorkspace.shared.open(u) }.buttonStyle(Pill(height: 26))
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }.buttonStyle(Pill(height: 26))
                            } else {
                                Button("See all") { openNotifications() }.buttonStyle(Pill(height: 26))
                            }
                        }
                        .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                    Button { center.dismiss(t.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(BoothColor.haze).help("Dismiss")
                }
                .padding(14)
                .frame(width: 340)
                .background(RoundedRectangle(cornerRadius: 16).fill(BoothColor.raised))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(t.accent.opacity(0.5)))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(20)
        .animation(.spring(duration: 0.35), value: center.toasts)
    }
}
