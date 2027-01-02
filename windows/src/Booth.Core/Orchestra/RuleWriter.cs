namespace Booth.Core.Orchestra;

/// Writes an idiomatic phrase for an instrument with no AI at all. It is each agent's reflex: the phrase the band
/// plays when the model is late, gave something unreadable, or isn't there. Repeating ostinatos are at home in
/// this style, so the fallback sounds like a choice, not a failure.
public static class RuleWriter
{
    public static Phrase Write(Instrument instrument, int bars, int energy, PartRole role, bool holdsMotif, int[] motif, int seed,
        OrchestraStyle style = OrchestraStyle.EpicHybrid)
    {
        if (role == PartRole.Rest) return new Phrase { Bars = bars, Rhythm = new string('.', bars * 16), Degrees = [], Dynamic = 0 };
        var e = Math.Clamp(energy, 0, 10);
        var dyn = Math.Clamp(0.35 + e * 0.06, 0.3, 0.95);
        var palette = OrchestraPalette.For(style);
        var (rhythm, degrees, octave) = instrument switch
        {
            Instrument.Strings when palette.Strings == StringsVoice.Pizzicato => Pizzicato(bars, e, seed),
            Instrument.Strings when style == OrchestraStyle.KDramaBallad && e < 6 => (Repeat("x-------x-------", bars), new[] { 1, 3, 5, 3 }, 3),
            Instrument.Strings => Strings(bars, e, seed),
            Instrument.Percussion when palette.Drums == DrumsVoice.Janggu => Janggu(bars, e),
            Instrument.Percussion when palette.Drums == DrumsVoice.Dhol => Dhol(bars, e),
            Instrument.Synth when palette.Bed == BedVoice.Drone => Drone(bars, e),
            Instrument.Brass => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: true, instrument) : Swells(bars, e),
            Instrument.Percussion => Percussion(bars, e, seed),
            Instrument.Synth => Synth(bars, e, seed),
            Instrument.LowStrings => LowStrings(bars, e),
            Instrument.Horns => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: true, instrument) : Horns(bars, e),
            Instrument.Woodwinds => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: e < 4, instrument) : Winds(bars, e, seed),
            Instrument.Timpani => Timpani(bars, e),
            Instrument.Harp => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: false, instrument) : Harp(bars, e, seed),
            Instrument.Choir => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: true, instrument) : Choir(bars, e),
            _ => holdsMotif || role == PartRole.Lead ? MotifLine(bars, motif, slow: e > 3, instrument) : PianoBed(bars),
        };
        return new Phrase { Bars = bars, Rhythm = rhythm, Degrees = degrees, Octave = octave, Dynamic = dyn, Articulation = "normal" };
    }

    static string Repeat(string bar, int bars) => string.Concat(Enumerable.Repeat(bar, bars));

    static (string, int[], int) Strings(int bars, int e, int seed)
    {
        if (e <= 2) return (Repeat("x---------------", bars), [1, 5, 3, 1], 3);
        if (e <= 5) return (Repeat("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 1, 5, 1, 1, 1, 6, 5] : [1, 1, 5, 1, 3, 1, 5, 1], 3);
        // The driving 16ths of a hybrid score: root pedal with a moving upper note.
        int[][] cells = [[1, 1, 5, 1, 1, 1, 6, 1], [1, 1, 5, 1, 3, 1, 5, 1], [1, 8, 5, 8, 1, 8, 6, 8]];
        var cell = cells[seed % 3];
        return (Repeat("xxxxxxxxxxxxxxxx", bars), cell, e >= 8 ? 3 : 2);
    }

    static (string, int[], int) Swells(int bars, int e)
    {
        if (e <= 3) return (Repeat(".......x-------.", bars), [1, 5], 2);
        return (Repeat("X-------x-------", bars), [1, 5, 1, 3], 2);
    }

    static (string, int[], int) MotifLine(int bars, int[] motif, bool slow, Instrument i)
    {
        var m = motif.Length > 0 ? motif : [1, 5, 4, 3];
        // Motif degrees are of the key; played over the tonic chord they stay as they are. Long notes when slow.
        var perNote = slow ? 8 : 4;
        var steps = bars * 16;
        var sb = new System.Text.StringBuilder();
        var count = 0;
        while (sb.Length < steps)
        {
            if (count < m.Length) { sb.Append(count == 0 ? 'X' : 'x'); sb.Append('-', perNote - 1); count++; }
            else sb.Append('.');
        }
        return (sb.ToString()[..steps], m, i.HomeOctave() + (i == Instrument.Brass ? 1 : 0));
    }

    static (string, int[], int) Pizzicato(int bars, int e, int seed)
    {
        if (e <= 3) return (Repeat("x...x...x...x...", bars), [5, 5, 6, 5], 4);
        if (e <= 6) return (Repeat("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 1, 2, 1, 1, 1, 2, 1] : [5, 5, 6, 5, 5, 5, 4, 5], 3);
        return (Repeat("xxxxxxxxxxxxxxxx", bars), [1, 2, 1, 2, 1, 2, 1, 7], 3);
    }

    /// Janggu: the deep side (1) on the strong beats, the sharp side (2) between, in a flowing dance feel.
    static (string, int[], int) Janggu(int bars, int e)
    {
        var bar = e switch { <= 3 => "X.....x.X.....x.", <= 6 => "X..x..x.X.x...x.", _ => "X.xxX.x.X.xxX.xx" };
        return Strokes(Repeat(bar, bars));
    }

    /// Dhol: a steady chaal, then the driving dhamaal at the top.
    static (string, int[], int) Dhol(int bars, int e)
    {
        var bar = e switch { <= 3 => "X.......x.......", <= 6 => "X..x..x.X..x..x.", _ => "X.xxX.xxX.xxX.xx" };
        return Strokes(Repeat(bar, bars));
    }

    static (string, int[], int) Strokes(string rhythm)
    {
        var strokes = new List<int>();
        for (var i = 0; i < rhythm.Length; i++)
            if (rhythm[i] is 'x' or 'X') strokes.Add(rhythm[i] == 'X' || i % 8 == 0 ? Drums.TaikoLow : Drums.TaikoHigh);
        return (rhythm, strokes.ToArray(), 2);
    }

    /// A drone: the root held across the phrase, and the fifth added when it gets loud.
    static (string, int[], int) Drone(int bars, int e)
    {
        var steps = bars * 16;
        if (e < 7 || bars < 2) return ("x" + new string('-', steps - 1), [1], 2);
        var half = steps / 2;
        return ("x" + new string('-', half - 1) + "x" + new string('-', steps - half - 1), [1, 5], 2);
    }

    static (string, int[], int) PianoBed(int bars) => (Repeat("x.......x.......", bars), [1, 5, 3, 5], 4);

    static (string, int[], int) Percussion(int bars, int e, int seed)
    {
        string bar = e switch
        {
            <= 3 => "x...............",
            <= 5 => "X.......x.......",
            <= 7 => seed % 2 == 0 ? "X.....x.X.......": "X.......X..x.x..",
            _ => "X..xX..xX.xxX.xx",
        };
        var rhythm = Repeat(bar, Math.Max(1, bars - 1));
        // The last bar of a phrase carries a fill when it's loud enough.
        rhythm += bars > 1 ? (e >= 6 ? "X.x.x.xxX.xxxxxx" : bar) : "";
        var hits = rhythm.Count(c => c is 'x' or 'X');
        var drums = Enumerable.Range(0, hits).Select(i => i % 4 == 0 ? Drums.TaikoLow : i % 4 == 2 ? Drums.TaikoHigh : e >= 7 ? Drums.Toms : Drums.TaikoHigh).ToArray();
        if (e >= 8 && drums.Length > 0) drums[0] = Drums.Swell;
        return (rhythm, drums, 2);
    }

    static (string, int[], int) LowStrings(int bars, int e) => e switch
    {
        <= 2 => (Repeat("x---------------", bars), [1], 2),
        <= 5 => (Repeat("x-------x-------", bars), [1, 5], 2),
        <= 7 => (Repeat("x...x...x...x...", bars), [1, 1, 5, 1], 2),
        _ => (Repeat("x.x.x.x.x.x.x.x.", bars), [1, 1, 1, 8, 1, 1, 5, 1], 2),
    };

    static (string, int[], int) Horns(int bars, int e) => e switch
    {
        <= 3 => (Repeat("x---------------", bars), [3, 5], 3),
        <= 6 => (Repeat("x-------x-------", bars), [3, 5, 5, 3], 3),
        _ => (Repeat("X-------x---x---", bars), [1, 3, 5], 3),
    };

    static (string, int[], int) Winds(int bars, int e, int seed)
    {
        if (e <= 2) return (Repeat("........x-------", bars), [5, 3], 5);
        if (e <= 5) return (Repeat("x.x.x.x.........", bars), seed % 2 == 0 ? [1, 3, 5, 8] : [8, 5, 3, 5], 5);
        return (Repeat("xxxxxxxx........", bars), [1, 3, 5, 8, 10, 8, 5, 3], 5);
    }

    /// Timpani: a hit on the downbeat, the fifth answering, and a roll into the next phrase when it's loud.
    static (string, int[], int) Timpani(int bars, int e)
    {
        var bar = e <= 7 ? "X.......x......." : "X...x...X...x...";
        var rhythm = Repeat(bar, Math.Max(1, bars - 1));
        if (bars > 1) rhythm += e >= 7 ? "xxxxxxxxxxxxxxX." : bar;
        var hits = rhythm.Count(c => c is 'x' or 'X');
        var degrees = Enumerable.Range(0, hits).Select(k => k % 2 == 0 ? 1 : 5).ToArray();
        return (rhythm, degrees, 2);
    }

    static (string, int[], int) Harp(int bars, int e, int seed)
    {
        if (e <= 3) return (Repeat("x...x...x...x...", bars), [1, 5, 8, 10], 3);
        if (e <= 6) return (Repeat("x.x.x.x.x.x.x.x.", bars), seed % 2 == 0 ? [1, 3, 5, 8, 10, 12, 15, 12] : [1, 5, 8, 10, 8, 5, 3, 5], 3);
        return (Repeat("xxxxxxxx........", bars), [1, 2, 3, 5, 6, 8, 9, 10], 3);
    }

    static (string, int[], int) Choir(int bars, int e) => e <= 6
        ? (Repeat("x---------------", bars), [1, 3, 5, 3], 4)
        : (Repeat("X-------x-------", bars), [1, 5, 3, 8], 4);

    static (string, int[], int) Synth(int bars, int e, int seed)
    {
        if (e <= 3) return (Repeat("x---------------", bars), [1], 1);
        if (e <= 6) return (Repeat("x.x.x.x.x.x.x.x.", bars), [1], 1);
        return (Repeat(seed % 2 == 0 ? "x.xxx.xxx.xxx.xx" : "xxxxxxxxxxxxxxxx", bars), [1, 1, 1, 8], 1);
    }
}
