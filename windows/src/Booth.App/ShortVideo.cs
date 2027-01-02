using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Booth.Core.Orchestra;
using NAudio.MediaFoundation;
using NAudio.Wave;

namespace Booth.App;

/// A short for social media: a vertical 720 × 1280 MP4 of one section of a performance, with its sound and the
/// band's waveform moving to it. Frames are drawn with Avalonia; Windows' own H.264 and AAC encoders (Media
/// Foundation) write the file, so nothing is installed.
public static class ShortVideo
{
    public const int Width = 720, Height = 1280, Fps = 30;

    public sealed record Card(string Title, string Subtitle, IReadOnlyList<(string Name, Color Color)> Players);

    /// Draws every frame and writes the MP4. `progress` runs 0..1. Call from the UI thread; it yields between frames.
    public static async Task WriteAsync(string path, OfflineRender render, Card card, IProgress<double> progress, CancellationToken ct)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("Shorts need Windows' video encoder.");
        if (render.Fps != Fps) throw new ArgumentException("The render must have 30 envelope frames a second.");
        var frames = (int)Math.Ceiling(render.Seconds * Fps);
        MediaFoundationApi.Startup();
        using var writer = new Mp4Writer(path, Width, Height, Fps, render.SampleRate);
        using var rtb = new RenderTargetBitmap(new PixelSize(Width, Height), new Vector(96, 96));
        var pixels = new byte[Width * Height * 4];
        var pcm = ToPcm16(render.Stereo);
        var handle = GCHandle.Alloc(pixels, GCHandleType.Pinned);
        try
        {
            var audioPos = 0;
            var chunk = render.SampleRate / 10 * 4;   // 100 ms of 16-bit stereo
            for (var f = 0; f < frames; f++)
            {
                ct.ThrowIfCancellationRequested();
                using (var ctx = rtb.CreateDrawingContext()) Draw(ctx, render, card, f, frames);
                rtb.CopyPixels(new PixelRect(0, 0, Width, Height), handle.AddrOfPinnedObject(), pixels.Length, Width * 4);
                writer.WriteFrame(pixels, f);
                // Keep the sound just ahead of the picture.
                var videoTime = (long)(f + 1) * 10_000_000 / Fps;
                while (audioPos < pcm.Length && writer.AudioTime < videoTime)
                {
                    var n = Math.Min(chunk, pcm.Length - audioPos);
                    writer.WriteAudio(pcm, audioPos, n);
                    audioPos += n;
                }
                if (f % 5 == 0)
                {
                    progress.Report((double)f / frames);
                    await Dispatcher.UIThread.InvokeAsync(() => { }, DispatcherPriority.Background);
                }
            }
            while (audioPos < pcm.Length)
            {
                var n = Math.Min(chunk, pcm.Length - audioPos);
                writer.WriteAudio(pcm, audioPos, n);
                audioPos += n;
            }
            writer.Finish();
            progress.Report(1);
        }
        finally { handle.Free(); }
    }

    static byte[] ToPcm16(float[] stereo)
    {
        var b = new byte[stereo.Length * 2];
        for (var i = 0; i < stereo.Length; i++)
        {
            var v = (short)Math.Clamp(stereo[i] * 32767f, short.MinValue, short.MaxValue);
            b[2 * i] = (byte)v;
            b[2 * i + 1] = (byte)(v >> 8);
        }
        return b;
    }

    static readonly IBrush Back = new LinearGradientBrush
    {
        StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(0, 1, RelativeUnit.Relative),
        GradientStops = { new GradientStop(Color.Parse("#1F1928"), 0), new GradientStop(Color.Parse("#0E0C12"), 1) },
    };

    /// One frame: the title, the band's last three seconds as ribbons, the players lighting up, and a progress line.
    static void Draw(DrawingContext ctx, OfflineRender r, Card card, int frame, int frames)
    {
        ctx.DrawRectangle(Back, null, new Rect(0, 0, Width, Height));
        ctx.DrawText(Ink.Text("REALTIME ORCHESTRA", Ink.Body(FontWeight.SemiBold), 22, Ink.Lilac), new Point(56, 96));
        ctx.DrawText(Ink.Text(card.Title, Ink.Body(FontWeight.Bold), 58, Ink.Paper), new Point(54, 132));
        ctx.DrawText(Ink.Text(card.Subtitle, Ink.Body(), 26, Ink.Haze), new Point(56, 214));

        // Ribbons: each instrument's loudness over the last three seconds, mirrored around the centre line.
        const int span = Fps * 3;
        double cy = 640, amp = 250, x0 = 48, x1 = Width - 48;
        var dx = (x1 - x0) / (span - 1);
        ctx.DrawLine(new Pen(Ink.Brush(0x3A3440), 1), new Point(x0, cy), new Point(x1, cy));
        double Level(float[] e, int k)
        {
            var f = frame - span + 1 + k;
            if (f < 0 || f >= e.Length) return 0;
            double a = e[Math.Max(0, f - 1)], b = e[f], c = e[Math.Min(e.Length - 1, f + 1)];
            return Math.Min(1, Math.Sqrt((a + 2 * b + c) / 4));
        }
        var order = Enumerable.Range(0, r.Envelope.Length).OrderByDescending(i => r.Envelope[i].Skip(Math.Max(0, frame - span)).Take(span).DefaultIfEmpty(0).Average()).ToList();
        foreach (var i in order)
        {
            var color = OrchestraLook.ColorOf((Instrument)i);
            var geo = new StreamGeometry();
            using (var g = geo.Open())
            {
                g.BeginFigure(new Point(x0, cy), true);
                for (var k = 0; k < span; k++) g.LineTo(new Point(x0 + k * dx, cy - Level(r.Envelope[i], k) * amp));
                for (var k = span - 1; k >= 0; k--) g.LineTo(new Point(x0 + k * dx, cy + Level(r.Envelope[i], k) * amp));
                g.EndFigure(true);
            }
            ctx.DrawGeometry(new SolidColorBrush(color, 0.3), new Pen(new SolidColorBrush(color, 0.9), 1.5), geo);
        }
        ctx.DrawRectangle(new SolidColorBrush(Colors.White, 0.5), null, new Rect(x1 - 2, cy - amp, 2, amp * 2));

        // The players, brighter while they play.
        for (var p = 0; p < card.Players.Count; p++)
        {
            var (name, color) = card.Players[p];
            var e = r.Envelope[p];
            var lit = frame < e.Length ? Math.Min(1, Math.Sqrt(e[frame]) * 1.6) : 0;
            double x = 56 + (p % 3) * 208, y = 960 + (p / 3) * 86;
            ctx.DrawRectangle(new SolidColorBrush(color, 0.12 + 0.25 * lit), new Pen(new SolidColorBrush(color, 0.4 + 0.6 * lit), 1.5),
                new RoundedRect(new Rect(x, y, 192, 64), 32));
            ctx.DrawEllipse(new SolidColorBrush(color, 0.5 + 0.5 * lit), null, new Point(x + 30, y + 32), 8 + 4 * lit, 8 + 4 * lit);
            ctx.DrawText(Ink.Text(name, Ink.Body(FontWeight.Medium), 21, Ink.Paper), new Point(x + 50, y + 19));
        }

        // Progress, and where it was made.
        var done = frames <= 1 ? 1 : (double)frame / (frames - 1);
        ctx.DrawRectangle(Ink.Brush(0x3A3440), null, new RoundedRect(new Rect(56, 1168, Width - 112, 4), 2));
        ctx.DrawRectangle(Ink.Lilac, null, new RoundedRect(new Rect(56, 1168, (Width - 112) * done, 4), 2));
        ctx.DrawText(Ink.Text("Made with Booth Vocal Studio", Ink.Body(), 20, Ink.Mist), new Point(56, 1196));
    }

    /// Windows Media Foundation's sink writer: H.264 video and AAC sound into an MP4.
    sealed class Mp4Writer : IDisposable
    {
        static readonly Guid VideoMajor = new("73646976-0000-0010-8000-00AA00389B71");
        static readonly Guid AudioMajor = new("73647561-0000-0010-8000-00AA00389B71");
        static readonly Guid H264 = new("34363248-0000-0010-8000-00AA00389B71");
        static readonly Guid Rgb32 = new("00000016-0000-0010-8000-00AA00389B71");
        static readonly Guid FrameSize = new("1652c33d-d6b2-4012-b834-72030849a37d");
        static readonly Guid FrameRate = new("c459a2e8-3d2c-4e44-b132-fee5156c7bb0");
        static readonly Guid PixelAspect = new("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6");
        static readonly Guid Interlace = new("e2724bb8-e676-4806-b4b2-a8d6efb44ccd");
        static readonly Guid DefaultStride = new("644b4e48-1e02-4516-b0eb-c01ca9d49ac6");

        readonly IMFSinkWriter writer;
        readonly int video, audio, width, height, fps, rate;
        long audioSamples;
        bool finished;

        public long AudioTime => audioSamples * 10_000_000 / rate;

        public Mp4Writer(string path, int width, int height, int fps, int rate)
        {
            this.width = width; this.height = height; this.fps = fps; this.rate = rate;
            var attributes = MediaFoundationApi.CreateAttributes(2);
            attributes.SetUINT32(MediaFoundationAttributes.MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, 1);
            MediaFoundationInterop.MFCreateSinkWriterFromURL(path, null!, attributes, out writer);

            var vOut = MediaFoundationApi.CreateMediaType();
            vOut.SetGUID(MediaFoundationAttributes.MF_MT_MAJOR_TYPE, VideoMajor);
            vOut.SetGUID(MediaFoundationAttributes.MF_MT_SUBTYPE, H264);
            vOut.SetUINT32(MediaFoundationAttributes.MF_MT_AVG_BITRATE, 4_000_000);
            vOut.SetUINT32(Interlace, 2);
            vOut.SetUINT64(FrameSize, ((long)width << 32) | (uint)height);
            vOut.SetUINT64(FrameRate, ((long)fps << 32) | 1);
            vOut.SetUINT64(PixelAspect, (1L << 32) | 1);
            writer.AddStream(vOut, out video);

            var vIn = MediaFoundationApi.CreateMediaType();
            vIn.SetGUID(MediaFoundationAttributes.MF_MT_MAJOR_TYPE, VideoMajor);
            vIn.SetGUID(MediaFoundationAttributes.MF_MT_SUBTYPE, Rgb32);
            vIn.SetUINT32(Interlace, 2);
            vIn.SetUINT32(DefaultStride, width * 4);    // positive: the first row is the top
            vIn.SetUINT64(FrameSize, ((long)width << 32) | (uint)height);
            vIn.SetUINT64(FrameRate, ((long)fps << 32) | 1);
            vIn.SetUINT64(PixelAspect, (1L << 32) | 1);
            writer.SetInputMediaType(video, vIn, null!);

            var aOut = MediaFoundationApi.CreateMediaType();
            aOut.SetGUID(MediaFoundationAttributes.MF_MT_MAJOR_TYPE, AudioMajor);
            aOut.SetGUID(MediaFoundationAttributes.MF_MT_SUBTYPE, AudioSubtypes.MFAudioFormat_AAC);
            aOut.SetUINT32(MediaFoundationAttributes.MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
            aOut.SetUINT32(MediaFoundationAttributes.MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
            aOut.SetUINT32(MediaFoundationAttributes.MF_MT_AUDIO_NUM_CHANNELS, 2);
            aOut.SetUINT32(MediaFoundationAttributes.MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24_000);
            writer.AddStream(aOut, out audio);
            writer.SetInputMediaType(audio, MediaFoundationApi.CreateMediaTypeFromWaveFormat(new WaveFormat(rate, 16, 2)), null!);
            writer.BeginWriting();
        }

        public void WriteFrame(byte[] bgra, int index)
        {
            var size = width * height * 4;
            var buffer = MediaFoundationApi.CreateMemoryBuffer(size);
            buffer.Lock(out var ptr, out _, out _);
            Marshal.Copy(bgra, 0, ptr, size);
            buffer.Unlock();
            buffer.SetCurrentLength(size);
            var sample = MediaFoundationApi.CreateSample();
            sample.AddBuffer(buffer);
            sample.SetSampleTime((long)index * 10_000_000 / fps);
            sample.SetSampleDuration(10_000_000 / fps);
            writer.WriteSample(video, sample);
            Marshal.ReleaseComObject(sample);
            Marshal.ReleaseComObject(buffer);
        }

        public void WriteAudio(byte[] pcm, int offset, int count)
        {
            var buffer = MediaFoundationApi.CreateMemoryBuffer(count);
            buffer.Lock(out var ptr, out _, out _);
            Marshal.Copy(pcm, offset, ptr, count);
            buffer.Unlock();
            buffer.SetCurrentLength(count);
            var sample = MediaFoundationApi.CreateSample();
            sample.AddBuffer(buffer);
            var frames = count / 4;
            sample.SetSampleTime(AudioTime);
            sample.SetSampleDuration((long)frames * 10_000_000 / rate);
            writer.WriteSample(audio, sample);
            audioSamples += frames;
            Marshal.ReleaseComObject(sample);
            Marshal.ReleaseComObject(buffer);
        }

        public void Finish()
        {
            if (finished) return;
            finished = true;
            writer.DoFinalize();
        }

        public void Dispose() => Marshal.ReleaseComObject(writer);
    }
}
