using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Booth.Core.Score;

/// The feelings a score follows. Each one has its own sound (see `MoodSound`).
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum Mood { Calm, Wonder, Joyful, Playful, Romantic, Sad, Mystery, Tense, Action, Dark, Epic, Triumphant }

/// Where a part happens, when the words say so. It colours the instruments: a desert or a village in Pakistan gets
/// South Asian drums, a city at night gets a darker kit.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum Setting { None, Night, City, Nature, Sea, Desert, Snow, Space, Castle, Village, Underground, Rain }

/// What Booth read in one part of the writing.
public sealed record PartReading(int Index, string Heading, Mood Mood, Mood? Second, double Intensity, Setting Setting, IReadOnlyList<string> Characters)
{
    /// The words that decided the mood, for the cue sheet ("battle, sword, scream").
    public IReadOnlyList<string> Evidence { get; init; } = [];
    /// True when a sheet or level file said the mood outright.
    public bool Given { get; init; }
    public int Words { get; init; }
}

/// What Booth read in the whole writing: the feeling of each part, the story's main feeling, and its main characters,
/// who each get a theme of their own.
public sealed record StoryReading(IReadOnlyList<PartReading> Parts, Mood Main, IReadOnlyList<string> Characters, bool SouthAsian)
{
    public IReadOnlyDictionary<Mood, double> Share { get; init; } = new Dictionary<Mood, double>();
}

public static class MoodInfo
{
    public static readonly Mood[] All = Enum.GetValues<Mood>();

    public static string Title(this Mood m) => m switch
    {
        Mood.Calm => "Calm", Mood.Wonder => "Wonder", Mood.Joyful => "Joyful", Mood.Playful => "Playful", Mood.Romantic => "Romantic",
        Mood.Sad => "Sad", Mood.Mystery => "Mystery", Mood.Tense => "Tense", Mood.Action => "Action", Mood.Dark => "Dark",
        Mood.Epic => "Epic", _ => "Triumphant",
    };

    /// How much a mood drives the music by itself, from 0 (still) to 1 (full on).
    public static double Energy(this Mood m) => m switch
    {
        Mood.Calm or Mood.Sad => 0.15, Mood.Romantic or Mood.Mystery => 0.3, Mood.Wonder => 0.4, Mood.Playful or Mood.Tense => 0.55,
        Mood.Joyful or Mood.Dark => 0.6, Mood.Epic or Mood.Triumphant => 0.8, _ => 0.95,
    };

    public static bool IsMinor(this Mood m) => m is Mood.Sad or Mood.Mystery or Mood.Tense or Mood.Action or Mood.Dark or Mood.Epic;

    /// A mood from a word someone typed in a sheet ("scary", "chill", "boss fight").
    public static Mood? Parse(string text)
    {
        var t = text.Trim().ToLowerInvariant();
        foreach (var m in All) if (t == m.ToString().ToLowerInvariant()) return m;
        var scores = ThemeReader.Score(t);
        var best = scores.OrderByDescending(x => x.Value).FirstOrDefault();
        return best.Value > 0 ? best.Key : null;
    }
}

/// Reads the feeling of each scene, chapter or level from its words, on this computer. It is a careful word count, not
/// an AI: every mood has words that point to it, a few words count double, and "not" or "never" just before a word
/// takes it back. Pure functions, tested.
public static partial class ThemeReader
{
    // Words that point to each mood. Stems: "fight" also counts "fights", "fighting", "fighter".
    static readonly Dictionary<Mood, string[]> Lexicon = new()
    {
        [Mood.Calm] = ["calm", "quiet", "peace", "peaceful", "gentle", "soft", "still", "rest", "breeze", "meadow", "sleep", "dawn", "morning", "tea", "garden", "relax", "serene", "slow", "sunlit", "home", "chill", "safe", "lull", "cozy", "cosy", "tranquil", "hub", "village", "shop", "menu"],
        [Mood.Wonder] = ["wonder", "magic", "magical", "stars", "glow", "shimmer", "sparkle", "dream", "vast", "ancient", "discover", "explore", "mystic", "enchant", "awe", "light", "sky", "float", "miracle", "crystal", "secret garden", "fairy", "spirit", "aurora", "open world", "horizon"],
        [Mood.Joyful] = ["happy", "joy", "laugh", "smile", "celebrat", "party", "dance", "sunny", "bright", "cheer", "festival", "wedding", "fun", "delight", "grin", "hug", "eid", "mehndi", "baraat", "shaadi", "summer", "carnival"],
        [Mood.Playful] = ["play", "silly", "giggle", "tease", "prank", "bounce", "cartoon", "tiny", "mischief", "jump", "hop", "coin", "puzzle", "goofy", "clumsy", "wobble", "squeak", "bubbl", "candy", "toy", "pet", "kitten", "puppy"],
        [Mood.Romantic] = ["love", "kiss", "heart", "tender", "romance", "romantic", "embrace", "caress", "longing", "beloved", "darling", "sweetheart", "blush", "touch", "moonlight", "ishq", "mohabbat", "pyar", "dil", "together", "date"],
        [Mood.Sad] = ["sad", "tear", "cry", "weep", "grief", "griev", "mourn", "funeral", "loss", "lost", "lonely", "alone", "sorrow", "goodbye", "farewell", "regret", "broken", "empty", "miss", "died", "death", "grave", "ache", "pain", "hospital", "rain"],
        [Mood.Mystery] = ["mystery", "myster", "secret", "clue", "strange", "whisper", "shadow", "fog", "mist", "hidden", "unknown", "riddle", "detective", "investigat", "curious", "odd", "puzzle", "letter", "door", "creak", "candle", "attic", "maze", "cipher"],
        [Mood.Tense] = ["tense", "nervous", "wait", "silent", "sneak", "stealth", "hide", "creep", "careful", "danger", "alarm", "trap", "chase", "hunt", "pursu", "suspicious", "threat", "countdown", "clock", "heartbeat", "sweat", "trembl", "guard", "footstep", "escape", "timer"],
        [Mood.Action] = ["fight", "battle", "attack", "punch", "kick", "sword", "gun", "shoot", "explo", "crash", "run", "race", "charge", "strike", "clash", "smash", "combat", "war", "fire", "blast", "dodge", "slash", "car chase", "speed", "enemy", "enemies", "boss", "wave", "horde", "rampage", "brawl", "duel"],
        [Mood.Dark] = ["dark", "evil", "blood", "horror", "terror", "fear", "scream", "monster", "demon", "curse", "nightmare", "dread", "corpse", "rot", "crypt", "haunt", "ghost", "doom", "sinister", "wicked", "skull", "abyss", "torture", "villain", "corrupt", "void", "zombie", "witch"],
        [Mood.Epic] = ["epic", "kingdom", "empire", "army", "legend", "destiny", "fate", "throne", "dragon", "titan", "mountain", "storm", "siege", "march", "rise", "ancient war", "prophecy", "gods", "hero", "heroes", "final", "showdown", "armada", "fleet", "castle"],
        [Mood.Triumphant] = ["victory", "triumph", "win", "won", "champion", "glory", "cheer", "crowd", "medal", "trophy", "saved", "rescue", "free", "freedom", "home at last", "reunite", "succeed", "success", "proud", "finally", "celebrate", "level complete", "credits"],
    };

    /// Words that count three times: they decide a scene by themselves.
    static readonly HashSet<string> Strong = ["funeral", "battle", "kiss", "victory", "nightmare", "explo", "murder", "boss", "wedding", "grief", "horror", "chase", "triumph", "showdown", "mystery", "magic", "fight"];

    static readonly Dictionary<Setting, string[]> Places = new()
    {
        [Setting.Night] = ["night", "midnight", "moon", "moonlight", "nocturn", "neon"],
        [Setting.City] = ["city", "street", "traffic", "subway", "apartment", "office", "downtown", "rooftop", "club", "karachi", "lahore", "islamabad", "london", "new york", "cyber"],
        [Setting.Nature] = ["forest", "woods", "jungle", "meadow", "field", "river", "valley", "tree", "grove", "hills"],
        [Setting.Sea] = ["sea", "ocean", "beach", "shore", "wave", "ship", "harbour", "harbor", "island", "underwater", "boat"],
        [Setting.Desert] = ["desert", "dune", "sand", "oasis", "caravan", "thar", "cholistan"],
        [Setting.Snow] = ["snow", "ice", "frozen", "winter", "glacier", "blizzard", "frost"],
        [Setting.Space] = ["space", "planet", "galaxy", "starship", "orbit", "asteroid", "alien", "station", "nebula"],
        [Setting.Castle] = ["castle", "palace", "throne", "court", "fort", "keep", "kingdom", "haveli", "mahal"],
        [Setting.Village] = ["village", "gaon", "pind", "farm", "bazaar", "mela", "dhaba", "mosque", "masjid", "mandir", "dargah", "shrine"],
        [Setting.Underground] = ["cave", "dungeon", "tunnel", "sewer", "mine", "crypt", "basement", "catacomb"],
        [Setting.Rain] = ["rain", "storm", "thunder", "monsoon", "barish", "drizzle"],
    };

    /// Names and words that mean the story is set in South Asia, so the score uses its instruments and grooves.
    static readonly string[] SouthAsianWords =
    [
        "pakistan", "lahore", "karachi", "islamabad", "rawalpindi", "peshawar", "punjab", "sindh", "india", "delhi", "mumbai", "bollywood", "lollywood",
        "ammi", "abbu", "nani", "dadi", "beta", "bhai", "baji", "chai", "biryani", "dupatta", "shalwar", "kameez", "mehndi", "baraat", "shaadi", "eid",
        "ramzan", "ramadan", "haveli", "dhaba", "rickshaw", "qawwali", "ghazal", "sufi", "dargah", "inshallah", "mashallah", "yaar", "jaan",
    ];

    static readonly HashSet<string> Negators = ["not", "no", "never", "without", "nor", "isn't", "wasn't", "don't", "didn't", "hardly"];

    [GeneratedRegex(@"[\p{L}']+")] private static partial Regex Words();

    /// Raw points for each mood in a text.
    public static Dictionary<Mood, double> Score(string text) => ScoreWithEvidence(text).Scores;

    static (Dictionary<Mood, double> Scores, Dictionary<Mood, List<string>> Evidence) ScoreWithEvidence(string text)
    {
        var lower = text.ToLowerInvariant();
        var tokens = Words().Matches(lower).Select(m => m.Value).ToList();
        var scores = MoodInfo.All.ToDictionary(m => m, _ => 0.0);
        var evidence = MoodInfo.All.ToDictionary(m => m, _ => new List<string>());
        for (var i = 0; i < tokens.Count; i++)
        {
            var w = tokens[i];
            var negated = (i > 0 && Negators.Contains(tokens[i - 1])) || (i > 1 && Negators.Contains(tokens[i - 2]));
            foreach (var (mood, stems) in Lexicon)
                foreach (var stem in stems)
                {
                    if (stem.Contains(' ') || !Matches(w, stem)) continue;
                    var points = Strong.Contains(stem) ? 3 : 1;
                    scores[mood] += negated ? -points * 0.5 : points;
                    if (!negated && evidence[mood].Count < 6 && !evidence[mood].Contains(w)) evidence[mood].Add(w);
                    break;
                }
        }
        // Two-word phrases ("car chase", "open world").
        foreach (var (mood, stems) in Lexicon)
            foreach (var stem in stems.Where(s => s.Contains(' ')))
            {
                var n = Regex.Matches(lower, $@"\b{Regex.Escape(stem)}").Count;
                if (n == 0) continue;
                scores[mood] += 2 * n;
                if (evidence[mood].Count < 6) evidence[mood].Add(stem);
            }
        // Exclamations, short sentences and capitals make a scene faster.
        var exclaim = text.Count(c => c == '!');
        if (exclaim > 0) scores[Mood.Action] += Math.Min(3, exclaim * 0.4);
        return (scores, evidence);
    }

    /// A stem matches its word and the word's endings ("fight", "fights", "fighting"), not other words that start the
    /// same way: a stem of four letters or fewer must be the whole word or end in s, ed, ing.
    static bool Matches(string word, string stem)
    {
        if (word == stem) return true;
        if (!word.StartsWith(stem, StringComparison.Ordinal)) return false;
        var rest = word[stem.Length..];
        if (stem.Length <= 4) return rest is "s" or "es" or "ed" or "d" or "ing" or "er" or "ers" or "y" or "ful";
        return rest.Length <= 5;
    }

    static Setting PlaceOf(string text)
    {
        var lower = text.ToLowerInvariant();
        var best = Setting.None;
        var bestCount = 0;
        foreach (var (s, words) in Places)
        {
            var n = words.Sum(w => Regex.Matches(lower, $@"\b{Regex.Escape(w)}").Count);
            if (n > bestCount) { bestCount = n; best = s; }
        }
        return bestCount >= 1 ? best : Setting.None;
    }

    /// The people in the writing: in a script, the names in capitals above their lines; in a book or a game, names
    /// that appear in capitals often and in more than one part. The first few get a theme each.
    public static List<string> CharactersOf(StoryDocument doc, int max = 4)
    {
        var counts = new Dictionary<string, (int Count, HashSet<int> Parts)>();
        void Add(string name, int part)
        {
            var key = char.ToUpperInvariant(name[0]) + name[1..].ToLowerInvariant();
            if (!counts.TryGetValue(key, out var v)) counts[key] = v = (0, []);
            v.Parts.Add(part);
            counts[key] = (v.Count + 1, v.Parts);
        }
        for (var i = 0; i < doc.Parts.Count; i++)
        {
            var text = doc.Parts[i].Text;
            if (doc.Medium == StoryMedium.Film)
            {
                foreach (Match m in Regex.Matches(text, @"^\s*([A-Z][A-Z'\-\. ]{1,24}?)(?:\s*\((?:V\.O\.|O\.S\.|CONT'D|O\.C\.)\))?\s*$", RegexOptions.Multiline))
                {
                    var name = m.Groups[1].Value.Trim().Trim('.');
                    if (name.Length < 2 || StoryText.IsSlugline(name) || NotNames.Contains(name.ToLowerInvariant()) || name.Split(' ').Length > 3) continue;
                    Add(name, i);
                }
                continue;
            }
            foreach (Match m in Regex.Matches(text, @"(?<![.!?""“]\s)(?<!^)\b([A-Z][a-z]{2,14})\b", RegexOptions.Multiline))
            {
                var name = m.Groups[1].Value;
                if (NotNames.Contains(name.ToLowerInvariant())) continue;
                Add(name, i);
            }
        }
        var need = doc.Parts.Count > 1 ? 2 : 1;
        var min = doc.Medium == StoryMedium.Film ? 2 : 3;
        return counts.Where(c => c.Value.Count >= min && c.Value.Parts.Count >= Math.Min(need, doc.Parts.Count))
            .OrderByDescending(c => c.Value.Count).ThenBy(c => c.Key).Take(max).Select(c => c.Key).ToList();
    }

    /// Capitalised words that aren't people.
    static readonly HashSet<string> NotNames =
    [
        "the", "and", "but", "then", "when", "she", "her", "his", "him", "they", "them", "there", "this", "that", "what", "where", "who", "why", "how",
        "level", "stage", "world", "boss", "player", "players", "enemy", "enemies", "chapter", "scene", "part", "act", "book", "music", "mood", "name",
        "title", "setting", "description", "length", "tempo", "style", "notes", "goal", "cut", "fade", "continued", "later", "night", "day", "morning",
        "evening", "int", "ext", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april",
        "june", "july", "august", "september", "october", "november", "december", "god", "allah", "mr", "mrs", "miss", "dr", "sir", "lady", "lord",
        "fade in", "fade out", "cut to", "back to", "the end", "you", "your", "our", "we", "its", "not", "now", "yes", "okay", "one", "two", "after",
        "before", "suddenly", "meanwhile", "outside", "inside", "with", "from", "into", "for", "all", "some", "every", "each", "here", "while", "just",
        "still", "even", "only", "maybe", "perhaps", "once", "soon", "again", "also", "very", "too", "enemies", "coins", "checkpoint", "power",
    ];

    /// Reads every part and the whole. Moods a sheet gave outright are kept as they are.
    public static StoryReading Read(StoryDocument doc)
    {
        var characters = CharactersOf(doc);
        var all = string.Join("\n", doc.Parts.Select(p => p.Heading + "\n" + p.Text));
        var lowerAll = all.ToLowerInvariant();
        var southAsian = SouthAsianWords.Sum(w => Regex.Matches(lowerAll, $@"\b{Regex.Escape(w)}\b").Count) >= 3;
        var readings = new List<PartReading>();
        var totals = MoodInfo.All.ToDictionary(m => m, _ => 0.0);

        for (var i = 0; i < doc.Parts.Count; i++)
        {
            var p = doc.Parts[i];
            var (scores, evidence) = ScoreWithEvidence(p.Heading + " " + p.Heading + "\n" + p.Text);
            // The heading of a game level counts twice: "Boss: The Warden" says what the level is.
            var ranked = scores.OrderByDescending(x => x.Value).ThenBy(x => (int)x.Key).ToList();
            var words = Math.Max(1, p.Words);
            Mood mood;
            Mood? second = null;
            var given = false;
            if (p.Hints.TryGetValue("mood", out var said) && MoodInfo.Parse(said) is { } m) { mood = m; given = true; }
            else if (ranked[0].Value <= 0.5) mood = Neighbour(readings, doc.Medium);
            else mood = ranked[0].Key;
            if (ranked.Count > 1 && ranked[1].Value > 0 && ranked[1].Value >= ranked[0].Value * 0.55 && ranked[1].Key != mood) second = ranked[1].Key;

            // Intensity: how strongly the words lean, how fast the prose runs, and the mood itself.
            var density = Math.Min(1, ranked.Max(x => x.Value) * 100.0 / words / 4);
            var sentences = Math.Max(1, Regex.Matches(p.Text, @"[.!?]+").Count);
            var pace = Math.Clamp(1 - (words / (double)sentences - 6) / 20, 0, 1);
            var intensity = Math.Clamp(mood.Energy() * 0.55 + density * 0.3 + pace * 0.15, 0, 1);
            if (p.Hints.TryGetValue("intensity", out var raw) && double.TryParse(raw.TrimEnd('%'), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var given01))
                intensity = Math.Clamp(given01 > 1 ? given01 / (given01 > 10 ? 100 : 10) : given01, 0, 1);
            if (doc.Medium == StoryMedium.Game && Regex.IsMatch(p.Heading, @"\bboss\b", RegexOptions.IgnoreCase)) intensity = Math.Max(intensity, 0.9);

            var cast = characters.Where(c => Regex.IsMatch(p.Text, $@"\b{Regex.Escape(c)}\b", RegexOptions.IgnoreCase))
                .OrderByDescending(c => Regex.Matches(p.Text, $@"\b{Regex.Escape(c)}\b", RegexOptions.IgnoreCase).Count).ToList();
            readings.Add(new PartReading(i, p.Heading, mood, second, Math.Round(intensity, 2), PlaceOf(p.Heading + " " + p.Text), cast)
            {
                Evidence = given ? [$"\"{said}\" in the sheet"] : evidence[mood], Given = given, Words = p.Words,
            });
            totals[mood] += 1 + Math.Log10(words);
        }

        var sum = Math.Max(1e-9, totals.Values.Sum());
        var share = totals.ToDictionary(x => x.Key, x => Math.Round(x.Value / sum, 3));
        // The main theme carries the story's heart: its most common feeling, leaning to the warmer one on a tie.
        var main = readings.Count == 0 ? Mood.Wonder
            : share.OrderByDescending(x => x.Value).ThenBy(x => x.Key.IsMinor() ? 1 : 0).First().Key;
        return new StoryReading(readings, main, characters, southAsian) { Share = share };
    }

    /// A part with almost no feeling words keeps the feeling of the part before it; the first one starts calm (a game
    /// starts in wonder: the player is exploring).
    static Mood Neighbour(List<PartReading> before, StoryMedium medium) =>
        before.Count > 0 ? before[^1].Mood : medium == StoryMedium.Game ? Mood.Wonder : Mood.Calm;
}
