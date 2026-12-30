using System.Windows.Input;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Booth.Core.Audio;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.App;

/// Everything the map draws: the voice as sung and as tuned (a note per 5 ms, NaN for silence) and the notes in it.
public sealed record PitchPicture(float[] Sung, float[] Tuned, IReadOnlyList<SungNote> Notes, IReadOnlyDictionary<int, NoteFix> Fixes, IReadOnlyList<bool> Allowed, double Seconds);

/// A note dragged to another height.
public sealed record NoteMove(SungNote Note, int To);

/// The voice over time. Coral is what was sung, lilac where it goes; every block is one note. Click a note to pick it, drag it
/// up or down to change it, click anywhere else to listen from there.
public sealed class PitchMap : Control
{
    public static readonly StyledProperty<PitchPicture?> PictureProperty = AvaloniaProperty.Register<PitchMap, PitchPicture?>(nameof(Picture));
    public static readonly StyledProperty<double> FromProperty = AvaloniaProperty.Register<PitchMap, double>(nameof(From), defaultBindingMode: Avalonia.Data.BindingMode.TwoWay);
    public static readonly StyledProperty<double> SpanProperty = AvaloniaProperty.Register<PitchMap, double>(nameof(Span), 8);
    public static readonly StyledProperty<double> PositionProperty = AvaloniaProperty.Register<PitchMap, double>(nameof(Position));
    public static readonly StyledProperty<int?> SelectedProperty = AvaloniaProperty.Register<PitchMap, int?>(nameof(Selected));
    public static readonly StyledProperty<ICommand?> SelectCommandProperty = AvaloniaProperty.Register<PitchMap, ICommand?>(nameof(SelectCommand));
    public static readonly StyledProperty<ICommand?> MoveCommandProperty = AvaloniaProperty.Register<PitchMap, ICommand?>(nameof(MoveCommand));
    public static readonly StyledProperty<ICommand?> SeekCommandProperty = AvaloniaProperty.Register<PitchMap, ICommand?>(nameof(SeekCommand));
    static PitchMap() => AffectsRender<PitchMap>(PictureProperty, FromProperty, SpanProperty, PositionProperty, SelectedProperty);

    public PitchPicture? Picture { get => GetValue(PictureProperty); set => SetValue(PictureProperty, value); }
    /// The first second in view, and how many fit.
    public double From { get => GetValue(FromProperty); set => SetValue(FromProperty, value); }
    public double Span { get => GetValue(SpanProperty); set => SetValue(SpanProperty, value); }
    public double Position { get => GetValue(PositionProperty); set => SetValue(PositionProperty, value); }
    /// The frame the picked note starts at.
    public int? Selected { get => GetValue(SelectedProperty); set => SetValue(SelectedProperty, value); }
    public ICommand? SelectCommand { get => GetValue(SelectCommandProperty); set => SetValue(SelectCommandProperty, value); }
    public ICommand? MoveCommand { get => GetValue(MoveCommandProperty); set => SetValue(MoveCommandProperty, value); }
    public ICommand? SeekCommand { get => GetValue(SeekCommandProperty); set => SetValue(SeekCommandProperty, value); }

    const double Left = 44;   // room for the note names
    int low = 48, high = 72;
    SungNote? held;
    int heldTo;
    double grabbed;

    public PitchMap() { ClipToBounds = true; Focusable = true; }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs e)
    {
        base.OnPropertyChanged(e);
        if (e.Property != PictureProperty || Picture is not { } p) return;
        // The heights follow the whole recording, so the picture doesn't jump while it moves along.
        var notes = p.Notes.Where(n => n.Seconds >= 0.08).DefaultIfEmpty(new SungNote(0, 1, 60, 60, 1)).ToList();
        low = (int)Math.Floor(notes.Min(n => Math.Min(n.Centre, n.Target))) - 2;
        high = (int)Math.Ceiling(notes.Max(n => Math.Max(n.Centre, n.Target))) + 2;
        if (high - low < 14) { var more = 14 - (high - low); low -= more / 2; high += more - more / 2; }
    }

    double Row => Bounds.Height / (high - low + 1);
    double Y(double midi) => (high - midi + 0.5) * Row;
    double X(double t) => Left + (t - From) / Math.Max(0.1, Span) * Math.Max(1, Bounds.Width - Left);
    double T(double x) => From + (x - Left) / Math.Max(1, Bounds.Width - Left) * Span;
    int NoteAt(double y) => Math.Clamp((int)Math.Floor(high + 1 - y / Row), low, high);

    /// The note under the pointer: its block, or anywhere close above or below it.
    SungNote? At(Point p) => Picture?.Notes.FirstOrDefault(n => X(n.Start) <= p.X && p.X <= Math.Max(X(n.End), X(n.Start) + 6) && Math.Abs(Y(n.Target) - p.Y) <= Math.Max(10, Row * 0.9));

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        if (Picture is null || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        var p = e.GetPosition(this);
        Focus();
        if (At(p) is { } n)
        {
            (held, heldTo, grabbed) = (n, n.Target, p.Y);
            e.Pointer.Capture(this);
            Run(SelectCommand, n);
        }
        else if (p.X >= Left) Run(SeekCommand, Math.Clamp(T(p.X), 0, Picture.Seconds));
        e.Handled = true;
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        var p = e.GetPosition(this);
        if (held is { } n)
        {
            heldTo = Math.Clamp(n.Target - (int)Math.Round((p.Y - grabbed) / Row), low, high);
            InvalidateVisual();
        }
        else Cursor = new Cursor(At(p) is null ? StandardCursorType.Arrow : StandardCursorType.SizeNorthSouth);
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        var n = held;
        held = null;
        e.Pointer.Capture(null);
        if (n is not null && heldTo != n.Target) Run(MoveCommand, new NoteMove(n, heldTo));
        InvalidateVisual();
    }

    protected override void OnPointerCaptureLost(PointerCaptureLostEventArgs e) { base.OnPointerCaptureLost(e); held = null; }

    protected override void OnPointerWheelChanged(PointerWheelEventArgs e)
    {
        base.OnPointerWheelChanged(e);
        if (Picture is not { } p || e.Delta.X == 0 && !e.KeyModifiers.HasFlag(KeyModifiers.Shift)) return;   // up and down scrolls the page
        From = Math.Clamp(From - (e.Delta.X != 0 ? e.Delta.X : e.Delta.Y) * Span * 0.1, 0, Math.Max(0, p.Seconds - Span));
        e.Handled = true;
    }

    static void Run(ICommand? c, object x) { if (c?.CanExecute(x) == true) c.Execute(x); }

    public override void Render(DrawingContext ctx)
    {
        double w = Bounds.Width, h = Bounds.Height;
        ctx.DrawRectangle(Ink.Brush(0x1E1B22), null, new RoundedRect(new Rect(0, 0, w, h), 12));
        if (Picture is not { } p || w <= Left) return;
        for (var n = low; n <= high; n++)
        {
            var on = p.Allowed[((n % 12) + 12) % 12];
            if (on) ctx.DrawRectangle(Ink.Brush(0xB9A8FF, 0.07), null, new Rect(Left, Y(n) - Row / 2 + 0.5, w - Left, Math.Max(1, Row - 1)));
            if (Row < 11 && !on) continue;
            var name = Ink.Text(SungNotes.NoteName(n), Ink.Mono, Math.Clamp(Row * 0.75, 7, 11), on ? Ink.Mist : Ink.Brush(0x9A93A3, 0.5));
            ctx.DrawText(name, new Point(8, Y(n) - name.Height / 2));
        }
        using var clip = ctx.PushClip(new Rect(Left, 0, w - Left, h));
        for (var s = (int)Math.Ceiling(From); s <= From + Span; s++) ctx.DrawRectangle(Ink.Brush(0x3A3440, 0.6), null, new Rect(X(s), 0, 1, h));

        foreach (var n in p.Notes)
        {
            if (n.End < From || n.Start > From + Span) continue;
            var moving = held is { } m && m.From == n.From;
            var fix = p.Fixes.GetValueOrDefault(n.From);
            var at = fix?.AsSung == true && !moving ? n.Centre : moving ? heldTo : n.Target;
            var box = new RoundedRect(new Rect(X(n.Start), Y(at) - Row * 0.45, Math.Max(3, X(n.End) - X(n.Start) - 1), Row * 0.9), 4);
            var picked = Selected == n.From || moving;
            ctx.DrawRectangle(Ink.Brush(0xB9A8FF, picked ? 0.5 : fix is not null ? 0.36 : 0.2), picked ? new Pen(Ink.Paper, 1.5) : fix is not null ? new Pen(Ink.Lilac, 1) : null, box);
        }
        Line(ctx, p.Sung, new Pen(Ink.Brush(0xFF6A3D, 0.85), 1.6));
        Line(ctx, p.Tuned, new Pen(Ink.Lilac, 2));
        if (Position >= From && Position <= From + Span) ctx.DrawRectangle(Ink.Paper, null, new Rect(X(Position) - 1, 0, 2, h));
    }

    void Line(DrawingContext ctx, float[] pitch, Pen pen)
    {
        int a = Math.Max(0, (int)(From / PitchTrack.FrameSeconds)), b = Math.Min(pitch.Length - 1, (int)((From + Span) / PitchTrack.FrameSeconds) + 1);
        var g = new StreamGeometry();
        using (var c = g.Open())
        {
            var open = false;
            for (var i = a; i <= b; i++)
            {
                if (float.IsNaN(pitch[i])) { if (open) { c.EndFigure(false); open = false; } continue; }
                var at = new Point(X(i * PitchTrack.FrameSeconds), Y(pitch[i]));
                if (open) c.LineTo(at); else { c.BeginFigure(at, false); open = true; }
            }
            if (open) c.EndFigure(false);
        }
        ctx.DrawGeometry(null, pen, g);
    }
}
