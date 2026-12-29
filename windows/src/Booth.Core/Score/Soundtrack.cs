using System.Text.Json;
using System.Text.Json.Serialization;
using Booth.Core.Composer;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Score;

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum CueKind { MainTitle, Scene, EndCredits, Menu, Level, Victory, Defeat }

/// A game cue can come in two layers that line up bar for bar, so the game fades between them as the action changes.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum CueLayer { Full, Explore, Intense }

public static class CueInfo
{
    public static string Title(this CueLayer l) => l switch { CueLayer.Explore => "Explore", CueLayer.Intense => "Intense", _ => "" };
    public static bool IsSting(this CueKind k) => k is CueKind.Victory or CueKind.Defeat;
}

/// One piece of music in the score: where it plays, why it sounds the way it does, and the composition that plays it.
public sealed class Cue
{
    /// The cue's number in the score: 1M1 for film (reel 1, music 1), 01 for a book, L1 for a game level.
    public string Number { get; set; } = "";
    public string Title { get; set; } = "";
    /// The scene, chapter or level it plays under, as the writing names it.
    public string Scene { get; set; } = "";
    public CueKind Kind { get; set; }
    public CueLayer Layer { get; set; }
    /// For a layer, the number of the cue it plays with.
    public string? LayerOf { get; set; }
    public Mood Mood { get; set; }
    public Mood? Second { get; set; }
    public double Intensity { get; set; }
    public Setting Setting { get; set; }
    /// The theme it plays (the story's main theme or a character's).
    public string Theme { get; set; } = "";
    public bool Loop { get; set; }
    /// Why Booth chose this sound, in plain words, for the cue sheet.
    public List<string> Why { get; set; } = [];
    public required Composition Composition { get; set; }

    [JsonIgnore] public string FullTitle => Layer == CueLayer.Full ? Title : $"{Title} ({Layer.Title()})";
    [JsonIgnore] public double Seconds => Composition.Seconds;
    [JsonIgnore] public Arrangement Arrangement => Composition.ToArrangement();
}

/// A whole score for one story or game: its themes and every cue. Saved next to the songs so it can be opened again.
public sealed class Soundtrack
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Title { get; set; } = "";
    public StoryMedium Medium { get; set; }
    public ScorePalette Palette { get; set; }
    public string Source { get; set; } = "";
    public string SourceKind { get; set; } = "";
    public Mood Main { get; set; }
    public MusicalKey HomeKey { get; set; } = new(2, true);
    public bool SouthAsian { get; set; }
    /// The story's main theme first, then one per main character.
    public List<Motif> Themes { get; set; } = [];
    public List<Cue> Cues { get; set; } = [];
    public DateTime Created { get; set; } = DateTime.Now;

    [JsonIgnore] public double Seconds => Cues.Where(c => c.Layer != CueLayer.Intense).Sum(c => c.Seconds);

    public Cue? Get(string number, CueLayer layer = CueLayer.Full) =>
        Cues.FirstOrDefault(c => c.Number == number && c.Layer == layer) ?? Cues.FirstOrDefault(c => c.Number == number);

    // ---------- saving ----------

    public static string Folder(string libraryRoot) => Path.Combine(libraryRoot, "_Soundtracks");

    public string Save(string folder)
    {
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, Id.ToString("N") + ".json");
        File.WriteAllText(file, JsonSerializer.Serialize(this, Library.Json));
        return file;
    }

    public static Soundtrack? Load(string file)
    {
        try { return JsonSerializer.Deserialize<Soundtrack>(File.ReadAllText(file), Library.Json); }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException or NotSupportedException) { return null; }
    }

    /// Saved scores, newest first.
    public static List<Soundtrack> All(string libraryRoot)
    {
        var folder = Folder(libraryRoot);
        if (!Directory.Exists(folder)) return [];
        return Directory.EnumerateFiles(folder, "*.json").Select(Load).OfType<Soundtrack>().OrderByDescending(s => s.Created).ToList();
    }

    public Soundtrack Copy() => JsonSerializer.Deserialize<Soundtrack>(JsonSerializer.Serialize(this, Library.Json), Library.Json)!;
}
