using System.Globalization;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Booth.Core.Composer;
using Booth.Core.Music;

namespace Booth.Core.Score;

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum CueLength { Short, Standard, Long }

/// What the person chose before Booth writes the score.
public sealed record ScoreOptions
{
    /// Overrides what Booth guessed the writing is.
    public StoryMedium? Medium { get; init; }
    public ScorePalette Palette { get; init; } = ScorePalette.Auto;
    public CueLength Length { get; init; } = CueLength.Standard;
    /// The most cues (scenes are grouped when there are more). Games count each level once, whatever its layers.
    public int MaxCues { get; init; } = 24;
    /// Explore and intense layers for every game level.
    public bool Layers { get; init; } = true;
    public string Title { get; init; } = "";
}

/// Spotting: deciding where music goes and what it does, the way a composer and director go through a film scene by
/// scene. Booth groups the parts into cues, gives the story a key and a theme, gives each main character a theme of
/// their own, and builds a composition for every cue. Pure functions, tested.
public static class Spotter
{
    public static Soundtrack Plan(StoryDocument doc, StoryReading reading, ScoreOptions? options = null)
    {
        var o = options ?? new ScoreOptions();
        var medium = o.Medium ?? doc.Medium;
        var title = o.Title.Trim().Length > 0 ? o.Title.Trim() : doc.Title;
        var palette = o.Palette == ScorePalette.Auto && reading.SouthAsian ? ScorePalette.SouthAsian : o.Palette;
        var main = reading.Main;
        // The home key: D minor for a minor story, D major for a bright one. Strings, horns and most voices sit well in D.
        var home = new MusicalKey(2, main.IsMinor());
        var slow = main is Mood.Calm or Mood.Sad or Mood.Romantic;
        var themes = new List<Motif> { Leitmotif.For(title.Length > 0 ? title : "theme", 0, slow) with { Name = "Main theme" } };
        foreach (var name in reading.Characters.Take(3)) themes.Add(Leitmotif.For(name) with { Name = name });

        var s = new Soundtrack
        {
            Title = title, Medium = medium, Palette = o.Palette, Source = doc.SourceName, SourceKind = doc.SourceKind, Main = main, HomeKey = home,
            SouthAsian = reading.SouthAsian, Themes = themes,
        };
        var scale = o.Length switch { CueLength.Short => 0.7, CueLength.Long => 1.4, _ => 1.0 };
        var groups = Group(doc, reading, medium, Math.Max(1, o.MaxCues - (medium == StoryMedium.Game ? 1 : 2)));
        if (medium == StoryMedium.Game) PlanGame(s, doc, reading, groups, palette, scale, o.Layers);
        else PlanLinear(s, doc, reading, groups, palette, scale);
        return s;
    }

    // ---------- grouping parts into cues ----------

    /// Parts that become one cue, as index ranges. Neighbouring parts with the same feeling are joined first, then
    /// the shortest pairs, until there are no more than `max`. In a script, very short scenes in a row with the same
    /// feeling always share a cue: a composer scores the sequence, not each cut.
    public static List<(int From, int To)> Group(StoryDocument doc, StoryReading reading, StoryMedium medium, int max)
    {
        var groups = Enumerable.Range(0, doc.Parts.Count).Select(i => (From: i, To: i)).ToList();
        int Words((int From, int To) g) => Enumerable.Range(g.From, g.To - g.From + 1).Sum(i => doc.Parts[i].Words);
        Mood MoodOf((int From, int To) g) => reading.Parts[g.From].Mood;
        bool Same((int From, int To) a, (int From, int To) b) => MoodOf(a) == MoodOf(b);

        if (medium == StoryMedium.Film)
            for (var i = 0; i + 1 < groups.Count;)
            {
                if (Same(groups[i], groups[i + 1]) && Words(groups[i]) + Words(groups[i + 1]) < 600 && !reading.Parts[groups[i + 1].From].Given)
                { groups[i] = (groups[i].From, groups[i + 1].To); groups.RemoveAt(i + 1); }
                else i++;
            }

        while (groups.Count > max)
        {
            var best = -1;
            var bestCost = double.MaxValue;
            for (var i = 0; i + 1 < groups.Count; i++)
            {
                var cost = Words(groups[i]) + Words(groups[i + 1]) + (Same(groups[i], groups[i + 1]) ? 0 : 1_000_000);
                if (cost < bestCost) { bestCost = cost; best = i; }
            }
            groups[best] = (groups[best].From, groups[best + 1].To);
            groups.RemoveAt(best + 1);
        }
        return groups;
    }

    /// The feeling of a group: the mood of its longest part, the highest intensity, the setting most of it has.
    static (Mood Mood, Mood? Second, double Intensity, Setting Setting, List<string> Cast, List<string> Evidence, bool Given) Feel(StoryReading r, (int From, int To) g)
    {
        var parts = r.Parts.Skip(g.From).Take(g.To - g.From + 1).ToList();
        var lead = parts.OrderByDescending(p => p.Given).ThenByDescending(p => p.Words).First();
        var second = parts.Select(p => p.Mood).FirstOrDefault(m => m != lead.Mood) is var other && parts.Any(p => p.Mood != lead.Mood) ? other : lead.Second;
        var cast = parts.SelectMany(p => p.Characters).GroupBy(x => x).OrderByDescending(x => x.Count()).Select(x => x.Key).ToList();
        var setting = parts.Select(p => p.Setting).Where(x => x != Setting.None).GroupBy(x => x).OrderByDescending(x => x.Count()).Select(x => x.Key).FirstOrDefault();
        return (lead.Mood, second, parts.Max(p => p.Intensity), setting, cast, lead.Evidence.ToList(), lead.Given);
    }

    // ---------- key, length and the theme of a cue ----------

    /// The key a cue plays in: the home key, its relative major or minor for the other colour, and a step up for the
    /// big moments near the end, so the climax lifts.
    public static MusicalKey KeyFor(MusicalKey home, Mood mood, double intensity, double position)
    {
        var minor = mood.IsMinor();
        var key = minor == home.Minor ? home : minor ? new MusicalKey((home.Root + 9) % 12, true) : new MusicalKey((home.Root + 3) % 12, false);
        if (position >= 0.7 && intensity >= 0.85) key = key with { Root = (key.Root + 2) % 12 };
        return key;
    }

    /// Seconds from a sheet's length column: "90", "1:30", "2 min", "45s".
    public static double? ParseSeconds(string text)
    {
        var t = text.Trim().ToLowerInvariant();
        if (Regex.Match(t, @"^(\d+):(\d{1,2})$") is { Success: true } mmss)
            return int.Parse(mmss.Groups[1].Value, CultureInfo.InvariantCulture) * 60 + int.Parse(mmss.Groups[2].Value, CultureInfo.InvariantCulture);
        if (Regex.Match(t, @"^(\d+(?:\.\d+)?)\s*(m|min|mins|minutes?)$") is { Success: true } min)
            return double.Parse(min.Groups[1].Value, CultureInfo.InvariantCulture) * 60;
        if (Regex.Match(t, @"^(\d+(?:\.\d+)?)\s*(s|sec|secs|seconds?)?$") is { Success: true } sec)
            return double.Parse(sec.Groups[1].Value, CultureInfo.InvariantCulture);
        return null;
    }

    static string? Hint(StoryDocument doc, (int From, int To) g, string key) =>
        Enumerable.Range(g.From, g.To - g.From + 1).Select(i => doc.Parts[i].Hints.GetValueOrDefault(key)).FirstOrDefault(v => !string.IsNullOrWhiteSpace(v));

    /// A style the sheet asked for by name ("rock", "lo-fi", "qawwali").
    static Genre? StyleHint(string? text)
    {
        if (text is null) return null;
        static string Plain(string x) => Regex.Replace(x.ToLowerInvariant(), "[^a-z&]", "");
        var t = Plain(text);
        foreach (var g in GenreInfo.All)
            if (Plain(g.Title()) == t || Plain(g.ToString()) == t) return g;
        return null;
    }

    /// Applies what the sheet said outright: a tempo and a style.
    static void Follow(Composition c, StoryDocument doc, (int From, int To) g, List<string> why)
    {
        if (StyleHint(Hint(doc, g, "style")) is { } style)
        {
            c.UseStyle(style);
            why.Add($"{style.Title()}, as the sheet asks.");
        }
        if (Hint(doc, g, "bpm") is { } raw && int.TryParse(Regex.Match(raw, @"\d+").Value, out var bpm) && bpm is >= 50 and <= 180)
        {
            c.Bpm = bpm;
            why.Add($"{bpm} BPM, as the sheet asks.");
        }
    }

    static CueTheme ThemeFor(Soundtrack s, List<string> cast, bool underscore, bool loop, out string name)
    {
        var mainTheme = s.Themes[0];
        var character = cast.Select(c => s.Themes.FirstOrDefault(t => t.Name == c)).FirstOrDefault(t => t is not null);
        name = character is null ? mainTheme.Name : $"{character.Name}'s theme";
        return new CueTheme
        {
            Lead = character ?? mainTheme,
            Answer = character is null ? null : mainTheme,
            Sparse = underscore,
            WaitForIntro = !loop,
        };
    }

    static string Why(Mood mood, Mood? second, double intensity, Setting setting, List<string> evidence, bool given, Composition c)
    {
        var feel = given ? $"{mood.Title()}, as the sheet says" : $"Reads as {mood.Title().ToLowerInvariant()}{(second is { } s2 ? $" with some {s2.Title().ToLowerInvariant()}" : "")}"
            + (evidence.Count > 0 ? $" ({string.Join(", ", evidence.Take(4))})" : "");
        var how = intensity >= 0.75 ? "high intensity" : intensity >= 0.45 ? "medium intensity" : "low intensity";
        var where = setting == Setting.None ? "" : $", set {SettingWords(setting)}";
        return $"{feel}{where}; {how}. {c.Genre.Title()} at {c.Bpm} BPM in {c.Key.LongName}{(c.Muted.Contains(ComposerPart.Drums) ? ", no drums" : "")}.";
    }

    static string SettingWords(Setting s) => s switch
    {
        Setting.Night => "at night", Setting.City => "in a city", Setting.Nature => "outdoors", Setting.Sea => "by the sea", Setting.Desert => "in a desert",
        Setting.Snow => "in snow", Setting.Space => "in space", Setting.Castle => "in a castle or palace", Setting.Village => "in a village",
        Setting.Underground => "underground", Setting.Rain => "in the rain", _ => "",
    };

    /// The setting nudges the sound: nights and underground places darker and sparser, open places wider.
    static void Colour(Composition c, Setting setting)
    {
        switch (setting)
        {
            case Setting.Night or Setting.Underground:
                c.Levels[ComposerPart.Drums] = c.Level(ComposerPart.Drums) - 2;
                if (!c.Strings) { c.Strings = true; c.StringsThroughout = true; }
                break;
            case Setting.Space or Setting.Snow or Setting.Desert or Setting.Sea:
                c.Strings = true;
                c.StringsThroughout = true;
                c.HeldKeys = true;
                break;
            case Setting.Rain:
                c.Master = "warm";
                break;
        }
    }

    // ---------- films and books ----------

    static void PlanLinear(Soundtrack s, StoryDocument doc, StoryReading r, List<(int From, int To)> groups, ScorePalette palette, double scale)
    {
        var film = s.Medium == StoryMedium.Film;
        var southAsian = palette == ScorePalette.SouthAsian;
        // Main title: the story's theme, in the home key, in its main feeling, a little more than a minute and a half.
        var titleMood = s.Main is Mood.Calm or Mood.Sad ? s.Main : s.Main.IsMinor() ? Mood.Epic : Mood.Wonder;
        var opening = MoodSound.Compose(titleMood, 0.6, palette, southAsian, s.HomeKey, 100 * scale, "suite");
        opening.Title = film ? "Main Title" : "Prologue";
        opening.Theme = new CueTheme { Lead = s.Themes[0], WaitForIntro = true };
        s.Cues.Add(new Cue
        {
            Number = film ? "1M1" : "00", Title = opening.Title, Scene = "Opening titles", Kind = CueKind.MainTitle, Mood = titleMood, Intensity = 0.6,
            Theme = "Main theme", Composition = opening,
            Why = [$"The story's main feeling is {s.Main.Title().ToLowerInvariant()}, so its theme opens the score in {s.HomeKey.LongName}."],
        });

        for (var i = 0; i < groups.Count; i++)
        {
            var g = groups[i];
            var (mood, second, intensity, setting, cast, evidence, given) = Feel(r, g);
            var position = groups.Count == 1 ? 0.5 : (double)i / (groups.Count - 1);
            var key = KeyFor(s.HomeKey, mood, intensity, position);
            var words = Enumerable.Range(g.From, g.To - g.From + 1).Sum(x => doc.Parts[x].Words);
            // A script page (about 180 words) is about a minute on screen; the music covers most of it. A chapter gets an
            // album-length track, a little longer for long chapters.
            var seconds = film ? Math.Clamp(words / 180.0 * 60 * 0.8, 60, 180) : Math.Clamp(110 + Math.Log10(Math.Max(1, words / 300.0)) * 45, 90, 210);
            if (Hint(doc, g, "length") is { } len && ParseSeconds(len) is { } given2) seconds = given2;
            else seconds *= scale;
            var form = MoodSound.For(mood, palette, southAsian).Form;
            var c = MoodSound.Compose(mood, intensity, palette, southAsian, key, seconds, form);
            var heading = doc.Parts[g.From].Heading + (g.To > g.From ? $" to {doc.Parts[g.To].Heading}" : "");
            var why = new List<string>();
            Colour(c, setting);
            Follow(c, doc, g, why);
            c.Theme = ThemeFor(s, cast, form == "underscore", loop: false, out var themeName);
            var reel = film ? Math.Min(9, 1 + (int)(position * 3 - 1e-9)) : 0;
            var number = film ? $"{reel}M{s.Cues.Count(x => x.Number.StartsWith($"{reel}M", StringComparison.Ordinal)) + 1}" : $"{i + 1:00}";
            c.Title = $"{number} {ShortTitle(doc.Parts[g.From].Heading, film)}";
            why.Insert(0, Why(mood, second, intensity, setting, evidence, given, c));
            if (themeName != "Main theme") why.Add(form == "underscore" ? $"{themeName} is hinted at, under the scene." : $"{themeName} leads; the main theme answers when the cue rises.");
            s.Cues.Add(new Cue
            {
                Number = number, Title = ShortTitle(doc.Parts[g.From].Heading, film), Scene = heading, Kind = CueKind.Scene, Mood = mood, Second = second,
                Intensity = intensity, Setting = setting, Theme = themeName, Composition = c, Why = why,
            });
        }

        // End credits: the main theme again, warmer if the story ends well.
        var last = r.Parts.Count > 0 ? r.Parts[^1].Mood : s.Main;
        var endMood = last is Mood.Sad or Mood.Dark or Mood.Tense ? (last == Mood.Sad ? Mood.Sad : Mood.Epic) : Mood.Triumphant;
        var end = MoodSound.Compose(endMood, 0.7, palette, southAsian, KeyFor(s.HomeKey, endMood, 0.7, 1), 150 * scale, "suite");
        end.Ending = ComposerEnding.Hold;
        end.Theme = new CueTheme { Lead = s.Themes[0], Answer = s.Themes.Count > 1 ? s.Themes[1] : null, WaitForIntro = true };
        var lastReel = film ? s.Cues.Select(x => x.Number[0] - '0').Where(x => x is >= 1 and <= 9).DefaultIfEmpty(1).Max() : 0;
        var endNumber = film ? $"{lastReel}M{s.Cues.Count(x => x.Number.StartsWith($"{lastReel}M", StringComparison.Ordinal)) + 1}" : $"{groups.Count + 1:00}";
        end.Title = film ? "End Credits" : "Epilogue";
        s.Cues.Add(new Cue
        {
            Number = endNumber, Title = end.Title, Scene = "End credits", Kind = CueKind.EndCredits, Mood = endMood, Intensity = 0.7, Theme = "Main theme",
            Composition = end, Why = [$"The story ends {last.Title().ToLowerInvariant()}, so the credits play the main theme as {endMood.Title().ToLowerInvariant()}."],
        });
    }

    /// A heading short enough for a track list: "INT. KITCHEN - NIGHT" reads "Kitchen, night".
    public static string ShortTitle(string heading, bool film, bool game = false)
    {
        var h = heading.Trim();
        // "Level 2: Storm Tower" is cue L2 already, so its title is "Storm Tower".
        if (game && Regex.Match(h, @"^(?:level|stage|world|zone|area|mission|map|round|wave)\s*[\w\-\.]*\s*[:\-–—]\s*(.+)$", RegexOptions.IgnoreCase) is { Success: true } m) h = m.Groups[1].Value;
        if (film && StoryText.IsSlugline(h))
        {
            h = Regex.Replace(h, @"^(INT\.?/EXT|INT|EXT|EST|I/E)[\.\s]+", "", RegexOptions.IgnoreCase).Trim().TrimStart('.');
            var bits = h.Split([" - ", " – ", " — "], StringSplitOptions.RemoveEmptyEntries).Select(b => b.Trim()).ToArray();
            h = string.Join(", ", bits.Select((b, i) => i == 0 ? Title(b) : b.ToLowerInvariant()));
        }
        h = Regex.Replace(h, @"\s+", " ");
        return h.Length > 48 ? h[..45].TrimEnd() + "…" : h;
    }

    static string Title(string s) => string.Join(" ", s.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries)
        .Select((w, i) => i > 0 && w is "of" or "the" or "a" or "and" or "in" or "on" ? w : char.ToUpperInvariant(w[0]) + w[1..]));

    // ---------- games ----------

    static void PlanGame(Soundtrack s, StoryDocument doc, StoryReading r, List<(int From, int To)> groups, ScorePalette palette, double scale, bool layers)
    {
        var southAsian = palette == ScorePalette.SouthAsian;
        var menuMood = s.Main is Mood.Dark or Mood.Tense ? Mood.Mystery : s.Main is Mood.Action ? Mood.Epic : Mood.Wonder;
        var menu = MoodSound.Compose(menuMood, 0.4, palette, southAsian, KeyFor(s.HomeKey, menuMood, 0.4, 0), 64 * scale, "loop");
        menu.Theme = new CueTheme { Lead = s.Themes[0], WaitForIntro = false };
        menu.Title = "Main Menu";
        s.Cues.Add(new Cue
        {
            Number = "MENU", Title = "Main Menu", Scene = "Title screen and menus", Kind = CueKind.Menu, Mood = menuMood, Intensity = 0.4, Theme = "Main theme",
            Loop = true, Composition = menu, Why = [$"The game's theme as a calm loop, so the menu can sit as long as the player wants."],
        });

        for (var i = 0; i < groups.Count; i++)
        {
            var g = groups[i];
            var (mood, second, intensity, setting, cast, evidence, given) = Feel(r, g);
            var boss = Regex.IsMatch(doc.Parts[g.From].Heading + " " + doc.Parts[g.From].Text[..Math.Min(200, doc.Parts[g.From].Text.Length)], @"\bboss\b", RegexOptions.IgnoreCase);
            var position = groups.Count == 1 ? 0.5 : (double)i / (groups.Count - 1);
            var key = KeyFor(s.HomeKey, mood, intensity, position);
            var seconds = (boss ? 120 : 90) * scale;
            if (Hint(doc, g, "length") is { } len && ParseSeconds(len) is { } given2) seconds = given2;
            var number = $"L{i + 1}";
            var name = ShortTitle(doc.Parts[g.From].Heading, false, game: true);

            // The explore layer is the level's own feeling, held back; the intense layer is the same music with the
            // whole band: it shares the tempo, key, chords and length, so the game can fade between them on any bar.
            var explore = MoodSound.Compose(mood, layers ? Math.Min(intensity, 0.5) : intensity, palette, southAsian, key, seconds, "loop");
            Colour(explore, setting);
            var why = new List<string>();
            Follow(explore, doc, g, why);
            explore.Theme = ThemeFor(s, cast, underscore: false, loop: true, out var themeName);
            if (boss) explore.Theme = explore.Theme with { Lead = s.Themes.Count > 1 ? s.Themes[^1] : s.Themes[0] };
            explore.Title = $"{number} {name}";
            why.Insert(0, Why(mood, second, intensity, setting, evidence, given, explore));
            s.Cues.Add(new Cue
            {
                Number = number, Title = name, Scene = doc.Parts[g.From].Heading, Kind = CueKind.Level, Layer = layers ? CueLayer.Explore : CueLayer.Full,
                Mood = mood, Second = second, Intensity = layers ? Math.Min(intensity, 0.5) : intensity, Setting = setting, Theme = themeName, Loop = true,
                Composition = explore, Why = why,
            });
            if (!layers) continue;

            var intense = Intensify(explore, boss);
            intense.Title = $"{number} {name} (intense)";
            s.Cues.Add(new Cue
            {
                Number = number, Title = name, Scene = doc.Parts[g.From].Heading, Kind = CueKind.Level, Layer = CueLayer.Intense, LayerOf = number,
                Mood = mood.Energy() >= 0.8 ? mood : boss ? Mood.Epic : Mood.Action, Second = mood, Intensity = Math.Max(0.85, intensity), Setting = setting,
                Theme = themeName, Loop = true, Composition = intense,
                Why = [$"The same loop with the whole band, for fights, chases and timers: same tempo, key, chords and {intense.ToArrangement().TotalBars} bars, so it fades in on any bar."],
            });
        }

        var win = MoodSound.Compose(Mood.Triumphant, 0.8, palette, southAsian, new MusicalKey(s.HomeKey.Minor ? (s.HomeKey.Root + 3) % 12 : s.HomeKey.Root, false), 6, "sting");
        win.Theme = new CueTheme { Lead = s.Themes[0], WaitForIntro = false, Sparse = true };
        win.Title = "Victory";
        s.Cues.Add(new Cue { Number = "WIN", Title = "Victory", Scene = "Level complete", Kind = CueKind.Victory, Mood = Mood.Triumphant, Intensity = 0.8, Theme = "Main theme", Composition = win, Why = ["A short fanfare on the main theme, in a major key."] });
        var lose = MoodSound.Compose(Mood.Sad, 0.3, palette, southAsian, new MusicalKey(s.HomeKey.Minor ? s.HomeKey.Root : (s.HomeKey.Root + 9) % 12, true), 6, "sting");
        lose.Muted.Add(ComposerPart.Drums);
        lose.Theme = new CueTheme { Lead = s.Themes[0], WaitForIntro = false, Sparse = true };
        lose.Title = "Game Over";
        s.Cues.Add(new Cue { Number = "LOSE", Title = "Game Over", Scene = "Player loses", Kind = CueKind.Defeat, Mood = Mood.Sad, Intensity = 0.3, Theme = "Main theme", Composition = lose, Why = ["The main theme slowed into a minor key, with no drums."] });
    }

    /// The cue played with another feeling, when the person hears it and wants it different. It keeps its place in the
    /// score, its length, its shape and its theme; a game level's other layer follows, so the two still line up.
    public static void Recompose(Soundtrack s, Cue cue, Mood mood)
    {
        var palette = s.Palette == ScorePalette.Auto && s.SouthAsian ? ScorePalette.SouthAsian : s.Palette;
        var southAsian = palette == ScorePalette.SouthAsian;
        var old = cue.Composition;
        var shape = old.Form.StartsWith("score-", StringComparison.Ordinal) ? old.Form["score-".Length..] : "cue";
        if (shape is "cue" or "underscore") shape = MoodSound.For(mood, palette, southAsian).Form;
        var index = s.Cues.IndexOf(cue);
        var position = s.Cues.Count <= 1 ? 0.5 : (double)Math.Max(0, index) / (s.Cues.Count - 1);
        var key = cue.Kind.IsSting() ? old.Key : KeyFor(s.HomeKey, mood, cue.Intensity, position);
        var c = MoodSound.Compose(mood, cue.Intensity, palette, southAsian, key, old.TargetSeconds, shape);
        c.Id = old.Id;
        c.Title = old.Title;
        c.Theme = old.Theme;
        if (cue.Layer == CueLayer.Intense && s.Cues.FirstOrDefault(x => x.Number == cue.Number && x.Layer == CueLayer.Explore) is { } explore)
        {
            // The intense layer is always the explore layer played harder.
            c = Intensify(explore.Composition, cue.Intensity >= 0.9);
            c.Id = old.Id;
            c.Title = old.Title;
        }
        cue.Composition = c;
        cue.Mood = mood;
        cue.Why = [$"{mood.Title()}, as you picked. {c.Genre.Title()} at {c.Bpm} BPM in {c.Key.LongName}{(c.Muted.Contains(ComposerPart.Drums) ? ", no drums" : "")}."];
        if (cue.Layer == CueLayer.Explore && s.Cues.FirstOrDefault(x => x.Number == cue.Number && x.Layer == CueLayer.Intense) is { } intense)
        {
            var title = intense.Composition.Title;
            var id = intense.Composition.Id;
            intense.Composition = Intensify(c, intense.Intensity >= 0.9);
            intense.Composition.Title = title;
            intense.Composition.Id = id;
            intense.Why = [$"The {mood.Title().ToLowerInvariant()} loop with the whole band: same tempo, key, chords and {intense.Composition.ToArrangement().TotalBars} bars."];
        }
    }

    /// The intense layer of a game loop: everything that lines the two up stays (tempo, key, shape, length, chords), and
    /// the band plays harder.
    public static Composition Intensify(Composition explore, bool boss)
    {
        var c = explore.Copy();
        c.Id = Guid.NewGuid();
        c.Muted.Remove(ComposerPart.Drums);
        var style = c.Genre.Recipe();
        c.Drums = style.Grooves.Contains(DrumStyle.Busy) ? DrumStyle.Busy : style.Drums;
        c.Groove = null;
        if (c.Genre is Genre.Ballad or Genre.Acoustic or Genre.Jazz or Genre.Lofi) c.Kit = DrumKit.Rock;
        c.Fills = Math.Max(c.Fills, 0.75);
        c.Strings = true;
        c.StringsThroughout = true;
        c.HeldKeys = false;
        c.Master = "loud";
        c.Levels[ComposerPart.Drums] = c.Level(ComposerPart.Drums) + (boss ? 2 : 1);
        c.Levels[ComposerPart.Melody] = -7;
        return c;
    }
}
