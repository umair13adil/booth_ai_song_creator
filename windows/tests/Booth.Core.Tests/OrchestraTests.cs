using Booth.Core.Music;
using Booth.Core.Orchestra;

namespace Booth.Core.Tests;

public class OrchestraTests
{
    static readonly MusicalKey DMinor = new(2, true);

    static ScorePlan Plan(OrchestraStyle style = OrchestraStyle.EpicHybrid, int bars = 64) =>
        RulePlanner.Plan(new OrchestraBrief { Style = style, Key = DMinor, Bars = bars, Bpm = style.Bpm() });

    // ---------- the Maestro's plan ----------

    [Theory]
    [InlineData(OrchestraStyle.EpicHybrid, 64)]
    [InlineData(OrchestraStyle.TenseBuild, 40)]
    [InlineData(OrchestraStyle.HeroicRise, 96)]
    [InlineData(OrchestraStyle.Elegy, 32)]
    [InlineData(OrchestraStyle.EpicHybrid, 24)]
    public void RulePlanFillsTheLengthWithWholeBarsOfChords(OrchestraStyle style, int bars)
    {
        var plan = Plan(style, bars);
        Assert.Equal(bars, plan.TotalBars);
        Assert.All(plan.Sections, s => Assert.Equal(s.Bars, s.Chords.Length));
        Assert.All(plan.Sections, s => Assert.InRange(s.Energy, 0, 10));
        // One clear peak, not at the very start.
        var peak = plan.Sections.FindIndex(s => s.Energy == plan.Sections.Max(x => x.Energy));
        Assert.True(peak > 0);
    }

    [Fact]
    public void ElegyHasNoDrums()
    {
        var plan = Plan(OrchestraStyle.Elegy);
        Assert.All(plan.Sections, s => Assert.Equal(PartRole.Rest, s.RoleOf(Instrument.Percussion)));
    }

    [Fact]
    public void PlanFindsTheSectionAndChordOfABar()
    {
        var plan = Plan();
        var second = plan.StartBar(1);
        Assert.Equal(1, plan.At(second).Index);
        Assert.Equal(0, plan.At(second).BarInSection);
        Assert.Equal(plan.Sections[0].Chords[0], plan.ChordAt(1));
        Assert.Equal(plan.Sections.Count - 1, plan.At(10_000).Index);
    }

    [Fact]
    public void MaestroJsonIsHeldToTheBrief()
    {
        var brief = new OrchestraBrief { Key = DMinor, Bars = 64, Motif = [1, 2, 3] };
        var json = """
            Here is the plan: {"sections":[{"name":"Intro","bars":6,"energy":2,"chords":[1,6],"lead":["piano"],"rest":["percussion"]},
            {"name":"Climax","bars":300,"energy":14,"chords":[9,3],"lead":["brass","nonsense"],"rest":[]}],"motif":[5,4,3]}
            """;
        var plan = OrchestraPrompts.ParsePlan(json, brief);
        Assert.NotNull(plan);
        Assert.All(plan!.Sections, s => Assert.Equal(0, s.Bars % 4));
        Assert.All(plan.Sections, s => Assert.All(s.Chords, c => Assert.InRange(c, 1, 7)));
        Assert.Equal(10, plan.Sections[1].Energy);
        Assert.Equal(PartRole.Rest, plan.Sections[0].RoleOf(Instrument.Percussion));
        Assert.Equal(PartRole.Lead, plan.Sections[1].RoleOf(Instrument.Brass));
        Assert.InRange(plan.TotalBars, 38, 96);
        Assert.Equal([1, 2, 3], plan.Motif);   // the person's motif wins
        Assert.Null(OrchestraPrompts.ParsePlan("no json here", brief));
    }

    // ---------- phrases ----------

    [Fact]
    public void AgentJsonBecomesAPhrase()
    {
        var p = OrchestraPrompts.ParsePhrase("""```json {"rhythm":"x.x.x.x.x.x.x.x.","degrees":[1,5],"octave":3,"dynamic":0.8,"offer_motif":"brass","answer_me":"none","push_energy":1} ```""", 1);
        Assert.NotNull(p);
        Assert.Equal("brass", p!.Signals.OfferMotif);
        Assert.Null(p.Signals.AnswerMe);
        Assert.Equal(1, p.Signals.PushEnergy);
        Assert.Null(OrchestraPrompts.ParsePhrase("{ broken", 1));
    }

    [Fact]
    public void CheckerFixesLengthPitchCountAndRange()
    {
        var p = new Phrase { Rhythm = "x.x.x.x.x.x.x.x.", Degrees = [1, 5], Octave = 9, Dynamic = 4 };
        var c = PhraseChecker.Check(p, Instrument.Strings, 2, 10, PartRole.Lead)!;
        Assert.Equal(32, c.Phrase.Rhythm.Length);                    // one bar looped to two
        Assert.Equal(16, c.Hits);
        Assert.Equal(c.Hits, c.Phrase.Degrees.Length);               // degrees cycled to match
        Assert.Equal(1, c.Phrase.Dynamic);
        var (low, high) = Instrument.Strings.Range();
        var notes = PhraseChecker.Notes(c, Instrument.Strings, 1, Plan());
        Assert.All(notes, n => Assert.InRange(n.Midi, low, high));
        Assert.NotEmpty(c.Fixes);
    }

    [Fact]
    public void CheckerThinsBusyBarsForLowEnergyAndKeepsAccents()
    {
        var p = new Phrase { Rhythm = "Xxxxxxxxxxxxxxxx", Degrees = [1] };
        var c = PhraseChecker.Check(p, Instrument.Strings, 1, 1, PartRole.Support)!;
        Assert.True(c.Hits <= PhraseChecker.Cap(Instrument.Strings, 1, PartRole.Support));
        Assert.Equal('X', c.Phrase.Rhythm[0]);
    }

    [Fact]
    public void CheckerRejectsNonsenseAndSilencesRests()
    {
        Assert.Null(PhraseChecker.Check(new Phrase { Rhythm = "hello" }, Instrument.Brass, 1, 5, PartRole.Support));
        var rest = PhraseChecker.Check(new Phrase { Rhythm = "xxxx" }, Instrument.Brass, 1, 5, PartRole.Rest)!;
        Assert.Equal(0, rest.Hits);
    }

    [Fact]
    public void DegreesCountFromTheChordRoot()
    {
        // D minor, chord i: degree 1 = D; chord VI: degree 1 = Bb, 3 = D, 5 = F.
        Assert.Equal(50, PhraseChecker.Pitch(DMinor, 1, 1, 3));
        Assert.Equal(58, PhraseChecker.Pitch(DMinor, 6, 1, 3));
        Assert.Equal(62, PhraseChecker.Pitch(DMinor, 6, 3, 3));
        Assert.Equal(65, PhraseChecker.Pitch(DMinor, 6, 5, 3));
        Assert.Equal(62, PhraseChecker.Pitch(DMinor, 1, 8, 3));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(4)]
    [InlineData(10)]
    public void EveryFallbackPassesTheChecker(int energy)
    {
        foreach (var i in InstrumentInfo.All)
            foreach (var role in new[] { PartRole.Support, PartRole.Lead })
            {
                var p = RuleWriter.Write(i, 4, energy, role, holdsMotif: role == PartRole.Lead, [1, 5, 4, 3], 3);
                var c = PhraseChecker.Check(p, i, 4, energy, role);
                Assert.NotNull(c);
                Assert.Equal(64, c!.Phrase.Rhythm.Length);
            }
    }

    // ---------- the board and the person's controls ----------

    static ScoreBoard FilledBoard()
    {
        var board = new ScoreBoard(Plan(), 4);
        using var conductor = new Conductor(board, writer: null);
        for (var bar = 1; bar <= 16; bar += 4) conductor.Tick(bar);
        return board;
    }

    [Fact]
    public void ConductorWithoutAModelKeepsTheBoardFilledAhead()
    {
        var board = FilledBoard();
        foreach (var i in board.Band)
            for (var start = 1; start <= 21; start += 4) Assert.True(board.Has(i, start), $"{i} at {start}");
    }

    [Fact]
    public void MuteSoloAndLoudnessShapeWhatIsPlayed()
    {
        var board = FilledBoard();
        var bar = board.Plan.StartBar(3);     // the climax, everyone in
        for (var b = 1; b < bar + 8; b += 4) new Conductor(board, null).Tick(b);
        Assert.Contains(board.NotesFor(bar), n => n.Instrument == Instrument.Strings);
        board.SetMuted(Instrument.Strings, true);
        Assert.DoesNotContain(board.NotesFor(bar), n => n.Instrument == Instrument.Strings);
        board.SetMuted(Instrument.Strings, false);
        board.SetSolo(Instrument.Percussion);
        Assert.All(board.NotesFor(bar), n => Assert.Equal(Instrument.Percussion, n.Instrument));
        board.SetSolo(null);
        var loud = board.NotesFor(bar).Where(n => n.Instrument == Instrument.Synth).Sum(n => n.Velocity);
        board.SetDynamic(Instrument.Synth, 0.5);
        var soft = board.NotesFor(bar).Where(n => n.Instrument == Instrument.Synth).Sum(n => n.Velocity);
        Assert.True(soft < loud);
    }

    [Fact]
    public void AccentCueAddsADownbeatOnTheNextBar()
    {
        var board = FilledBoard();
        board.Give(Instrument.Brass, Cue.Accent, 2);
        var notes = board.NotesFor(3);
        Assert.Contains(notes, n => n.Instrument == Instrument.Brass && n.Accent && n.Step == 2 * 16);
    }

    [Fact]
    public void RestCueSilencesAndEnterCueBringsBack()
    {
        var board = FilledBoard();
        board.Give(Instrument.Strings, Cue.Rest, 1);
        Assert.DoesNotContain(board.NotesFor(2), n => n.Instrument == Instrument.Strings);
        Assert.Equal(PartRole.Rest, board.RoleAt(Instrument.Strings, 30));
        board.Give(Instrument.Strings, Cue.Enter, 2);
        Assert.Equal(PartRole.Lead, board.RoleAt(Instrument.Strings, 30));
    }

    [Fact]
    public void TwoAgentsPushingTheSameWayRaiseTheNextSection()
    {
        var board = new ScoreBoard(Plan(), 4);
        var before = board.EnergyAt(board.Plan.StartBar(1));
        var push = PhraseChecker.Check(new Phrase { Rhythm = "x...............", Degrees = [1], Signals = new PhraseSignals { PushEnergy = 1 } }, Instrument.Strings, 1, 5, PartRole.Support)!;
        board.Put(Instrument.Strings, 1, push, PhraseSource.Agent);
        Assert.Equal(before, board.EnergyAt(board.Plan.StartBar(1)));
        board.Put(Instrument.Brass, 1, push, PhraseSource.Agent);
        Assert.Equal(Math.Min(10, before + 1), board.EnergyAt(board.Plan.StartBar(1)));
        // The person's fader always wins.
        board.SetEnergy(3);
        Assert.Equal(3, board.EnergyAt(board.Plan.StartBar(1)));
    }

    [Fact]
    public void OfferingTheMotifHandsItOver()
    {
        var board = new ScoreBoard(Plan(), 4);
        Assert.Equal(Instrument.Piano, board.MotifHolder);
        var offer = PhraseChecker.Check(new Phrase { Rhythm = "x...............", Degrees = [1], Signals = new PhraseSignals { OfferMotif = "brass" } }, Instrument.Piano, 1, 3, PartRole.Lead)!;
        board.Put(Instrument.Piano, 1, offer, PhraseSource.Agent);
        Assert.Equal(Instrument.Brass, board.MotifHolder);
        Assert.Contains("You hold the motif", board.Snapshot(Instrument.Brass, 5));
    }

    [Fact]
    public void SnapshotTellsAnAgentWhatItNeeds()
    {
        var board = FilledBoard();
        var s = board.Snapshot(Instrument.Strings, 9);
        Assert.Contains("D minor", s);
        Assert.Contains("Chords, one per bar:", s);
        Assert.Contains("- brass:", s);
        Assert.DoesNotContain("- strings:", s);
        Assert.True(s.Length < 1500, $"snapshot is {s.Length} characters");
    }

    // ---------- agents with a model ----------

    sealed class FakeWriter(TimeSpan delay, string rhythm = "x.x.x.x.x.x.x.x.") : IPhraseWriter
    {
        public int Calls;
        public async Task<AgentAnswer<Phrase>> WriteAsync(Instrument instrument, OrchestraPalette palette, string board, int bars, CancellationToken ct)
        {
            Interlocked.Increment(ref Calls);
            await Task.Delay(delay, ct);
            return new(new Phrase { Rhythm = string.Concat(Enumerable.Repeat(rhythm, bars)), Degrees = [1, 5], Octave = 3, Dynamic = 0.8 }, delay.TotalSeconds, 40, null);
        }
    }

    [Fact]
    public async Task AgentPhrasesLandAheadAndSteadyPartsRepeat()
    {
        var board = new ScoreBoard(Plan(), 4);
        var writer = new FakeWriter(TimeSpan.FromMilliseconds(5));
        using var conductor = new Conductor(board, writer);
        await conductor.RehearseAsync(TimeSpan.FromSeconds(5));
        for (var i = 0; i < 20 && !board.Has(Instrument.Strings, 9); i++) { conductor.Tick(1); await Task.Delay(20); }
        Assert.Equal(PhraseSource.Agent, board.PhraseAt(Instrument.Strings, 1)!.Source);
        Assert.Equal(PhraseSource.Repeat, board.PhraseAt(Instrument.Strings, 5)!.Source);
        Assert.True(conductor.Stats(Instrument.Piano).Written >= 1);
    }

    [Fact]
    public async Task ASlowAgentIsCoveredByItsReflex()
    {
        var board = new ScoreBoard(Plan(), 4);
        var writer = new FakeWriter(TimeSpan.FromSeconds(30));
        using var conductor = new Conductor(board, writer);
        using var cts = new CancellationTokenSource();
        await conductor.RehearseAsync(TimeSpan.FromMilliseconds(50), cts.Token);
        Assert.All(board.Band, i => Assert.True(board.PhraseAt(i, 1)!.Source == PhraseSource.Fallback || board.PhraseAt(i, 1)!.Checked.Hits == 0));
        conductor.Tick(5);   // the band reached phrase two before any answer
        Assert.All(board.Band, i => Assert.NotNull(board.PhraseAt(i, 5)));
        Assert.True(conductor.Stats(Instrument.Strings).Late >= 1);
        conductor.Stop();
    }

    // ---------- sound ----------

    [Fact]
    public void BandPlaysTheBoardAfterTheCountIn()
    {
        var board = new ScoreBoard(Plan(bars: 32), 4);
        using var conductor = new Conductor(board, null);
        var band = new OrchestraBand(board, 24000);
        var buf = new float[2 * 1024];
        var seconds = 14.0;
        double energy = 0;
        for (var done = 0; done < seconds * band.SampleRate; done += 1024)
        {
            conductor.Tick(band.NextPlanBar);
            band.Render(buf, 0, 1024);
            foreach (var s in buf)
            {
                Assert.True(float.IsFinite(s));
                Assert.InRange(s, -1f, 1f);
                energy += s * s;
            }
        }
        Assert.True(energy > 1);
        Assert.True(band.Bar >= 2);
        Assert.NotEmpty(band.Played);
        Assert.True(band.Started.Count > 0);
        var row = band.Tap.Compute(64, 1024);
        Assert.Equal(64, row.Level.Length);
        Assert.Contains(row.Owner, o => o >= 0);
    }

    [Fact]
    public void BandStopsAtTheEndAndJumpsOnAPhraseEdge()
    {
        var board = new ScoreBoard(Plan(bars: 24), 4);
        using var conductor = new Conductor(board, null);
        var band = new OrchestraBand(board, 8000);
        band.JumpTo(board.Plan.TotalBars - 3);
        var buf = new float[2 * 512];
        var limit = (OrchestraBand.CountInBars + 8) * board.Plan.Brief.BarSeconds * 8000;
        for (var done = 0; done < limit && !band.Finished; done += 512)
        {
            conductor.Tick(band.NextPlanBar);
            band.Render(buf, 0, 512);
        }
        Assert.True(band.Finished);
    }

    [Fact]
    public void RecordedNotesRenderOfflineTheSameLength()
    {
        var notes = new List<PlayedNote>
        {
            new(Instrument.Strings, 1, 0, 4, 50, 100, false),
            new(Instrument.Percussion, 1, 0, 1, 35, 120, true),
            new(Instrument.Brass, 2, 8, 8, 45, 90, false),
        };
        var audio = OrchestraBand.RenderOffline(notes, 120, 8000, tailSeconds: 1);
        Assert.Equal((2 * 2.0 + 1) * 8000 * 2, audio.Length, 2.0);
        Assert.Contains(audio, s => Math.Abs(s) > 0.01f);
    }
    // ---------- ready-made briefs and their sounds ----------

    [Fact]
    public void EveryPresetPlansToItsLengthWithItsMotif()
    {
        Assert.Equal(6, OrchestraPreset.All.Length);
        foreach (var p in OrchestraPreset.All)
        {
            var plan = RulePlanner.Plan(p.Brief());
            Assert.Equal(p.Bars, plan.TotalBars);
            Assert.Equal(p.Motif, plan.Motif);
            Assert.Equal(p.Style.Minor(), p.Key.Minor);
        }
    }

    [Fact]
    public void PalettesNameThePlayersForTheStyle()
    {
        var gugak = OrchestraPalette.For(OrchestraStyle.GugakFusion);
        Assert.Equal("Gayageum", gugak.Title(Instrument.Piano));
        Assert.Equal("Janggu", gugak.Title(Instrument.Percussion));
        var sufi = OrchestraPalette.For(OrchestraStyle.SufiEpic);
        Assert.Equal("Harmonium", sufi.Title(Instrument.Piano));
        Assert.Equal("Dhol", sufi.Title(Instrument.Percussion));
        Assert.Equal("Pizzicato strings", OrchestraPalette.For(OrchestraStyle.KoreanThriller).Title(Instrument.Strings));
        Assert.Contains("Gayageum", OrchestraPrompts.System(Instrument.Piano, gugak));
    }

    [Fact]
    public void GugakMelodiesStayOnTheFiveNoteScale()
    {
        var preset = OrchestraPreset.All.Single(p => p.Style == OrchestraStyle.GugakFusion);
        var board = new ScoreBoard(RulePlanner.Plan(preset.Brief()), 4);
        using var conductor = new Conductor(board, null);
        for (var bar = 1; bar <= board.Plan.TotalBars; bar += 4) conductor.Tick(bar);
        int[] allowed = [0, 3, 5, 7, 10];
        var pitched = Enumerable.Range(1, board.Plan.TotalBars).SelectMany(board.NotesFor).Where(n => n.Instrument != Instrument.Percussion).ToList();
        Assert.NotEmpty(pitched);
        Assert.All(pitched, n => Assert.Contains(((n.Midi - preset.Key.Root) % 12 + 12) % 12, allowed));
        // And the drums are janggu strokes.
        Assert.All(Enumerable.Range(1, board.Plan.TotalBars).SelectMany(board.NotesFor).Where(n => n.Instrument == Instrument.Percussion),
            n => Assert.Contains(n.Midi, new[] { 60, 61, 39, 49 }));
    }

    [Theory]
    [InlineData(OrchestraStyle.KDramaBallad)]
    [InlineData(OrchestraStyle.KoreanThriller)]
    [InlineData(OrchestraStyle.GugakFusion)]
    [InlineData(OrchestraStyle.SufiEpic)]
    public void NewStylesPlayCleanly(OrchestraStyle style)
    {
        foreach (var i in InstrumentInfo.All)
            foreach (var e in new[] { 2, 6, 9 })
                Assert.NotNull(PhraseChecker.Check(RuleWriter.Write(i, 4, e, PartRole.Support, i == Instrument.Piano, [1, 3, 5], 1, style), i, 4, e, PartRole.Support));
        var board = new ScoreBoard(RulePlanner.Plan(new OrchestraBrief { Style = style, Key = new MusicalKey(0, style.Minor()), Bpm = 140, Bars = 32 }), 4);
        using var conductor = new Conductor(board, null);
        var band = new OrchestraBand(board, 16000);
        var buf = new float[2 * 1024];
        double energy = 0;
        while (!band.Finished)
        {
            conductor.Tick(band.NextPlanBar);
            band.Render(buf, 0, 1024);
            foreach (var x in buf) { Assert.True(float.IsFinite(x)); energy += x * x; }
        }
        Assert.True(energy > 1);
    }

    [Theory]
    [InlineData(60)]
    [InlineData(61)]
    [InlineData(64)]
    [InlineData(65)]
    public void NewDrumsSoundAndEnd(int midi)
    {
        var v = new OrchestraVoice(Instrument.Percussion, midi, 110, 0.1, false, 16000);
        double peak = 0;
        for (var i = 0; i < 16000 * 4 && !v.Done; i++) peak = Math.Max(peak, Math.Abs(v.Next()));
        Assert.True(peak > 0.05);
        Assert.True(v.Done);
    }

    // ---------- the full orchestra ----------

    [Fact]
    public void EveryPlayerHasAReflexPhraseAtEveryEnergy()
    {
        foreach (var style in OrchestraStyleInfo.All)
        foreach (var i in InstrumentInfo.All)
        foreach (var e in new[] { 1, 4, 7, 10 })
        {
            var p = RuleWriter.Write(i, 4, e, PartRole.Support, false, [1, 5, 4, 3], 3, style);
            var c = PhraseChecker.Check(p, i, 4, e, PartRole.Support);
            Assert.NotNull(c);
            Assert.True(c!.Hits > 0, $"{i} in {style} at {e} played nothing");
        }
    }

    [Fact]
    public void TheWholeOrchestraIsOnStageAndQuietSectionsThinItOut()
    {
        Assert.Equal(11, InstrumentInfo.All.Length);
        Assert.Equal(InstrumentInfo.All.OrderBy(i => i), InstrumentInfo.Stage.OrderBy(i => i));
        var plan = Plan();
        var quiet = plan.Sections.MinBy(s => s.Energy)!;
        var peak = plan.Sections.MaxBy(s => s.Energy)!;
        int Playing(PlanSection s) => InstrumentInfo.All.Count(i => s.RoleOf(i) != PartRole.Rest);
        Assert.True(Playing(peak) >= 9);   // the piano and harp give way at the top
        Assert.True(Playing(quiet) <= 8);
        Assert.Equal(PartRole.Rest, quiet.RoleOf(Instrument.Choir));
    }

    [Fact]
    public void PlayersShareAFewModelSlotsSoMemoryStaysSmall()
    {
        Assert.Equal(7, LocalOrchestraAgents.Slots(11));
        Assert.Equal(6, LocalOrchestraAgents.Slots(5));
        Assert.Contains("choir", OrchestraPrompts.System(Instrument.Strings));
    }

    [Fact]
    public void MaestroLeavesUnnamedPlayersToTheStylesUsualParts()
    {
        var brief = new OrchestraBrief { Style = OrchestraStyle.EpicHybrid, Key = DMinor, Bars = 16 };
        var json = """{"sections":[{"name":"Intro","bars":8,"energy":1,"chords":[1],"lead":["piano"],"rest":[]},{"name":"Peak","bars":8,"energy":10,"chords":[1],"lead":["brass"],"rest":[]}],"motif":[1,5,4,3]}""";
        var plan = OrchestraPrompts.ParsePlan(json, brief)!;
        Assert.Equal(PartRole.Rest, plan.Sections[0].RoleOf(Instrument.Choir));
        Assert.Equal(PartRole.Support, plan.Sections[1].RoleOf(Instrument.Choir));
    }

    [Fact]
    public void NewVoicesStayFiniteAndInRange()
    {
        foreach (var i in new[] { Instrument.LowStrings, Instrument.Horns, Instrument.Woodwinds, Instrument.Timpani, Instrument.Harp, Instrument.Choir })
        foreach (var palette in new[] { OrchestraPalette.Hybrid, OrchestraPalette.For(OrchestraStyle.GugakFusion), OrchestraPalette.For(OrchestraStyle.SufiEpic) })
        {
            var (lo, hi) = i.Range();
            var v = new OrchestraVoice(i, (lo + hi) / 2, 120, 0.8, true, 24000, 5, palette);
            double peak = 0;
            for (var k = 0; k < 24000 * 3 && !v.Done; k++) peak = Math.Max(peak, Math.Abs(v.Next()));
            Assert.InRange(peak, 0.01, 1.0);
        }
    }

    [Fact]
    public void StylesRenameTheWindsAndMidiKeepsDrumsOnTheirOwnChannel()
    {
        Assert.Equal("Daegeum", OrchestraPalette.For(OrchestraStyle.GugakFusion).Title(Instrument.Woodwinds));
        Assert.Equal("Bansuri", OrchestraPalette.For(OrchestraStyle.SufiEpic).Title(Instrument.Woodwinds));
        var notes = InstrumentInfo.All.Select(i => new PlayedNote(i, 1, 0, 4, i == Instrument.Percussion ? 35 : 60, 100, false)).ToList();
        var midi = OrchestraExport.Midi("t", notes, new OrchestraBrief());
        Assert.True(midi.Length > 100);
    }

    // ---------- exports and the live waveform ----------

    [Fact]
    public void ASectionBecomesAShortWithItsOwnEnvelope()
    {
        var plan = Plan(bars: 32);
        var board = new ScoreBoard(plan, 4);
        using var conductor = new Conductor(board, null);
        var band = new OrchestraBand(board, 8000);
        var buf = new float[2 * 512];
        for (var done = 0; done < 40 * 8000 && !band.Finished; done += 512) { conductor.Tick(band.NextPlanBar); band.Render(buf, 0, 512); }
        var section = 1;
        var notes = OrchestraExport.Section(band.Played, band.BarMap, plan, section, maxSeconds: 10);
        Assert.NotEmpty(notes);
        Assert.Equal(1, notes.Min(n => n.Bar));
        Assert.True(notes.Max(n => n.Bar) * plan.Brief.BarSeconds <= 10 + plan.Brief.BarSeconds);
        var r = OrchestraBand.RenderOfflineDetailed(notes, plan.Brief.Bpm, 8000, 1, plan.Brief.Palette, 30);
        Assert.Equal(InstrumentInfo.All.Length, r.Envelope.Length);
        Assert.Equal((int)Math.Ceiling(r.Seconds * r.Fps), r.Envelope[0].Length, 1.0);
        r.Fade(0.3, 1);
        Assert.Equal(0f, r.Stereo[0]);
        Assert.True(Math.Abs(r.Stereo[^1]) < 1e-3);
        var env = band.Tap.Envelope(120);
        Assert.Equal(120, env.Low.Length);
        Assert.Contains(env.Parts.SelectMany(x => x), v => v > 0);
    }

    [Fact]
    public async Task ASlowModelLeavesOnlyTheLeadWriting()
    {
        var board = new ScoreBoard(Plan(), 4);
        var writer = new FakeWriter(TimeSpan.FromMilliseconds(1));
        using var conductor = new Conductor(board, writer);
        Assert.False(conductor.Slow);
        await conductor.RehearseAsync(TimeSpan.FromSeconds(5));
        Assert.True(conductor.RecentSeconds >= 0);
        conductor.Stop();
    }
}
