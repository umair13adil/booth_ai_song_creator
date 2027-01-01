using System.Text;

namespace Booth.Core.Orchestra;

/// Where a phrase on the board came from.
public enum PhraseSource { Agent, Fallback, Repeat }

/// A phrase placed on the board, from `StartBar` for `Phrase.Bars` bars.
public sealed record BoardPhrase(Instrument Instrument, int StartBar, CheckedPhrase Checked, PhraseSource Source, IReadOnlyList<OrchestraNote> Notes)
{
    public int EndBar => StartBar + Checked.Phrase.Bars - 1;
}

/// What the person, as the Maestro, can tell one instrument.
public enum Cue { Enter, Rest, TakeMotif, Swell, Accent }

/// The shared score every agent reads and writes, and the one place the person's live controls land. The audio
/// thread reads notes from it; agents and the UI write to it. One lock keeps it simple: every call is short.
public sealed class ScoreBoard
{
    readonly object gate = new();
    readonly Dictionary<Instrument, SortedDictionary<int, BoardPhrase>> phrases = [];
    readonly Dictionary<Instrument, double> dynamics = [];
    readonly HashSet<Instrument> muted = [];
    readonly Dictionary<Instrument, PartRole> roleOverride = [];
    readonly Dictionary<Instrument, int> swellFrom = [];
    readonly Dictionary<Instrument, int> accentAt = [];
    readonly Dictionary<int, int> energyNudge = [];      // section index -> +/- from agents' pushes
    readonly List<(int Bar, Instrument From, Instrument To)> answers = [];
    readonly Dictionary<(int Bar, int Direction), HashSet<Instrument>> votes = [];
    Instrument? solo;
    int? energyOverride;

    public ScorePlan Plan { get; }
    public int PhraseBars { get; }

    public ScoreBoard(ScorePlan plan, int phraseBars = 4)
    {
        Plan = plan;
        PhraseBars = Math.Clamp(phraseBars, 1, 8);
        foreach (var i in plan.Brief.Band) { phrases[i] = []; dynamics[i] = 1; }
        MotifHolder = plan.Brief.Band.Contains(Instrument.Piano) ? Instrument.Piano : plan.Brief.Band.FirstOrDefault();
    }

    public IReadOnlyList<Instrument> Band => Plan.Brief.Band;
    public Instrument MotifHolder { get; private set; }
    /// Bumped on every change a view might show.
    public int Version { get; private set; }

    /// The phrase boundary at or after `bar` (phrases start on bars 1, 1 + PhraseBars, ...).
    public int PhraseStart(int bar) => 1 + (int)Math.Ceiling((Math.Max(1, bar) - 1) / (double)PhraseBars) * PhraseBars;

    // ---------- the person's controls ----------

    public void SetMuted(Instrument i, bool on) { lock (gate) { if (on) muted.Add(i); else muted.Remove(i); Version++; } }
    public bool IsMuted(Instrument i) { lock (gate) return muted.Contains(i); }
    public void SetSolo(Instrument? i) { lock (gate) { solo = i; Version++; } }
    public Instrument? Solo { get { lock (gate) return solo; } }
    /// 0..1.5, how loud the person wants this instrument.
    public void SetDynamic(Instrument i, double v) { lock (gate) { dynamics[i] = Math.Clamp(v, 0, 1.5); Version++; } }
    public double DynamicOf(Instrument i) { lock (gate) return dynamics.GetValueOrDefault(i, 1); }
    /// The energy fader. Null hands energy back to the plan.
    public void SetEnergy(int? energy) { lock (gate) { energyOverride = energy is { } e ? Math.Clamp(e, 0, 10) : null; Version++; } }
    public int? EnergyOverride { get { lock (gate) return energyOverride; } }

    /// A cue lands on the next bar after `nowBar`; phrases already written are adjusted by the reflex layer.
    public void Give(Instrument i, Cue cue, int nowBar)
    {
        lock (gate)
        {
            switch (cue)
            {
                case Cue.Enter: roleOverride[i] = PartRole.Lead; muted.Remove(i); break;
                case Cue.Rest: roleOverride[i] = PartRole.Rest; break;
                case Cue.TakeMotif: MotifHolder = i; roleOverride[i] = PartRole.Lead; break;
                case Cue.Swell: swellFrom[i] = nowBar + 1; break;
                case Cue.Accent: accentAt[i] = nowBar + 1; break;
            }
            Version++;
        }
    }

    /// The role the person's cue set, if any.
    public PartRole? RoleOverride(Instrument i) { lock (gate) return roleOverride.TryGetValue(i, out var r) ? r : null; }
    public void ClearRole(Instrument i) { lock (gate) { roleOverride.Remove(i); Version++; } }

    // ---------- the plan as it stands ----------

    public int EnergyAt(int bar)
    {
        lock (gate)
        {
            if (energyOverride is { } e) return e;
            var (s, index, _) = Plan.At(bar);
            return Math.Clamp(s.Energy + energyNudge.GetValueOrDefault(index), 0, 10);
        }
    }

    public PartRole RoleAt(Instrument i, int bar)
    {
        lock (gate)
        {
            if (roleOverride.TryGetValue(i, out var r)) return r;
            return Plan.At(bar).Section.RoleOf(i);
        }
    }

    // ---------- phrases ----------

    /// Puts a checked phrase on the board and returns it with its notes. Replaces whatever started on that bar.
    public BoardPhrase Put(Instrument i, int startBar, CheckedPhrase c, PhraseSource source)
    {
        var notes = PhraseChecker.Notes(c, i, startBar, Plan);
        var bp = new BoardPhrase(i, startBar, c, source, notes);
        lock (gate)
        {
            phrases[i][startBar] = bp;
            Apply(bp.Checked.Phrase.Signals, i, bp.EndBar + 1);
            Version++;
        }
        return bp;
    }

    void Apply(PhraseSignals s, Instrument from, int nextBar)
    {
        if (InstrumentInfo.Parse(s.OfferMotif) is { } to && to != from && Band.Contains(to)) MotifHolder = to;
        if (InstrumentInfo.Parse(s.AnswerMe) is { } partner && partner != from && Band.Contains(partner)) answers.Add((nextBar, from, partner));
        if (s.PushEnergy != 0 && energyOverride is null)
        {
            // Two agents pushing the same way in one phrase move the next section: the rise comes from the band.
            var (_, index, _) = Plan.At(nextBar);
            var key = index + 1;
            var dir = Math.Sign(s.PushEnergy);
            if (!votes.TryGetValue((nextBar, dir), out var who)) votes[(nextBar, dir)] = who = [];
            if (who.Add(from) && who.Count == 2 && key < Plan.Sections.Count)
                energyNudge[key] = Math.Clamp(energyNudge.GetValueOrDefault(key) + dir, -2, 2);
        }
    }

    public BoardPhrase? PhraseAt(Instrument i, int bar)
    {
        lock (gate)
        {
            if (!phrases.TryGetValue(i, out var list)) return null;
            foreach (var p in list.Values.Reverse()) if (p.StartBar <= bar && bar <= p.EndBar) return p;
            return null;
        }
    }

    public BoardPhrase? LastBefore(Instrument i, int bar)
    {
        lock (gate)
        {
            if (!phrases.TryGetValue(i, out var list)) return null;
            return list.Values.LastOrDefault(p => p.StartBar < bar);
        }
    }

    /// True when the phrase starting at `startBar` is already on the board.
    public bool Has(Instrument i, int startBar) { lock (gate) return phrases.TryGetValue(i, out var l) && l.ContainsKey(startBar); }

    /// Drops every phrase that starts at or after `fromBar`, so it is written again (after a cue or a jump).
    public void Forget(int fromBar, Instrument? only = null)
    {
        lock (gate)
        {
            foreach (var (i, list) in phrases)
            {
                if (only is { } o && o != i) continue;
                foreach (var k in list.Keys.Where(k => k >= fromBar).ToList()) list.Remove(k);
            }
            Version++;
        }
    }

    /// Forgets phrases that ended long ago, so a long performance doesn't grow without end.
    public void Trim(int beforeBar)
    {
        lock (gate)
        {
            foreach (var list in phrases.Values)
                foreach (var k in list.Where(kv => kv.Value.EndBar < beforeBar).Select(kv => kv.Key).ToList()) list.Remove(k);
            answers.RemoveAll(a => a.Bar < beforeBar);
            foreach (var k in votes.Keys.Where(k => k.Bar < beforeBar).ToList()) votes.Remove(k);
        }
    }

    /// The notes to play in `bar`, after the person's live controls (the reflex layer: mute, solo, loudness, swells, accents).
    public List<OrchestraNote> NotesFor(int bar)
    {
        var from = (long)(bar - 1) * PhraseChecker.StepsPerBar;
        var to = from + PhraseChecker.StepsPerBar;
        var output = new List<OrchestraNote>();
        lock (gate)
        {
            foreach (var i in Band)
            {
                if (muted.Contains(i) || (solo is { } s && s != i)) continue;
                if (roleOverride.GetValueOrDefault(i, PartRole.Support) == PartRole.Rest) continue;
                var p = PhraseAtLocked(i, bar);
                var gain = dynamics.GetValueOrDefault(i, 1);
                if (swellFrom.TryGetValue(i, out var sw) && bar >= sw)
                {
                    var k = bar - sw;
                    if (k < 4) gain *= 0.55 + 0.2 * k; else swellFrom.Remove(i);
                }
                var hadDownbeat = false;
                if (p is not null)
                    foreach (var n in p.Notes)
                    {
                        if (n.Step < from || n.Step >= to) continue;
                        if (n.Step == from) hadDownbeat = true;
                        var accent = accentAt.TryGetValue(i, out var ab) && ab == bar && n.Step == from;
                        var v = (int)Math.Round(n.Velocity * gain * (accent ? 1.3 : 1));
                        if (v > 0) output.Add(n with { Velocity = Math.Clamp(v, 1, 127), Accent = n.Accent || accent });
                    }
                if (accentAt.TryGetValue(i, out var a) && a == bar)
                {
                    // An accent on a bar with no downbeat adds one: the root, or the low drum.
                    if (!hadDownbeat)
                    {
                        var midi = i == Instrument.Percussion ? Drums.Midi(Drums.TaikoLow, Plan.Brief.Palette.Drums)
                            : Fold(PhraseChecker.Pitch(Plan.Brief.Key, Plan.ChordAt(bar), 1, i.HomeOctave()), i);
                        output.Add(new OrchestraNote(i, from, 4, midi, (int)Math.Clamp(120 * Math.Max(gain, 0.5), 1, 127), true));
                    }
                    accentAt.Remove(i);
                }
            }
        }
        return output;
    }

    static int Fold(int midi, Instrument i)
    {
        var (low, high) = i.Range();
        while (midi < low) midi += 12;
        while (midi > high) midi -= 12;
        return midi;
    }

    BoardPhrase? PhraseAtLocked(Instrument i, int bar)
    {
        if (!phrases.TryGetValue(i, out var list)) return null;
        foreach (var p in list.Values.Reverse()) if (p.StartBar <= bar && bar <= p.EndBar) return p;
        return null;
    }

    /// What an agent sees before it writes the phrase that starts on `startBar`: short, so it reads fast.
    public string Snapshot(Instrument me, int startBar)
    {
        lock (gate)
        {
            var sb = new StringBuilder();
            var (section, index, inSection) = Plan.At(startBar);
            var key = Plan.Brief.Key;
            sb.AppendLine($"Piece: {Plan.Brief.Style.Title()} ({Plan.Brief.Style.Sound()}), {key.LongName}, {Plan.Brief.Bpm} BPM.");
            if (Plan.Brief.Idea.Length > 0) sb.AppendLine($"Idea: {Plan.Brief.Idea}");
            sb.AppendLine($"Next phrase: bars {startBar} to {startBar + PhraseBars - 1}, in section \"{section.Name}\" ({inSection + 1} of {section.Bars} bars), energy {EnergyAtLocked(startBar)} of 10.");
            var next = index + 1 < Plan.Sections.Count ? Plan.Sections[index + 1] : null;
            if (next is not null && startBar + PhraseBars > Plan.StartBar(index + 1))
                sb.AppendLine($"The section changes to \"{next.Name}\" (energy {next.Energy}) inside this phrase.");
            var chords = Enumerable.Range(startBar, PhraseBars).Select(b => Roman(Plan.ChordAt(b), key.Minor));
            sb.AppendLine($"Chords, one per bar: {string.Join(" ", chords)}");
            var role = roleOverride.TryGetValue(me, out var r) ? r : section.RoleOf(me);
            sb.AppendLine($"Your role here: {role.ToString().ToLowerInvariant()}.");
            sb.AppendLine(MotifHolder == me
                ? $"You hold the motif: degrees {string.Join(",", Plan.Motif)}. Play it, changed a little (longer notes, higher, or inverted)."
                : $"The motif is with the {Plan.Brief.Palette.Title(MotifHolder).ToLowerInvariant()}.");
            foreach (var (bar, from, to) in answers)
                if (to == me && bar >= startBar - PhraseBars && bar <= startBar)
                    sb.AppendLine($"The {Plan.Brief.Palette.Title(from).ToLowerInvariant()} left space for you to answer.");
            sb.AppendLine("What the others just played:");
            foreach (var i in Band)
            {
                if (i == me) continue;
                var p = LastBeforeLocked(i, startBar);
                if (p is null) { sb.AppendLine($"- {i.Id()}: nothing yet"); continue; }
                var ph = p.Checked.Phrase;
                sb.AppendLine(ph.Rhythm.All(c => c == '.')
                    ? $"- {i.Id()}: resting"
                    : $"- {i.Id()}: {Bar(ph.Rhythm)} ({p.Checked.Hits} notes in {ph.Bars} bars, loudness {ph.Dynamic:0.0})");
            }
            var mine = LastBeforeLocked(me, startBar);
            if (mine is not null) sb.AppendLine($"Your last phrase: rhythm {mine.Checked.Phrase.Rhythm}, degrees {string.Join(",", mine.Checked.Phrase.Degrees.Take(16))}");
            return sb.ToString();
        }
    }

    int EnergyAtLocked(int bar)
    {
        if (energyOverride is { } e) return e;
        var (s, index, _) = Plan.At(bar);
        return Math.Clamp(s.Energy + energyNudge.GetValueOrDefault(index), 0, 10);
    }

    BoardPhrase? LastBeforeLocked(Instrument i, int bar) =>
        phrases.TryGetValue(i, out var list) ? list.Values.LastOrDefault(p => p.StartBar < bar) : null;

    /// The first bar of a rhythm, enough for another agent to hear the figure.
    static string Bar(string rhythm) => rhythm.Length <= 16 ? rhythm : rhythm[..16] + "...";

    public static string Roman(int degree, bool minor)
    {
        string[] major = ["I", "ii", "iii", "IV", "V", "vi", "vii°"];
        string[] min = ["i", "ii°", "III", "iv", "v", "VI", "VII"];
        var d = Math.Clamp(degree, 1, 7) - 1;
        return minor ? min[d] : major[d];
    }
}
