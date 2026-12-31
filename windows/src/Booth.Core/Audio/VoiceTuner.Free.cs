using Booth.Core.Model;

namespace Booth.Core.Audio;

// "Tune a vocal": the same notes and voice shifting as a song's tuning, with every control in the singer's hands.
public static partial class VoiceTuner
{
    /// Faster than this, a slide between two notes turns into steps.
    const double StepsBelowMs = 15;
    /// Each side of the average that looks past vibrato: 75 ms.
    const int PastVibrato = 15;

    /// Semitones to move the take by, per frame. `pitch` and `notes` count from the reference pitch the singer chose.
    public static float[] Correction(PitchTrack pitch, IReadOnlyList<SungNote> notes, TuneSettings s, TuneContext ctx)
    {
        var o = new float[pitch.Midi.Length];
        var speed = Math.Clamp(s.SpeedMs, 0, TuneSettings.MaxSpeedMs);
        var side = (int)Math.Round(speed / 2 / (PitchTrack.FrameSeconds * 1000));
        // Slow settings move a note as a whole; fast ones follow the voice inside it.
        var whole = Math.Clamp((speed - 20) / 130, 0, 1);
        foreach (var n in notes)
        {
            var fix = s.Fixes.GetValueOrDefault(n.From);
            if (fix?.AsSung == true) continue;
            var target = fix?.Note ?? n.Target;
            // A slide has no one pitch to correct to, so gentle settings leave it.
            var weight = fix?.Note is not null ? 1 : s.Amount * (1 + (n.Steady - 1) * Math.Clamp(speed / 40, 0, 1));
            var sung = pitch.Midi[n.From..n.To];
            var follow = Smooth(sung, side);
            if (side < PastVibrato && s.Vibrato > 0)
            {
                var past = Smooth(sung, PastVibrato);
                for (var i = 0; i < follow.Length; i++) follow[i] = past[i] + (float)(1 - s.Vibrato) * (follow[i] - past[i]);
            }
            int? step = null;
            for (var i = 0; i < follow.Length; i++)
            {
                var to = target;
                if (speed < StepsBelowMs && fix?.Note is null && Math.Abs(follow[i] - target) > 1.2)
                    to = (step = Nearest(follow[i], step, ctx) ?? target).Value;
                var inside = (follow[i] - n.Centre) * (1 - whole);
                o[n.From + i] = (float)((to - n.Centre - inside) * weight);
            }
        }
        return SmoothVoiced(o, pitch, Math.Min(8, side / 2));
    }

    /// The closest allowed note, staying on the one before until the voice has clearly left it.
    static int? Nearest(double at, int? before, TuneContext ctx)
    {
        var near = (int)Math.Round(at);
        int? best = null;
        for (var n = near - 6; n <= near + 6; n++)
            if (ctx.InScale(n) && (best is null || Math.Abs(n - at) < Math.Abs(best.Value - at))) best = n;
        return before is { } b && best is { } x && Math.Abs(b - at) < Math.Abs(x - at) + 0.2 ? b : best;
    }

    /// How far a set of steady notes is from where it should be, in cents, longer notes counting more. Null without any.
    public static double? CentsOff(IEnumerable<SungNote> notes)
    {
        double sum = 0, seconds = 0;
        foreach (var n in notes.Where(n => n.Steady > 0.5 && n.Seconds >= 0.1))
        {
            sum += Math.Min(100, 100 * Math.Abs(n.Centre - n.Target)) * n.Seconds;
            seconds += n.Seconds;
        }
        return seconds > 0 ? sum / seconds : null;
    }
}
