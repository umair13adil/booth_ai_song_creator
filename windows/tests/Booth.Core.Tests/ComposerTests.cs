using System.IO.Compression;
using Booth.Core.Composer;
using Booth.Core.Music;

namespace Booth.Core.Tests;

public class ComposerTests
{
    static Composition Pop() => Composition.From(ComposerTemplates.Get("radio-pop")!);

    [Fact]
    public void EveryTemplateMakesASong()
    {
        Assert.Equal(ComposerTemplates.All.Count, ComposerTemplates.All.Select(t => t.Id).Distinct().Count());
        foreach (var t in ComposerTemplates.All)
        {
            var c = Composition.From(t);
            var a = c.ToArrangement();
            Assert.Equal(t.Genre, a.Genre);
            Assert.Equal(1, a.Sections[0].StartBar);
            for (var i = 1; i < a.Sections.Count; i++) Assert.Equal(a.Sections[i - 1].EndBar, a.Sections[i].StartBar);
            Assert.True(Arranger.Drums(a).Count > 0, t.Id);
            Assert.True(Arranger.Keys(a).Count > 0, t.Id);
            Assert.True(c.Notes()[ComposerPart.Melody].Count > 0, t.Id);
            Assert.True(Math.Abs(c.Seconds - t.Seconds) < 4 * 240.0 / t.Bpm + 1, $"{t.Id}: {c.Seconds:0}s for {t.Seconds}s");
        }
    }

    [Fact]
    public void TemplatesCoverEveryStyle()
    {
        foreach (var g in GenreInfo.All) Assert.Contains(ComposerTemplates.All, t => t.Genre == g);
        foreach (var g in GenreInfo.All) Assert.Equal(g, Composition.From(ComposerTemplates.ForStyle(g)).ToArrangement().Genre);
    }

    [Fact]
    public void ShapesStretchToTheLengthAsked()
    {
        foreach (var form in ComposerForms.All)
            foreach (var bpm in new[] { 64, 90, 124, 150 })
                for (var target = 90; target <= 360; target += 30)
                {
                    var sections = ComposerForms.Fit(form, target, bpm);
                    var bar = 240.0 / bpm;
                    var seconds = sections.Sum(s => s.Bars) * bar;
                    // Within four bars, unless every part is already as short as it goes.
                    var floor = form.Parts.Sum(p => p.MinBars) * bar;
                    Assert.True(Math.Abs(seconds - target) <= 4 * bar + 0.01 || (seconds > target && seconds <= floor + 0.01),
                        $"{form.Id} at {bpm} BPM: {seconds:0}s for {target}s");
                    Assert.Equal(sections.Count, sections.Select(s => s.Name).Distinct().Count());
                    Assert.True(sections.All(s => s.Bars >= 2), form.Id);
                    Assert.Equal(1, sections[0].StartBar);
                }
    }

    [Fact]
    public void ALongerSongGetsAnotherChorus()
    {
        var sections = ComposerForms.Fit(ComposerForms.Get("short"), 420, 140);
        Assert.True(sections.Count(s => s.Kind == SectionKind.Chorus) > 2);
        Assert.Equal(SectionKind.Outro, sections[^1].Kind);
    }

    [Fact]
    public void ProductionChoicesBecomeCues()
    {
        var c = Pop();
        c.IntroBuild = true;
        c.DropBeforeChorus = true;
        c.Ending = ComposerEnding.Hold;
        var s = c.Sections();
        Assert.Equal(3, s[0].Cues?.DrumsFromBar);
        Assert.Contains(s, x => x.Cues?.DropOutBeat == 4);
        foreach (var x in s.Where(x => x.Cues?.DropOutBeat is not null))
            Assert.Equal(SectionKind.Chorus, s[s.IndexOf(x) + 1].Kind);
        Assert.True(s[^1].Cues?.SustainEnd);
        c.Ending = ComposerEnding.Groove;
        Assert.Null(c.Sections()[^1].Cues);
    }

    [Fact]
    public void TheGuideTuneIsSingable()
    {
        var c = Pop();
        var a = c.ToArrangement();
        var tune = c.Notes()[ComposerPart.Melody];
        var chords = a.ChordPerBar;
        Assert.True(tune.All(n => n.Note >= c.LowNote && n.Note <= c.HighNote));
        Assert.True(tune.All(n => n.Beat + n.Length <= 5.001));
        var scale = GuideMelody.Scale(a.Key);
        foreach (var n in tune)
        {
            var sec = Arranger.SectionAt(n.Bar, a);
            Assert.True(sec.Kind is not SectionKind.Intro and not SectionKind.Outro);
            var chord = chords[n.Bar - 1];
            var tones = chord.Quality.Intervals().Select(i => (chord.RootIn(a.Key) + i) % 12).ToHashSet();
            Assert.True(tones.Contains(n.Note % 12) || scale.Contains(n.Note % 12), $"bar {n.Bar} beat {n.Beat}");
            if (n.Beat is 1 or 3) Assert.Contains(n.Note % 12, tones);
        }
        // No leap bigger than an octave.
        for (var i = 1; i < tune.Count; i++) Assert.True(Math.Abs(tune[i].Note - tune[i - 1].Note) <= 12);
    }

    [Fact]
    public void EveryChorusHasTheSameHook()
    {
        var c = Pop();
        var a = c.ToArrangement();
        var tune = c.Notes()[ComposerPart.Melody];
        var choruses = a.Sections.Where(s => s.Kind == SectionKind.Chorus && s.Bars == 8).ToList();
        Assert.True(choruses.Count >= 2);
        string Shape(Section s) => string.Join(" ", tune.Where(n => n.Bar >= s.StartBar && n.Bar < s.EndBar).Take(12).Select(n => $"{n.Bar - s.StartBar}:{n.Beat}:{n.Note}"));
        Assert.Equal(Shape(choruses[0]), Shape(choruses[1]));
        Assert.Equal(Shape(choruses[0]), Shape(choruses[0]));
    }

    [Fact]
    public void AnotherTuneIsDifferent()
    {
        var c = Pop();
        var first = c.Notes()[ComposerPart.Melody].Select(n => n.Note).ToList();
        c.TuneVariant = 1;
        var second = c.Notes()[ComposerPart.Melody].Select(n => n.Note).ToList();
        Assert.NotEqual(string.Join(",", first), string.Join(",", second));
    }

    [Fact]
    public void ASectionPlaysOnItsOwn()
    {
        var c = Composition.From(ComposerTemplates.Get("rainy-lofi")!);
        var a = c.ToArrangement();
        var chorus = a.Sections.First(s => s.Kind == SectionKind.Chorus);
        var r = SketchSynth.Render(c, chorus.StartBar, chorus.EndBar);
        var expected = chorus.Bars * 240.0 / c.Bpm;
        Assert.InRange(r.Mix.Seconds, expected, expected + 3);
        Assert.InRange(r.Mix.Peak(), 0.05f, 0.9f);
        Assert.Equal((chorus.StartBar - 1) * 240.0 / c.Bpm, r.StartSeconds, 3);
        foreach (var part in new[] { ComposerPart.Drums, ComposerPart.Bass, ComposerPart.Keys, ComposerPart.Melody })
            Assert.True(r.Stems[part].Peak() > 0.001f, part.ToString());
    }

    [Fact]
    public void MutedAndSilentPartsAreLeftOut()
    {
        var c = Pop();
        c.Strings = false;
        c.Muted.Add(ComposerPart.Drums);
        var r = SketchSynth.Render(c, 1, 3, withTune: false);
        Assert.False(r.Stems.ContainsKey(ComposerPart.Drums));
        Assert.False(r.Stems.ContainsKey(ComposerPart.Strings));
        Assert.False(r.Stems.ContainsKey(ComposerPart.Melody));
        Assert.True(r.Stems.ContainsKey(ComposerPart.Keys));
    }

    [Fact]
    public void EveryKeysSoundHasATone()
    {
        foreach (var g in GenreInfo.All) _ = SketchSynth.ToneFor(g.KeysSound());
        Assert.Equal(KeysTone.Pluck, SketchSynth.ToneFor("Soft pluck"));
        Assert.Equal(KeysTone.ElectricPiano, SketchSynth.ToneFor("Electric keys"));
        Assert.Equal(KeysTone.Synth, SketchSynth.ToneFor("Dark synth"));
        Assert.Equal(KeysTone.Piano, SketchSynth.ToneFor("Felt piano"));
    }

    [Fact]
    public void MidiHasEveryPartWithTempoAndSections()
    {
        var c = Pop();
        var a = c.ToArrangement();
        var tracks = ProducerPack.Tracks(c);
        var bytes = MidiFile.Write("Test", a, tracks);
        Assert.Equal("MThd", System.Text.Encoding.ASCII.GetString(bytes, 0, 4));
        Assert.Equal(tracks.Count + 1, bytes[10] << 8 | bytes[11]);
        var (ons, markers, tempo) = ReadMidi(bytes);
        Assert.Equal(tracks.Sum(t => t.Notes.Count), ons);
        Assert.Equal(a.Sections.Count, markers);
        Assert.Equal((int)Math.Round(60_000_000.0 / c.Bpm), tempo);
    }

    [Fact]
    public void KeySignatures()
    {
        Assert.Equal(new byte[] { 0, 0 }, MidiFile.KeySignature(new MusicalKey(0, false)));
        Assert.Equal(new byte[] { 0, 1 }, MidiFile.KeySignature(new MusicalKey(9, true)));
        Assert.Equal(new byte[] { unchecked((byte)-1), 1 }, MidiFile.KeySignature(new MusicalKey(2, true)));
        Assert.Equal(new byte[] { 2, 0 }, MidiFile.KeySignature(new MusicalKey(2, false)));
    }

    [Fact]
    public void TheSongSheetReadsBackIntoBooth()
    {
        foreach (var id in new[] { "radio-pop", "desi-pop", "dark-trap", "jazz-lounge" })
        {
            var c = Composition.From(ComposerTemplates.Get(id)!);
            c.Title = "Test song";
            c.DropBeforeChorus = true;
            var a = c.ToArrangement();
            var plan = SongSheet.Parse(ProducerPack.Sheet(c));
            Assert.Equal(a.Key, plan.Key);
            Assert.Equal(c.Bpm, plan.Tempos[0].Bpm);
            Assert.Equal(a.TotalBars, plan.TotalBars);
            Assert.Equal(a.Sections.Select(s => (s.Bars, s.Kind)), plan.Sections.Select(s => (s.Bars, s.Kind)));
            Assert.Equal(a.ChordPerBar.Select(ch => ch.NameIn(a.Key)), plan.Chords.Select(ch => ch.NameIn(plan.Key)));
            Assert.Equal(a.Sections[0].Cues?.DrumsFromBar, plan.Sections[0].Cues?.DrumsFromBar);
            Assert.Equal(a.Sections.Count(s => s.Cues?.DropOutBeat is not null), plan.Sections.Count(s => s.Cues?.DropOutBeat is not null));
            if (c.Groove is not null) Assert.True(plan.Groove?.Ghost16);
        }
    }

    [Fact]
    public void TheProducerPackHasEverything()
    {
        var c = Composition.From(ComposerTemplates.Get("rainy-lofi")!);
        c.Title = "Rain test";
        c.TargetSeconds = 60;
        c.Strings = true;
        var folder = Path.Combine(Path.GetTempPath(), "booth-pack-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var zip = ProducerPack.Write(c, folder);
            using var archive = ZipFile.OpenRead(zip);
            var names = archive.Entries.Select(e => e.FullName.Replace('\\', '/')).ToList();
            foreach (var want in new[]
                     {
                         "Rain test producer pack/Instrumental (mastered).wav", "Rain test producer pack/With guide tune (mastered).wav",
                         "Rain test producer pack/Stems/01 Drums.wav", "Rain test producer pack/Stems/02 Bass.wav", "Rain test producer pack/Stems/03 Keys.wav",
                         "Rain test producer pack/Stems/04 Strings.wav", "Rain test producer pack/Stems/05 Guide tune.wav",
                         "Rain test producer pack/MIDI/All parts.mid", "Rain test producer pack/MIDI/Drums.mid", "Rain test producer pack/MIDI/Guide tune.mid",
                         "Rain test producer pack/Song sheet.txt", "Rain test producer pack/Read me first.txt",
                     })
                Assert.Contains(want, names);
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }

    [Fact]
    public void ACompositionIsSavedAndComesBack()
    {
        var c = Pop();
        c.Title = "Keep me";
        c.Levels[ComposerPart.Bass] = -2.5;
        c.Muted.Add(ComposerPart.Strings);
        var folder = Path.Combine(Path.GetTempPath(), "booth-compose-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var file = c.Save(folder);
            var back = Composition.Load(file)!;
            Assert.Equal("Keep me", back.Title);
            Assert.Equal(-2.5, back.Level(ComposerPart.Bass));
            Assert.Contains(ComposerPart.Strings, back.Muted);
            Assert.Equal(c.ToArrangement(), back.ToArrangement());
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }

    [Fact]
    public void ANewStyleKeepsTheSong()
    {
        var c = Composition.From(ComposerTemplates.Get("desi-pop")!);
        c.TargetSeconds = 240;
        c.Form = "story";
        c.UseStyle(Genre.Trap);
        Assert.Equal(Genre.Trap, c.Genre);
        Assert.Null(c.Groove);
        Assert.InRange(c.Bpm, 125, 170);
        Assert.Equal("story", c.Form);
        Assert.Contains(c.Drums, Genre.Trap.Recipe().Grooves);
    }

    /// Counts note-ons and section markers, and reads the tempo, from a MIDI file.
    static (int Ons, int Markers, int Tempo) ReadMidi(byte[] b)
    {
        int ons = 0, markers = 0, tempo = 0;
        var p = 14;
        while (p < b.Length)
        {
            var end = p + 8 + (b[p + 4] << 24 | b[p + 5] << 16 | b[p + 6] << 8 | b[p + 7]);
            p += 8;
            byte status = 0;
            while (p < end)
            {
                while ((b[p++] & 0x80) != 0) { }
                if (b[p] == 0xFF)
                {
                    var type = b[p + 1];
                    p += 2;
                    var len = 0;
                    while (true) { var x = b[p++]; len = len << 7 | (x & 0x7f); if ((x & 0x80) == 0) break; }
                    if (type == 0x06) markers++;
                    if (type == 0x51) tempo = b[p] << 16 | b[p + 1] << 8 | b[p + 2];
                    p += len;
                    continue;
                }
                if ((b[p] & 0x80) != 0) status = b[p++];
                var kind = status & 0xF0;
                if (kind == 0x90 && b[p + 1] > 0) ons++;
                p += kind is 0xC0 or 0xD0 ? 1 : 2;
            }
            p = end;
        }
        return (ons, markers, tempo);
    }
}
