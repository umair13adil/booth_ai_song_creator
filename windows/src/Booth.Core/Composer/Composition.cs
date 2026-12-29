using System.Text.Json;
using System.Text.Json.Serialization;
using Booth.Core.Ideas;
using Booth.Core.Model;
using Booth.Core.Music;

namespace Booth.Core.Composer;

/// The parts a composed song has. Melody is the guide tune: a simple tune Booth writes over the chords for the singer
/// to learn, change and replace with their own.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum ComposerPart { Drums, Bass, Keys, Strings, Melody }

public static class ComposerPartInfo
{
    public static readonly ComposerPart[] All = Enum.GetValues<ComposerPart>();

    public static string Title(this ComposerPart p) => p switch
    {
        ComposerPart.Drums => "Drums", ComposerPart.Bass => "Bass", ComposerPart.Keys => "Keys", ComposerPart.Strings => "Strings",
        _ => "Guide tune",
    };

    /// Where the part sits in a mix Booth starts from, in dB.
    public static double DefaultLevel(this ComposerPart p) => p switch
    {
        ComposerPart.Drums => -4, ComposerPart.Bass => -6, ComposerPart.Keys => -7, ComposerPart.Strings => -12, _ => -8,
    };
}

/// How the song ends.
[JsonConverter(typeof(JsonStringEnumConverter))]
public enum ComposerEnding { Hold, Groove }

/// A song being composed before anyone sings: everything the composer screen lets the singer choose. It turns into an
/// ordinary Booth arrangement, so the band it plays is the one FL Studio or Ardour plays once the singer takes it on.
public sealed class Composition
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Title { get; set; } = "";
    public string TemplateId { get; set; } = "";
    public string TemplateTitle { get; set; } = "";
    public Genre Genre { get; set; } = Genre.Pop;
    public MusicalKey Key { get; set; } = new(0, false);
    public int Bpm { get; set; } = 100;
    public string Form { get; set; } = "radio";
    public double TargetSeconds { get; set; } = 180;
    public int Chords { get; set; }
    public bool Lift { get; set; }
    public DrumStyle Drums { get; set; } = DrumStyle.Straight;
    public DrumKit Kit { get; set; } = DrumKit.Tight;
    public Groove? Groove { get; set; }
    public double Fills { get; set; } = 0.3;
    public bool Strings { get; set; }
    public bool StringsThroughout { get; set; }
    public bool HeldKeys { get; set; }
    /// Drums wait two bars in the intro, so the song opens on the chords.
    public bool IntroBuild { get; set; } = true;
    /// The band stops on the last beat before each chorus, so the chorus hits harder.
    public bool DropBeforeChorus { get; set; }
    public ComposerEnding Ending { get; set; } = ComposerEnding.Hold;
    public bool GuideTune { get; set; } = true;
    public int TuneVariant { get; set; }
    /// The singer's range for the guide tune (MIDI notes). G to C an octave and a half up suits most voices.
    public int LowNote { get; set; } = 55;
    public int HighNote { get; set; } = 72;
    /// A score cue's theme (a leitmotif) plays instead of the guide tune when set. See `Booth.Core.Score`.
    public Score.CueTheme? Theme { get; set; }
    public Dictionary<ComposerPart, double> Levels { get; set; } = ComposerPartInfo.All.ToDictionary(p => p, p => p.DefaultLevel());
    public HashSet<ComposerPart> Muted { get; set; } = [];
    public string Master { get; set; } = "gentle";
    public DateTime Created { get; set; } = DateTime.Now;
    public DateTime Changed { get; set; } = DateTime.Now;

    public static Composition From(ComposerTemplate t)
    {
        var r = t.Genre.Recipe();
        var c = new Composition
        {
            TemplateId = t.Id,
            TemplateTitle = t.Title,
            Genre = t.Genre,
            Key = t.Key,
            Bpm = t.Bpm,
            Form = t.Form,
            TargetSeconds = t.Seconds,
            Chords = t.Chords,
            Lift = t.Lift,
            Drums = t.Drums ?? r.Drums,
            Kit = t.Kit ?? r.Kit,
            Groove = t.Groove,
            Strings = t.Strings,
            StringsThroughout = t.StringsThroughout,
            HeldKeys = t.HeldKeys,
            IntroBuild = t.IntroBuild,
            DropBeforeChorus = t.DropBeforeChorus,
            Master = t.Master,
        };
        return c;
    }

    /// Takes on a new style but keeps what the singer chose about the song itself (key, length, shape, tune).
    public void UseStyle(Genre genre)
    {
        var r = genre.Recipe();
        Genre = genre;
        Bpm = Math.Clamp(Bpm, (int)r.Tempo.Low, (int)r.Tempo.High);
        if (!r.Grooves.Contains(Drums) || Groove is not null) Drums = r.Drums;
        Groove = null;
        Kit = r.Kit;
    }

    public ComposerForm Shape => ComposerForms.Get(Form);

    public List<Section> Sections()
    {
        var sections = ComposerForms.Fit(Shape, TargetSeconds, Bpm);
        for (var i = 0; i < sections.Count; i++)
        {
            var s = sections[i];
            var next = i + 1 < sections.Count ? sections[i + 1] : null;
            SectionCues? cues = null;
            if (s.Kind == SectionKind.Intro && IntroBuild && s.Bars >= 4) cues = new SectionCues { DrumsFromBar = 3, BassFromBar = 3 };
            if (DropBeforeChorus && next?.Kind == SectionKind.Chorus && s.Kind != SectionKind.Intro) cues = (cues ?? new SectionCues()) with { DropOutBeat = 4 };
            if (s.Kind == SectionKind.Outro && Ending == ComposerEnding.Hold) cues = (cues ?? new SectionCues()) with { SustainEnd = true };
            if (cues is not null) sections[i] = s with { Cues = cues };
        }
        return sections;
    }

    public Arrangement ToArrangement()
    {
        var a = Arrangement.For(Genre, Key, Bpm) with
        {
            Sections = Sections(),
            ProgressionVariant = Chords,
            ChorusLift = Lift,
            DrumStyle = Drums,
            Kit = Kit,
            Groove = Groove,
            Fills = Fills,
            Strings = Strings,
            PadThroughout = Strings && StringsThroughout,
            HeldKeys = HeldKeys,
        };
        if (Drums != Genre.DefaultDrums() || Genre > Genre.Afrobeats)
        {
            var (swing, feel) = IdeaRules.Timing(Drums);
            a = a with { Swing = swing, Feel = feel };
        }
        return a;
    }

    public double Seconds => ToArrangement().TotalBars * 240.0 / Bpm;

    public double Level(ComposerPart p) => Levels.TryGetValue(p, out var db) ? db : p.DefaultLevel();

    /// Whether the part is heard: muted parts, strings when there are none and the guide tune when it's off are not.
    public bool Plays(ComposerPart p) => !Muted.Contains(p) && p switch
    {
        ComposerPart.Strings => Strings,
        ComposerPart.Melody => GuideTune,
        _ => true,
    };

    /// The notes of each part, as Booth's arranger writes them for this composition.
    public Dictionary<ComposerPart, List<NoteEvent>> Notes()
    {
        var a = ToArrangement();
        return new()
        {
            [ComposerPart.Drums] = Arranger.Drums(a),
            [ComposerPart.Bass] = Arranger.Bass(a),
            [ComposerPart.Keys] = Arranger.Keys(a),
            [ComposerPart.Strings] = Arranger.Pad(a),
            [ComposerPart.Melody] = Theme is { } t ? Score.Leitmotif.Write(a, t, LowNote, HighNote) : GuideMelody.Write(a, LowNote, HighNote, TuneVariant),
        };
    }

    // ---------- saving ----------

    public const string FileName = "composition.json";

    /// Unfinished compositions live next to the songs, in a folder the song list doesn't read.
    public static string DraftsFolder(string libraryRoot) => Path.Combine(libraryRoot, "_Compositions");

    public string Save(string folder)
    {
        Changed = DateTime.Now;
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, Id.ToString("N") + ".json");
        File.WriteAllText(file, JsonSerializer.Serialize(this, Library.Json));
        return file;
    }

    public static Composition? Load(string file)
    {
        try { return JsonSerializer.Deserialize<Composition>(File.ReadAllText(file), Library.Json); }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { return null; }
    }

    /// The singer's unfinished compositions, newest first.
    public static List<Composition> Drafts(string libraryRoot)
    {
        var folder = DraftsFolder(libraryRoot);
        if (!Directory.Exists(folder)) return [];
        return Directory.EnumerateFiles(folder, "*.json").Select(Load).OfType<Composition>().OrderByDescending(c => c.Changed).ToList();
    }

    public Composition Copy() => JsonSerializer.Deserialize<Composition>(JsonSerializer.Serialize(this, Library.Json), Library.Json)!;
}
