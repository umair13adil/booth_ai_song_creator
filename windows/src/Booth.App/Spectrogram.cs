using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Threading;
using Booth.Core.Orchestra;

namespace Booth.App;

/// Realtime Orchestra's spectrogram: time runs left to right, low notes at the bottom. Each frequency is tinted by the
/// instrument that is loudest there, so you can see who owns which part of the sound. It reads the band's tap
/// 30 times a second while `Running`, and costs a few FFTs a frame and one small bitmap.
public sealed class Spectrogram : Control
{
    public static readonly StyledProperty<SpectrumTap?> TapProperty = AvaloniaProperty.Register<Spectrogram, SpectrumTap?>(nameof(Tap));
    public static readonly StyledProperty<bool> RunningProperty = AvaloniaProperty.Register<Spectrogram, bool>(nameof(Running));
    public SpectrumTap? Tap { get => GetValue(TapProperty); set => SetValue(TapProperty, value); }
    public bool Running { get => GetValue(RunningProperty); set => SetValue(RunningProperty, value); }

    const int Columns = 300, Bands = 96;
    static readonly uint Background = 0xFF17141C;
    readonly uint[] pixels = new uint[Columns * Bands];
    readonly WriteableBitmap bitmap = new(new PixelSize(Columns, Bands), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Premul);
    readonly (double R, double G, double B)[] colors = InstrumentInfo.All.Select(i => OrchestraLook.ColorOf(i)).Select(c => (c.R / 255.0, c.G / 255.0, c.B / 255.0)).ToArray();
    DispatcherTimer? timer;

    public Spectrogram()
    {
        Array.Fill(pixels, Background);
        Flush();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(33), DispatcherPriority.Render, (_, _) => Step());
        timer.Start();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        timer?.Stop();
        timer = null;
        base.OnDetachedFromVisualTree(e);
    }

    void Step()
    {
        if (!Running || Tap is not { } tap || !IsVisible) return;
        var row = tap.Compute(Bands, 2048);
        // Move everything one column left, and draw the new column on the right.
        for (var y = 0; y < Bands; y++) Array.Copy(pixels, y * Columns + 1, pixels, y * Columns, Columns - 1);
        for (var b = 0; b < Bands; b++)
        {
            var level = Math.Pow(row.Level[b], 1.6);
            var (r, g, bl) = row.Owner[b] >= 0 ? colors[row.Owner[b]] : (0.6, 0.57, 0.64);
            uint Mix(double c, int bg) => (uint)Math.Clamp(bg + (c * 255 - bg) * level, 0, 255);
            var px = 0xFF000000u | (Mix(r, 0x17) << 16) | (Mix(g, 0x14) << 8) | Mix(bl, 0x1C);
            pixels[(Bands - 1 - b) * Columns + Columns - 1] = px;
        }
        Flush();
        InvalidateVisual();
    }

    void Flush()
    {
        using var fb = bitmap.Lock();
        for (var y = 0; y < Bands; y++)
            Marshal.Copy((int[])(object)pixels, y * Columns, fb.Address + y * fb.RowBytes, Columns);
    }

    public override void Render(DrawingContext ctx)
    {
        var rect = new Rect(Bounds.Size);
        using (ctx.PushClip(new RoundedRect(rect, 14)))
            ctx.DrawImage(bitmap, new Rect(0, 0, Columns, Bands), rect);
    }
}
