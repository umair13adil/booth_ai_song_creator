using Booth.Core.Audio;
using Booth.Core.Music;

namespace Booth.Core.Breakdown;

/// Breaks a finished track down the way a DJ listens to one: the tempo and bar grid, the key, where each part starts and
/// how big it is, what the drums do, and how much the drums, the bass and the rest each carry. Everything is measured;
/// nothing of the track (its notes, melody or sound) is kept, only these numbers.
public static class TrackAnalyzer
{
    const double Rate = VocalAnalyzer.Rate;
    const int Win = 2048, Hop = 256;
    /// Analysis bins kept: up to 5 kHz (the analysis signal is low-passed there).
    const int Bins = (int)(5000 * Win / Rate);
    const double FrameSeconds = Hop / Rate;

    static double Hz(int bin) => bin * Rate / Win;
    static int Bin(double hz) => (int)Math.Round(hz * Win / Rate);

    public static TrackProfile Analyze(string wav, string name, CancellationToken ct = default) => Analyze(WavFile.Read(wav), name, ct);

    public static TrackProfile Analyze(AudioBuffer track, string name, CancellationToken ct = default)
    {
        if (track.Seconds < 8) throw new InvalidOperationException("That track is too short to break down. Bring at least 8 seconds of music.");
        if (track.Peak() < 0.001f) throw new InvalidOperationException("That track is silent. Pick another one.");
        var x = VocalAnalyzer.ToAnalysisRate(track);
        ct.ThrowIfCancellationRequested();
        var s = Spectrum(x, ct);
        var hats = HatOnsets(track, s.Frames);
        ct.ThrowIfCancellationRequested();

        // ---- tempo and bar grid ----
        var tempos = VocalAnalyzer.TempoGuesses(s.Flux, 1 / FrameSeconds);
        if (tempos.Count == 0) throw new InvalidOperationException("Booth couldn't find a steady beat in that track.");
        var tempo = tempos[0];
        var beat = 60 / tempo.Bpm;
        // A hit shows most in the frame whose window it enters a quarter of the way in (where the Hann window rises fastest).
        var firstBeat = tempo.FirstBeat + (Lead - Hop / 2.0) / Rate;
        var bar = 4 * beat;
        var downbeat = Downbeat(s, firstBeat, beat, track.Seconds);
        var firstBar = firstBeat + downbeat * beat;
        while (firstBar - bar > -0.05) firstBar -= bar;
        if (firstBar < 0 && firstBar > -0.08) firstBar = 0;
        if (firstBar < 0) firstBar += bar;
        // A last bar counts when most of it is there.
        var bars = Math.Max(1, (int)Math.Floor((track.Seconds - firstBar) / bar + 0.25));

        // ---- one row of numbers per bar ----
        var rows = Enumerable.Range(0, bars).Select(b => BarRow(s, hats, firstBar + b * bar, bar)).ToList();
        var energy = Normalized(rows.Select(r => 20 * Math.Log10(r.Rms + 1e-6)).ToArray());
        var key = BeatKey.Find(x) ?? FallbackKey(s);
        var groove = Groove(s, hats, firstBar, beat, bars);
        var layers = Layers(s);
        var brightness = Math.Clamp((rows.Where((_, i) => energy[i] > 0.3).Select(r => r.Centroid).DefaultIfEmpty(1000).Average() - 300) / 1500, 0, 1);
        var barsPerChord = BarsPerChord(rows, energy);

        // ---- parts ----
        var sections = Sections(rows, energy, firstBar, bar, groove, layers);
        var styles = StyleGuesses(tempo.Bpm, groove, layers, brightness, energy);
        return new TrackProfile
        {
            Name = name,
            Seconds = track.Seconds,
            Bpm = Math.Round(tempo.Bpm * 10) / 10,
            TempoConfidence = tempo.Confidence,
            FirstBar = firstBar,
            Bars = bars,
            Key = key,
            Sections = sections,
            Layers = layers,
            Groove = groove,
            Brightness = brightness,
            BarsPerChord = barsPerChord,
            BarEnergy = energy.Select(e => Math.Round(e, 3)).ToList(),
            Styles = styles,
        };
    }

    // ---------- the spectrum ----------

    sealed class Spec
    {
        public int Frames;
        public float[] Rms = [], Flux = [], LowFlux = [], SnareFlux = [];
        /// Energy per frame: percussive, harmonic below 150 Hz (bass), harmonic above (the rest).
        public float[] Perc = [], Bass = [], Music = [];
        public float[] Centroid = [];
        public float[][] Chroma = [];
    }

    static Spec Spectrum(float[] x, CancellationToken ct)
    {
        var frames = Math.Max(1, (x.Length - Win) / Hop);
        var window = Enumerable.Range(0, Win).Select(i => 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / Win)).ToArray();
        var mag = new float[frames][];
        var rms = new float[frames];
        Parallel.For(0, frames, new ParallelOptions { CancellationToken = ct }, () => (Re: new double[Win], Im: new double[Win]), (f, _, buf) =>
        {
            var p = f * Hop;
            double e = 0;
            for (var i = 0; i < Win; i++)
            {
                var v = p + i < x.Length ? x[p + i] : 0;
                e += v * v;
                buf.Re[i] = v * window[i];
                buf.Im[i] = 0;
            }
            rms[f] = (float)Math.Sqrt(e / Win);
            Fourier.Transform(buf.Re, buf.Im);
            var m = new float[Bins];
            for (var k = 0; k < Bins; k++) m[k] = (float)Math.Sqrt(buf.Re[k] * buf.Re[k] + buf.Im[k] * buf.Im[k]);
            mag[f] = m;
            return buf;
        }, _ => { });

        // A short time median keeps the bass notes harmonic; a wide frequency median catches the hits.
        var pmask = Hpss.PercussiveMask(mag, 17, 17, ct);
        int low = Bin(150), snareLo = Bin(150), snareHi = Bin(2500), chromaLo = Bin(55), chromaHi = Bin(1760);
        var pcOf = new int[Bins];
        for (var k = 0; k < Bins; k++) pcOf[k] = k < 1 ? -1 : (((int)Math.Round(69 + 12 * Math.Log2(Hz(k) / 440)) % 12) + 12) % 12;

        var s = new Spec
        {
            Frames = frames, Rms = rms, Flux = new float[frames], LowFlux = new float[frames], SnareFlux = new float[frames],
            Perc = new float[frames], Bass = new float[frames], Music = new float[frames], Centroid = new float[frames], Chroma = new float[frames][],
        };
        Parallel.For(0, frames, new ParallelOptions { CancellationToken = ct }, f =>
        {
            var m = mag[f];
            var prev = f > 0 ? mag[f - 1] : m;
            var pm = pmask[f];
            var pmPrev = f > 0 ? pmask[f - 1] : pm;
            double flux = 0, lowFlux = 0, snare = 0, perc = 0, bass = 0, music = 0, num = 0, den = 0;
            var chroma = new float[12];
            for (var k = 1; k < Bins; k++)
            {
                var d = Math.Log(1 + 100 * m[k]) - Math.Log(1 + 100 * prev[k]);
                if (d > 0)
                {
                    flux += d;
                    if (k < low) lowFlux += d;
                }
                if (k >= snareLo && k < snareHi)
                {
                    var dp = Math.Log(1 + 100 * m[k] * pm[k]) - Math.Log(1 + 100 * prev[k] * pmPrev[k]);
                    if (dp > 0) snare += dp;
                }
                double e = m[k] * (double)m[k], pe = e * pm[k], he = e - pe;
                perc += pe;
                if (k < low) bass += he; else music += he;
                num += Hz(k) * m[k];
                den += m[k];
                if (k >= chromaLo && k <= chromaHi) chroma[pcOf[k]] += (float)Math.Sqrt(he);
            }
            s.Flux[f] = (float)flux;
            s.LowFlux[f] = (float)lowFlux;
            s.SnareFlux[f] = (float)snare;
            s.Perc[f] = (float)perc;
            s.Bass[f] = (float)bass;
            s.Music[f] = (float)music;
            s.Centroid[f] = (float)(den > 0 ? num / den : 0);
            s.Chroma[f] = chroma;
        });
        return s;
    }

    /// Hi-hat and cymbal hits, from the track at its own rate (the analysis signal stops at 5 kHz): one value per analysis
    /// frame, the rise in energy above 6 kHz.
    static float[] HatOnsets(AudioBuffer track, int frames)
    {
        var onset = new float[frames];
        var rate = track.SampleRate;
        if (rate < 16000) return onset;
        var mono = track.Mono();
        var hp1 = Biquad.HighPass(rate, 6000);
        var hp2 = Biquad.HighPass(rate, 6000);
        hp1.Process(mono);
        hp2.Process(mono);
        var step = Hop * rate / Rate;
        var prev = 0.0;
        for (var f = 0; f < frames; f++)
        {
            var at = (int)((f * Hop + Lead) * rate / Rate);
            var n = (int)step;
            double e = 0;
            for (var i = 0; i < n && at + i < mono.Length; i++) e += mono[at + i] * mono[at + i];
            var v = Math.Log(1 + 1000 * Math.Sqrt(e / Math.Max(1, n)));
            onset[f] = (float)Math.Max(0, v - prev);
            prev = v;
        }
        return onset;
    }

    /// Where in a frame's window a hit shows most.
    const double Lead = 0.75 * Win;

    static int FrameAt(double seconds, int frames) => Math.Clamp((int)Math.Round((seconds * Rate - Win / 2.0) / Hop), 0, frames - 1);
    static int OnsetFrameAt(double seconds, int frames) => Math.Clamp((int)Math.Round((seconds * Rate - Lead) / Hop), 0, frames - 1);

    /// The strongest value within a frame of `seconds`.
    static double At(float[] series, double seconds)
    {
        var f = OnsetFrameAt(seconds, series.Length);
        var v = 0f;
        for (var i = Math.Max(0, f - 1); i <= Math.Min(series.Length - 1, f + 1); i++) v = Math.Max(v, series[i]);
        return v;
    }

    // ---------- bars ----------

    /// Which beat of the first four starts a bar: kicks land there, and the chords change there.
    static int Downbeat(Spec s, double firstBeat, double beat, double seconds)
    {
        double lowMean = Math.Max(1e-9, s.LowFlux.Average()), best = double.MinValue;
        var pick = 0;
        for (var p = 0; p < 4; p++)
        {
            double score = 0;
            var n = 0;
            for (var t = firstBeat + p * beat; t + beat < seconds; t += 4 * beat)
            {
                score += At(s.LowFlux, t) / lowMean + 1.5 * ChordChange(s, t, beat);
                n++;
            }
            if (n > 0 && score / n > best) { best = score / n; pick = p; }
        }
        return pick;
    }

    /// How different the notes are in the beat after `t` from the beat before it, 0..1.
    static double ChordChange(Spec s, double t, double beat)
    {
        var before = ChromaOver(s, t - beat, t);
        var after = ChromaOver(s, t, t + beat);
        return 1 - Cosine(before, after);
    }

    static double[] ChromaOver(Spec s, double from, double to)
    {
        var c = new double[12];
        int a = FrameAt(Math.Max(0, from), s.Frames), b = FrameAt(Math.Max(0, to), s.Frames);
        for (var f = a; f < Math.Max(a + 1, b); f++)
            for (var i = 0; i < 12; i++) c[i] += s.Chroma[f][i];
        return c;
    }

    static double Cosine(double[] a, double[] b)
    {
        double ab = 0, aa = 0, bb = 0;
        for (var i = 0; i < a.Length; i++) { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i]; }
        return aa <= 0 || bb <= 0 ? 1 : ab / Math.Sqrt(aa * bb);
    }

    sealed record Row(double Rms, double Perc, double Bass, double Music, double Centroid, double Hats, double[] Chroma)
    {
        public double Total => Perc + Bass + Music;
        public double PercShare => Total > 0 ? Perc / Total : 0;
        public double BassShare => Total > 0 ? Bass / Total : 0;
    }

    static Row BarRow(Spec s, float[] hats, double start, double bar)
    {
        int a = FrameAt(start, s.Frames), b = Math.Max(a + 1, FrameAt(start + bar, s.Frames));
        double rms = 0, perc = 0, bass = 0, music = 0, cen = 0, hatHits = 0;
        var chroma = new double[12];
        var hatGate = HatGate(hats);
        for (var f = a; f < b; f++)
        {
            rms += s.Rms[f] * (double)s.Rms[f];
            perc += s.Perc[f];
            bass += s.Bass[f];
            music += s.Music[f];
            cen += s.Centroid[f];
            if (hats[f] > hatGate && (f == 0 || hats[f] >= hats[f - 1]) && (f + 1 >= hats.Length || hats[f] > hats[f + 1])) hatHits++;
            for (var i = 0; i < 12; i++) chroma[i] += s.Chroma[f][i];
        }
        var n = b - a;
        var sum = chroma.Sum();
        if (sum > 0) for (var i = 0; i < 12; i++) chroma[i] /= sum;
        return new Row(Math.Sqrt(rms / n), perc / n, bass / n, music / n, cen / n, hatHits / 4, chroma);
    }

    static readonly System.Runtime.CompilerServices.ConditionalWeakTable<float[], object> Gates = new();

    /// A hit stands clearly above the hats' usual rise.
    static float HatGate(float[] hats)
    {
        if (Gates.TryGetValue(hats, out var g)) return (float)g;
        var mean = hats.Length == 0 ? 0 : hats.Average();
        var sd = hats.Length == 0 ? 0 : Math.Sqrt(hats.Average(v => (v - mean) * (v - mean)));
        var gate = (float)Math.Max(0.02, mean + 1.2 * sd);
        Gates.AddOrUpdate(hats, gate);
        return gate;
    }

    /// Each bar's loudness in dB mapped to 0..1, from the quiet end of the track (5%) to the loud end (95%).
    static double[] Normalized(double[] db)
    {
        var sorted = db.OrderBy(v => v).ToArray();
        double lo = sorted[(int)(0.05 * (sorted.Length - 1))], hi = sorted[(int)(0.95 * (sorted.Length - 1))];
        var span = Math.Max(4, hi - lo);
        return db.Select(v => Math.Clamp((v - lo) / span, 0, 1)).ToArray();
    }

    static MusicalKey? FallbackKey(Spec s)
    {
        var hist = new double[12];
        foreach (var c in s.Chroma) for (var i = 0; i < 12; i++) hist[i] += c[i];
        return VocalAnalyzer.KeyGuesses(hist) is [var best, var next, ..] && best.Score > 0.5 && best.Score - next.Score > 0.02 ? best.Key : null;
    }

    static double BarsPerChord(List<Row> rows, double[] energy)
    {
        var changes = 0;
        var counted = 0;
        for (var i = 1; i < rows.Count; i++)
        {
            if (energy[i] < 0.2 || energy[i - 1] < 0.2) continue;
            counted++;
            if (1 - Cosine(rows[i].Chroma, rows[i - 1].Chroma) > 0.12) changes++;
        }
        return counted == 0 ? 4 : Math.Round(Math.Clamp((double)counted / Math.Max(1, changes), 0.5, 8) * 2) / 2;
    }

    // ---------- groove and layers ----------

    static TrackGroove Groove(Spec s, float[] hats, double firstBar, double beat, int bars)
    {
        double snare3 = 0, snare24 = 0, straight = 0, swung = 0, hatCount = 0, hits = 0;
        int beats = 0, drumBars = 0, fourBars = 0;
        var gate = HatGate(hats);
        var fluxMean = s.Flux.Average();
        var fluxGate = fluxMean + Math.Sqrt(s.Flux.Average(v => (v - fluxMean) * (v - fluxMean)));
        var lowPeak = s.LowFlux.Max();
        for (var b = 0; b < bars; b++)
        {
            var t0 = firstBar + b * 4 * beat;
            if (t0 + 4 * beat > s.Frames * FrameSeconds) break;
            // A bar has a kick on every beat when each beat has a clear low hit and the offbeats don't.
            var on = Enumerable.Range(0, 4).Select(q => At(s.LowFlux, t0 + q * beat)).ToArray();
            var off = Enumerable.Range(0, 4).Select(q => At(s.LowFlux, t0 + (q + 0.5) * beat)).Average();
            if (on.Max() > 0.15 * lowPeak)
            {
                drumBars++;
                if (on.Min() > 1.6 * off && on.Min() > 0.1 * lowPeak) fourBars++;
            }
            snare3 += At(s.SnareFlux, t0 + 2 * beat);
            snare24 += (At(s.SnareFlux, t0 + beat) + At(s.SnareFlux, t0 + 3 * beat)) / 2;
            for (var q = 0; q < 4; q++)
            {
                var t = t0 + q * beat;
                straight += At(s.Flux, t + beat / 2);
                swung += At(s.Flux, t + beat * 2 / 3);
                int a = OnsetFrameAt(t, s.Frames), e = OnsetFrameAt(t + beat, s.Frames);
                for (var f = Math.Max(1, a); f < e && f + 1 < s.Frames; f++)
                {
                    if (hats[f] > gate && hats[f] >= hats[f - 1] && hats[f] > hats[f + 1]) hatCount++;
                    if (s.Flux[f] > fluxGate && s.Flux[f] >= s.Flux[f - 1] && s.Flux[f] > s.Flux[f + 1]) hits++;
                }
                beats++;
            }
        }
        if (beats == 0) return new TrackGroove();
        var four = drumBars > 0 && fourBars >= 0.6 * drumBars;
        // Hats are counted where there are drums.
        var drumBeats = Math.Max(4, drumBars * 4);
        return new TrackGroove
        {
            FourOnTheFloor = four,
            HalfTime = !four && snare3 > 1.4 * snare24,
            HatsPerBeat = Math.Round(hatCount / drumBeats * 10) / 10,
            Swing = Math.Round(Math.Clamp((swung / Math.Max(1e-9, swung + straight) - 0.5) * 2.5, 0, 1) * 100) / 100,
            Busyness = Math.Round(hits / drumBeats * 10) / 10,
        };
    }

    static TrackLayers Layers(Spec s)
    {
        double p = s.Perc.Sum(x => (double)x), b = s.Bass.Sum(x => (double)x), m = s.Music.Sum(x => (double)x);
        var t = p + b + m;
        return t <= 0 ? TrackLayers.None : new(Math.Round(p / t, 3), Math.Round(b / t, 3), Math.Round(m / t, 3));
    }

    // ---------- sections ----------

    static List<TrackSection> Sections(List<Row> rows, double[] energy, double firstBar, double bar, TrackGroove groove, TrackLayers layers)
    {
        var n = rows.Count;
        var feats = Features(rows, energy);
        var cuts = Boundaries(feats, n);
        var spans = new List<(int Start, int Bars)>();
        for (var i = 0; i < cuts.Count - 1; i++) spans.Add((cuts[i], cuts[i + 1] - cuts[i]));

        var means = spans.Select(sp => Mean(feats, sp.Start, sp.Start + sp.Bars)).ToList();
        var e = spans.Select(sp => energy.Skip(sp.Start).Take(sp.Bars).Average()).ToArray();
        var letters = Letters(means, e);
        var maxE = e.Max();
        var drumsLevel = spans.Select(sp => rows.Skip(sp.Start).Take(sp.Bars).Average(r => r.Perc)).ToArray();
        var bassLevel = spans.Select(sp => rows.Skip(sp.Start).Take(sp.Bars).Average(r => r.Bass)).ToArray();
        double maxDrums = Math.Max(1e-12, drumsLevel.Max()), maxBass = Math.Max(1e-12, bassLevel.Max());
        var rising = spans.Select(sp => Slope(energy, sp.Start, sp.Bars) > 0.015).ToArray();

        var parts = Enumerable.Repeat(TrackPart.Verse, spans.Count).ToArray();
        var median = e.OrderBy(v => v).ElementAt(e.Length / 2);
        var body = Enumerable.Range(0, spans.Count).ToList();
        if (spans.Count >= 3 && (e[0] < 0.6 * maxE || (spans[0].Bars <= 16 && e[0] < 0.75 * maxE) || (spans[0].Bars <= 8 && e[0] < median))) { parts[0] = TrackPart.Intro; body.Remove(0); }
        var last = spans.Count - 1;
        if (spans.Count >= 3 && (e[last] < 0.6 * maxE || (spans[last].Bars <= 16 && e[last] < 0.75 * maxE) || (spans[last].Bars <= 8 && e[last] < median))) { parts[last] = TrackPart.Outro; body.Remove(last); }
        if (body.Count > 0)
        {
            var big = body.GroupBy(i => letters[i]).OrderByDescending(g => g.Average(i => e[i]) + 0.05 * g.Count()).First().Key;
            var dance = groove.FourOnTheFloor || (groove.HatsPerBeat >= 3.5 && layers.Bass > 0.25);
            var chorusE = body.Where(i => letters[i] == big).Average(i => e[i]);
            foreach (var i in body.Where(i => letters[i] == big && e[i] >= 0.8 * chorusE)) parts[i] = dance ? TrackPart.Drop : TrackPart.Chorus;
            var choruses = 0;
            foreach (var i in body)
            {
                if (parts[i] is TrackPart.Chorus or TrackPart.Drop) { choruses++; continue; }
                var next = i + 1 < parts.Length ? parts[i + 1] : TrackPart.Outro;
                var leadsIn = next is TrackPart.Chorus or TrackPart.Drop || (i + 1 < letters.Length && letters[i + 1] == big);
                var low = e[i] < 0.55 * chorusE || drumsLevel[i] < 0.25 * maxDrums;
                if (leadsIn && spans[i].Bars <= 8 && rising[i]) parts[i] = TrackPart.Build;
                else if (choruses > 0 && low) parts[i] = TrackPart.Breakdown;
                else if (leadsIn && spans[i].Bars <= 8 && e[i] < e[i + 1]) parts[i] = TrackPart.Build;
                else if (choruses > 0 && letters.Count(l => l == letters[i]) == 1 && i >= spans.Count / 2) parts[i] = TrackPart.Bridge;
            }
        }

        var counts = new Dictionary<TrackPart, int>();
        var output = new List<TrackSection>();
        for (var i = 0; i < spans.Count; i++)
        {
            var p = parts[i];
            counts[p] = counts.GetValueOrDefault(p) + 1;
            var many = parts.Count(x => x == p) > 1;
            output.Add(new TrackSection
            {
                Part = p,
                Name = p.Title() + (many && counts[p] > 1 ? $" {counts[p]}" : ""),
                StartBar = spans[i].Start + 1,
                Bars = spans[i].Bars,
                StartSeconds = Math.Round((firstBar + spans[i].Start * bar) * 100) / 100,
                Seconds = Math.Round(spans[i].Bars * bar * 100) / 100,
                Energy = Math.Round(e[i] / Math.Max(1e-9, maxE), 3),
                Letter = letters[i],
                Drums = drumsLevel[i] >= 0.25 * maxDrums,
                Bass = bassLevel[i] >= 0.25 * maxBass,
                Rising = rising[i],
            });
        }
        return output;
    }

    /// Per bar: the notes, how loud, how much is drums and bass, how bright, the hats. Each scaled so they count alike.
    static double[][] Features(List<Row> rows, double[] energy)
    {
        var raw = rows.Select((r, i) => r.Chroma.Concat([energy[i] * 3, r.PercShare, r.BassShare, r.Hats / 4, r.Centroid / 3000]).ToArray()).ToArray();
        var dims = raw[0].Length;
        double[] weight = [.. Enumerable.Repeat(0.6, 12), 3, 2, 2, 1, 1];
        for (var d = 12; d < dims; d++)
        {
            var mean = raw.Average(v => v[d]);
            var sd = Math.Sqrt(raw.Average(v => (v[d] - mean) * (v[d] - mean)));
            foreach (var v in raw) v[d] = sd > 1e-9 ? (v[d] - mean) / sd * weight[d] / 3 : 0;
        }
        // Chroma is already a share of 1: scale it to sit beside the others.
        foreach (var v in raw) for (var d = 0; d < 12; d++) v[d] *= weight[d] * 4;
        return raw;
    }

    static double[] Mean(double[][] feats, int from, int to)
    {
        var m = new double[feats[0].Length];
        for (var i = from; i < to; i++) for (var d = 0; d < m.Length; d++) m[d] += feats[i][d] / (to - from);
        return m;
    }

    static double Distance(double[] a, double[] b) => Math.Sqrt(a.Zip(b, (p, q) => (p - q) * (p - q)).Sum());

    /// Where the parts change, as 0-based bar indexes, the start (0) and the end included. Changes go on four-bar phrases.
    static List<int> Boundaries(double[][] feats, int n)
    {
        var cuts = new List<int> { 0, n };
        if (n < 12) return cuts;
        // How much the bars after each phrase line differ from the bars before it: the sound over four bars, the notes over
        // eight (chords often cycle every eight bars, so four-bar halves of one cycle differ anyway).
        var novelty = new Dictionary<int, double>();
        for (var b = 4; b <= n - 4; b += 4)
        {
            var w = Math.Min(8, Math.Min(b, n - b));
            var sound = Distance(Mean(feats, b - 4, b)[12..], Mean(feats, b, b + 4)[12..]);
            var notes = Distance(Mean(feats, b - w, b)[..12], Mean(feats, b, b + w)[..12]);
            novelty[b] = sound + 0.5 * notes;
        }
        if (novelty.Count == 0) return cuts;
        // Most phrases are not changes, so the usual novelty is the floor and a change stands well above it.
        var sorted = novelty.Values.OrderBy(v => v).ToArray();
        var gate = Math.Max(2 * sorted[sorted.Length / 2], 0.15 * sorted[^1]);
        bool Fits(int b, int gap) => cuts.All(c => c == 0 || c == n ? Math.Abs(b - c) >= 4 : Math.Abs(b - c) >= gap);
        foreach (var (b, v) in novelty.OrderByDescending(p => p.Value))
        {
            if (v < gate) break;
            // Only the peaks: the line where the change is, not the phrases beside it.
            if (novelty.GetValueOrDefault(b - 4) > v || novelty.GetValueOrDefault(b + 4) > v) continue;
            // Intros and outros may be four bars; parts in between are eight or more.
            var edge = b <= 4 || b >= n - 4;
            if (Fits(b, edge ? 4 : 8) && (edge || cuts.All(c => c is 0 || c == n || Math.Abs(b - c) >= 8)) && (b < 8 || b - 4 >= 4)) cuts.Add(b);
        }
        cuts.Sort();
        // Nothing runs longer than 32 bars without a look for where it changes.
        for (var i = 0; i < cuts.Count - 1; i++)
        {
            if (cuts[i + 1] - cuts[i] <= 32) continue;
            var inside = novelty.Where(p => p.Key - cuts[i] >= 8 && cuts[i + 1] - p.Key >= 8).OrderByDescending(p => p.Value).Select(p => p.Key).FirstOrDefault();
            if (inside == 0) inside = cuts[i] + 16;
            cuts.Insert(i + 1, inside);
            i--;
        }
        return cuts;
    }

    /// Parts that sound alike get the same letter.
    static char[] Letters(List<double[]> means, double[] energy)
    {
        var letters = new char[means.Count];
        if (means.Count == 0) return letters;
        var pairs = new List<double>();
        for (var i = 0; i < means.Count; i++) for (var j = i + 1; j < means.Count; j++) pairs.Add(Distance(means[i], means[j]));
        var gate = pairs.Count == 0 ? 0 : 0.35 * pairs.Average();
        var firsts = new List<(char Letter, double[] Mean, double Energy)>();
        for (var i = 0; i < means.Count; i++)
        {
            // A part that is much louder or quieter is a different part, however alike its notes.
            var near = firsts.Where(f => Math.Abs(f.Energy - energy[i]) < 0.2).Select(f => (f.Letter, D: Distance(f.Mean, means[i]))).OrderBy(f => f.D).FirstOrDefault();
            if (near.Letter != default && near.D < gate) letters[i] = near.Letter;
            else
            {
                letters[i] = (char)('A' + Math.Min(25, firsts.Count));
                firsts.Add((letters[i], means[i], energy[i]));
            }
        }
        return letters;
    }

    static double Slope(double[] y, int from, int count)
    {
        if (count < 2) return 0;
        double mx = (count - 1) / 2.0, my = 0;
        for (var i = 0; i < count; i++) my += y[from + i] / count;
        double num = 0, den = 0;
        for (var i = 0; i < count; i++) { num += (i - mx) * (y[from + i] - my); den += (i - mx) * (i - mx); }
        return num / den;
    }

    // ---------- styles ----------

    static List<StyleGuess> StyleGuesses(double bpm, TrackGroove g, TrackLayers l, double bright, double[] energy)
    {
        var drive = Math.Clamp(0.35 * Math.Min(1, l.Drums * 2.5) + 0.35 * Math.Min(1, g.Busyness / 3) + 0.3 * bright, 0, 1);
        var guesses = new List<StyleGuess>();
        foreach (var genre in GenreInfo.All)
        {
            var r = genre.Recipe();
            double TempoFit(double t) => t >= r.Tempo.Low && t <= r.Tempo.High ? 1 : Math.Exp(-Math.Min(Math.Abs(t - r.Tempo.Low), Math.Abs(t - r.Tempo.High)) / 8);
            var tempo = Math.Max(TempoFit(bpm), r.TwoSpeeds ? Math.Max(TempoFit(bpm * 2), TempoFit(bpm / 2)) : 0);
            var score = 1.2 * tempo + (1 - Math.Abs(drive - r.Energy));
            var why = new List<string>();
            if (tempo > 0.9) why.Add($"{Math.Round(bpm)} BPM suits it");
            switch (genre)
            {
                case Genre.House when g.FourOnTheFloor: score += 1.3; why.Add("a kick on every beat"); break;
                case Genre.Trap when g.HatsPerBeat >= 3.5: score += 0.8 + (l.Bass > 0.25 ? 0.4 : 0); why.Add("fast hi-hats"); if (l.Bass > 0.25) why.Add("heavy low end"); break;
                case Genre.Trap or Genre.Rnb or Genre.HipHop when g.HalfTime: score += 0.4; why.Add("a half-time backbeat"); break;
                case Genre.Lofi when bright < 0.4: score += 0.5 + (g.Swing > 0.3 ? 0.3 : 0); why.Add("a dark, soft sound"); if (g.Swing > 0.3) why.Add("a lazy swing"); break;
                case Genre.HipHop when g.Swing > 0.3: score += 0.4; why.Add("swung drums"); break;
                case Genre.Jazz when g.Swing > 0.4 && l.Drums < 0.35: score += 0.7; why.Add("swing and open space"); break;
                case Genre.Ballad or Genre.Acoustic when l.Drums < 0.15: score += 0.7; why.Add("very light drums"); break;
                case Genre.Rock when bright > 0.6 && l.Drums > 0.3 && !g.FourOnTheFloor: score += 0.5; why.Add("bright and driving"); break;
                case Genre.Funk when g.HatsPerBeat >= 3 && l.Bass > 0.2 && g.Swing < 0.35: score += 0.4; why.Add("busy sixteenths and bass"); break;
                case Genre.Afrobeats when g.Busyness >= 2.5 && g.Swing < 0.4: score += 0.3; why.Add("a busy, rolling groove"); break;
                case Genre.Reggaeton when g.FourOnTheFloor && bpm is >= 84 and <= 104: score += 0.9; why.Add("a steady kick at a reggaeton tempo"); break;
                case Genre.Pop: score += 0.15; break;
            }
            if (g.FourOnTheFloor && genre is not (Genre.House or Genre.Pop or Genre.Reggaeton)) score -= 0.4;
            if (why.Count == 0) why.Add(r.Title + " sits near its feel");
            guesses.Add(new StyleGuess(genre, Math.Round(score, 3), Capital(string.Join(", ", why.Take(3)))));
        }
        return guesses.OrderByDescending(x => x.Score).Take(4).ToList();
    }

    static string Capital(string s) => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];
}
