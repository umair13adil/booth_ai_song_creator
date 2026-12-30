using System.Windows.Input;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Booth.Core.Audio;

namespace Booth.App;

/// How loud the song and the voice in it are, moment by moment, 0 to 1.
public sealed record WavePicture(float[] Song, float[] Voice, double Seconds)
{
    public static WavePicture Of(AudioBuffer song, AudioBuffer voice)
    {
        const int parts = 1200;
        float[] Peaks(AudioBuffer b)
        {
            var y = new float[parts];
            for (var i = 0; i < parts; i++)
                foreach (var c in b.Channels)
                    for (int k = (int)((long)b.Length * i / parts), end = (int)((long)b.Length * (i + 1) / parts); k < end; k++) y[i] = Math.Max(y[i], Math.Abs(c[k]));
            return y;
        }
        float[] s = Peaks(song), v = Peaks(voice);
        var top = Math.Max(1e-6f, Math.Max(s.Max(), v.Max()));
        return new([.. s.Select(x => x / top)], [.. v.Select(x => x / top)], song.Seconds);
    }
}

/// The whole song as a wave, with the voice that was in it in coral. Click to listen from there.
public sealed class VoiceWave : Control
{
    public static readonly StyledProperty<WavePicture?> PictureProperty = AvaloniaProperty.Register<VoiceWave, WavePicture?>(nameof(Picture));
    public static readonly StyledProperty<double> PositionProperty = AvaloniaProperty.Register<VoiceWave, double>(nameof(Position));
    public static readonly StyledProperty<ICommand?> SeekCommandProperty = AvaloniaProperty.Register<VoiceWave, ICommand?>(nameof(SeekCommand));
    static VoiceWave() => AffectsRender<VoiceWave>(PictureProperty, PositionProperty);

    public WavePicture? Picture { get => GetValue(PictureProperty); set => SetValue(PictureProperty, value); }
    public double Position { get => GetValue(PositionProperty); set => SetValue(PositionProperty, value); }
    public ICommand? SeekCommand { get => GetValue(SeekCommandProperty); set => SetValue(SeekCommandProperty, value); }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        if (Picture is not { } p || Bounds.Width <= 0 || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        SeekCommand?.Execute(Math.Clamp(e.GetPosition(this).X / Bounds.Width, 0, 1) * p.Seconds);
    }

    public override void Render(DrawingContext ctx)
    {
        ctx.FillRectangle(Brushes.Transparent, new Rect(Bounds.Size));   // clickable between the bars too
        if (Picture is not { } p) return;
        const double step = 4, bar = 2.5;
        var middle = Bounds.Height / 2;
        IBrush song = new SolidColorBrush(BoothColors.Haze, 0.35), voice = new SolidColorBrush(BoothColors.Coral);
        for (double x = 0; x + bar <= Bounds.Width; x += step)
        {
            int from = (int)(x / Bounds.Width * p.Song.Length), to = Math.Clamp((int)((x + step) / Bounds.Width * p.Song.Length), from + 1, p.Song.Length);
            void Bar(float[] of, IBrush b)
            {
                var h = Math.Max(1, of[from..to].Max() * middle);
                ctx.DrawRectangle(b, null, new Rect(x, middle - h, bar, 2 * h), 1, 1);
            }
            Bar(p.Song, song);
            Bar(p.Voice, voice);
        }
        var at = Position / Math.Max(0.01, p.Seconds) * Bounds.Width;
        ctx.FillRectangle(new SolidColorBrush(Color.Parse("#F4F1EC")), new Rect(at - 1, 0, 2, Bounds.Height));
    }
}
