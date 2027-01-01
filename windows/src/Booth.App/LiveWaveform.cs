using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core.Orchestra;

namespace Booth.App;

/// Realtime Orchestra's live waveform: the last few seconds of the band, drawn from the real audio as it plays.
/// Each instrument is a soft ribbon in its colour (how loud it is, mirrored above and below the line), and the mix's
/// own waveform runs over them as a fine line. On the right, a close-up of the last few milliseconds shows the
/// actual wave. It redraws 30 times a second while `Running` and reads only what the band already keeps.
public sealed class LiveWaveform : Control
{
    public static readonly StyledProperty<SpectrumTap?> TapProperty = AvaloniaProperty.Register<LiveWaveform, SpectrumTap?>(nameof(Tap));
    public static readonly StyledProperty<bool> RunningProperty = AvaloniaProperty.Register<LiveWaveform, bool>(nameof(Running));
    public SpectrumTap? Tap { get => GetValue(TapProperty); set => SetValue(TapProperty, value); }
    public bool Running { get => GetValue(RunningProperty); set => SetValue(RunningProperty, value); }

    const int Columns = 360;             // about three seconds
    const double Scope = 0.16;           // share of the width for the close-up
    readonly IBrush[] fills, lines;
    static readonly IBrush Back = new LinearGradientBrush
    {
        StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(0, 1, RelativeUnit.Relative),
        GradientStops = { new GradientStop(Color.Parse("#1A1620"), 0), new GradientStop(Color.Parse("#121016"), 1) },
    };
    static readonly IPen Center = new Pen(Ink.Brush(0x3A3440), 1);
    static readonly IPen MixPen = new Pen(Ink.Brush(0xF4F1EC, 0.75), 1.1);
    static readonly IPen ScopePen = new Pen(Ink.Brush(0xF4F1EC, 0.95), 1.6, lineJoin: PenLineJoin.Round);
    DispatcherTimer? timer;
    (float[][] Parts, float[] Low, float[] High)? data;
    float[]? recent;

    public LiveWaveform()
    {
        var colors = InstrumentInfo.All.Select(OrchestraLook.ColorOf).ToArray();
        fills = colors.Select(c => (IBrush)new SolidColorBrush(c, 0.26)).ToArray();
        lines = colors.Select(c => (IBrush)new SolidColorBrush(c, 0.85)).ToArray();
        ClipToBounds = true;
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
        data = tap.Envelope(Columns);
        recent = tap.Recent(720);
        InvalidateVisual();
    }

    public override void Render(DrawingContext ctx)
    {
        var w = Bounds.Width;
        var h = Bounds.Height;
        ctx.DrawRectangle(Back, null, new RoundedRect(new Rect(Bounds.Size), 16));
        var cy = h / 2;
        var waveW = w * (1 - Scope) - 12;
        ctx.DrawLine(Center, new Point(14, cy), new Point(waveW, cy));
        if (data is not { } d) return;

        var amp = h * 0.44;
        var dx = (waveW - 14) / (Columns - 1);
        // Quieter instruments on top, so a loud part never hides them.
        var order = Enumerable.Range(0, d.Parts.Length).OrderByDescending(i => d.Parts[i].Average()).ToList();
        foreach (var i in order)
        {
            var p = d.Parts[i];
            if (p.Max() < 0.002f) continue;
            var geo = new StreamGeometry();
            using (var g = geo.Open())
            {
                g.BeginFigure(new Point(14, cy), true);
                for (var k = 0; k < p.Length; k++) g.LineTo(new Point(14 + k * dx, cy - Level(p, k) * amp));
                for (var k = p.Length - 1; k >= 0; k--) g.LineTo(new Point(14 + k * dx, cy + Level(p, k) * amp));
                g.EndFigure(true);
            }
            ctx.DrawGeometry(fills[i], new Pen(lines[i], 1), geo);
        }

        // The mix itself: its highest and lowest sample in each slice of time.
        var mix = new StreamGeometry();
        using (var g = mix.Open())
        {
            g.BeginFigure(new Point(14, cy - d.High[0] * amp), false);
            for (var k = 1; k < d.High.Length; k++) g.LineTo(new Point(14 + k * dx, cy - Math.Clamp(d.High[k], -1, 1) * amp));
            g.EndFigure(false);
            g.BeginFigure(new Point(14, cy - d.Low[0] * amp), false);
            for (var k = 1; k < d.Low.Length; k++) g.LineTo(new Point(14 + k * dx, cy - Math.Clamp(d.Low[k], -1, 1) * amp));
            g.EndFigure(false);
        }
        ctx.DrawGeometry(null, MixPen, mix);

        // Now: a soft line where the ribbons meet the close-up.
        ctx.DrawRectangle(new SolidColorBrush(Colors.White, 0.08), null, new Rect(waveW, 10, 2, h - 20));

        // The close-up: the last few milliseconds of the real wave, lined up on a rising zero crossing so it stands still.
        if (recent is { } r)
        {
            var start = 0;
            for (var k = 1; k < r.Length / 2; k++) if (r[k - 1] <= 0 && r[k] > 0) { start = k; break; }
            var n = Math.Min(360, r.Length - start);
            var x0 = waveW + 12;
            var sw = w - x0 - 14;
            var scope = new StreamGeometry();
            using (var g = scope.Open())
            {
                g.BeginFigure(new Point(x0, cy - r[start] * amp), false);
                for (var k = 1; k < n; k++) g.LineTo(new Point(x0 + sw * k / (n - 1), cy - Math.Clamp(r[start + k] * 1.4, -1, 1) * amp));
                g.EndFigure(false);
            }
            ctx.DrawGeometry(null, ScopePen, scope);
        }
    }

    /// Peaks shown on a gentle curve, so quiet parts stay visible next to loud ones; lightly smoothed.
    static double Level(float[] p, int k)
    {
        var a = p[Math.Max(0, k - 1)];
        var b = p[k];
        var c = p[Math.Min(p.Length - 1, k + 1)];
        return Math.Min(1, Math.Sqrt((a + 2 * b + c) / 4));
    }
}
