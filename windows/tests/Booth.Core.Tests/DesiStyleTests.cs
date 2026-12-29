using System.Buffers.Binary;
using Booth.Core.Audio;
using Booth.Core.Composer;
using Booth.Core.Engine;
using Booth.Core.FLStudio;
using Booth.Core.Jam;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Tests;

/// Desi pop, ghazal, bhangra, qawwali and sufi rock, and the sounds Booth makes for them.
public sealed class DesiStyleTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "booth-desi-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    static readonly Genre[] Desi = [Genre.DesiPop, Genre.Ghazal, Genre.Bhangra, Genre.Qawwali, Genre.SufiRock];
    static readonly int[] Strokes = [Arranger.HandBass, Arranger.HandRing, Arranger.HandOpen, Arranger.HandSlap];
    static readonly MusicalKey AMinor = new(9, true);
    static Arrangement Make(Genre g) => Arrangement.For(g, AMinor, g.DefaultBpm()) with { Feel = 0, Fills = 0, Swing = 0 };
    static double[] Beats(List<NoteEvent> ev, int bar, int note) => ev.Where(e => e.Bar == bar && e.Note == note).Select(e => Math.Round(e.Beat, 3)).Order().ToArray();

    [Theory]
    [InlineData("a slow ghazal, tabla and harmonium", Genre.Ghazal)]
    [InlineData("lofi ghazal", Genre.Ghazal)]
    [InlineData("Sufi qawwali", Genre.Qawwali)]
    [InlineData("qawali night", Genre.Qawwali)]
    [InlineData("Punjabi bhangra", Genre.Bhangra)]
    [InlineData("sufi rock anthem", Genre.SufiRock)]
    [InlineData("desi pop", Genre.DesiPop)]
    [InlineData("Bollywood love song", Genre.DesiPop)]
    [InlineData("desi hip-hop", Genre.HipHop)]
    public void TheirNamesAreHeard(string text, Genre style) => Assert.Equal(style, Styles.FromWords(text));

    [Fact]
    public void EachPlaysItsOwnHandDrum()
    {
        foreach (var g in Desi)
        {
            var d = Arranger.Drums(Make(g));
            Assert.Contains(d, e => Arranger.IsHandStroke(e.Note));
            Assert.All(d.GroupBy(e => (e.Bar, e.Beat, e.Note)), x => Assert.Single(x));
            Assert.Equal(g == Genre.SufiRock, d.Any(e => e.Note == Arranger.Snare));
        }
        Assert.All(Arranger.Drums(Make(Genre.Ghazal)), e => Assert.True(Arranger.IsHandStroke(e.Note)));
    }

    [Fact]
    public void GhazalPlaysKeherwa()
    {
        // Dha ge na ti na ka dhi na: the bass side on 1, 2 and 7 of eight, the slap on 6.
        var d = Arranger.Drums(Make(Genre.Ghazal));
        Assert.Equal([1, 1.5, 4], Beats(d, 5, Arranger.HandBass));
        Assert.Equal([3.5], Beats(d, 5, Arranger.HandSlap));
        Assert.Equal([1, 2, 3, 4.5], Beats(d, 5, Arranger.HandRing));
    }

    [Fact]
    public void BhangraPlaysTheChaal()
    {
        var d = Arranger.Drums(Make(Genre.Bhangra));
        Assert.Equal([1, 3.5, 4], Beats(d, 5, Arranger.HandBass));
        Assert.Equal(8, Beats(d, 5, Arranger.HandRing).Length);
        Assert.True(Arrangement.For(Genre.Bhangra, AMinor, 100).Swing > 0.5);
    }

    [Fact]
    public void QawwaliClapsMoreInTheChorus()
    {
        var a = Make(Genre.Qawwali);
        var d = Arranger.Drums(a);
        Assert.Equal([1, 3], Beats(d, a.Sections.First(s => s.Kind == SectionKind.Verse).StartBar, Arranger.Clap));
        Assert.Equal([1, 2, 3, 4], Beats(d, a.Sections.First(s => s.Kind == SectionKind.Chorus).StartBar, Arranger.Clap));
        Assert.DoesNotContain(d, e => e.Note == Arranger.Crash);
    }

    [Fact]
    public void AnyBeatCanBePlayedOnATabla()
    {
        foreach (var style in Enum.GetValues<DrumStyle>().Where(s => !s.UsesHandDrum()))
            Assert.All(Arranger.Drums(Make(Genre.Pop) with { Kit = DrumKit.Tabla, DrumStyle = style, Fills = 0.8 }), e => Assert.True(Arranger.IsHandStroke(e.Note)));
        var sheet = Make(Genre.Lofi) with { Kit = DrumKit.Tabla, Groove = new Groove { Kicks = [1, 3.5], Ghost16 = true } };
        Assert.Equal([1, 3.5], Beats(Arranger.Drums(sheet), 5, Arranger.HandBass));
    }

    [Fact]
    public void TheHarmoniumHoldsTheHomeNoteWhereItFits()
    {
        var a = Make(Genre.Ghazal) with { CustomChords = [new Chord(10, Quality.Maj), new Chord(7, Quality.Maj), new Chord(0, Quality.Min)] };
        int Home(int bar) => Arranger.Keys(a).Count(e => e.Bar == bar && e.Note % 12 == AMinor.Root && e.Length > 3);
        Assert.Equal(1, Home(1));   // under G
        Assert.Equal(0, Home(2));   // not under E, whose G# is a semitone away
        Assert.Equal(1, Home(3));   // Am has it already
    }

    [Fact]
    public void BoothsOwnSoundsAreCleanAndInTune()
    {
        foreach (var name in Enum.GetValues<HandDrum>().SelectMany(d => Strokes.Select(n => BoothSounds.Name(d, n))).Concat(BoothSounds.Instruments))
        {
            var x = BoothSounds.Get(name);
            Assert.All(x, v => Assert.True(float.IsFinite(v)));
            Assert.InRange(x.Max(Math.Abs), 0.3f, 0.95f);
            Assert.InRange(Math.Abs(x[^1]), 0, 0.001f);
        }
        foreach (var name in new[] { BoothSounds.Harmonium, BoothSounds.Tumbi, "Tabla open" })
        {
            var hz = PitchDetector.Frequency(BoothSounds.Get(name)[4410..(4410 + 2048)], BoothSounds.Rate);
            Assert.NotNull(hz);
            Assert.InRange(69 + 12 * Math.Log2(hz.Value / 440), 59.8, 60.2);
        }
    }

    [Fact]
    public void TheTablaIsTunedToTheSong()
    {
        foreach (var key in MusicalKey.All)
        {
            var move = BoothSounds.Tune(HandDrum.Tabla, Arranger.HandRing, key);
            Assert.InRange(move, -5, 6);
            Assert.Equal(key.Root, (60 + move) % 12);
            Assert.Equal(0, BoothSounds.Tune(HandDrum.Tabla, Arranger.HandBass, key));
            Assert.Equal(0, BoothSounds.Tune(HandDrum.Dhol, Arranger.HandRing, key));
        }
    }

    FlStudioEngine Engine(bool sampler = true)
    {
        void Template(string name, params (string, string, string)[] channels)
        {
            var d = Path.Combine(dir, "Templates", "Genres", name);
            Directory.CreateDirectory(d);
            FakeFlp.Make("20.7.0.1714", channels).Save(Path.Combine(d, name + ".flp"));
        }
        Template("Chillout", ("Drums", "FPC", ""), ("Piano", "FL Keys", ""), ("Sub 1", "3x Osc", ""), ("Strings", "Harmless", ""));
        if (sampler) Template("Basic", ("Kick", "", @"C:\FL\k.wav"), ("Clap", "", @"C:\FL\c.wav"), ("Hat", "", @"C:\FL\h.wav"), ("Snare", "", @"C:\FL\s.wav"));
        var install = new FlStudioInstall { ExeOverride = Path.Combine(dir, "missing.exe") };
        install.ExtraTemplateDirs.Add(Path.Combine(dir, "Templates"));
        return new FlStudioEngine(install, new FlKit());
    }

    static SongMix Mix(Arrangement a) => new()
    {
        Title = "Desi", Arrangement = a,
        Lanes = [new MixLane(LaneRole.Keys, "", Arranger.Keys(a), -6, false), new MixLane(LaneRole.Bass, "", Arranger.Bass(a), -7, false), new MixLane(LaneRole.Drums, "", Arranger.Drums(a), -5, false)],
    };

    [Fact]
    public void FlStudioPlaysBoothsSoundsFromFiles()
    {
        var engine = Engine();
        foreach (var g in Desi)
        {
            var a = Make(g);
            var p = FlpProject.Parse(engine.Build(Mix(a), new StepLog(), out var wiring, Path.Combine(dir, "sounds")).ToBytes());
            Assert.StartsWith($"Booth / {a.Kit.HandDrum()}", wiring.Lanes[LaneRole.Drums]);
            var drums = p.Patterns()[p.PatternNames().First(x => x.Value == "Drums").Key];
            Assert.Equal(Arranger.Drums(a).Count, drums.Count);   // every hit has a sound
            var own = p.Channels().Where(c => c.Sample.Contains("sounds")).ToList();
            Assert.Equal(4 + (BoothSounds.Instruments.Contains(g.KeysSound()) ? 1 : 0), own.Count);
            Assert.All(own, c => Assert.True(File.Exists(c.Sample.Replace('\\', Path.DirectorySeparatorChar))));
        }
        engine.Build(Mix(Make(Genre.Ghazal)), new StepLog(), out var ghazal, Path.Combine(dir, "sounds"));
        Assert.Equal("Booth / Harmonium", ghazal.Lanes[LaneRole.Keys]);
        Assert.Equal("Booth / Tabla", ghazal.Lanes[LaneRole.Drums]);
    }

    [Fact]
    public void WithoutASamplerTheDrumKitTakesOver()
    {
        var a = Make(Genre.Bhangra);
        var p = FlpProject.Parse(Engine(sampler: false).Build(Mix(a), new StepLog(), out var wiring, Path.Combine(dir, "sounds")).ToBytes());
        Assert.False(Directory.Exists(Path.Combine(dir, "sounds")));
        Assert.Equal("template / Piano", wiring.Lanes[LaneRole.Keys]);
        Assert.DoesNotContain(p.Patterns().SelectMany(x => x.Value), n => Arranger.IsHandStroke(n.Key) && n.Channel == wiring.DrumFpc);
    }

    [Fact]
    public void AHeldSamplerStopsWithTheKey()
    {
        Directory.CreateDirectory(dir);
        var p = FakeFlp.Make("20.7.0.1714", ("Kick", "", @"C:\FL\k.wav"));
        var at = p.Events.FindIndex(e => e.Id == FlpProject.SamplePath);
        p.Events.InsertRange(at + 1, Enumerable.Range(0, 5).Select(_ => new FlpEvent(FlpProject.Envelope, new byte[68])));
        var file = BoothSounds.WriteFile(dir, BoothSounds.Harmonium);
        int[] Volume(int id) => p.ChannelBlocks().First(b => b.Id == id).Block.Where(e => e.Id == FlpProject.Envelope)
            .Select(e => BinaryPrimitives.ReadInt32LittleEndian(e.Data.AsSpan(4))).ToArray();
        Assert.Equal([0, 1, 0, 0, 0], Volume(p.AddSampler("Held", file, held: true)));
        Assert.Equal([0, 0, 0, 0, 0], Volume(p.AddSampler("Struck", file)));
        Assert.Equal([0, 0, 0, 0, 0], Volume(0));   // the channel it was copied from is left alone
    }

    [Fact]
    public void TheComposerPlaysThemOnTheirOwnInstruments()
    {
        Assert.Equal(KeysTone.Harmonium, SketchSynth.ToneFor(Genre.Ghazal.KeysSound()));
        Assert.Equal(KeysTone.Tumbi, SketchSynth.ToneFor(Genre.Bhangra.KeysSound()));
        foreach (var g in Desi)
        {
            var r = SketchSynth.Render(Composition.From(ComposerTemplates.ForStyle(g)), 5, 9);
            Assert.InRange(r.Mix.Peak(), 0.1f, 0.9f);
            foreach (var part in new[] { ComposerPart.Drums, ComposerPart.Keys }) Assert.InRange(r.Stems[part].Peak(), 0.03f, 1.5f);
        }
        Assert.Equal(DrumKit.Tabla, Composition.From(ComposerTemplates.Get("desi-pop")!).ToArrangement().Kit);
    }

    [Fact]
    public void TheJamPlaysThemWithoutClipping()
    {
        foreach (var g in Desi)
        {
            var band = new JamBand(new JamSetup { Genre = g, Key = AMinor, Bpm = g.DefaultBpm() });
            var x = new float[48000 * 12];
            for (var i = 0; i < x.Length; i += 480) band.Render(x, i, 480);
            Assert.InRange(x.Max(Math.Abs), 0.1f, 0.98f);
        }
    }
}
