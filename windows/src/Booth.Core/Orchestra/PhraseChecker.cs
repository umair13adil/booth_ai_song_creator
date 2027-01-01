using Booth.Core.Music;

namespace Booth.Core.Orchestra;

/// One note the band will play. Steps are 16th notes counted from bar 1, beat 1 (step 0).
public readonly record struct OrchestraNote(Instrument Instrument, long Step, int Steps, int Midi, int Velocity, bool Accent);

/// A phrase that passed the checker, with what the checker had to change.
public sealed record CheckedPhrase(Phrase Phrase, IReadOnlyList<string> Fixes)
{
    public int Hits => Phrase.Rhythm.Count(c => c is 'x' or 'X');
}

/// Holds every phrase an agent writes to the music's rules: the right length, in the key, inside the instrument's
/// range, and no busier than the energy allows. A phrase it can't read at all comes back null, and the band plays
/// the fallback instead. Small models get details wrong often; the checker fixes what it can so the music still works.
public static class PhraseChecker
{
    public const int StepsPerBar = 16;

    public static CheckedPhrase? Check(Phrase? p, Instrument instrument, int bars, int energy, PartRole role)
    {
        if (p is null) return null;
        var fixes = new List<string>();
        var raw = new string((p.Rhythm ?? "").Where(c => c is 'x' or 'X' or '-' or '.').ToArray());
        if (raw.Length == 0 || !raw.Any(c => c is 'x' or 'X')) return role == PartRole.Rest ? Silent(bars, fixes) : null;

        var want = bars * StepsPerBar;
        if (raw.Length != want)
        {
            fixes.Add($"rhythm was {raw.Length} steps, needed {want}");
            // A whole number of bars too short is repeated, as a musician would loop a figure; otherwise pad with rests.
            var sb = new System.Text.StringBuilder(raw);
            if (raw.Length < want && raw.Length % StepsPerBar == 0) while (sb.Length < want) sb.Append(raw);
            while (sb.Length < want) sb.Append('.');
            raw = sb.ToString()[..want];
        }
        // A hold at the very start has nothing to hold.
        if (raw[0] == '-') raw = "." + raw[1..];

        if (role == PartRole.Rest) return Silent(bars, fixes);

        var chars = raw.ToCharArray();
        var cap = Cap(instrument, energy, role);
        for (var bar = 0; bar < bars; bar++)
        {
            var hits = Enumerable.Range(bar * StepsPerBar, StepsPerBar).Where(i => chars[i] is 'x' or 'X').ToList();
            if (hits.Count <= cap) continue;
            // Drop the weakest beats first, accents last.
            foreach (var i in hits.OrderBy(i => chars[i] == 'X' ? 1 : 0).ThenBy(i => Strength(i % StepsPerBar)).Take(hits.Count - cap))
            {
                chars[i] = '.';
                for (var j = i + 1; j < chars.Length && chars[j] == '-'; j++) chars[j] = '.';
            }
            fixes.Add($"bar {bar + 1} thinned to {cap} notes for energy {energy}");
        }
        var rhythm = new string(chars);
        var count = rhythm.Count(c => c is 'x' or 'X');

        var degrees = (p.Degrees ?? []).Select(d => instrument == Instrument.Percussion ? Math.Clamp(d, 1, 5) : Math.Clamp(d, 1, 15)).ToArray();
        if (degrees.Length == 0) { degrees = [1]; fixes.Add("no pitches, played the root"); }
        if (degrees.Length != count)
            degrees = Enumerable.Range(0, count).Select(i => degrees[i % degrees.Length]).ToArray();

        var (low, high) = instrument.Range();
        var octave = p.Octave == 0 ? instrument.HomeOctave() : Math.Clamp(p.Octave, (low / 12) - 1, (high / 12) - 1);
        var dynamic = double.IsFinite(p.Dynamic) ? Math.Clamp(p.Dynamic, 0.1, 1) : 0.7;
        return new CheckedPhrase(p with { Bars = bars, Rhythm = rhythm, Degrees = degrees, Octave = octave, Dynamic = dynamic }, fixes);
    }

    static CheckedPhrase Silent(int bars, List<string> fixes) =>
        new(new Phrase { Bars = bars, Rhythm = new string('.', bars * StepsPerBar), Degrees = [], Dynamic = 0 }, fixes);

    /// Most notes a bar may hold.
    public static int Cap(Instrument i, int energy, PartRole role)
    {
        var e = Math.Clamp(energy, 0, 10) / 10.0;
        var r = role == PartRole.Lead ? 1.0 : 0.85;
        return Math.Max(1, (int)Math.Round(i.MaxHits() * (0.25 + 0.75 * e) * r));
    }

    /// How strong a step of the bar is: downbeats 4, beats 3, 8ths 2, 16ths 1.
    public static int Strength(int step) => step == 0 ? 4 : step % 4 == 0 ? 3 : step % 2 == 0 ? 2 : 1;

    /// The pitch of a degree counted from the chord's root (both 1-based), in `octave` (C4 = octave 4 = MIDI 60).
    public static int Pitch(MusicalKey key, int chordDegree, int degree, int octave)
    {
        var scale = Score.Leitmotif.Scale(key);
        var index = (Math.Clamp(chordDegree, 1, 7) - 1) + (Math.Max(1, degree) - 1);
        return 12 * (octave + 1) + key.Root + scale[index % 7] + 12 * (index / 7);
    }

    /// The notes of a checked phrase that starts on `startBar`, under the plan's chords.
    public static List<OrchestraNote> Notes(CheckedPhrase c, Instrument instrument, int startBar, ScorePlan plan, double dynamicScale = 1)
    {
        var p = c.Phrase;
        var notes = new List<OrchestraNote>();
        var (low, high) = instrument.Range();
        var baseStep = (long)(startBar - 1) * StepsPerBar;
        var d = 0;
        var palette = plan.Brief.Palette;
        var pentatonic = plan.Brief.Style == OrchestraStyle.GugakFusion && instrument != Instrument.Percussion;
        for (var i = 0; i < p.Rhythm.Length; i++)
        {
            var ch = p.Rhythm[i];
            if (ch is not ('x' or 'X')) continue;
            var len = 1;
            while (i + len < p.Rhythm.Length && p.Rhythm[i + len] == '-') len++;
            var degree = p.Degrees.Length == 0 ? 1 : p.Degrees[d++ % p.Degrees.Length];
            int midi;
            if (instrument == Instrument.Percussion) midi = Drums.Midi(degree, palette.Drums);
            else
            {
                var bar = startBar + i / StepsPerBar;
                midi = Pitch(plan.Brief.Key, plan.ChordAt(bar), degree, p.Octave);
                if (pentatonic) midi = OrchestraPreset.Pentatonic(midi, plan.Brief.Key);
                while (midi < low) midi += 12;
                while (midi > high) midi -= 12;
            }
            var accent = ch == 'X';
            var vel = (int)Math.Round(127 * Math.Clamp(p.Dynamic * dynamicScale * (accent ? 1.15 : 0.9), 0.05, 1));
            notes.Add(new OrchestraNote(instrument, baseStep + i, len, midi, Math.Clamp(vel, 1, 127), accent));
        }
        return notes;
    }
}
