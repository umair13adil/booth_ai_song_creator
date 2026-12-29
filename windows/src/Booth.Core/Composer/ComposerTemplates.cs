using Booth.Core.Music;

namespace Booth.Core.Composer;

/// A ready-made starting point: a style, a key, a tempo, a song shape and the producer's choices, so a singer who has
/// never opened a DAW hears a finished-sounding idea at once and changes only what they want.
public sealed record ComposerTemplate(string Id, string Title, string About, Genre Genre)
{
    public required MusicalKey Key { get; init; }
    public required int Bpm { get; init; }
    public string Form { get; init; } = "radio";
    public double Seconds { get; init; } = 180;
    public int Chords { get; init; }
    public bool Lift { get; init; }
    public bool Strings { get; init; }
    public bool StringsThroughout { get; init; }
    public bool HeldKeys { get; init; }
    public DrumStyle? Drums { get; init; }
    public DrumKit? Kit { get; init; }
    public Groove? Groove { get; init; }
    public bool IntroBuild { get; init; } = true;
    public bool DropBeforeChorus { get; init; }
    public string Master { get; init; } = "gentle";
    /// A few words for the card: the mood it's for.
    public string Mood { get; init; } = "";

    public StyleFamily Family => Genre.Recipe().Family;
}

public static class ComposerTemplates
{
    static MusicalKey Minor(int root) => new(root, true);
    static MusicalKey Major(int root) => new(root, false);

    public static IReadOnlyList<ComposerTemplate> All { get; } =
    [
        new("rainy-lofi", "Rainy night lo-fi", "Felt piano, dusty drums and a lazy swing.", Genre.Lofi)
            { Key = Minor(9), Bpm = 80, Form = "short", Seconds = 150, Mood = "Mellow, late night" },
        new("slow-jam", "Late-night R&B", "Electric keys, a deep bass and a half-time groove.", Genre.Rnb)
            { Key = Minor(5), Bpm = 72, Chords = 2, Strings = true, Mood = "Smooth, romantic" },
        new("jazz-lounge", "Jazz lounge", "Brushes, walking chords with 7ths and a swing feel.", Genre.Jazz)
            { Key = Major(5), Bpm = 104, Form = "story", Mood = "Classy, relaxed" },
        new("coffee-acoustic", "Coffee-shop acoustic", "Picked chords and a light, honest groove.", Genre.Acoustic)
            { Key = Major(7), Bpm = 96, Form = "story", Mood = "Warm, honest" },
        new("big-ballad", "Big piano ballad", "Grand piano that swells into strings for the last chorus.", Genre.Ballad)
            { Key = Major(0), Bpm = 68, Seconds = 210, Lift = true, Strings = true, StringsThroughout = true, DropBeforeChorus = true, Master = "warm", Mood = "Emotional, epic" },
        new("cinematic", "Cinematic strings", "Held chords and strings, almost no drums until the chorus.", Genre.Ballad)
            { Key = Minor(2), Bpm = 64, Form = "story", Seconds = 200, Strings = true, StringsThroughout = true, HeldKeys = true, Drums = DrumStyle.Halftime, Master = "warm", Mood = "Dramatic, film" },
        new("radio-pop", "Radio pop", "Bright piano, a big lifted chorus and a drop before it.", Genre.Pop)
            { Key = Major(2), Bpm = 112, Lift = true, DropBeforeChorus = true, Master = "loud", Mood = "Happy, catchy" },
        new("desi-pop", "Desi pop with tabla", "Pop chords and a pop beat with a tabla rolling through it, ready for Urdu or Hindi lyrics.", Genre.DesiPop)
            { Key = Minor(2), Bpm = 92, Kit = DrumKit.Tabla, Strings = true, Mood = "Filmi, heartfelt" },
        new("bedroom-pop", "Bedroom pop", "Soft and a bit lazy, with dusty drums under bright chords.", Genre.Pop)
            { Key = Major(10), Bpm = 100, Form = "short", Drums = DrumStyle.Lazy, Kit = DrumKit.Dusty, Mood = "Dreamy, indie" },
        new("stadium-rock", "Stadium rock", "Driving drums, power chords and a chorus that lifts.", Genre.Rock)
            { Key = Major(4), Bpm = 124, Lift = true, DropBeforeChorus = true, Master = "loud", Mood = "Loud, anthem" },
        new("summer-afro", "Summer Afrobeats", "Bouncy keys and an Afro groove that makes people move.", Genre.Afrobeats)
            { Key = Minor(9), Bpm = 106, Form = "hook", Mood = "Sunny, dance" },
        new("funk-groove", "Funk groove", "Tight drums, a busy bass and stabbing keys.", Genre.Funk)
            { Key = Minor(4), Bpm = 104, Mood = "Groovy, fun" },
        new("club-house", "Club house", "Four on the floor with a long intro and outro for DJs.", Genre.House)
            { Key = Minor(9), Bpm = 124, Form = "club", Seconds = 270, Master = "loud", Mood = "Club, night out" },
        new("reggaeton", "Reggaeton party", "The dembow groove with dark synth chords.", Genre.Reggaeton)
            { Key = Minor(9), Bpm = 94, Form = "hook", Master = "loud", Mood = "Party, Latin" },
        new("boom-bap", "Boom-bap story", "Jazzy keys over a head-nodding beat, with long verses.", Genre.HipHop)
            { Key = Minor(2), Bpm = 90, Form = "loop", Mood = "Nostalgic, real" },
        new("dark-trap", "Dark trap", "808 bass, rolling hats and a dark synth.", Genre.Trap)
            { Key = Minor(1), Bpm = 140, Form = "hook", Master = "loud", Mood = "Dark, hard" },
        new("evening-ghazal", "Evening ghazal", "Harmonium and a slow keherwa on tabla, with long verses for the poetry.", Genre.Ghazal)
            { Key = Minor(2), Bpm = 74, Form = "story", Seconds = 240, Master = "warm", Mood = "Poetic, longing" },
        new("wedding-bhangra", "Wedding bhangra", "A swung dhol and a tumbi hook that comes in first.", Genre.Bhangra)
            { Key = Minor(9), Bpm = 102, Form = "hook", Master = "loud", Mood = "Party, dance" },
        new("shrine-qawwali", "Qawwali night", "Dholak, harmonium and clapping that gets fuller as it goes.", Genre.Qawwali)
            { Key = Minor(0), Bpm = 104, Form = "loop", Seconds = 300, Mood = "Devotional, rising" },
        new("sufi-rock", "Sufi rock anthem", "Rock drums and a dholak under a chorus that opens up.", Genre.SufiRock)
            { Key = Minor(4), Bpm = 92, Seconds = 210, Lift = true, Strings = true, DropBeforeChorus = true, Master = "loud", Mood = "Soaring, spiritual" },
    ];

    public static ComposerTemplate? Get(string id) => All.FirstOrDefault(t => t.Id == id);

    /// The templates in the groups the style picker uses, in its order.
    public static IReadOnlyList<(StyleFamily Family, ComposerTemplate[] Templates)> Families { get; } =
        Styles.Families.Select(f => (f.Family, All.Where(t => t.Family == f.Family).ToArray())).Where(f => f.Item2.Length > 0).ToList();

    /// A template for a style with nothing else picked: the style's own tempo and usual feel, in a key most voices can
    /// sing, as a radio-length song.
    public static ComposerTemplate ForStyle(Genre genre)
    {
        var r = genre.Recipe();
        var key = r.Energy < 0.5 || genre is Genre.Trap or Genre.HipHop or Genre.Reggaeton or Genre.House ? Minor(9) : Major(0);
        return new ComposerTemplate("style-" + genre.ToString().ToLowerInvariant(), r.Title, $"{r.Title} with Booth's usual choices.", genre)
        {
            Key = key, Bpm = r.Bpm, Strings = r.Energy < 0.4, Master = r.Energy >= 0.75 ? "loud" : r.Energy < 0.4 ? "warm" : "gentle",
        };
    }
}
