using System.IO.Compression;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;

namespace Booth.Core.Score;

/// Reads the writing a soundtrack is made for, from whatever file it comes in: a screenplay (Fountain, Final Draft,
/// PDF), a book (EPUB, Word, PDF, text), a story, a game design document, or a level list (Excel, CSV, JSON).
/// Everything is read on this computer, with no AI and nothing sent anywhere.
public static class StoryReader
{
    public static readonly string[] Extensions =
    [
        ".txt", ".md", ".markdown", ".fountain", ".spmd", ".fdx", ".epub", ".pdf", ".docx", ".xlsx", ".xlsm", ".csv", ".tsv",
        ".json", ".yaml", ".yml", ".html", ".htm", ".xhtml",
    ];

    public static bool CanRead(string path) => Extensions.Contains(Path.GetExtension(path).ToLowerInvariant());

    /// The largest file Booth reads: a long novel as EPUB or PDF is well under this.
    public const long MaxBytes = 80L * 1024 * 1024;

    public static StoryDocument Read(string path)
    {
        var info = new FileInfo(path);
        if (!info.Exists) throw new FileNotFoundException("Booth couldn't find that file.", path);
        if (info.Length > MaxBytes) throw new InvalidDataException("That file is too big to read (over 80 MB).");
        var name = Path.GetFileNameWithoutExtension(path);
        var doc = Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".fountain" or ".spmd" => StoryText.Split(ReadText(path), name, StoryMedium.Film, "Fountain screenplay"),
            ".fdx" => FinalDraft(path, name),
            ".epub" => Epub(path, name),
            ".pdf" => Pdf(path, name),
            ".docx" => Docx(path, name),
            ".xlsx" or ".xlsm" => Excel(path, name),
            ".csv" => StoryText.FromTable(StoryText.ParseDelimited(ReadText(path), ','), name, "CSV sheet"),
            ".tsv" => StoryText.FromTable(StoryText.ParseDelimited(ReadText(path), '\t'), name, "TSV sheet"),
            ".json" => Json(ReadText(path), name),
            ".html" or ".htm" or ".xhtml" => StoryText.Split(StoryText.FromHtml(ReadText(path)), name, null, "Web page"),
            ".yaml" or ".yml" => StoryText.Split(ReadText(path), name, StoryMedium.Game, "YAML file"),
            _ => StoryText.Split(ReadText(path), name, null, "Text"),
        };
        if (doc.Parts.Count == 0 || doc.Words < 3)
            throw new InvalidDataException("Booth couldn't find any words in that file. If it's a scanned PDF, export it with text, or paste the text instead.");
        return doc with { SourceName = Path.GetFileName(path) };
    }

    /// Text pasted straight into Booth.
    public static StoryDocument FromPasted(string text, StoryMedium? medium = null)
    {
        var doc = StoryText.Split(text, "", medium, "Pasted text");
        return doc.Title == "Untitled story" ? doc with { Title = "My story" } : doc;
    }

    static string ReadText(string path)
    {
        var bytes = File.ReadAllBytes(path);
        // UTF-8 with or without a mark; anything that isn't valid UTF-8 is read as Windows Latin.
        try { return new UTF8Encoding(false, true).GetString(bytes).TrimStart('\uFEFF'); }
        catch (DecoderFallbackException) { return Encoding.Latin1.GetString(bytes); }
    }

    static XDocument? Xml(ZipArchive zip, string entry)
    {
        var e = zip.GetEntry(entry) ?? zip.Entries.FirstOrDefault(x => string.Equals(x.FullName, entry, StringComparison.OrdinalIgnoreCase));
        if (e is null) return null;
        using var s = e.Open();
        // No DTDs: an EPUB or Word file can't make Booth fetch anything.
        using var reader = System.Xml.XmlReader.Create(s, new System.Xml.XmlReaderSettings { DtdProcessing = System.Xml.DtdProcessing.Ignore, XmlResolver = null });
        return XDocument.Load(reader);
    }

    static string Entry(ZipArchive zip, string entry)
    {
        var e = zip.GetEntry(entry) ?? zip.Entries.FirstOrDefault(x => string.Equals(x.FullName, entry, StringComparison.OrdinalIgnoreCase));
        if (e is null) return "";
        using var s = new StreamReader(e.Open(), Encoding.UTF8);
        return s.ReadToEnd();
    }

    static string Combine(string folder, string href)
    {
        var path = (folder.Length > 0 ? folder + "/" : "") + Uri.UnescapeDataString(href.Split('#')[0]);
        var stack = new Stack<string>();
        foreach (var bit in path.Split('/'))
        {
            if (bit == "..") { if (stack.Count > 0) stack.Pop(); }
            else if (bit is not ("." or "")) stack.Push(bit);
        }
        return string.Join("/", stack.Reverse());
    }

    // ---------- EPUB ----------

    static readonly Regex FrontMatter = new(@"^(copyright|contents|table of contents|acknowledg|dedication|about the author|also by|title page|cover|index|imprint|colophon)",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    /// An EPUB is a ZIP of XHTML pages in reading order (the "spine"). Each page that holds a chapter becomes a part;
    /// covers, contents and copyright pages are left out.
    static StoryDocument Epub(string path, string name)
    {
        using var zip = ZipFile.OpenRead(path);
        var container = Xml(zip, "META-INF/container.xml");
        var opfPath = container?.Descendants().FirstOrDefault(e => e.Name.LocalName == "rootfile")?.Attribute("full-path")?.Value
                      ?? zip.Entries.FirstOrDefault(e => e.FullName.EndsWith(".opf", StringComparison.OrdinalIgnoreCase))?.FullName
                      ?? throw new InvalidDataException("That EPUB has no table of its pages.");
        var opf = Xml(zip, opfPath) ?? throw new InvalidDataException("That EPUB's page list can't be read.");
        var folder = opfPath.Contains('/') ? opfPath[..opfPath.LastIndexOf('/')] : "";
        var title = opf.Descendants().FirstOrDefault(e => e.Name.LocalName == "title")?.Value.Trim();
        var manifest = opf.Descendants().Where(e => e.Name.LocalName == "item")
            .Select(e => (Id: e.Attribute("id")?.Value, Href: e.Attribute("href")?.Value))
            .Where(x => x.Id is not null && x.Href is not null)
            .ToDictionary(x => x.Id!, x => x.Href!);
        var spine = opf.Descendants().Where(e => e.Name.LocalName == "itemref").Select(e => e.Attribute("idref")?.Value).OfType<string>().ToList();

        var parts = new List<StoryPart>();
        foreach (var id in spine)
        {
            if (!manifest.TryGetValue(id, out var href)) continue;
            var html = Entry(zip, Combine(folder, href));
            if (html.Length == 0) continue;
            var heading = Regex.Match(html, @"<h[1-3]\b[^>]*>(.*?)</h[1-3]>", RegexOptions.Singleline | RegexOptions.IgnoreCase) is { Success: true } h
                ? System.Net.WebUtility.HtmlDecode(Regex.Replace(h.Groups[1].Value, "<[^>]+>", " ")).Trim()
                : Regex.Match(html, @"<title>(.*?)</title>", RegexOptions.Singleline | RegexOptions.IgnoreCase) is { Success: true } t ? System.Net.WebUtility.HtmlDecode(t.Groups[1].Value).Trim() : "";
            heading = Regex.Replace(heading, @"\s+", " ");
            var text = StoryText.FromHtml(html);
            if (StoryText.CountWords(text) < 60 || FrontMatter.IsMatch(heading)) continue;
            if (heading.Length == 0 || heading.Length > 90) heading = $"Chapter {parts.Count + 1}";
            parts.Add(new StoryPart(heading, text));
        }
        return new StoryDocument(string.IsNullOrWhiteSpace(title) ? name : title, StoryMedium.Book, parts) { SourceKind = "EPUB book" };
    }

    // ---------- Word ----------

    /// A Word document's paragraphs, with its Heading styles marked as headings.
    static StoryDocument Docx(string path, string name)
    {
        using var zip = ZipFile.OpenRead(path);
        var doc = Xml(zip, "word/document.xml") ?? throw new InvalidDataException("That Word file has no text in it.");
        var sb = new StringBuilder();
        foreach (var p in doc.Descendants().Where(e => e.Name.LocalName == "p"))
        {
            var text = string.Concat(p.Descendants().Where(e => e.Name.LocalName is "t" or "tab" or "br")
                .Select(e => e.Name.LocalName == "t" ? e.Value : e.Name.LocalName == "tab" ? "\t" : "\n")).Trim();
            if (text.Length == 0) { sb.AppendLine(); continue; }
            var style = p.Descendants().FirstOrDefault(e => e.Name.LocalName == "pStyle")?.Attributes().FirstOrDefault(a => a.Name.LocalName == "val")?.Value ?? "";
            if (Regex.IsMatch(style, @"^(Heading|Titre|berschrift)[12]$", RegexOptions.IgnoreCase) || style.Equals("SceneHeading", StringComparison.OrdinalIgnoreCase)) sb.AppendLine().Append("## ");
            else if (style.Equals("Title", StringComparison.OrdinalIgnoreCase)) sb.Append("Title: ");
            sb.AppendLine(text).AppendLine();
        }
        return StoryText.Split(sb.ToString(), name, null, "Word document");
    }

    // ---------- Final Draft ----------

    /// Final Draft's .fdx: paragraphs typed as Scene Heading, Action, Character and Dialogue.
    static StoryDocument FinalDraft(string path, string name)
    {
        var settings = new System.Xml.XmlReaderSettings { DtdProcessing = System.Xml.DtdProcessing.Ignore, XmlResolver = null };
        using var reader = System.Xml.XmlReader.Create(path, settings);
        var x = XDocument.Load(reader);
        var sb = new StringBuilder();
        foreach (var p in x.Descendants().Where(e => e.Name.LocalName == "Paragraph"))
        {
            var type = p.Attribute("Type")?.Value ?? "";
            var text = string.Concat(p.Elements().Where(e => e.Name.LocalName == "Text").Select(e => e.Value)).Trim();
            if (text.Length == 0) continue;
            if (type == "Scene Heading")
            {
                var heading = text.ToUpperInvariant();
                if (!StoryText.IsSlugline(heading)) heading = "." + heading;
                sb.AppendLine().AppendLine(heading).AppendLine();
            }
            else sb.AppendLine(type == "Character" ? text.ToUpperInvariant() : text);
        }
        return StoryText.Split(sb.ToString(), name, StoryMedium.Film, "Final Draft screenplay");
    }

    // ---------- PDF ----------

    /// A PDF's words, put back into lines and paragraphs from where they sit on the page. Scanned pages (pictures of
    /// text) have no words to read.
    static StoryDocument Pdf(string path, string name)
    {
        using var pdf = UglyToad.PdfPig.PdfDocument.Open(path);
        var sb = new StringBuilder();
        foreach (var page in pdf.GetPages())
        {
            var words = page.GetWords().Where(w => !string.IsNullOrWhiteSpace(w.Text)).ToList();
            var lines = new List<(double Y, double Height, List<UglyToad.PdfPig.Content.Word> Words)>();
            foreach (var w in words.OrderByDescending(w => w.BoundingBox.Bottom).ThenBy(w => w.BoundingBox.Left))
            {
                var h = Math.Max(1, w.BoundingBox.Height);
                var line = lines.FindIndex(l => Math.Abs(l.Y - w.BoundingBox.Bottom) < Math.Max(l.Height, h) * 0.5);
                if (line < 0) lines.Add((w.BoundingBox.Bottom, h, [w]));
                else lines[line].Words.Add(w);
            }
            lines = lines.OrderByDescending(l => l.Y).ToList();
            double? last = null;
            foreach (var l in lines)
            {
                var text = string.Join(" ", l.Words.OrderBy(w => w.BoundingBox.Left).Select(w => w.Text)).Trim();
                if (text.Length == 0 || Regex.IsMatch(text, @"^\d+\.?$")) continue;   // page numbers
                if (last is { } y && y - l.Y > l.Height * 2.1) sb.AppendLine();
                sb.AppendLine(text);
                last = l.Y;
            }
            sb.AppendLine();
        }
        var title = pdf.Information?.Title;
        return StoryText.Split(sb.ToString(), string.IsNullOrWhiteSpace(title) ? name : title.Trim(), null, "PDF");
    }

    // ---------- Excel ----------

    /// An Excel workbook (.xlsx): the sheet that looks like a level, scene or chapter list, or the biggest one.
    static StoryDocument Excel(string path, string name)
    {
        using var zip = ZipFile.OpenRead(path);
        var sheets = ExcelSheets(zip);
        if (sheets.Count == 0) throw new InvalidDataException("That workbook has no sheets Booth can read.");
        var pick = sheets
            .OrderByDescending(s => Regex.IsMatch(s.Name, @"level|stage|scene|chapter|world|mission|story|cue", RegexOptions.IgnoreCase) ? 1 : 0)
            .ThenByDescending(s => s.Rows.Count(r => r.Any(c => c.Trim().Length > 0)))
            .First();
        var doc = StoryText.FromTable(pick.Rows, name, sheets.Count > 1 ? $"Excel sheet \"{pick.Name}\"" : "Excel sheet");
        return doc;
    }

    public static List<(string Name, List<string[]> Rows)> ExcelSheets(ZipArchive zip)
    {
        var shared = new List<string>();
        if (Xml(zip, "xl/sharedStrings.xml") is { } ss)
            foreach (var si in ss.Root!.Elements().Where(e => e.Name.LocalName == "si"))
                shared.Add(string.Concat(si.Descendants().Where(e => e.Name.LocalName == "t").Select(e => e.Value)));

        var rels = Xml(zip, "xl/_rels/workbook.xml.rels")?.Root?.Elements()
            .Select(e => (Id: e.Attribute("Id")?.Value, Target: e.Attribute("Target")?.Value))
            .Where(x => x.Id is not null && x.Target is not null)
            .ToDictionary(x => x.Id!, x => x.Target!) ?? [];
        var workbook = Xml(zip, "xl/workbook.xml");
        var output = new List<(string, List<string[]>)>();
        var sheetEls = workbook?.Descendants().Where(e => e.Name.LocalName == "sheet").ToList() ?? [];
        var index = 0;
        foreach (var s in sheetEls)
        {
            index++;
            var rid = s.Attributes().FirstOrDefault(a => a.Name.LocalName == "id")?.Value;
            var target = rid is not null && rels.TryGetValue(rid, out var t) ? t : $"worksheets/sheet{index}.xml";
            var file = target.StartsWith('/') ? target.TrimStart('/') : Combine("xl", target);
            if (Xml(zip, file) is not { } sheet) continue;
            output.Add((s.Attribute("name")?.Value ?? $"Sheet {index}", SheetRows(sheet, shared)));
        }
        if (output.Count == 0 && Xml(zip, "xl/worksheets/sheet1.xml") is { } only) output.Add(("Sheet 1", SheetRows(only, shared)));
        return output;
    }

    static List<string[]> SheetRows(XDocument sheet, List<string> shared)
    {
        var rows = new List<string[]>();
        foreach (var row in sheet.Descendants().Where(e => e.Name.LocalName == "row"))
        {
            var cells = new SortedDictionary<int, string>();
            var next = 0;
            foreach (var c in row.Elements().Where(e => e.Name.LocalName == "c"))
            {
                var col = c.Attribute("r")?.Value is { } r ? Column(r) : next;
                next = col + 1;
                var type = c.Attribute("t")?.Value;
                var v = c.Elements().FirstOrDefault(e => e.Name.LocalName == "v")?.Value ?? "";
                var value = type switch
                {
                    "s" when int.TryParse(v, out var i) && i >= 0 && i < shared.Count => shared[i],
                    "inlineStr" => string.Concat(c.Descendants().Where(e => e.Name.LocalName == "t").Select(e => e.Value)),
                    "b" => v == "1" ? "Yes" : "No",
                    _ => v,
                };
                cells[col] = value;
            }
            if (cells.Count == 0) continue;
            var width = cells.Keys.Max() + 1;
            rows.Add(Enumerable.Range(0, width).Select(i => cells.GetValueOrDefault(i, "")).ToArray());
        }
        return rows;
    }

    /// "C7" is column 2 (from 0).
    static int Column(string reference)
    {
        var n = 0;
        foreach (var ch in reference.TakeWhile(char.IsLetter)) n = n * 26 + (char.ToUpperInvariant(ch) - 'A' + 1);
        return Math.Max(0, n - 1);
    }

    // ---------- JSON level files ----------

    static readonly string[] NameKeys = ["name", "title", "level", "levelName", "scene", "chapter", "stage", "id"];

    /// A game's level file: the longest list of objects with names in it, one part per object. Every string in an
    /// object is read; "mood", "tempo", "length" and "style" keys are taken as they are.
    static StoryDocument Json(string text, string name)
    {
        using var json = JsonDocument.Parse(text, new JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip });
        JsonElement? best = null;
        var bestScore = 0;
        void Find(JsonElement e, int depth)
        {
            if (depth > 6) return;
            if (e.ValueKind == JsonValueKind.Array)
            {
                var score = e.EnumerateArray().Count(x => x.ValueKind == JsonValueKind.Object && x.EnumerateObject().Any(p => NameKeys.Contains(p.Name, StringComparer.OrdinalIgnoreCase)));
                if (score > bestScore) { bestScore = score; best = e; }
                foreach (var x in e.EnumerateArray()) Find(x, depth + 1);
            }
            else if (e.ValueKind == JsonValueKind.Object)
                foreach (var p in e.EnumerateObject()) Find(p.Value, depth + 1);
        }
        Find(json.RootElement, 0);
        var title = json.RootElement.ValueKind == JsonValueKind.Object
            && (json.RootElement.TryGetProperty("title", out var t) || json.RootElement.TryGetProperty("name", out t) || json.RootElement.TryGetProperty("game", out t))
            && t.ValueKind == JsonValueKind.String ? t.GetString()! : name;

        if (best is not { } list)
        {
            var all = new StringBuilder();
            Flatten(json.RootElement, "", all, 0);
            return StoryText.Split(all.ToString(), title, StoryMedium.Game, "JSON file");
        }
        var parts = new List<StoryPart>();
        foreach (var item in list.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.Object))
        {
            var heading = NameKeys.Select(k => item.EnumerateObject().FirstOrDefault(p => p.Name.Equals(k, StringComparison.OrdinalIgnoreCase)))
                .Where(p => p.Value.ValueKind is JsonValueKind.String or JsonValueKind.Number)
                .Select(p => p.Value.ValueKind == JsonValueKind.Number ? $"Level {p.Value}" : p.Value.GetString()!).FirstOrDefault(s => s.Trim().Length > 0)
                ?? $"Level {parts.Count + 1}";
            var hints = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var p in item.EnumerateObject())
                if (StoryText.HintFor(Regex.Replace(p.Name, "([a-z])([A-Z])", "$1 $2")) is { } hint && p.Value.ValueKind is JsonValueKind.String or JsonValueKind.Number)
                    hints[hint] = p.Value.ToString();
            var sb = new StringBuilder();
            Flatten(item, "", sb, 0);
            parts.Add(new StoryPart(heading, sb.ToString().Trim()) { Hints = hints });
        }
        return new StoryDocument(title, StoryMedium.Game, parts) { SourceKind = "JSON level file" };
    }

    static void Flatten(JsonElement e, string key, StringBuilder sb, int depth)
    {
        if (depth > 5) return;
        switch (e.ValueKind)
        {
            case JsonValueKind.Object:
                foreach (var p in e.EnumerateObject()) Flatten(p.Value, p.Name, sb, depth + 1);
                break;
            case JsonValueKind.Array:
                foreach (var x in e.EnumerateArray()) Flatten(x, key, sb, depth + 1);
                break;
            case JsonValueKind.String:
                var s = e.GetString()!.Trim();
                if (s.Length > 0 && !Regex.IsMatch(s, @"^[#\w\-/\.]+\.(png|jpg|wav|ogg|mp3|tmx|prefab|asset)$", RegexOptions.IgnoreCase))
                    sb.Append(key.Length > 0 ? $"{Regex.Replace(key, "([a-z])([A-Z])", "$1 $2")}: {s}. " : s + ". ");
                break;
            case JsonValueKind.True when key.Length > 0:
                sb.Append($"{Regex.Replace(key, "([a-z])([A-Z])", "$1 $2")}. ");
                break;
        }
    }
}
