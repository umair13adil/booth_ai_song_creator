using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Audio;

/// A recording Booth has listened to closely, ready to be tuned any number of ways. Nothing here changes the recording.
public sealed class VocalTake
{
    public const double Shortest = 1, Longest = 15 * 60;

    readonly VoiceShifter shifter;
    float[][]? clean;

    public AudioBuffer Audio { get; }
    public PitchTrack Pitch { get; }
    /// The key the notes fit best. Null when none stands out.
    public MusicalKey? Key { get; }
    /// For echoes, when the vocal gets a finished sound.
    public double Bpm { get; }
    /// How much of the sound is one clear voice, 0 to 1. A whole song, or a very noisy room, is far lower than a vocal alone.
    public double Clear { get; }
    /// Below this, what was dropped in is probably not a vocal alone.
    public const double ClearEnough = 0.75;

    VocalTake(AudioBuffer audio, PitchTrack pitch)
    {
        (Audio, Pitch) = (audio, pitch);
        shifter = new VoiceShifter(audio.Mono(), audio.SampleRate, pitch);
        Key = FindKey(pitch);
        var x = VocalAnalyzer.ToAnalysisRate(audio);
        Bpm = VocalAnalyzer.Analyze(x).Tempos is [var best, ..] ? Math.Clamp(best.Bpm, 50, 200) : 100;
        Clear = Clarity(x, pitch);
    }

    /// Listens to a recording. Throws with words for the singer when it can't be tuned.
    public static VocalTake Listen(AudioBuffer audio, CancellationToken ct = default)
    {
        if (audio.Seconds < Shortest) throw new InvalidOperationException("That recording is too short to tune.");
        if (audio.Seconds > Longest) throw new InvalidOperationException("That recording is longer than 15 minutes. Cut it into parts first.");
        if (audio.Peak() < 0.001f) throw new InvalidOperationException("That recording is silent. Pick another one.");
        var pitch = PitchTrack.Of(audio);
        ct.ThrowIfCancellationRequested();
        if (pitch.Voiced().Sum(v => v.To - v.From) * PitchTrack.FrameSeconds < 0.5)
            throw new InvalidOperationException("Booth can't hear any singing in that recording.");
        return new VocalTake(audio, pitch);
    }

    static MusicalKey? FindKey(PitchTrack pitch)
    {
        // Every note counts as the semitone it's nearest to, once the singer's own lean (evenly flat or sharp) is allowed for.
        var all = new TuneContext(new MusicalKey(0, false), null, 2, 0, Allowed: Enumerable.Repeat(true, 12).ToArray());
        var notes = VoiceTuner.Notes(pitch, all);
        if (notes.Count == 0) return null;
        // A long note doesn't say more about the key than a few ordinary ones do. The last one does: tunes like to end at home.
        var hist = new double[12];
        foreach (var n in notes) hist[Pc(n.Target)] += Math.Min(0.3, n.Seconds * n.Steady);
        var sum = hist.Sum();
        if (sum <= 0) return null;
        hist[Pc(notes[^1].Target)] += 0.1 * sum;
        double Inside(MusicalKey k) => hist.Where((_, i) => new TuneContext(k, null, 2, 0).InScale(i)).Sum() / hist.Sum();
        var best = VocalAnalyzer.KeyGuesses(hist, 24).MaxBy(k => k.Score + Inside(k.Key));
        return best is { Score: > 0.4 } ? best.Key : null;
    }

    static int Pc(int n) => ((n % 12) + 12) % 12;

    /// The share of the loud moments that have one clear pitch.
    static double Clarity(float[] x, PitchTrack pitch)
    {
        const int hop = 60;
        var level = new float[pitch.Midi.Length];
        for (var f = 0; f < level.Length; f++)
        {
            double e = 0;
            var a = Math.Max(0, f * hop - 200);
            var b = Math.Min(x.Length, f * hop + 200);
            for (var i = a; i < b; i++) e += x[i] * x[i];
            level[f] = (float)Math.Sqrt(e / Math.Max(1, b - a));
        }
        var loud = 0.15f * level.Order().ElementAt((int)((level.Length - 1) * 0.95));
        int voiced = 0, all = 0;
        for (var f = 0; f < level.Length; f++)
        {
            if (level[f] < loud) continue;
            all++;
            if (!float.IsNaN(pitch.Midi[f])) voiced++;
        }
        return all == 0 ? 0 : (double)voiced / all;
    }

    // ---------- the notes ----------

    static TuneContext Context(TuneSettings s) =>
        new(s.Key, null, 2, 0, Allowed: s.Notes is { Count: 12 } n && n.Any(x => x) ? n : null, Strict: s.Strict);

    /// The sung notes, with the note each one goes to under these settings, changes by hand included.
    public List<SungNote> Notes(TuneSettings s) => VoiceTuner.Notes(Pitch.From(s.A4), Context(s))
        .Select(n => s.Fixes.GetValueOrDefault(n.From)?.Note is { } to ? n with { Target = to } : n).ToList();

    /// Where the voice is after tuning, per frame, for the picture.
    public float[] TunedPitch(TuneSettings s)
    {
        var p = Pitch.From(s.A4);
        var c = VoiceTuner.Correction(p, VoiceTuner.Notes(p, Context(s)), s, Context(s));
        return p.Midi.Zip(c, (m, d) => m + d).ToArray();
    }

    // ---------- the sound ----------

    /// The tuned vocal. Dry, it has the channels, length and level of the recording, so it drops into the place it came from.
    public AudioBuffer Render(TuneSettings s, CancellationToken ct = default)
    {
        var ctx = Context(s);
        var pitch = Pitch.From(s.A4);
        var notes = VoiceTuner.Notes(pitch, ctx);
        var curve = VoiceTuner.Correction(pitch, notes, s, ctx);
        var from = Source(s);
        ct.ThrowIfCancellationRequested();
        var lead = new AudioBuffer(Audio.SampleRate, from.Select(c => shifter.Shift(t => VoiceTuner.Read(curve, t), source: c)).ToArray());
        ct.ThrowIfCancellationRequested();
        List<HarmonyVoice> voices = [];
        var tuning = new VocalTuning(1, s.Harmony, HarmonyWhere.Whole, s.HarmonyLevel);
        // The harmonies follow the notes the lead ends up on.
        if (tuning.Harmonizes) voices = VoiceTuner.Backing(shifter, Audio.SampleRate, pitch, Notes(s), tuning, ctx, out _);
        ct.ThrowIfCancellationRequested();
        if (s.Sound is null && voices.Count == 0)
        {
            if (lead.Peak() > 0.99f) lead.Gain(0.99f / lead.Peak());
            return lead;
        }
        return VocalChain.Process(lead, s.Sound ?? VocalSound.QuickPresets[0],
            new VocalChain.Options(Bpm, RumbleFilter: s.Sound is not null, Effects: s.Sound is not null), voices, tuning.HarmonyDb);
    }

    /// The recording as it was sung, as loud as the tuned one, or the louder of the two would seem better.
    public AudioBuffer AsSung(AudioBuffer tuned)
    {
        var plain = new AudioBuffer(Audio.SampleRate, Audio.Channels.Select(c => (float[])c.Clone()).ToArray());
        double want = Loudness.Integrated(tuned), have = Loudness.Integrated(plain);
        if (want > Loudness.Silence && have > Loudness.Silence) plain.Gain((float)Math.Pow(10, Math.Clamp(want - have, -24, 24) / 20));
        if (plain.Peak() > 0.99f) plain.Gain(0.99f / plain.Peak());
        return plain;
    }

    float[][] Source(TuneSettings s) => !s.Clean ? Audio.Channels : clean ??= Audio.Channels.Select(c => NoiseCleanup.Process((float[])c.Clone())).ToArray();
}
