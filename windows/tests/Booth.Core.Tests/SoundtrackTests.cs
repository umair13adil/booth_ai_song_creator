using System.IO.Compression;
using System.Text;
using System.Text.Json;
using Booth.Core.Composer;
using Booth.Core.Model;
using Booth.Core.Music;
using Booth.Core.Score;

namespace Booth.Core.Tests;

public class SoundtrackTests
{
    const string Script = """
        Title: The Last Monsoon

        INT. AYESHA'S KITCHEN - MORNING

        Soft light. A kettle hums. AYESHA makes tea in the quiet, calm morning. The house is peaceful and still.

        AYESHA
        Bilal, the tea is ready.

        BILAL
        Coming, Ayesha.

        EXT. LAHORE STREETS - NIGHT

        A chase! Bilal runs through traffic. Gunshots. He dodges a car, the attackers charge, a fight breaks out.
        He punches, kicks, and runs again. An explosion rocks the street!

        BILAL
        Run, Ayesha!

        AYESHA
        I'm running!

        EXT. GRAVEYARD - DAY

        A funeral. Ayesha cries at the grave. Tears, grief and loss. She is alone. Bilal stands with her in sorrow, saying goodbye.

        AYESHA
        I miss him already.

        INT. HAVELI - EVENING

        A wedding. Music, laughter and dancing. Ayesha and Bilal smile; everyone celebrates with joy. The mehndi party is happy and bright.

        BILAL
        We made it, Ayesha.
        """;

    static string Temp(string ext, Action<string> write)
    {
        var path = Path.Combine(Path.GetTempPath(), "booth-story-" + Guid.NewGuid().ToString("N") + ext);
        write(path);
        return path;
    }

    // ---------- reading ----------

    [Fact]
    public void AScriptSplitsAtItsScenes()
    {
        var doc = StoryText.Split(Script, "file", null);
        Assert.Equal(StoryMedium.Film, doc.Medium);
        Assert.Equal("The Last Monsoon", doc.Title);
        Assert.Equal(4, doc.Parts.Count);
        Assert.Equal("INT. AYESHA'S KITCHEN - MORNING", doc.Parts[0].Heading);
        Assert.Contains("funeral", doc.Parts[2].Text);
    }

    [Fact]
    public void ScenesGetTheMoodTheirWordsHave()
    {
        var doc = StoryText.Split(Script, "file", null);
        var r = ThemeReader.Read(doc);
        Assert.Equal(Mood.Calm, r.Parts[0].Mood);
        Assert.Equal(Mood.Action, r.Parts[1].Mood);
        Assert.Equal(Mood.Sad, r.Parts[2].Mood);
        Assert.Equal(Mood.Joyful, r.Parts[3].Mood);
        Assert.True(r.Parts[1].Intensity > r.Parts[2].Intensity);
        Assert.Equal(Setting.City, r.Parts[1].Setting);
        Assert.Equal(Setting.Castle, r.Parts[3].Setting);   // a haveli
        Assert.Contains("Ayesha", r.Characters);
        Assert.Contains("Bilal", r.Characters);
        Assert.True(r.SouthAsian, "Lahore, haveli and mehndi set it in South Asia");
    }

    [Fact]
    public void NotTakesAFeelingBack()
    {
        Assert.True(ThemeReader.Score("she was happy and smiled")[Mood.Joyful] > ThemeReader.Score("she was not happy and never smiled")[Mood.Joyful]);
    }

    [Fact]
    public void OrdinarySentencesAreNotHeadings()
    {
        var doc = StoryText.Split("Part of me wanted to run\nLevel with me, she said\nThe boss walked in and sat down\n\nChapter 2\n\nIt rained all day and the sea was grey.", "x", StoryMedium.Book);
        Assert.Equal("Chapter 2", doc.Parts[^1].Heading);
        Assert.DoesNotContain(doc.Parts, p => p.Heading.StartsWith("Part of", StringComparison.Ordinal) || p.Heading.StartsWith("Level with", StringComparison.Ordinal));
    }

    [Fact]
    public void TextWithNoHeadingsIsCutIntoParts()
    {
        var para = string.Join(" ", Enumerable.Repeat("The wind moved over the quiet hills and the river ran slow.", 12));
        var text = string.Join("\n\n", Enumerable.Repeat(para, 8));
        var doc = StoryText.Split(text, "Hills", null);
        Assert.InRange(doc.Parts.Count, 2, 12);
        Assert.Equal("Part 1", doc.Parts[0].Heading);
    }

    [Fact]
    public void ReadsAFountainFile()
    {
        var path = Temp(".fountain", p => File.WriteAllText(p, Script));
        var doc = StoryReader.Read(path);
        Assert.Equal(StoryMedium.Film, doc.Medium);
        Assert.Equal(4, doc.Parts.Count);
        Assert.Equal("Fountain screenplay", doc.SourceKind);
        File.Delete(path);
    }

    [Fact]
    public void ReadsAnEpubInSpineOrderAndSkipsTheFrontMatter()
    {
        var path = Temp(".epub", p =>
        {
            using var zip = ZipFile.Open(p, ZipArchiveMode.Create);
            void Add(string name, string text) { using var w = new StreamWriter(zip.CreateEntry(name).Open()); w.Write(text); }
            Add("mimetype", "application/epub+zip");
            Add("META-INF/container.xml", """<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>""");
            Add("OEBPS/content.opf", """
                <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>The Glass Forest</dc:title></metadata>
                <manifest><item id="c" href="copy.xhtml"/><item id="one" href="text/one.xhtml"/><item id="two" href="text/two.xhtml"/></manifest>
                <spine><itemref idref="c"/><itemref idref="two"/><itemref idref="one"/></spine></package>
                """);
            var calm = string.Join(" ", Enumerable.Repeat("The garden was quiet and peaceful in the soft morning light.", 10));
            var dark = string.Join(" ", Enumerable.Repeat("A monster screamed in the dark crypt and blood ran with terror.", 10));
            Add("OEBPS/copy.xhtml", "<html><body><h1>Copyright</h1><p>" + calm + "</p></body></html>");
            Add("OEBPS/text/one.xhtml", $"<html><body><h1>The Crypt</h1><p>{dark}</p></body></html>");
            Add("OEBPS/text/two.xhtml", $"<html><body><h2>Morning</h2><p>{calm}</p><p>Mira&apos;s tea.</p></body></html>");
        });
        var doc = StoryReader.Read(path);
        Assert.Equal("The Glass Forest", doc.Title);
        Assert.Equal(StoryMedium.Book, doc.Medium);
        Assert.Equal(["Morning", "The Crypt"], doc.Parts.Select(p => p.Heading).ToArray());
        var r = ThemeReader.Read(doc);
        Assert.Equal(Mood.Calm, r.Parts[0].Mood);
        Assert.Equal(Mood.Dark, r.Parts[1].Mood);
        File.Delete(path);
    }

    [Fact]
    public void ReadsAWordDocumentWithItsHeadings()
    {
        var path = Temp(".docx", p =>
        {
            using var zip = ZipFile.Open(p, ZipArchiveMode.Create);
            using var w = new StreamWriter(zip.CreateEntry("word/document.xml").Open());
            static string Para(string text, string? style = null) =>
                $"<w:p>{(style is null ? "" : $"<w:pPr><w:pStyle w:val=\"{style}\"/></w:pPr>")}<w:r><w:t>{text}</w:t></w:r></w:p>";
            w.Write("<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>"
                    + Para("Storm Riders", "Title") + Para("Arrival", "Heading1") + Para(string.Join(" ", Enumerable.Repeat("They arrived in a gentle calm breeze.", 8)))
                    + Para("The Siege", "Heading1") + Para(string.Join(" ", Enumerable.Repeat("The army marched to the castle for the final battle of the kingdom.", 8)))
                    + "</w:body></w:document>");
        });
        var doc = StoryReader.Read(path);
        Assert.Equal("Storm Riders", doc.Title);
        Assert.Equal(["Arrival", "The Siege"], doc.Parts.Select(x => x.Heading).ToArray());
        File.Delete(path);
    }

    [Fact]
    public void ReadsAnExcelLevelSheetAndKeepsItsMoodColumn()
    {
        var path = Temp(".xlsx", p =>
        {
            using var zip = ZipFile.Open(p, ZipArchiveMode.Create);
            void Add(string name, string text) { using var w = new StreamWriter(zip.CreateEntry(name).Open()); w.Write(text); }
            const string ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
            Add("xl/workbook.xml", $"<workbook xmlns=\"{ns}\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Notes\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Levels\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>");
            Add("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Target=\"worksheets/sheet2.xml\"/></Relationships>");
            string[] strings = ["Level", "Description", "Mood", "Length", "Sunny Meadow", "Collect coins and jump over puddles", "playful", "Lava Boss", "The boss attacks with fire waves", "1:30"];
            Add("xl/sharedStrings.xml", $"<sst xmlns=\"{ns}\">" + string.Concat(strings.Select(s => $"<si><t>{s}</t></si>")) + "</sst>");
            Add("xl/worksheets/sheet1.xml", $"<worksheet xmlns=\"{ns}\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>todo</t></is></c></row></sheetData></worksheet>");
            static string S(string r, int i) => $"<c r=\"{r}\" t=\"s\"><v>{i}</v></c>";
            Add("xl/worksheets/sheet2.xml", $"<worksheet xmlns=\"{ns}\"><sheetData>"
                + $"<row r=\"1\">{S("A1", 0)}{S("B1", 1)}{S("C1", 2)}{S("D1", 3)}</row>"
                + $"<row r=\"2\">{S("A2", 4)}{S("B2", 5)}{S("C2", 6)}<c r=\"D2\"><v>75</v></c></row>"
                + $"<row r=\"3\">{S("A3", 7)}{S("B3", 8)}{S("D3", 9)}</row>"
                + "</sheetData></worksheet>");
        });
        var doc = StoryReader.Read(path);
        Assert.Equal(StoryMedium.Game, doc.Medium);
        Assert.Equal(["Sunny Meadow", "Lava Boss"], doc.Parts.Select(x => x.Heading).ToArray());
        Assert.Equal("playful", doc.Parts[0].Hints["mood"]);
        var r = ThemeReader.Read(doc);
        Assert.Equal(Mood.Playful, r.Parts[0].Mood);
        Assert.True(r.Parts[0].Given);
        Assert.True(r.Parts[1].Intensity >= 0.9, "a boss level is intense");
        var plan = Spotter.Plan(doc, r);
        var meadow = plan.Get("L1", CueLayer.Explore)!;
        Assert.InRange(meadow.Seconds, 60, 90);   // 75 s asked, rounded to whole bars, never under a minute
        var boss = plan.Get("L2", CueLayer.Explore)!;
        Assert.InRange(boss.Seconds, 84, 96);
        File.Delete(path);
    }

    [Fact]
    public void ReadsACsvWithQuotes()
    {
        var rows = StoryText.ParseDelimited("Scene,Description,Mood\n1,\"A quiet, slow dawn\",calm\n2,\"He said \"\"run\"\"\",tense\n", ',');
        Assert.Equal(3, rows.Count);
        Assert.Equal("A quiet, slow dawn", rows[1][1]);
        Assert.Equal("He said \"run\"", rows[2][1]);
        var doc = StoryText.FromTable(rows, "csv", "CSV");
        Assert.Equal("Scene 1", doc.Parts[0].Heading);
        Assert.Equal(StoryMedium.Film, doc.Medium);
    }

    [Fact]
    public void ReadsAJsonLevelFile()
    {
        var path = Temp(".json", p => File.WriteAllText(p, """
            { "game": "Sky Lantern", "world": { "levels": [
              { "id": 1, "name": "Cloud Village", "description": "A peaceful village above the clouds. Explore and talk to the NPCs.", "tileset": "clouds.png" },
              { "id": 2, "name": "Storm Tower", "description": "Enemies attack in waves while the storm rages. Fight to the top.", "bpm": 150 },
              { "id": 3, "name": "The Warden", "description": "Final boss battle against the dark Warden.", "musicMood": "epic" }
            ] } }
            """));
        var doc = StoryReader.Read(path);
        Assert.Equal("Sky Lantern", doc.Title);
        Assert.Equal(StoryMedium.Game, doc.Medium);
        Assert.Equal(["Cloud Village", "Storm Tower", "The Warden"], doc.Parts.Select(x => x.Heading).ToArray());
        Assert.DoesNotContain("clouds.png", doc.Parts[0].Text);
        Assert.Equal("150", doc.Parts[1].Hints["bpm"]);
        Assert.Equal("epic", doc.Parts[2].Hints["mood"]);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc));
        Assert.Equal(150, plan.Get("L2", CueLayer.Explore)!.Composition.Bpm);
        Assert.Equal(Mood.Epic, plan.Get("L3", CueLayer.Explore)!.Mood);
        File.Delete(path);
    }

    /// A small PDF written by hand: one page, a scene heading and two lines.
    static byte[] Pdf(params string[] lines)
    {
        var content = new StringBuilder("BT /F1 12 Tf 72 720 Td 14 TL\n");
        foreach (var l in lines) content.Append('(').Append(l.Replace("(", "\\(").Replace(")", "\\)")).Append(") Tj T*\n");
        content.Append("ET");
        var objects = new[]
        {
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            $"<< /Length {content.Length} >>\nstream\n{content}\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>",
        };
        var sb = new StringBuilder("%PDF-1.4\n");
        var offsets = new List<int>();
        for (var i = 0; i < objects.Length; i++)
        {
            offsets.Add(Encoding.ASCII.GetByteCount(sb.ToString()));
            sb.Append($"{i + 1} 0 obj\n{objects[i]}\nendobj\n");
        }
        var xref = Encoding.ASCII.GetByteCount(sb.ToString());
        sb.Append($"xref\n0 {objects.Length + 1}\n0000000000 65535 f \n");
        foreach (var o in offsets) sb.Append($"{o:0000000000} 00000 n \n");
        sb.Append($"trailer\n<< /Size {objects.Length + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF");
        return Encoding.ASCII.GetBytes(sb.ToString());
    }

    [Fact]
    public void ReadsAScriptFromAPdf()
    {
        var path = Temp(".pdf", p => File.WriteAllBytes(p, Pdf(
            "INT. CAVE - NIGHT", "", "Bilal creeps in the dark. A monster screams.", "", "EXT. BEACH - DAY", "", "Ayesha laughs and dances in the sun.")));
        var doc = StoryReader.Read(path);
        Assert.Equal(StoryMedium.Film, doc.Medium);
        Assert.Equal(["INT. CAVE - NIGHT", "EXT. BEACH - DAY"], doc.Parts.Select(x => x.Heading).ToArray());
        Assert.Contains("monster", doc.Parts[0].Text);
        File.Delete(path);
    }

    [Fact]
    public void AnEmptyFileSaysSo()
    {
        var path = Temp(".txt", p => File.WriteAllText(p, "  \n "));
        var e = Assert.Throws<InvalidDataException>(() => StoryReader.Read(path));
        Assert.Contains("couldn't find any words", e.Message);
        File.Delete(path);
    }

    // ---------- themes ----------

    [Fact]
    public void AMotifIsTheSameForTheSameNameAndStaysInKey()
    {
        Assert.Equal(Leitmotif.For("Ayesha"), Leitmotif.For("Ayesha"));
        Assert.NotEqual(Leitmotif.For("Ayesha").Steps, Leitmotif.For("Bilal").Steps);
        foreach (var key in new[] { new MusicalKey(2, true), new MusicalKey(7, false) })
        {
            var m = Leitmotif.For("Hero");
            var scale = Leitmotif.Scale(key).Select(x => (x + key.Root) % 12).ToHashSet();
            var tonic = Leitmotif.Tonic(m, key, 60, 79);
            Assert.Equal(key.Root, tonic % 12);
            foreach (var n in Leitmotif.Notes(m, key, tonic, 0, 80)) Assert.Contains(n.Note % 12, scale);
            Assert.InRange(m.Beats.Last() + m.Lengths.Last(), 4, 8);   // two bars
        }
    }

    [Fact]
    public void ACuePlaysItsThemeInsteadOfTheGuideTune()
    {
        var c = MoodSound.Compose(Mood.Romantic, 0.4, ScorePalette.Cinematic, false, new MusicalKey(5, false), 90, "cue");
        var guide = c.Notes()[ComposerPart.Melody];
        c.Theme = new CueTheme { Lead = Leitmotif.For("Zara") };
        var theme = c.Notes()[ComposerPart.Melody];
        Assert.NotEmpty(theme);
        Assert.NotEqual(guide.Select(n => n.Note), theme.Select(n => n.Note));
        var a = c.ToArrangement();
        Assert.All(theme, n => Assert.True(n.Bar > a.Sections[0].Bars, "the opening is left to the band"));
        // It survives saving.
        var back = c.Copy();
        Assert.Equal(c.Theme, back.Theme);
        Assert.Equal(theme, back.Notes()[ComposerPart.Melody]);
    }

    // ---------- spotting ----------

    [Fact]
    public void AFilmGetsAMainTitleAScoreForEverySceneAndEndCredits()
    {
        var doc = StoryText.Split(Script, "file", null);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc), new ScoreOptions { Palette = ScorePalette.Cinematic });
        Assert.Equal(CueKind.MainTitle, plan.Cues[0].Kind);
        Assert.Equal("1M1", plan.Cues[0].Number);
        Assert.Equal(CueKind.EndCredits, plan.Cues[^1].Kind);
        Assert.Equal(plan.Cues.Count, plan.Cues.Select(c => c.Number).Distinct().Count());
        Assert.Equal(["Main theme", "Ayesha", "Bilal"], plan.Themes.Select(t => t.Name).ToArray());
        var scenes = plan.Cues.Where(c => c.Kind == CueKind.Scene).ToList();
        Assert.Equal(4, scenes.Count);
        Assert.Equal("Ayesha's Kitchen, morning", scenes[0].Title);
        Assert.Equal(Genre.Rock, scenes[1].Composition.Genre);   // the chase
        Assert.True(scenes[2].Composition.Muted.Contains(ComposerPart.Drums), "the funeral has no drums");
        Assert.True(scenes[2].Composition.ToArrangement().Key.Minor);
        Assert.False(scenes[3].Composition.ToArrangement().Key.Minor);
        foreach (var c in plan.Cues)
        {
            var a = c.Arrangement;
            for (var i = 1; i < a.Sections.Count; i++) Assert.Equal(a.Sections[i - 1].EndBar, a.Sections[i].StartBar);
            Assert.NotEmpty(c.Composition.Notes()[ComposerPart.Melody]);
            Assert.NotEmpty(c.Why);
            Assert.False(c.Loop);
        }
    }

    [Fact]
    public void ASouthAsianStoryGetsSouthAsianStylesWhenBoothPicks()
    {
        var doc = StoryText.Split(Script, "file", null);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc));
        Assert.True(plan.SouthAsian);
        var wedding = plan.Cues.Where(c => c.Kind == CueKind.Scene).Last();
        Assert.Equal(Genre.Bhangra, wedding.Composition.Genre);
    }

    [Fact]
    public void ManyScenesAreGroupedIntoTheMostCuesAsked()
    {
        var sb = new StringBuilder();
        for (var i = 0; i < 40; i++) sb.AppendLine($"INT. ROOM {i} - DAY\n\n{(i % 2 == 0 ? "They laugh and dance with joy." : "A fight. He punches and runs.")} {string.Join(" ", Enumerable.Repeat("word", 300))}\n");
        var doc = StoryText.Split(sb.ToString(), "Long", null);
        Assert.Equal(40, doc.Parts.Count);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc), new ScoreOptions { MaxCues = 12 });
        Assert.Equal(12, plan.Cues.Count);
        Assert.Contains(" to ", plan.Cues[1].Scene);
    }

    [Fact]
    public void GameLayersLineUpBarForBar()
    {
        var doc = StoryText.Split("Level 1: Forest\n\nExplore the quiet forest and collect coins.\n\nLevel 2: Fortress\n\nEnemies attack. Fight the guards and escape the fire!", "Quest", null);
        Assert.Equal(StoryMedium.Game, doc.Medium);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc));
        Assert.Equal("MENU", plan.Cues[0].Number);
        Assert.Contains(plan.Cues, c => c.Kind == CueKind.Victory);
        Assert.Contains(plan.Cues, c => c.Kind == CueKind.Defeat);
        foreach (var n in new[] { "L1", "L2" })
        {
            var e = plan.Get(n, CueLayer.Explore)!.Composition.ToArrangement();
            var i = plan.Get(n, CueLayer.Intense)!.Composition.ToArrangement();
            Assert.Equal(e.TotalBars, i.TotalBars);
            Assert.Equal(e.Bpm, i.Bpm);
            Assert.Equal(e.Key, i.Key);
            Assert.Equal(e.ChordPerBar, i.ChordPerBar);
            Assert.DoesNotContain(e.Sections, s => s.Kind is SectionKind.Intro or SectionKind.Outro);
        }
        Assert.All(plan.Cues.Where(c => c.Kind.IsSting()), c =>
        {
            Assert.True(c.Seconds < 10, $"{c.Title} is {c.Seconds:0.0} s; stings are a few seconds");
            Assert.NotEmpty(c.Composition.Notes()[ComposerPart.Melody]);
        });
    }

    [Fact]
    public void ThePlanIsTheSameEveryTime()
    {
        var doc = StoryText.Split(Script, "file", null);
        string Plan() { var p = Spotter.Plan(doc, ThemeReader.Read(doc)); p.Id = Guid.Empty; p.Created = default; foreach (var c in p.Cues) { c.Composition.Id = Guid.Empty; c.Composition.Created = c.Composition.Changed = default; } return JsonSerializer.Serialize(p, Library.Json); }
        Assert.Equal(Plan(), Plan());
    }

    [Fact]
    public void LengthsFromASheetAreRead()
    {
        Assert.Equal(90, Spotter.ParseSeconds("1:30"));
        Assert.Equal(120, Spotter.ParseSeconds("2 min"));
        Assert.Equal(45, Spotter.ParseSeconds("45s"));
        Assert.Equal(75, Spotter.ParseSeconds("75"));
        Assert.Null(Spotter.ParseSeconds("long"));
    }

    // ---------- audio and the kit ----------

    [Fact]
    public void AWrappedLoopKeepsEverySample()
    {
        var b = AudioBufferOf(1000, i => (float)Math.Sin(i * 0.05));
        var w = SoundtrackKit.Wrap(b, 600);
        Assert.Equal(600, w.Length);
        Assert.Equal((double)b.Channels[0].Sum(), w.Channels[0].Sum(), 2);
        Assert.Equal((double)(b.Channels[0][10] + b.Channels[0][610]), w.Channels[0][10], 5);
    }

    static Booth.Core.Audio.AudioBuffer AudioBufferOf(int n, Func<int, float> f) =>
        new(48000, [Enumerable.Range(0, n).Select(f).ToArray(), Enumerable.Range(0, n).Select(f).ToArray()]);

    [Fact]
    public void LoopFilesCarryTheirLoopPoints()
    {
        var path = Path.Combine(Path.GetTempPath(), $"booth-loop-{Guid.NewGuid():N}.wav");
        SoundtrackKit.WriteLoop(path, AudioBufferOf(4800, i => 0.1f), 4800);
        Assert.Equal(4800, SoundtrackKit.LoopEnd(path));
        var back = Booth.Core.Audio.WavFile.Read(path);
        Assert.Equal(4800, back.Length);
        File.Delete(path);
    }

    [Fact]
    public void ARenderedLoopIsExactlyItsBars()
    {
        var doc = StoryText.Split("Level 1: Cave\n\nSneak past the guards in the dark cave.", "Loop", StoryMedium.Game);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc), new ScoreOptions { Length = CueLength.Short });
        var cue = plan.Get("L1", CueLayer.Explore)!;
        var r = SoundtrackKit.Render(cue, 48000, stems: false);
        var a = cue.Arrangement;
        Assert.Equal((long)Math.Round(a.TotalBars * a.BarSeconds * 48000), r.Mix.Length);
        Assert.Equal(r.Mix.Length, r.LoopSamples);
        // No click where it goes round: the jump from the last sample to the first is no bigger than the usual step.
        var x = r.Mix.Channels[0];
        var typical = Enumerable.Range(1, x.Length - 1).Select(i => Math.Abs(x[i] - x[i - 1])).OrderBy(v => v).ElementAt((int)(x.Length * 0.999));
        Assert.True(Math.Abs(x[0] - x[^1]) <= typical + 1e-3, $"jump {Math.Abs(x[0] - x[^1])} vs {typical}");
    }

    [Fact]
    public void TheKitHasEverythingAProductionNeeds()
    {
        var doc = StoryText.Split("Level 1: Meadow\n\nA calm meadow with butterflies.", "Tiny Quest", StoryMedium.Game);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc), new ScoreOptions { Length = CueLength.Short });
        var folder = Path.Combine(Path.GetTempPath(), "booth-kit-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var steps = new List<string>();
            var zip = SoundtrackKit.Write(plan, folder, (s, _) => steps.Add(s));
            Assert.Equal("Done", steps[^1]);
            var size = new FileInfo(zip).Length;
            var guess = SoundtrackKit.EstimateBytes(plan, stems: true);
            Assert.InRange(size, guess * 0.6, guess * 1.4);
            using var z = ZipFile.OpenRead(zip);
            var names = z.Entries.Select(e => e.FullName).ToList();
            const string root = "Tiny Quest soundtrack kit/";
            Assert.Contains(root + "Read me first.txt", names);
            Assert.Contains(root + "Cue sheet.csv", names);
            Assert.Contains(root + "Score.json", names);
            Assert.Contains(root + "Themes/Themes.mid", names);
            Assert.Equal(plan.Cues.Count, names.Count(n => n.StartsWith(root + "Loops/", StringComparison.Ordinal) && n.EndsWith(".wav", StringComparison.Ordinal)));
            Assert.Contains(names, n => n.Contains("Stems and MIDI/L1 Meadow (Intense)/MIDI/All parts.mid"));
            Assert.Contains(names, n => n.Contains("Stems and MIDI/L1 Meadow (Explore)/Stems/") && n.EndsWith("Theme.wav", StringComparison.Ordinal));
            using var sheet = new StreamReader(z.GetEntry(root + "Cue sheet.csv")!.Open());
            var rows = sheet.ReadToEnd().Trim().Split('\n');
            Assert.Equal(plan.Cues.Count + 1, rows.Length);
            Assert.StartsWith("Order,Cue,Title", rows[0].TrimStart('\uFEFF'));
            using var json = new StreamReader(z.GetEntry(root + "Score.json")!.Open());
            var back = JsonSerializer.Deserialize<Soundtrack>(json.ReadToEnd(), Library.Json)!;
            Assert.Equal(plan.Cues.Count, back.Cues.Count);
            // A loop at 48 kHz, with its loop points.
            var loop = z.Entries.First(e => e.FullName.StartsWith(root + "Loops/", StringComparison.Ordinal) && e.FullName.Contains("Explore"));
            var tmp = Path.Combine(folder, "loop.wav");
            loop.ExtractToFile(tmp);
            var wav = Booth.Core.Audio.WavFile.Read(tmp);
            Assert.Equal(48000, wav.SampleRate);
            Assert.Equal(wav.Length, SoundtrackKit.LoopEnd(tmp));
        }
        finally { try { Directory.Delete(folder, true); } catch (IOException) { } }
    }

    [Fact]
    public void AKitWithoutStemsKeepsTheMidi()
    {
        var doc = StoryText.Split("INT. ROOM - DAY\n\nThey laugh and smile.\n\nEXT. ROAD - NIGHT\n\nA quiet walk home.", "Small", StoryMedium.Film);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc), new ScoreOptions { Length = CueLength.Short });
        var folder = Path.Combine(Path.GetTempPath(), "booth-kit-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            using var z = ZipFile.OpenRead(SoundtrackKit.Write(plan, folder, stems: false));
            var names = z.Entries.Select(e => e.FullName).ToList();
            Assert.DoesNotContain(names, n => n.Contains("/Stems/"));
            Assert.Equal(plan.Cues.Count, names.Count(n => n.EndsWith("/MIDI/All parts.mid", StringComparison.Ordinal)));
            Assert.Equal(plan.Cues.Count, names.Count(n => n.Contains("/Score/") && n.EndsWith(".wav", StringComparison.Ordinal)));
            Assert.Contains(names, n => n.EndsWith("/Score/01 1M1 Main Title.wav", StringComparison.Ordinal));
        }
        finally { try { Directory.Delete(folder, true); } catch (IOException) { } }
    }
}

public class SoundtrackChangeTests
{
    [Fact]
    public void ChangingALevelsMoodKeepsItsLayersInStep()
    {
        var doc = StoryText.Split("Level 1: Forest\n\nExplore the quiet forest and collect coins.", "Quest", StoryMedium.Game);
        var plan = Spotter.Plan(doc, ThemeReader.Read(doc));
        var explore = plan.Get("L1", CueLayer.Explore)!;
        var seconds = explore.Composition.TargetSeconds;
        Spotter.Recompose(plan, explore, Mood.Dark);
        Assert.Equal(Mood.Dark, explore.Mood);
        Assert.Equal(seconds, explore.Composition.TargetSeconds);
        Assert.NotNull(explore.Composition.Theme);
        var e = explore.Composition.ToArrangement();
        var i = plan.Get("L1", CueLayer.Intense)!.Composition.ToArrangement();
        Assert.Equal(e.TotalBars, i.TotalBars);
        Assert.Equal(e.Bpm, i.Bpm);
        Assert.Equal(e.ChordPerBar, i.ChordPerBar);
        Assert.True(e.Key.Minor);
    }
}
