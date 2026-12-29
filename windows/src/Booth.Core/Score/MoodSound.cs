using System.Text.Json.Serialization;
using Booth.Core.Composer;
using Booth.Core.Music;

namespace Booth.Core.Score;

/// The kind of band a whole score uses. Booth picks cinematic unless the story is set in South Asia.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum ScorePalette { Auto, Cinematic, SouthAsian, Electronic, Band, Chill }

/// How a mood sounds in one palette: Booth's composer choices for a cue.
public sealed record MoodRecipe(Genre Genre, int Bpm)
{
    public DrumStyle? Drums { get; init; }
    public DrumKit? Kit { get; init; }
    public bool Strings { get; init; } = true;
    public bool StringsThroughout { get; init; } = true;
    public bool HeldKeys { get; init; }
    public bool NoDrums { get; init; }
    public bool Lift { get; init; }
    public string Master { get; init; } = "gentle";
    /// "cue" or "underscore": whether the cue rises to a statement or stays under the scene.
    public string Form { get; init; } = "cue";
}

public static class ScorePaletteInfo
{
    public static readonly ScorePalette[] All = Enum.GetValues<ScorePalette>();

    public static string Title(this ScorePalette p) => p switch
    {
        ScorePalette.Auto => "Let Booth pick", ScorePalette.Cinematic => "Cinematic", ScorePalette.SouthAsian => "South Asian",
        ScorePalette.Electronic => "Electronic", ScorePalette.Band => "Live band", _ => "Lo-fi and chill",
    };

    public static string About(this ScorePalette p) => p switch
    {
        ScorePalette.Auto => "Cinematic, with tabla, dholak and South Asian styles when the story is set there.",
        ScorePalette.Cinematic => "Piano, strings and big drums: the sound of film and TV scores.",
        ScorePalette.SouthAsian => "Ghazal, Sufi rock, Bhangra and desi pop, with tabla and dholak.",
        ScorePalette.Electronic => "Synths, 808s and four-on-the-floor: games, thrillers and sci-fi.",
        ScorePalette.Band => "Drums, bass, keys and guitar-like parts: indie films and YouTube.",
        _ => "Dusty drums and soft keys: cosy games, vlogs and study videos.",
    };
}

/// How each mood is played, per palette. A table, so it can be read and tuned in one place.
public static class MoodSound
{
    static MoodRecipe Cinematic(Mood m) => m switch
    {
        Mood.Calm => new(Genre.Ballad, 66) { HeldKeys = true, NoDrums = true, Master = "warm", Form = "underscore" },
        Mood.Wonder => new(Genre.Ballad, 74) { Drums = DrumStyle.Halftime, Kit = DrumKit.Brushed, Master = "warm" },
        Mood.Joyful => new(Genre.Pop, 108) { StringsThroughout = false, Lift = true },
        Mood.Playful => new(Genre.Acoustic, 104) { Strings = false, StringsThroughout = false, Drums = DrumStyle.Busy, Kit = DrumKit.Brushed },
        Mood.Romantic => new(Genre.Ballad, 70) { Kit = DrumKit.Brushed, Drums = DrumStyle.Lazy, Master = "warm" },
        Mood.Sad => new(Genre.Ballad, 60) { HeldKeys = true, NoDrums = true, Master = "warm", Form = "underscore" },
        Mood.Mystery => new(Genre.Jazz, 84) { HeldKeys = true, Drums = DrumStyle.Swing, Kit = DrumKit.Brushed, Form = "underscore" },
        Mood.Tense => new(Genre.Trap, 132) { HeldKeys = true, Drums = DrumStyle.Halftime, Kit = DrumKit.Tight, Master = "warm", Form = "underscore" },
        Mood.Action => new(Genre.Rock, 146) { Drums = DrumStyle.Busy, Kit = DrumKit.Rock, Lift = true, Master = "loud" },
        Mood.Dark => new(Genre.Trap, 140) { HeldKeys = true, Drums = DrumStyle.Trap, Kit = DrumKit.EightOhEight, Master = "loud" },
        Mood.Epic => new(Genre.Rock, 96) { Drums = DrumStyle.Halftime, Kit = DrumKit.Rock, Lift = true, Master = "loud" },
        _ => new(Genre.Pop, 116) { Kit = DrumKit.Rock, Lift = true, Master = "loud" },
    };

    static MoodRecipe? SouthAsian(Mood m) => m switch
    {
        Mood.Calm => new(Genre.Ghazal, 70) { Master = "warm", Form = "underscore" },
        Mood.Romantic => new(Genre.Ghazal, 74) { Master = "warm" },
        Mood.Sad => new(Genre.Ghazal, 64) { HeldKeys = true, Master = "warm", Form = "underscore" },
        Mood.Wonder => new(Genre.Qawwali, 96) { Master = "warm" },
        Mood.Joyful => new(Genre.Bhangra, 100) { StringsThroughout = false, Lift = true },
        Mood.Playful => new(Genre.DesiPop, 98) { Strings = false, StringsThroughout = false },
        Mood.Epic => new(Genre.SufiRock, 92) { Lift = true, Master = "loud" },
        Mood.Action => new(Genre.SufiRock, 108) { Lift = true, Master = "loud" },
        Mood.Triumphant => new(Genre.Bhangra, 104) { Lift = true, Master = "loud" },
        Mood.Mystery => new(Genre.Ghazal, 72) { HeldKeys = true, Form = "underscore" },
        _ => null,   // tense and dark keep the cinematic sound
    };

    static MoodRecipe Electronic(Mood m) => m switch
    {
        Mood.Calm => new(Genre.Lofi, 76) { HeldKeys = true, Form = "underscore" },
        Mood.Sad => new(Genre.Lofi, 70) { HeldKeys = true, Master = "warm", Form = "underscore" },
        Mood.Wonder => new(Genre.House, 118) { StringsThroughout = false },
        Mood.Joyful or Mood.Triumphant => new(Genre.House, 124) { StringsThroughout = false, Lift = true, Master = "loud" },
        Mood.Playful => new(Genre.Afrobeats, 104) { Strings = false, StringsThroughout = false },
        Mood.Romantic => new(Genre.Rnb, 72) { StringsThroughout = false },
        Mood.Mystery => new(Genre.Lofi, 82) { HeldKeys = true, Form = "underscore" },
        Mood.Tense => new(Genre.Trap, 136) { HeldKeys = true, Drums = DrumStyle.Halftime, Form = "underscore" },
        Mood.Action => new(Genre.House, 128) { Lift = true, Master = "loud" },
        Mood.Dark => new(Genre.Trap, 140) { HeldKeys = true, Master = "loud" },
        _ => new(Genre.Trap, 150) { Lift = true, Master = "loud" },
    };

    static MoodRecipe Band(Mood m) => m switch
    {
        Mood.Calm or Mood.Sad => new(Genre.Acoustic, m == Mood.Sad ? 72 : 80) { StringsThroughout = false, HeldKeys = true, Drums = DrumStyle.Lazy, Form = "underscore" },
        Mood.Romantic => new(Genre.Acoustic, 84) { StringsThroughout = false },
        Mood.Wonder => new(Genre.Acoustic, 92),
        Mood.Joyful or Mood.Playful => new(Genre.Funk, 106) { Strings = false, StringsThroughout = false },
        Mood.Mystery => new(Genre.Jazz, 96) { Strings = false, StringsThroughout = false, Form = "underscore" },
        Mood.Tense => new(Genre.Rock, 112) { HeldKeys = true, Drums = DrumStyle.Halftime, Form = "underscore" },
        Mood.Action or Mood.Dark => new(Genre.Rock, 150) { Drums = DrumStyle.Busy, Lift = true, Master = "loud" },
        _ => new(Genre.Rock, 124) { Lift = true, Master = "loud" },
    };

    static MoodRecipe Chill(Mood m) => m switch
    {
        Mood.Joyful or Mood.Playful or Mood.Triumphant => new(Genre.Lofi, 92) { StringsThroughout = false, Strings = false },
        Mood.Romantic => new(Genre.Rnb, 74) { StringsThroughout = false },
        Mood.Mystery or Mood.Tense or Mood.Dark => new(Genre.Jazz, 86) { HeldKeys = true, Form = "underscore" },
        Mood.Action or Mood.Epic => new(Genre.HipHop, 92) { Strings = false, StringsThroughout = false },
        _ => new(Genre.Lofi, 78) { Strings = m is Mood.Sad or Mood.Wonder, StringsThroughout = false },
    };

    public static MoodRecipe For(Mood mood, ScorePalette palette, bool southAsianStory) => palette switch
    {
        ScorePalette.SouthAsian => SouthAsian(mood) ?? Cinematic(mood),
        ScorePalette.Electronic => Electronic(mood),
        ScorePalette.Band => Band(mood),
        ScorePalette.Chill => Chill(mood),
        ScorePalette.Auto when southAsianStory => SouthAsian(mood) ?? Cinematic(mood),
        _ => Cinematic(mood),
    };

    /// The General MIDI instrument the theme is written for in the MIDI files: what a composer would give the tune.
    public static int ThemeProgram(Mood m) => m switch
    {
        Mood.Calm or Mood.Wonder => 73,        // flute
        Mood.Romantic or Mood.Sad => 40,       // violin
        Mood.Mystery => 71,                    // clarinet
        Mood.Joyful or Mood.Playful => 9,      // glockenspiel
        Mood.Tense or Mood.Dark => 42,         // cello
        _ => 60,                               // French horn: epic, action, triumphant
    };

    public static string ThemeInstrument(Mood m) => ThemeProgram(m) switch
    {
        73 => "flute", 40 => "violin", 71 => "clarinet", 9 => "glockenspiel", 42 => "cello", _ => "French horn",
    };

    /// The range the theme is played in (MIDI notes), for its instrument.
    public static (int Low, int High) ThemeRange(Mood m) => ThemeProgram(m) switch
    {
        42 => (43, 62), 60 => (53, 72), 40 => (60, 81), 9 => (72, 91), _ => (62, 82),
    };

    /// A composition for a cue (`form` is cue, underscore, suite, loop or sting): the mood's sound, pushed harder or held back by how intense the scene is.
    public static Composition Compose(Mood mood, double intensity, ScorePalette palette, bool southAsian, MusicalKey key, double seconds, string form)
    {
        var r = For(mood, palette, southAsian);
        var style = r.Genre.Recipe();
        var c = Composition.From(ComposerTemplates.ForStyle(r.Genre));
        c.Key = key;
        // The score's own shapes (cue, underscore, suite, loop, sting) live beside the composer's song shapes.
        c.Form = "score-" + form;
        c.TargetSeconds = seconds;
        var bpm = r.Bpm + (int)Math.Round((intensity - 0.5) * 12);
        c.Bpm = Math.Clamp(bpm, (int)style.Tempo.Low, (int)style.Tempo.High);
        if (r.Drums is { } d) { c.Drums = d; c.Groove = null; }
        if (r.Kit is { } k) c.Kit = k;
        c.Strings = r.Strings;
        c.StringsThroughout = r.Strings && r.StringsThroughout;
        c.HeldKeys = r.HeldKeys;
        c.Lift = r.Lift;
        c.Master = intensity > 0.85 && mood.Energy() >= 0.55 ? "loud" : r.Master;
        c.Fills = Math.Round(Math.Clamp(0.1 + intensity * 0.6, 0, 1), 2);
        c.DropBeforeChorus = intensity > 0.7 && form == "cue";
        c.IntroBuild = form != "loop";
        c.Ending = form == "loop" ? ComposerEnding.Groove : ComposerEnding.Hold;
        c.GuideTune = true;
        (c.LowNote, c.HighNote) = ThemeRange(mood);
        if (r.NoDrums && intensity < 0.6) c.Muted.Add(ComposerPart.Drums);
        // The theme sits a little forward in a score: it is the tune people remember.
        c.Levels[ComposerPart.Melody] = -9;
        c.Levels[ComposerPart.Strings] = c.StringsThroughout ? -10 : -12;
        return c;
    }
}
