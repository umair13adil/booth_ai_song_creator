using System.Text;
using System.Text.RegularExpressions;

namespace Booth.Core.Score;

/// Turns plain text (from any file, or pasted) into the parts music follows: scenes of a script, chapters of a book,
/// levels of a game. Pure functions, tested.
public static partial class StoryText
{
    public static int CountWords(string text) => WordRx().Matches(text).Count;

    [GeneratedRegex(@"[\p{L}\p{N}']+")] private static partial Regex WordRx();

    /// A screenplay scene heading: INT. KITCHEN - NIGHT, EXT. DESERT, INT./EXT. CAR, or a Fountain forced heading (".FLASHBACK").
    [GeneratedRegex(@"^(?:(?:INT|EXT|EST|INT\.?/EXT|I/E)[\.\s]|\.(?!\.)\p{L})")]
    private static partial Regex SluglineRx();

    [GeneratedRegex(@"^(?:#{1,3}\s+\S|(?:prologue|epilogue|interlude|chapter)\b\W*$|(?:prologue|epilogue|interlude)\s*[:\-–—]|(?:chapter|part|book|act)\s+(?:\d+|[ivxlcdm]+\b|(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty)\b))", RegexOptions.IgnoreCase)]
    private static partial Regex ChapterRx();

    /// Level 1, Stage 2-3, World 1-1, Zone: Lava Caves, Boss: The Warden, Mission 4, Area 51, Map 3.
    [GeneratedRegex(@"^(?:level|stage|world|zone|area|mission|boss|map|quest|dungeon|round|wave|episode)(?:\s*[\d#]|\s*[:\-–—]\s*\S|\s+(?:one|two|three|four|five|six|seven|eight|nine|ten)\b)", RegexOptions.IgnoreCase)]
    private static partial Regex LevelRx();

    [GeneratedRegex(@"^scene\s+\d+", RegexOptions.IgnoreCase)] private static partial Regex SceneRx();

    [GeneratedRegex(@"\b(level|levels|stage|player|players|enemy|enemies|boss|checkpoint|spawn|spawns|npc|npcs|quest|power-?up|loot|respawn|hp|xp|platform|puzzle|gameplay|biome|minimap|cutscene)\b", RegexOptions.IgnoreCase)]
    private static partial Regex GameWordRx();

    public static bool IsSlugline(string line) => line.Length <= 90 && SluglineRx().IsMatch(line) && !line.StartsWith("..", StringComparison.Ordinal);

    static bool IsHeading(string line, out bool slug)
    {
        slug = false;
        if (line.Length == 0 || line.Length > 90) return false;
        if (IsSlugline(line)) { slug = true; return true; }
        if (line.EndsWith('.') && !line.StartsWith('#') && CountWords(line) > 6) return false;
        return ChapterRx().IsMatch(line) || LevelRx().IsMatch(line) || SceneRx().IsMatch(line);
    }

    /// The heading as people would read it: no markdown hashes, no Fountain dot, no trailing colon.
    public static string CleanHeading(string line)
    {
        var s = line.Trim();
        if (s.StartsWith('#')) s = s.TrimStart('#').Trim();
        else if (s.StartsWith('.') && !s.StartsWith("..", StringComparison.Ordinal)) s = s[1..].Trim();
        return s.TrimEnd(':').Trim();
    }

    /// How sure Booth is that this is a script, a book or a game, from the words alone.
    public static StoryMedium GuessMedium(string text, int sluglines)
    {
        var words = Math.Max(1, CountWords(text));
        if (sluglines >= 2) return StoryMedium.Film;
        var game = GameWordRx().Matches(text).Count;
        if (game >= 3 && game * 1000.0 / words >= 4) return StoryMedium.Game;
        return StoryMedium.Book;
    }

    /// Splits text at its scene, chapter or level headings. Writing with no headings is cut into even parts at paragraph
    /// breaks, so a short story still gets more than one cue. `medium` forces the kind; otherwise Booth guesses it.
    public static StoryDocument Split(string text, string title, StoryMedium? medium = null, string sourceKind = "Text")
    {
        var lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n').Select(l => l.TrimEnd()).ToList();
        var parts = new List<StoryPart>();
        var sluglines = 0;
        string? heading = null;
        var body = new StringBuilder();
        var titleFound = title;

        void Flush()
        {
            var t = body.ToString().Trim();
            if (heading is not null || t.Length > 0)
            {
                // Writing before the first heading only counts when there's enough of it to score.
                if (heading is not null || CountWords(t) >= 40) parts.Add(new StoryPart(heading ?? "Opening", t));
            }
            body.Clear();
        }

        // A Fountain title page ("Title: ...") or a top-level markdown title names the story, not a scene.
        for (var i = 0; i < lines.Count; i++)
        {
            var line = lines[i].Trim();
            if (i < 12 && line.StartsWith("Title:", StringComparison.OrdinalIgnoreCase) && line.Length > 6)
            {
                titleFound = line[6..].Trim().Trim('_', '*');
                continue;
            }
            if (parts.Count == 0 && heading is null && body.Length == 0 && line.StartsWith("# ", StringComparison.Ordinal)
                && !ChapterRx().IsMatch(line[2..]) && !LevelRx().IsMatch(line[2..]) && lines.Skip(i + 1).Any(l => l.StartsWith("## ", StringComparison.Ordinal)))
            {
                titleFound = line[2..].Trim();
                continue;
            }
            if (IsHeading(line, out var slug))
            {
                if (slug) sluglines++;
                Flush();
                heading = CleanHeading(line);
                continue;
            }
            body.AppendLine(lines[i]);
        }
        Flush();

        var kind = medium ?? GuessMedium(text, sluglines);
        // One long part with no headings in it reads better as a few: a short story still gets more than one cue.
        if (parts.Count == 0 || (parts.Count == 1 && parts[0].Words > 700)) parts = Chunk(parts.Count == 1 ? parts[0].Text : text, kind);
        return new StoryDocument(titleFound.Length > 0 ? titleFound : "Untitled story", kind, parts) { SourceKind = sourceKind };
    }

    /// Writing with no headings, cut at paragraph breaks into parts of about the same length.
    static List<StoryPart> Chunk(string text, StoryMedium medium)
    {
        var paragraphs = Regex.Split(text.Trim(), @"\n\s*\n").Select(p => p.Trim()).Where(p => p.Length > 0).ToList();
        var words = CountWords(text);
        if (words == 0) return [];
        // About 350 words a part, between 1 and 12 parts.
        var count = Math.Clamp((int)Math.Round(words / 350.0), 1, 12);
        count = Math.Min(count, Math.Max(1, paragraphs.Count));
        var per = (double)words / count;
        var output = new List<StoryPart>();
        var sb = new StringBuilder();
        var have = 0;
        foreach (var p in paragraphs)
        {
            sb.AppendLine(p).AppendLine();
            have += CountWords(p);
            if (have >= per * (output.Count + 1) && output.Count < count - 1)
            {
                output.Add(new StoryPart(PartName(medium, output.Count + 1), sb.ToString().Trim()));
                sb.Clear();
            }
        }
        if (sb.Length > 0) output.Add(new StoryPart(PartName(medium, output.Count + 1), sb.ToString().Trim()));
        return output;
    }

    static string PartName(StoryMedium m, int n) => m switch { StoryMedium.Film => $"Scene {n}", StoryMedium.Game => $"Level {n}", _ => $"Part {n}" };

    // ---------- tables (Excel sheets, CSV) ----------

    static readonly string[] HeadingColumns = ["title", "name", "scene", "chapter", "level", "stage", "cue", "track", "episode", "mission", "world", "zone"];

    /// The kind of value a column holds, from its header.
    public static string? HintFor(string header)
    {
        var h = header.Trim().ToLowerInvariant();
        if (Regex.IsMatch(h, @"\b(mood|feel|feeling|emotion|tone|vibe|atmosphere)\b")) return "mood";
        if (Regex.IsMatch(h, @"\b(bpm|tempo)\b")) return "bpm";
        if (Regex.IsMatch(h, @"\b(length|duration|seconds|secs|minutes|mins|time|runtime)\b")) return "length";
        if (Regex.IsMatch(h, @"\b(style|genre|music)\b")) return "style";
        if (Regex.IsMatch(h, @"\b(intensity|energy|danger|difficulty)\b")) return "intensity";
        return null;
    }

    /// Rows of a sheet to parts. The first row is read as the header when it looks like one: its "title", "level" or
    /// "scene" column names each part, the other columns become the text Booth reads, and "mood", "tempo", "length" and
    /// "style" columns are taken as they are.
    public static StoryDocument FromTable(IReadOnlyList<string[]> rows, string title, string sourceKind)
    {
        var data = rows.Where(r => r.Any(c => !string.IsNullOrWhiteSpace(c))).ToList();
        if (data.Count == 0) return new StoryDocument(title, StoryMedium.Book, []) { SourceKind = sourceKind };
        var first = data[0];
        var header = first.Count(c => c.Trim().Length > 0) >= 2 && first.All(c => c.Trim().Length == 0 || !double.TryParse(c, out _)) && data.Count > 1;
        var names = header ? first.Select(c => c.Trim()).ToArray() : first.Select((_, i) => $"Column {i + 1}").ToArray();
        var body = header ? data.Skip(1).ToList() : data;
        var headingCol = header
            ? Array.FindIndex(names, n => HeadingColumns.Any(h => Regex.IsMatch(n, $@"\b{h}\b", RegexOptions.IgnoreCase)))
            : -1;
        if (headingCol < 0 && header && names.Length > 1) headingCol = 0;

        var parts = new List<StoryPart>();
        var all = new StringBuilder();
        for (var r = 0; r < body.Count; r++)
        {
            var row = body[r];
            var hints = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var text = new StringBuilder();
            for (var c = 0; c < row.Length; c++)
            {
                var v = row[c].Trim();
                if (v.Length == 0 || c == headingCol) continue;
                var name = c < names.Length ? names[c] : $"Column {c + 1}";
                if (header && HintFor(name) is { } hint) hints[hint] = v;
                text.Append(header ? $"{name}: {v}. " : v + " ");
            }
            var heading = headingCol >= 0 && headingCol < row.Length && row[headingCol].Trim().Length > 0
                ? row[headingCol].Trim()
                : $"Row {r + 1}";
            if (headingCol >= 0 && header && Regex.IsMatch(heading, @"^\d+$")) heading = $"{names[headingCol]} {heading}";
            parts.Add(new StoryPart(heading, text.ToString().Trim()) { Hints = hints });
            all.Append(heading).Append(' ').Append(text).Append(' ');
        }

        var columns = string.Join(" ", names).ToLowerInvariant();
        var medium = Regex.IsMatch(columns, @"\b(level|stage|world|boss|enemy|enemies|biome|zone|wave|mission)\b") ? StoryMedium.Game
            : Regex.IsMatch(columns, @"\b(scene|shot|int|ext|location)\b") ? StoryMedium.Film
            : Regex.IsMatch(columns, @"\b(chapter|page)\b") ? StoryMedium.Book
            : GuessMedium(all.ToString(), parts.Count(p => IsSlugline(p.Heading)));
        return new StoryDocument(title, medium, parts) { SourceKind = sourceKind };
    }

    /// Comma- or tab-separated text, with quoted fields.
    public static List<string[]> ParseDelimited(string text, char separator)
    {
        var rows = new List<string[]>();
        var row = new List<string>();
        var field = new StringBuilder();
        var quoted = false;
        for (var i = 0; i < text.Length; i++)
        {
            var ch = text[i];
            if (quoted)
            {
                if (ch == '"' && i + 1 < text.Length && text[i + 1] == '"') { field.Append('"'); i++; }
                else if (ch == '"') quoted = false;
                else field.Append(ch);
                continue;
            }
            if (ch == '"' && field.Length == 0) quoted = true;
            else if (ch == separator) { row.Add(field.ToString()); field.Clear(); }
            else if (ch == '\n' || ch == '\r')
            {
                if (ch == '\r' && i + 1 < text.Length && text[i + 1] == '\n') i++;
                row.Add(field.ToString());
                field.Clear();
                rows.Add(row.ToArray());
                row.Clear();
            }
            else field.Append(ch);
        }
        if (field.Length > 0 || row.Count > 0) { row.Add(field.ToString()); rows.Add(row.ToArray()); }
        return rows;
    }

    // ---------- markup ----------

    /// HTML or XHTML to plain text, keeping paragraph breaks and marking headings so `Split` sees them.
    public static string FromHtml(string html)
    {
        var s = Regex.Replace(html, @"<(script|style|head)\b.*?</\1>", "", RegexOptions.Singleline | RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"<h[1-3]\b[^>]*>(.*?)</h[1-3]>", m => "\n\n## " + Regex.Replace(m.Groups[1].Value, "<[^>]+>", " ").Trim() + "\n\n",
            RegexOptions.Singleline | RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"<br\s*/?>", "\n", RegexOptions.IgnoreCase);
        s = Regex.Replace(s, @"</(p|div|li|tr|blockquote|section|h[4-6])>", "\n\n", RegexOptions.IgnoreCase);
        s = Regex.Replace(s, "<[^>]+>", " ");
        s = System.Net.WebUtility.HtmlDecode(s);
        s = Regex.Replace(s, @"[ \t\u00a0]+", " ");
        s = Regex.Replace(s, @" *\n *", "\n");
        s = Regex.Replace(s, @"\n{3,}", "\n\n");
        return s.Trim();
    }
}
