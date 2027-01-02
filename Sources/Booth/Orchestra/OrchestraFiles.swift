import AppKit
import AVFoundation
import BoothOrchestra
import CoreText
import Foundation

/// The Mac's own ways to save a performance: AAC in an .m4a (macOS writes AAC, not MP3, with no extra encoder),
/// and a vertical video short for Reels, Shorts or TikTok, drawn frame by frame and written with AVFoundation.
enum OrchestraFiles {
    static var folder: URL { Library.root.appendingPathComponent("Orchestra") }

    /// Writes stereo audio as AAC at 256 kbps.
    static func writeM4a(_ url: URL, _ render: OfflineRender) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(render.sampleRate),
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(render.sampleRate), channels: 2) else { return }
        let chunk = 8192
        var at = 0
        while at < render.frames {
            let n = min(chunk, render.frames - at)
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let ch = buf.floatChannelData else { break }
            buf.frameLength = AVAudioFrameCount(n)
            render.left.withUnsafeBufferPointer { l in ch[0].update(from: l.baseAddress! + at, count: n) }
            render.right.withUnsafeBufferPointer { r in ch[1].update(from: r.baseAddress! + at, count: n) }
            try file.write(from: buf)
            at += n
        }
    }

    struct Card {
        var title: String
        var subtitle: String
        var players: [(name: String, instrument: Instrument)]
    }

    static let width = 1080, height = 1920, fps = 30

    /// A 1080 by 1920 video: the piece's name, and each player as a glowing bar that moves with its real loudness.
    static func writeShort(_ url: URL, _ render: OfflineRender, card: Card, progress: @escaping (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let silent = FileManager.default.temporaryDirectory.appendingPathComponent("booth-short-\(UUID().uuidString).mov")
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("booth-short-\(UUID().uuidString).m4a")
        defer {
            try? FileManager.default.removeItem(at: silent)
            try? FileManager.default.removeItem(at: audio)
        }
        try writeM4a(audio, render)
        try await writeFrames(silent, render, card: card) { progress($0 * 0.9) }
        try await mux(video: silent, audio: audio, to: url)
        progress(1)
    }

    private static func writeFrames(_ url: URL, _ render: OfflineRender, card: Card, progress: @escaping (Double) -> Void) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? OrchestraAudioError(message: "The video writer didn't start.") }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(render.seconds * Double(fps))
        let envFps = Double(render.fps)
        var smooth = [Double](repeating: 0, count: Instrument.allCases.count)
        for f in 0..<frames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw OrchestraAudioError(message: "The video writer has no frames to draw on.") }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb else { continue }
            let t = Double(f) / Double(fps)
            let k = min(render.envelope.first.map { $0.count - 1 } ?? 0, Int(t * envFps))
            for i in 0..<smooth.count {
                let v = Double(render.envelope[i][max(0, k)])
                smooth[i] = max(v, smooth[i] * 0.86)
            }
            draw(buffer, card: card, levels: smooth, time: t, total: render.seconds)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            if f % 15 == 0 { progress(Double(f) / Double(max(frames, 1))) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? OrchestraAudioError(message: "The video didn't finish writing.") }
    }

    private static func mux(video: URL, audio: URL, to url: URL) async throws {
        let comp = AVMutableComposition()
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        guard let vt = try await v.loadTracks(withMediaType: .video).first, let at = try await a.loadTracks(withMediaType: .audio).first,
              let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw OrchestraAudioError(message: "The short's picture or sound is missing.") }
        let dv = try await v.load(.duration), da = try await a.load(.duration)
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: dv), of: vt, at: .zero)
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(dv, da)), of: at, at: .zero)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw OrchestraAudioError(message: "This Mac can't put the short together.")
        }
        try? FileManager.default.removeItem(at: url)
        export.outputURL = url
        export.outputFileType = .mp4
        await export.export()
        if export.status != .completed { throw export.error ?? OrchestraAudioError(message: "The short didn't finish.") }
    }

    private static func draw(_ buffer: CVPixelBuffer, card: Card, levels: [Double], time: Double, total: Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        let W = CGFloat(width), H = CGFloat(height)
        // Ground: Booth's night-studio gradient, with a lilac glow that breathes with the whole band.
        let loud = min(1, levels.reduce(0, +) * 0.9)
        let ground = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.10, green: 0.09, blue: 0.13, alpha: 1), CGColor(srgbRed: 0.05, green: 0.045, blue: 0.06, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(ground, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
        let glow = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.73, green: 0.66, blue: 1, alpha: 0.10 + 0.25 * loud), CGColor(srgbRed: 0.73, green: 0.66, blue: 1, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: W / 2, y: H * 0.56), startRadius: 0, endCenter: CGPoint(x: W / 2, y: H * 0.56), endRadius: W * 0.8, options: [])

        text(ctx, "BOOTH · REALTIME ORCHESTRA", at: CGPoint(x: 80, y: H - 180), size: 30, color: CGColor(srgbRed: 0.73, green: 0.66, blue: 1, alpha: 1), bold: true)
        text(ctx, card.title, at: CGPoint(x: 80, y: H - 290), size: 88, color: CGColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1), bold: true)
        text(ctx, card.subtitle, at: CGPoint(x: 80, y: H - 360), size: 38, color: CGColor(srgbRed: 0.6, green: 0.58, blue: 0.64, alpha: 1), bold: false)

        // The players: a row each, a bar that glows with its loudness.
        let rows = card.players.prefix(9)
        let top = H - 520, rowH: CGFloat = 118
        for (k, p) in rows.enumerated() {
            let y = top - CGFloat(k) * rowH
            let v = CGFloat(min(1, levels[p.instrument.rawValue] * 2.6))
            let color = OrchestraLook.cgColor(p.instrument)
            text(ctx, p.name, at: CGPoint(x: 80, y: y + 44), size: 34, color: CGColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 0.6 + 0.4 * v), bold: false)
            let track = CGRect(x: 80, y: y, width: W - 160, height: 22)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06))
            ctx.addPath(CGPath(roundedRect: track, cornerWidth: 11, cornerHeight: 11, transform: nil)); ctx.fillPath()
            let bar = CGRect(x: 80, y: y, width: max(22, (W - 160) * v), height: 22)
            ctx.setShadow(offset: .zero, blur: 30 * v, color: OrchestraLook.cgColor(p.instrument, alpha: 0.9))
            ctx.setFillColor(color)
            ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 11, cornerHeight: 11, transform: nil)); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        }

        // A thin progress line at the foot.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12))
        ctx.fill(CGRect(x: 80, y: 140, width: W - 160, height: 6))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.42, blue: 0.24, alpha: 1))
        ctx.fill(CGRect(x: 80, y: 140, width: (W - 160) * CGFloat(min(1, time / max(total, 0.1))), height: 6))
        text(ctx, "Made live by an AI orchestra on a Mac", at: CGPoint(x: 80, y: 80), size: 28, color: CGColor(srgbRed: 0.6, green: 0.58, blue: 0.64, alpha: 1), bold: false)
    }

    private static func text(_ ctx: CGContext, _ s: String, at p: CGPoint, size: CGFloat, color: CGColor, bold: Bool) {
        let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        let attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color) ?? .white])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = p
        CTLineDraw(line, ctx)
    }
}
