using Avalonia;
using Avalonia.Controls;
using Avalonia.Data;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Threading;

namespace Booth.App;

/// Booth's mark, alive: the three bars bounce like a level meter and the coral dot breathes, with a ring that
/// widens from it. Shown wherever Booth asks for a moment, in place of greyed-out buttons and a line of text.
public sealed class BoothLoader : Control
{
    DispatcherTimer? timer;
    readonly DateTime start = DateTime.UtcNow;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(33), DispatcherPriority.Render, (_, _) => { if (IsEffectivelyVisible) InvalidateVisual(); });
        timer.Start();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        timer?.Stop();
        timer = null;
        base.OnDetachedFromVisualTree(e);
    }

    public override void Render(DrawingContext ctx)
    {
        var s = Math.Min(Bounds.Width, Bounds.Height);
        if (s <= 0) return;
        var t = (DateTime.UtcNow - start).TotalSeconds;
        var ox = (Bounds.Width - s) / 2;
        var oy = (Bounds.Height - s) / 2;
        using var _ = ctx.PushTransform(Matrix.CreateTranslation(ox, oy));
        ctx.DrawRectangle(Ink.Brush(0x1E1B22), new Pen(Ink.Line2, Math.Max(1, s * 0.03)), new RoundedRect(new Rect(0, 0, s, s).Deflate(s * 0.02), s * 0.28));

        // The bars: each on its own slow sine, so they never move in step.
        var bw = s * 0.08;
        var gap = s * 0.07;
        var x0 = (s - (3 * bw + 2 * gap)) / 2 - s * 0.1;
        double[] speed = [3.1, 4.3, 3.7];
        double[] phase = [0, 1.9, 3.6];
        for (var i = 0; i < 3; i++)
        {
            var h = s * (0.22 + 0.4 * (0.5 + 0.5 * Math.Sin(t * speed[i] + phase[i])));
            ctx.DrawRectangle(Ink.Lilac, null, new RoundedRect(new Rect(x0 + i * (bw + gap), (s - h) / 2, bw, h), bw / 2));
        }

        // The dot breathes, and a ring widens from it and fades.
        var c = new Point(s / 2 + s * 0.23, s / 2 - s * 0.23);
        var beat = 0.5 + 0.5 * Math.Sin(t * 4.2);
        var d = s * (0.18 + 0.05 * beat);
        var ring = (t * 0.9) % 1;
        ctx.DrawEllipse(null, new Pen(Ink.Brush(0xFF6A3D, 0.6 * (1 - ring)), Math.Max(1, s * 0.025)), c, d / 2 + s * 0.16 * ring, d / 2 + s * 0.16 * ring);
        ctx.DrawEllipse(Ink.Coral, null, c, d / 2, d / 2);
    }
}

/// A round knob from 0 to 10 for the orchestra's energy. Drag up or down, scroll, or use the arrow keys.
public sealed class EnergyKnob : Control
{
    public static readonly StyledProperty<double> ValueProperty =
        AvaloniaProperty.Register<EnergyKnob, double>(nameof(Value), defaultBindingMode: BindingMode.TwoWay);
    public static readonly StyledProperty<string> LabelProperty = AvaloniaProperty.Register<EnergyKnob, string>(nameof(Label), "ENERGY");
    public double Value { get => GetValue(ValueProperty); set => SetValue(ValueProperty, value); }
    public string Label { get => GetValue(LabelProperty); set => SetValue(LabelProperty, value); }
    public const double Max = 10;

    static EnergyKnob()
    {
        AffectsRender<EnergyKnob>(ValueProperty, LabelProperty, IsEnabledProperty);
        FocusableProperty.OverrideDefaultValue<EnergyKnob>(true);
    }

    public EnergyKnob()
    {
        Cursor = new Cursor(StandardCursorType.SizeNorthSouth);
        ClipToBounds = false;
    }

    Point? dragFrom;
    double dragValue;

    void Set(double v) => Value = Math.Clamp(Math.Round(v), 0, Max);

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        if (!IsEnabled) return;
        dragFrom = e.GetPosition(this);
        dragValue = Value;
        e.Pointer.Capture(this);
        Focus();
        e.Handled = true;
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (dragFrom is not { } from || !IsEnabled) return;
        var p = e.GetPosition(this);
        // A drag of about one knob's height covers the whole range.
        var span = Math.Max(80, Bounds.Height);
        Set(dragValue + ((from.Y - p.Y) + (p.X - from.X) * 0.5) / span * Max);
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        dragFrom = null;
        e.Pointer.Capture(null);
    }

    protected override void OnPointerWheelChanged(PointerWheelEventArgs e)
    {
        base.OnPointerWheelChanged(e);
        if (!IsEnabled) return;
        Set(Value + Math.Sign(e.Delta.Y));
        e.Handled = true;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (!IsEnabled) return;
        switch (e.Key)
        {
            case Key.Up or Key.Right: Set(Value + 1); e.Handled = true; break;
            case Key.Down or Key.Left: Set(Value - 1); e.Handled = true; break;
            case Key.Home: Set(0); e.Handled = true; break;
            case Key.End: Set(Max); e.Handled = true; break;
        }
    }

    static Point On(Point c, double r, double deg)
    {
        var a = deg * Math.PI / 180;
        return new Point(c.X + r * Math.Cos(a), c.Y + r * Math.Sin(a));
    }

    static StreamGeometry Arc(Point c, double r, double from, double to)
    {
        var g = new StreamGeometry();
        using var x = g.Open();
        x.BeginFigure(On(c, r, from), false);
        x.ArcTo(On(c, r, to), new Size(r, r), 0, to - from > 180, SweepDirection.Clockwise);
        x.EndFigure(false);
        return g;
    }

    public override void Render(DrawingContext ctx)
    {
        var s = Math.Min(Bounds.Width, Bounds.Height - 18);
        if (s <= 20) return;
        var c = new Point(Bounds.Width / 2, s / 2);
        var r = s / 2 - 6;
        const double from = 135, sweep = 270;
        var frac = Math.Clamp(Value / Max, 0, 1);
        var dim = IsEnabled ? 1.0 : 0.45;

        // Track, then the lit part, warming from lilac to coral as it turns up.
        ctx.DrawGeometry(null, new Pen(Ink.Line2, 6, lineCap: PenLineCap.Round), Arc(c, r, from, from + sweep));
        if (frac > 0.001)
        {
            var lit = new LinearGradientBrush
            {
                StartPoint = new RelativePoint(0, 1, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0, RelativeUnit.Relative),
                GradientStops = { new GradientStop(Color.FromArgb((byte)(255 * dim), 0xB9, 0xA8, 0xFF), 0), new GradientStop(Color.FromArgb((byte)(255 * dim), 0xFF, 0x6A, 0x3D), 1) },
            };
            ctx.DrawGeometry(null, new Pen(lit, 6, lineCap: PenLineCap.Round), Arc(c, r, from, from + sweep * frac));
        }
        // Eleven ticks, one for each step.
        for (var i = 0; i <= 10; i++)
        {
            var a = from + sweep * i / 10;
            ctx.DrawLine(new Pen(i <= Math.Round(Value) ? Ink.Brush(0xF4F1EC, 0.55 * dim) : Ink.Line2, 1.2), On(c, r - 10, a), On(c, r - 15, a));
        }
        // The knob: a soft disc with a pointer.
        var body = new RadialGradientBrush
        {
            Center = new RelativePoint(0.4, 0.35, RelativeUnit.Relative), GradientOrigin = new RelativePoint(0.4, 0.35, RelativeUnit.Relative),
            GradientStops = { new GradientStop(Color.Parse("#3A3343"), 0), new GradientStop(Color.Parse("#1E1A24"), 1) },
        };
        var kr = r - 20;
        ctx.DrawEllipse(body, new Pen(Ink.Line2, 1), c, kr, kr);
        var a0 = from + sweep * frac;
        ctx.DrawLine(new Pen(Ink.Brush(0xF4F1EC, dim), 3, lineCap: PenLineCap.Round), On(c, kr - 4, a0), On(c, kr * 0.55, a0));
        var value = Ink.Text(((int)Math.Round(Value)).ToString(), Ink.Body(FontWeight.Bold), Math.Max(14, kr * 0.55), Ink.Brush(0xF4F1EC, dim));
        ctx.DrawText(value, new Point(c.X - value.Width / 2, c.Y - value.Height / 2 + kr * 0.12));
        var label = Ink.Text(Label, Ink.Mono, 11, Ink.Haze);
        ctx.DrawText(label, new Point(c.X - label.Width / 2, s + 2));
        if (IsFocused) ctx.DrawEllipse(null, new Pen(Ink.Brush(0xB9A8FF, 0.5), 1), c, r + 5, r + 5);
    }
}

/// The Realtime Orchestra card's picture: eleven soft bars, one per player in its colour, moving like a live mix.
public sealed class OrchestraHeroArt : Control
{
    DispatcherTimer? timer;
    readonly DateTime start = DateTime.UtcNow;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(40), DispatcherPriority.Render, (_, _) => { if (IsEffectivelyVisible) InvalidateVisual(); });
        timer.Start();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        timer?.Stop();
        timer = null;
        base.OnDetachedFromVisualTree(e);
    }

    public override void Render(DrawingContext ctx)
    {
        var w = Bounds.Width;
        var h = Bounds.Height;
        if (w <= 0 || h <= 0) return;
        var t = (DateTime.UtcNow - start).TotalSeconds;
        var players = Booth.Core.Orchestra.InstrumentInfo.Stage;
        var n = players.Length;
        var gap = w * 0.025;
        var bw = (w - gap * (n - 1)) / n;
        for (var i = 0; i < n; i++)
        {
            var color = OrchestraLook.ColorOf(players[i]);
            // A slow swell for the whole band, and each player's own movement on top.
            var swell = 0.55 + 0.45 * Math.Sin(t * 0.6);
            var own = 0.5 + 0.5 * Math.Sin(t * (1.7 + i * 0.23) + i * 1.3);
            var level = 0.18 + 0.82 * swell * (0.35 + 0.65 * own);
            var bh = h * level;
            var x = i * (bw + gap);
            ctx.DrawRectangle(new SolidColorBrush(color, 0.14), null, new RoundedRect(new Rect(x, 0, bw, h), bw / 2));
            ctx.DrawRectangle(new SolidColorBrush(color, 0.85), null, new RoundedRect(new Rect(x, h - bh, bw, bh), bw / 2));
        }
    }
}
