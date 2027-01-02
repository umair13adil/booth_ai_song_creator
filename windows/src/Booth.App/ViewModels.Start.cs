using Avalonia.Media;
using Booth.Core;
using Booth.Core.Model;
using Booth.Core.Music;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// A tile's picture, on a 48x48 grid. The colours mean the same on every tile:
/// coral is the singer's voice, lilac is what Booth makes, paper is what they bring.
public sealed class TileArt(string paper = "", string coral = "", string lilac = "")
{
    public Geometry Paper { get; } = StreamGeometry.Parse(paper);
    public Geometry Coral { get; } = StreamGeometry.Parse(coral);
    public Geometry Lilac { get; } = StreamGeometry.Parse(lilac);

    const string MicRight = "M35,8 A5,5 0 0 1 40,13 V21 A5,5 0 0 1 30,21 V13 A5,5 0 0 1 35,8 Z M26,21 A9,9 0 0 0 44,21 M35,30 V39 M30,39 H40";
    const string MicLeft = "M13,8 A5,5 0 0 1 18,13 V21 A5,5 0 0 1 8,21 V13 A5,5 0 0 1 13,8 Z M4,21 A9,9 0 0 0 22,21 M13,30 V39 M8,39 H18";
    const string MicMiddle = "M24,8 A5,5 0 0 1 29,13 V21 A5,5 0 0 1 19,21 V13 A5,5 0 0 1 24,8 Z M15,21 A9,9 0 0 0 33,21 M24,30 V39 M19,39 H29";

    /// Every way to start, by id.
    public static TileArt For(string id) => id switch
    {
        "quick" => new("M5,20 V28 M11,13 V35 M17,18 V30", MicRight),                                                       // a beat and a mic
        "band" => new("M10,11 H16 L22,39 H4 Z M13,33 L19,17", MicRight),                                                   // a metronome and a mic
        "raw" => new(coral: MicMiddle + " M9,12 A13,13 0 0 0 9,30 M39,12 A13,13 0 0 1 39,30"),                             // only a voice
        "jam" => new(coral: MicLeft, lilac: "M31,33 V13 L44,9 V29 M31,33 A3,3 0 1 1 25,33 A3,3 0 1 1 31,33 M44,29 A3,3 0 1 1 38,29 A3,3 0 1 1 44,29"),   // a voice, and music answering
        "overSong" => new("M23,24 A10,10 0 1 1 3,24 A10,10 0 1 1 23,24 M15,24 A2,2 0 1 1 11,24 A2,2 0 1 1 15,24", MicRight),   // a record and a mic
        "file" => new("M9,5 H29 L39,15 V43 H9 Z M29,5 V15 H39", "M16,28 V32 M21,23 V37 M26,26 V34 M31,28 V32"),            // a file with a voice in it
        "ideas" => new(coral: "M4,20 V28 M9,14 V34 M14,19 V29", lilac: "M20,24 H31 M25,10 V38 M25,10 H31 M25,38 H31 M31,5 H43 V15 H31 Z M31,19 H43 V29 H31 Z M31,33 H43 V43 H31 Z"),   // one voice, three results
        "tune" => new(coral: "M4,30 C8,18 12,40 16,27 S20,16 23,24", lilac: "M23,24 H30 V15 H37 V24 H44 M23,37 H44 M23,8 H44"),   // a wavering voice that lands on steps
        "acapella" => new("M3,19 V29 M8,13 V35 M13,20 V28", MicRight, "M17,24 H22 M19.5,21 L22.5,24 L19.5,27"),               // a song, and the voice that comes out of it
        "sheet" => new("M6,5 H28 V43 H6 Z M12,14 H22 M12,21 H22 M12,28 H18", lilac: "M40,34 V14 L45,18 M40,34 A3.5,3.5 0 1 1 33,34 A3.5,3.5 0 1 1 40,34"),   // a page that turns into music
        "compose" => new("M6,6 V42 H43", lilac: "M12,32 H20 V36 H12 Z M18,23 H28 V27 H18 Z M27,14 H34 V18 H27 Z M34,23 H42 V27 H34 Z"),   // notes on a grid
        "breakdown" => new("M7,10 V18 M13,6 V22 M19,11 V17 M25,4 V24 M31,9 V19 M37,6 V22 M42,12 V16", lilac: "M7,30 H20 M27,30 H42 M7,36 H31 M38,36 H42 M7,42 H13 M20,42 H42"),   // one track, pulled apart into layers
        "orchestra" => new("M6,40 H42 M10,40 V30 M18,40 V26 M26,40 V30 M34,40 V24", coral: "M38,5 L24,19", lilac: "M8,20 A4,4 0 1 1 16,20 A4,4 0 1 1 8,20 M20,14 A4,4 0 1 1 28,14 A4,4 0 1 1 20,14 M32,18 A4,4 0 1 1 40,18 A4,4 0 1 1 32,18"),   // a baton over a band
        "score" => new("M24,25 C19,21 12,21 6,23 V43 C12,41 19,41 24,45 C29,41 36,41 42,43 V23 C36,21 29,21 24,25 V45", lilac: "M21,14 V5 L33,3 V12 M21,14 A2.5,2.5 0 1 1 16,14 A2.5,2.5 0 1 1 21,14 M33,12 A2.5,2.5 0 1 1 28,12 A2.5,2.5 0 1 1 33,12"),   // music rising from a book
        _ => throw new ArgumentOutOfRangeException(nameof(id), id, "This way to start has no picture yet: add one in TileArt.For."),
    };
}

/// One row of tiles on the start screen.
public sealed record StartGroup(string Title, IReadOnlyList<StartModeItem> Items)
{
    /// Rows stay one row, so the start screen fits without scrolling.
    public int Columns => Math.Max(4, Items.Count);
}

// The start screen: a tile for every way to start, and each opens with one click. What the next song starts with (name, vibe,
// style, key, tempo, words) is folded away behind one line, because every part of it is optional.
public sealed partial class MainViewModel
{
    public IReadOnlyList<StartGroup> StartGroups { get; private set; } = [];
    public StartModeItem OrchestraTile { get; private set; } = null!;
    [RelayCommand] Task OpenOrchestraTile() => PickMode(OrchestraTile);

    void InitStart()
    {
        static StartModeItem Tile(string id, string title, string line, string text, bool studio = true) => new(new(id, title, line, text, studio));
        // The highlight: Realtime Orchestra gets the wide card at the top.
        OrchestraTile = Tile("orchestra", "Realtime Orchestra", "Conduct an orchestra of AI players", "Pick a ready-made brief or a style, and Booth's orchestra of eleven players plays it live, each one its own small AI on this PC. Conduct it as it plays, then save it or make a short for social media. Works offline.", studio: false);
        StartGroups =
        [
            new("SING AND RECORD",
            [
                Tile("quick", "Quick Vocal", "Sing over a beat and save it", "Drop in a beat, sing on it, pick a sound and save your song, all on one screen. Works offline, with no music program or AI.", studio: false),
                Tile("band", "Record my voice", "To a click and guide chords", "Sing to a click and guide chords in your key and tempo. Booth builds the band around your take."),
                Tile("raw", "Sing it raw", "Just you. Booth finds the chords", "No click, no chords. Sing your version first; Booth finds the tempo and chords from your voice, step by step."),
                Tile("jam", "Jam live", "The band follows your voice", "Just start singing. Booth's band finds your key and follows you live: chords, groove and energy. Keep the best part as a song.", studio: false),
                Tile("overSong", "Sing over a song", "Record on a backing track", "Drop in a backing track and record on top. Booth takes the tempo from the song."),
            ]),
            new("WORK ON A VOCAL",
            [
                Tile("file", "Use a vocal I have", "Booth builds a song around it", "Voice memo, WAV, M4A or MP3. Booth listens to it and walks you through the rest."),
                Tile("ideas", "Three ideas for my vocal", "One vocal, three songs", "Booth studies your voice and makes three different songs around it, from the mood, style and genre you choose. Compare them and keep one."),
                Tile("tune", "Tune a vocal", "Pitch correction, light to robotic", "Drop in any raw recording of a voice (MP3, WAV or M4A). Booth puts it in tune, from hardly noticeable to the robotic effect. Fix single notes, compare, and save it. Or sing live through a voice changer. Works offline, with no music program.", studio: false),
                Tile("acapella", AcapellaViewModel.Name, "Clean acapella from a song", "Drop in a finished song (MP3, WAV or M4A). Booth takes the singing out and gives you the vocal and the music as separate files. Needs one download the first time, then works offline.", studio: false),
            ]),
            new("COMPOSE AND PRODUCE",
            [
                Tile("compose", "Compose a song first", "Pick a style and shape it", "No vocal yet? Pick a style or a template, shape the song and hear it as you go. Then sing on it, take it to the studio, or export it for a producer.", studio: false),
                Tile("sheet", "From a song sheet", "Paste chords, get a band", "Paste a song sheet from Gemini, ChatGPT or Claude: key, tempo, rhythm, chords per bar, lyric cues. Booth builds the band to match, runs a sound check, and you record."),
                Tile("breakdown", "Break down a track", "Hear how a song is built", "Drop in a finished song. Booth takes it apart like a DJ (tempo, key, parts, drums, bass) and writes a new instrumental with the same shape and feel. Inspiration, not a copy.", studio: false),
                Tile("score", "Score a story or game", "Scenes into a soundtrack", "Drop in a script, book, story or game levels (PDF, EPUB, Word, Excel, JSON). Booth reads the feeling of every scene and writes the soundtrack, with themes for the main characters, ready to export as a production kit.", studio: false),
            ]),
        ];
        StartModes.Clear();
        StartModes.Add(OrchestraTile);
        foreach (var t in StartGroups.SelectMany(g => g.Items)) StartModes.Add(t);
        OnPropertyChanged(nameof(StartGroups));
    }

    // ---------- one click ----------

    /// A tile: opens that way of working at once.
    [RelayCommand]
    async Task PickMode(StartModeItem m)
    {
        if (IsBusy) return;
        StudioMissing = false;
        // The studio program may have been set up or opened since Booth last looked.
        if (m.Mode.NeedsStudio && !EngineReady)
        {
            await CheckEngineAsync();
            if (!IsStart || IsBusy) return;
            if (!EngineReady) { StudioMissing = true; return; }
        }
        StartMode = m.Mode.Id;
        if (SheetMode) OpenSheetPage();
        else await Start();
    }

    /// The tile clicked last needs FL Studio or Ardour, and Booth can't reach it.
    [ObservableProperty] bool studioMissing;
    [RelayCommand] void CloseStudioMissing() => StudioMissing = false;
    [RelayCommand] void SetUpStudio() { StudioMissing = false; Setup.Open(SetupStep.Studio); }

    /// Tiles that can't start yet are dimmed and say what they need.
    void RaiseTiles()
    {
        foreach (var t in StartModes) t.Blocked = t.Mode.NeedsStudio && EngineChecked && !EngineReady;
        if (EngineReady) StudioMissing = false;
    }

    // ---------- the song sheet's own page ----------

    [ObservableProperty] bool sheetPageOpen;
    partial void OnSheetPageOpenChanged(bool value) => RaisePages();
    public bool ShowsTiles => !SheetPageOpen && NotEditingLyrics;
    public bool ShowsSheetPage => SheetPageOpen && NotEditingLyrics;
    void RaisePages() { OnPropertyChanged(nameof(ShowsTiles)); OnPropertyChanged(nameof(ShowsSheetPage)); }

    void OpenSheetPage()
    {
        if (sheetPlan is { } p && string.IsNullOrWhiteSpace(NewTitle)) NewTitle = p.SuggestedTitle;
        SheetPageOpen = true;
    }

    [RelayCommand]
    void CloseSheetPage()
    {
        // The name came from the sheet, so it doesn't belong to whatever is started next.
        if (sheetPlan is { } p && NewTitle == p.SuggestedTitle) NewTitle = "";
        SheetPageOpen = false;
    }

    // ---------- what the next song starts with ----------

    [ObservableProperty] bool startOptionsOpen;
    [RelayCommand] void ToggleStartOptions() => StartOptionsOpen = !StartOptionsOpen;

    /// "“Rain” · Lo-fi · A minor · 82 BPM · strings · with lyrics"
    public string StartSetupLine
    {
        get
        {
            var parts = new List<string>();
            if (!string.IsNullOrWhiteSpace(NewTitle)) parts.Add($"“{NewTitle.Trim()}”");
            parts.AddRange([NewGenre.Title(), NewKey.LongName, BpmText]);
            if (NewStrings) parts.Add("strings");
            if (NewLyrics?.Saved is { } l) parts.Add($"words: {l.Title}");
            return string.Join(" · ", parts);
        }
    }
    void RaiseSetupLine() => OnPropertyChanged(nameof(StartSetupLine));
    partial void OnNewTitleChanged(string value) => RaiseSetupLine();
    partial void OnNewLyricsChanged(LyricItem? value) => RaiseSetupLine();

    /// The name, description and words were for the song that just started, not for the one after it.
    void ClearStartForm()
    {
        NewTitle = "";
        NewVibe = "";
        NewLyrics = null;
        SheetText = "";
        SheetPageOpen = false;
        StartOptionsOpen = false;
    }

    // ---------- the wait ----------

    /// Starting a song that needs the studio program to make something first, which can take most of a minute.
    [ObservableProperty] bool starting;
    partial void OnStartingChanged(bool value) => OnPropertyChanged(nameof(ShowsBusyToast));
    public bool ShowsBusyToast => IsBusy && !Starting;
    [ObservableProperty] string startWaitTitle = "";
    [ObservableProperty] string startWaitText = "";
    /// "0:12", so it's plain that Booth is still working.
    [ObservableProperty] string startWaitTime = "0:00";

    /// Run, with the wait shown over the whole start screen: nothing else there can be used until it's done.
    async Task RunStart(string label, string title, string text, Func<CancellationToken, Task> work)
    {
        if (IsBusy) return;
        (StartWaitTitle, StartWaitText, StartWaitTime) = (title, text, "0:00");
        var since = System.Diagnostics.Stopwatch.StartNew();
        var second = new Avalonia.Threading.DispatcherTimer(TimeSpan.FromSeconds(1), Avalonia.Threading.DispatcherPriority.Normal,
            (_, _) => StartWaitTime = BoothColors.Time(since.Elapsed.TotalSeconds));
        Starting = true;
        second.Start();
        try { await Run(label, work); }
        finally { second.Stop(); Starting = false; }
    }

    // ---------- just looking ----------

    /// The song the last tile made. One click opens a feature, so looking around must not fill the song list.
    Song? justStarted;

    void DropUntouched()
    {
        var s = justStarted;
        justStarted = null;
        if (s is null || IsBusy || s != Song || !Library.IsUntouched(s, Producer.LibraryRoot)) return;
        try
        {
            Library.Delete(s, Producer.LibraryRoot);
            Memory.Drop(s.Id);
            Song = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { }   // it just stays in the list
    }
}
