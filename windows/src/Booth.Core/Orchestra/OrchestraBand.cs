using System.Collections.Concurrent;
using Booth.Core.Live;

namespace Booth.Core.Orchestra;

/// A note that sounded, for the stage's animation and the MIDI export. Bar and step are the performance's own
/// (after any jumps), so a recording plays back exactly as it was heard.
public readonly record struct PlayedNote(Instrument Instrument, int Bar, int Step, int Steps, int Midi, int Velocity, bool Accent);

/// The orchestra's audio: reads the score board one bar ahead and plays it on the sample clock, the way JamBand does.
/// The clock is the sample counter, so the band never drifts and never waits for an agent: if a phrase is missing
/// the Conductor has already put a fallback there. Everything here is fast enough for the audio callback.
public sealed class OrchestraBand
{
    public ScoreBoard Board { get; }
    public int SampleRate { get; }
    public const int CountInBars = 2;
    public const int MaxVoices = 96;

    readonly object gate = new();
    readonly List<(long At, OrchestraVoice Voice)> pending = [];
    readonly List<OrchestraVoice> voices = [];
    readonly LiveReverb hall;
    readonly long barSamples, lookAhead;
    readonly double stepSamples;
    long pos;
    int nextBar = 1;                 // the performance bar planned next
    int planBarNext = 1;             // which plan bar it plays
    int? jumpTo;
    uint seed = 1;
    /// Master level into a soft limiter: the full orchestra at its peak lands near -12 dBFS RMS with headroom.
    const double Master = 0.25;
    readonly double[] levels = new double[InstrumentInfo.All.Length];
    readonly List<PlayedNote> played = [];
    readonly OrchestraPalette palette;

    /// Notes as they start, for the stage (drained by the UI; never grows past a few seconds of notes).
    public ConcurrentQueue<PlayedNote> Started { get; } = new();
    /// The mix and each instrument, for the spectrogram.
    public SpectrumTap Tap { get; }

    public OrchestraBand(ScoreBoard board, int sampleRate = 48000)
    {
        Board = board;
        SampleRate = sampleRate;
        barSamples = (long)Math.Round(board.Plan.Brief.BarSeconds * sampleRate);
        stepSamples = barSamples / 16.0;
        lookAhead = (long)(0.15 * sampleRate);
        hall = new LiveReverb(sampleRate, 0.9, 0.4);
        Tap = new SpectrumTap(sampleRate);
        palette = board.Plan.Brief.Palette;
    }

    public long Position => Interlocked.Read(ref pos);
    public double Seconds => (double)Position / SampleRate;

    /// The plan bar that is sounding now (0 during the count-in).
    public int PlanBar { get; private set; }
    /// The performance bar sounding now (0 during the count-in).
    public int Bar { get; private set; }
    /// Beat 0..3 within the bar, for the stage.
    public double Beat => Bar == 0 ? 0 : ((Position - (long)(CountInBars * barSamples)) % barSamples) / (double)barSamples * 4;
    public bool Finished { get; private set; }

    /// Jump to the plan bar `bar` at the next phrase edge.
    public void JumpTo(int bar) { lock (gate) jumpTo = Math.Clamp(bar, 1, Board.Plan.TotalBars); }

    /// The plan bar that will be planned next: the Conductor keeps phrases ready from here.
    public int NextPlanBar { get { lock (gate) return planBarNext; } }

    /// Recent loudness of each instrument, 0..1, for the meters.
    public double Level(Instrument i) { lock (gate) return Math.Min(1, levels[(int)i] * 2.5); }

    public List<PlayedNote> Played { get { lock (gate) return played.ToList(); } }

    /// Which plan bar each performance bar played (jumps make them differ).
    public Dictionary<int, int> BarMap { get { lock (gate) return new Dictionary<int, int>(barMap); } }

    /// Fills `frames` stereo frames (interleaved) from buffer[offset].
    public void Render(float[] buffer, int offset, int frames)
    {
        lock (gate)
        {
            var instCount = levels.Length;
            Span<double> peak = stackalloc double[instCount];
            for (var f = 0; f < frames; f++)
            {
                var p = pos + f;
                var countIn = CountInBars * barSamples;
                if (!Finished && p >= countIn + (nextBar - 1) * barSamples - lookAhead) PlanNextBar(countIn + (nextBar - 1) * barSamples);
                if (p < countIn && p % (barSamples / 4) == 0) Tick(p, p % barSamples == 0);

                for (var i = pending.Count - 1; i >= 0; i--)
                    if (pending[i].At <= p)
                    {
                        if (voices.Count >= MaxVoices) voices.RemoveAt(0);
                        voices.Add(pending[i].Voice);
                        pending.RemoveAt(i);
                    }

                double l = 0, r = 0, send = 0;
                for (var v = voices.Count - 1; v >= 0; v--)
                {
                    var voice = voices[v];
                    var y = voice.Next();
                    var pan = voice.Pan;
                    l += y * (1 - Math.Max(0, pan));
                    r += y * (1 + Math.Min(0, pan));
                    send += y * voice.Send;
                    var inst = (int)voice.Instrument;
                    peak[inst] = Math.Max(peak[inst], Math.Abs(y));
                    Tap.Add(voice.Instrument, (float)y);
                    if (voice.Done) voices.RemoveAt(v);
                }
                var (wl, wr) = hall.Next((float)send);
                var ol = (float)Math.Tanh((l + wl * 6) * Master);
                var or = (float)Math.Tanh((r + wr * 6) * Master);
                buffer[offset + 2 * f] = ol;
                buffer[offset + 2 * f + 1] = or;
                Tap.AddMix((ol + or) * 0.5f);
                Tap.Advance();
            }
            for (var i = 0; i < instCount; i++) levels[i] = Math.Max(levels[i] * Math.Pow(0.5, frames / (0.15 * SampleRate)), peak[i]);
            Interlocked.Add(ref pos, frames);
            UpdateBar();
        }
    }

    void UpdateBar()
    {
        var countIn = CountInBars * barSamples;
        var p = pos;
        if (p < countIn) { Bar = 0; PlanBar = 0; return; }
        var bar = (int)((p - countIn) / barSamples) + 1;
        if (bar == Bar) return;
        Bar = bar;
        PlanBar = barMap.TryGetValue(bar, out var pb) ? pb : PlanBar;
        // The board only needs what is still to come, and what the agents read back.
        if (bar % 16 == 0) Board.Trim(PlanBar - 2 * Board.PhraseBars);
        if (played.Count > 20000) played.RemoveRange(0, played.Count - 20000);
    }

    readonly Dictionary<int, int> barMap = [];

    /// Plans the performance bar `nextBar`, which starts at sample `start`.
    void PlanNextBar(long start)
    {
        // A jump lands on a phrase edge of the plan.
        if (jumpTo is { } j && (planBarNext - 1) % Board.PhraseBars == 0)
        {
            planBarNext = Board.PhraseStart(j);
            jumpTo = null;
        }
        if (planBarNext > Board.Plan.TotalBars) { Finished = true; return; }
        barMap[nextBar] = planBarNext;
        foreach (var n in Board.NotesFor(planBarNext))
        {
            var stepInBar = (int)(n.Step % PhraseChecker.StepsPerBar);
            var at = start + (long)(stepInBar * stepSamples);
            var seconds = n.Steps * stepSamples / SampleRate;
            pending.Add((at, new OrchestraVoice(n.Instrument, n.Midi, n.Velocity, seconds, n.Accent, SampleRate, seed++, palette)));
            var pn = new PlayedNote(n.Instrument, nextBar, stepInBar, n.Steps, n.Midi, n.Velocity, n.Accent);
            played.Add(pn);
            Started.Enqueue(pn);
        }
        while (Started.Count > 512) Started.TryDequeue(out _);
        nextBar++;
        planBarNext++;
    }

    /// The count-in: a soft tick on each beat, louder on the first.
    void Tick(long at, bool first) =>
        pending.Add((at, new OrchestraVoice(Instrument.Percussion, 36, first ? 70 : 40, 0.1, false, SampleRate, seed++)));

    /// Plays recorded notes again, offline, for saving a WAV: the same sounds, with no board and no agents.
    public static float[] RenderOffline(IReadOnlyList<PlayedNote> notes, int bpm, int sampleRate, int tailSeconds = 4, OrchestraPalette? palette = null) =>
        RenderOfflineDetailed(notes, bpm, sampleRate, tailSeconds, palette).Stereo;

    /// The same, plus how loud each instrument is at each video frame (`fps` a second), for the short's animation.
    public static OfflineRender RenderOfflineDetailed(IReadOnlyList<PlayedNote> notes, int bpm, int sampleRate, int tailSeconds = 4,
        OrchestraPalette? palette = null, int fps = 30)
    {
        var barSamples = 240.0 / Math.Max(bpm, 30) * sampleRate;
        var step = barSamples / 16;
        var lastBar = notes.Count == 0 ? 1 : notes.Max(n => n.Bar);
        var total = (long)(lastBar * barSamples) + tailSeconds * sampleRate;
        var output = new float[total * 2];
        var perFrame = Math.Max(1, sampleRate / fps);
        var frames = (int)(total / perFrame) + 1;
        var env = InstrumentInfo.All.Select(_ => new float[frames]).ToArray();
        var hall = new LiveReverb(sampleRate, 0.9, 0.4);
        var queue = notes.OrderBy(n => n.Bar).ThenBy(n => n.Step)
            .Select((n, k) => (At: (long)((n.Bar - 1) * barSamples + n.Step * step), Note: n, Seed: (uint)(k + 1))).ToList();
        var voices = new List<OrchestraVoice>();
        var qi = 0;
        for (long p = 0; p < total; p++)
        {
            while (qi < queue.Count && queue[qi].At <= p)
            {
                var (_, n, s) = queue[qi++];
                if (voices.Count >= MaxVoices) voices.RemoveAt(0);
                voices.Add(new OrchestraVoice(n.Instrument, n.Midi, n.Velocity, n.Steps * step / sampleRate, n.Accent, sampleRate, s, palette));
            }
            double l = 0, r = 0, send = 0;
            var f = (int)(p / perFrame);
            for (var v = voices.Count - 1; v >= 0; v--)
            {
                var voice = voices[v];
                var y = voice.Next();
                l += y * (1 - Math.Max(0, voice.Pan));
                r += y * (1 + Math.Min(0, voice.Pan));
                send += y * voice.Send;
                var e = env[(int)voice.Instrument];
                e[f] = Math.Max(e[f], (float)Math.Abs(y));
                if (voice.Done) voices.RemoveAt(v);
            }
            var (wl, wr) = hall.Next((float)send);
            output[2 * p] = (float)Math.Tanh((l + wl * 6) * Master);
            output[2 * p + 1] = (float)Math.Tanh((r + wr * 6) * Master);
        }
        return new OfflineRender(output, sampleRate, env, fps);
    }
}

/// Audio rendered offline (interleaved stereo), and each instrument's loudness per video frame.
public sealed record OfflineRender(float[] Stereo, int SampleRate, float[][] Envelope, int Fps)
{
    public int Frames => Stereo.Length / 2;
    public double Seconds => (double)Frames / SampleRate;

    /// Fades the start and the end, so a clip cut from the middle starts and stops cleanly.
    public void Fade(double inSeconds, double outSeconds)
    {
        var fin = (int)(inSeconds * SampleRate);
        var fout = (int)(outSeconds * SampleRate);
        for (var i = 0; i < Frames; i++)
        {
            var g = 1.0;
            if (i < fin) g = (double)i / fin;
            if (i > Frames - fout) g = Math.Min(g, (double)(Frames - i) / fout);
            if (g >= 1) continue;
            Stereo[2 * i] *= (float)g;
            Stereo[2 * i + 1] *= (float)g;
        }
    }
}
