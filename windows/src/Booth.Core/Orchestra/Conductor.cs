namespace Booth.Core.Orchestra;

/// How one agent is doing, for the stage and the speed test.
public sealed class AgentStats
{
    public int Written, Fallbacks, Repeats, Late, Fixed, Calls;
    public double Seconds, MaxSeconds;
    public long TokensOut;
    public string Status = "waiting";
    public double MeanSeconds => Calls == 0 ? 0 : Seconds / Calls;
}

/// Runs the swarm. It keeps every instrument's phrases written one or two phrases ahead of the music, asks the
/// agents in parallel (the model server has a slot for each), and puts a fallback phrase on the board whenever an
/// answer is late or unreadable. Steady parts (strings, drums, synth) repeat a good phrase instead of asking again
/// when nothing has changed, which roughly halves the model's work. With the full orchestra, players share the
/// model's slots (see LocalOrchestraAgents.Slots), so memory stays the same however many play.
public sealed class Conductor : IDisposable
{
    readonly ScoreBoard board;
    readonly IPhraseWriter? writer;
    readonly int lookahead;
    readonly HashSet<(Instrument, int)> inFlight = [];
    readonly object gate = new();
    readonly CancellationTokenSource cts = new();
    readonly Dictionary<Instrument, AgentStats> stats;
    int seed = 1;
    readonly Queue<double> recent = new();

    /// How long one phrase lasts, in seconds.
    double PhraseSeconds => board.Plan.Brief.BarSeconds * board.PhraseBars;

    /// The model answers slower than the music needs: only the lead and the motif holder keep asking; the others
    /// repeat their last phrase, the way a section holds a figure while the soloist plays.
    public bool Slow { get { lock (gate) return recent.Count >= 3 && recent.Average() > PhraseSeconds * lookahead * 0.8; } }

    /// The recent mean answer time, in seconds.
    public double RecentSeconds { get { lock (gate) return recent.Count == 0 ? 0 : recent.Average(); } }

    /// A phrase went on the board (from any thread).
    public event Action<BoardPhrase>? Wrote;

    public Conductor(ScoreBoard board, IPhraseWriter? writer, int lookaheadPhrases = 2)
    {
        this.board = board;
        this.writer = writer;
        lookahead = Math.Clamp(lookaheadPhrases, 1, 4);
        stats = board.Band.ToDictionary(i => i, _ => new AgentStats());
    }

    public bool UsesModel => writer is not null;

    public AgentStats Stats(Instrument i) { lock (gate) return stats[i]; }

    /// Writes every instrument's first phrase together, during the count-in. Waits at most `limit`, then falls back.
    public async Task RehearseAsync(TimeSpan limit, CancellationToken ct = default)
    {
        using var both = CancellationTokenSource.CreateLinkedTokenSource(ct, cts.Token);
        var tasks = board.Band.Select(i => WriteAsync(i, 1, both.Token)).ToList();
        await Task.WhenAny(Task.WhenAll(tasks), Task.Delay(limit, both.Token));
        foreach (var i in board.Band) if (!board.Has(i, 1)) Fallback(i, 1, late: true);
    }

    /// Keeps the board filled, reading the band's position from `nextPlanBar`, until stopped.
    public async Task RunAsync(Func<int> nextPlanBar, CancellationToken ct = default)
    {
        using var both = CancellationTokenSource.CreateLinkedTokenSource(ct, cts.Token);
        while (!both.IsCancellationRequested)
        {
            Tick(nextPlanBar(), both.Token);
            try { await Task.Delay(40, both.Token); } catch (TaskCanceledException) { break; }
        }
    }

    /// One look at the board: cover anything due now, and ask for what's coming. `nextBar` is the plan bar the band plans next.
    public void Tick(int nextBar, CancellationToken ct = default)
    {
        var total = board.Plan.TotalBars;
        if (nextBar > total) return;
        var p = board.PhraseBars;
        var current = 1 + (nextBar - 1) / p * p;
        foreach (var i in board.Band)
        {
            // About to be played and still missing: the reflex plays it; the agent's answer, when it comes, is dropped.
            if (board.PhraseAt(i, nextBar) is null) Fallback(i, current, late: true);
            for (var k = 1; k <= lookahead; k++)
            {
                var start = current + k * p;
                if (start > total) break;
                if (board.Has(i, start)) continue;
                lock (gate) if (!inFlight.Add((i, start))) continue;
                _ = WriteAsync(i, start, ct);
            }
        }
    }

    async Task WriteAsync(Instrument i, int start, CancellationToken ct)
    {
        try
        {
            var bars = Math.Min(board.PhraseBars, board.Plan.TotalBars - start + 1);
            var role = board.RoleAt(i, start);
            var energy = board.EnergyAt(start);
            if (role == PartRole.Rest)
            {
                Put(i, start, PhraseChecker.Check(new Phrase { Bars = bars }, i, bars, energy, role)!, PhraseSource.Agent);
                return;
            }
            if (writer is null) { Fallback(i, start, late: false); return; }
            if (TryRepeat(i, start, bars, energy, role)) return;
            if (Slow && role != PartRole.Lead && board.MotifHolder != i && TryHold(i, start, bars, energy, role)) return;

            AgentStats s;
            lock (gate) { s = stats[i]; s.Status = "writing"; }
            var answer = await writer.WriteAsync(i, board.Plan.Brief.Palette, board.Snapshot(i, start), bars, ct);
            var c = PhraseChecker.Check(answer.Value, i, bars, energy, board.RoleAt(i, start));
            lock (gate)
            {
                s.Calls++;
                recent.Enqueue(answer.Seconds);
                while (recent.Count > 8) recent.Dequeue();
                s.Seconds += answer.Seconds;
                s.MaxSeconds = Math.Max(s.MaxSeconds, answer.Seconds);
                s.TokensOut += answer.TokensOut;
                if (c is not null && c.Fixes.Count > 0) s.Fixed++;
            }
            if (board.Has(i, start)) { lock (gate) s.Late++; return; }   // the reflex already covered it
            if (c is null) { Fallback(i, start, late: false); return; }
            Put(i, start, c, PhraseSource.Agent);
        }
        catch (OperationCanceledException) { }
        finally { lock (gate) inFlight.Remove((i, start)); }
    }

    /// Steady parts repeat their last agent phrase when the section, energy and role haven't changed, every other phrase.
    bool TryRepeat(Instrument i, int start, int bars, int energy, PartRole role)
    {
        if (i is not (Instrument.Strings or Instrument.Percussion or Instrument.Synth or Instrument.LowStrings or Instrument.Timpani or Instrument.Harp or Instrument.Choir)) return false;
        if ((start - 1) / board.PhraseBars % 2 == 0) return false;
        var last = board.LastBefore(i, start);
        if (last is null || last.Source != PhraseSource.Agent || last.Checked.Phrase.Bars != bars) return false;
        if (board.Plan.At(last.StartBar).Index != board.Plan.At(start).Index || board.EnergyAt(last.StartBar) != energy) return false;
        var c = PhraseChecker.Check(last.Checked.Phrase with { Signals = new() }, i, bars, energy, role);
        if (c is null) return false;
        Put(i, start, c, PhraseSource.Repeat);
        return true;
    }

    /// Holds the last phrase (agent-written or held) when the model is slow.
    bool TryHold(Instrument i, int start, int bars, int energy, PartRole role)
    {
        var last = board.LastBefore(i, start);
        if (last is null || last.Source == PhraseSource.Fallback || last.Checked.Phrase.Bars != bars || last.Checked.Hits == 0) return false;
        var c = PhraseChecker.Check(last.Checked.Phrase with { Signals = new() }, i, bars, energy, role);
        if (c is null) return false;
        Put(i, start, c, PhraseSource.Repeat);
        return true;
    }

    void Fallback(Instrument i, int start, bool late)
    {
        if (start > board.Plan.TotalBars) return;
        var bars = Math.Min(board.PhraseBars, board.Plan.TotalBars - start + 1);
        var role = board.RoleAt(i, start);
        var energy = board.EnergyAt(start);
        var p = RuleWriter.Write(i, bars, energy, role, board.MotifHolder == i, board.Plan.Motif, Interlocked.Increment(ref seed), board.Plan.Brief.Style);
        var c = PhraseChecker.Check(p, i, bars, energy, role) ?? PhraseChecker.Check(new Phrase { Bars = bars }, i, bars, energy, PartRole.Rest)!;
        lock (gate) if (late && writer is not null) stats[i].Late++;
        Put(i, start, c, PhraseSource.Fallback);
    }

    void Put(Instrument i, int start, CheckedPhrase c, PhraseSource source)
    {
        var bp = board.Put(i, start, c, source);
        lock (gate)
        {
            var s = stats[i];
            switch (source)
            {
                case PhraseSource.Agent: s.Written++; break;
                case PhraseSource.Repeat: s.Repeats++; break;
                default: s.Fallbacks++; break;
            }
            s.Status = c.Hits == 0 ? "resting" : source switch
            {
                PhraseSource.Agent => board.MotifHolder == i ? "holding the motif" : "playing its own phrase",
                PhraseSource.Repeat => "repeating its figure",
                _ => "playing a fallback",
            };
        }
        Wrote?.Invoke(bp);
    }

    /// After a cue or a jump: the phrases from `fromBar` are written again.
    public void Rewrite(int fromBar, Instrument? only = null) => board.Forget(board.PhraseStart(fromBar), only);

    public void Stop() => cts.Cancel();

    public void Dispose() { cts.Cancel(); cts.Dispose(); }
}
