using System.Collections.ObjectModel;
using System.Diagnostics;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core.Audio;
using Booth.Core.Music;
using Booth.Core.Score;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// One block on the score's mood map: as wide as its cue is long, coloured by its feeling.
public sealed class MoodBlock(Cue cue, double width)
{
    public string Number { get; } = cue.Number;
    public double Width { get; } = width;
    public IBrush Color { get; } = new SolidColorBrush(SoundtrackViewModel.ColorOf(cue.Mood));
    public string Tip { get; } = $"{cue.Number} {cue.FullTitle}\n{cue.Mood.Title()} · {BoothColors.Time(cue.Seconds)}";
}

public sealed class MoodChoice(Mood v, string t) : Choice<Mood>(v, t);
public sealed class MediumChoice(StoryMedium v, string t) : Choice<StoryMedium>(v, t)
{
    public string About => Value.About();
}
public sealed class PaletteChoice(ScorePalette v, string t) : Choice<ScorePalette>(v, t)
{
    public string About => Value.About();
}
public sealed class CueLengthChoice(CueLength v, string t) : Choice<CueLength>(v, t);
public sealed class ScoreDraft(Soundtrack s) : Choice<Guid>(s.Id, s.Title)
{
    public Soundtrack Soundtrack { get; } = s;
}

/// One cue in the list, with its own Listen button and a mood to change it to.
public sealed partial class CueRow : ObservableObject
{
    readonly SoundtrackViewModel owner;
    bool filling;

    public CueRow(SoundtrackViewModel owner, Cue cue, IReadOnlyList<MoodChoice> moods)
    {
        this.owner = owner;
        Cue = cue;
        Moods = moods;
        filling = true;
        Mood = moods.First(m => m.Value == cue.Mood);
        filling = false;
    }

    public Cue Cue { get; private set; }
    public IReadOnlyList<MoodChoice> Moods { get; }
    public string Number => Cue.Number;
    public string Title => Cue.FullTitle;
    public string Scene => Cue.Scene;
    public string Facts
    {
        get
        {
            var c = Cue.Composition;
            var a = c.ToArrangement();
            return $"{c.Genre.Title()} · {c.Bpm} BPM · {a.Key.LongName} · {BoothColors.Time(Cue.Seconds)}{(Cue.Loop ? " · loops" : "")} · {Cue.Theme}";
        }
    }
    public string Why => string.Join(" ", Cue.Why);
    public IBrush Color => new SolidColorBrush(SoundtrackViewModel.ColorOf(Cue.Mood));
    public bool IsLayer => Cue.Layer == CueLayer.Intense;
    [ObservableProperty] bool playing;
    [ObservableProperty] MoodChoice? mood;

    partial void OnMoodChanged(MoodChoice? value)
    {
        if (filling || value is null || value.Value == Cue.Mood) return;
        owner.ChangeMood(this, value.Value);
    }

    internal void Refresh(Cue cue)
    {
        Cue = cue;
        filling = true;
        Mood = Moods.First(m => m.Value == cue.Mood);
        filling = false;
        foreach (var n in new[] { nameof(Title), nameof(Facts), nameof(Why), nameof(Color), nameof(Scene) }) OnPropertyChanged(n);
    }

    [RelayCommand] Task Play() => owner.PlayCue(this);
    [RelayCommand] void Compose() => owner.ComposeCue(this);
}

/// "Score a story or game": drop in a script, a book, a story, a game design document or a level sheet. Booth reads
/// its scenes and feelings on this computer, writes a theme for the story and one for each main character, scores every
/// scene or level, plays any cue on its own band, and exports the whole score as a production kit. Asks no AI anything
/// and needs no music program.
public sealed partial class SoundtrackViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly DispatcherTimer clock;
    CancellationTokenSource? work, rendering;
    StoryDocument? story;
    StoryReading? reading;
    string? playingFile;
    bool filling;

    [ObservableProperty] Soundtrack? score;
    [ObservableProperty] string? busy;
    [ObservableProperty] string? error;
    [ObservableProperty] bool dragging;
    [ObservableProperty] string pasted = "";
    [ObservableProperty] string scoreTitle = "";
    [ObservableProperty] bool layers = true;
    [ObservableProperty] string? exported;
    [ObservableProperty] double progress;
    [ObservableProperty] bool withStems = true;

    public ObservableCollection<CueRow> Cues { get; } = [];
    public ObservableCollection<MoodBlock> Map { get; } = [];
    public ObservableCollection<MediumChoice> Media { get; } = [];
    public ObservableCollection<PaletteChoice> Palettes { get; } = [];
    public ObservableCollection<CueLengthChoice> Lengths { get; } = [];
    public ObservableCollection<string> Themes { get; } = [];
    public ObservableCollection<ScoreDraft> Drafts { get; } = [];
    public IReadOnlyList<MoodChoice> MoodChoices { get; } = MoodInfo.All.Select(m => new MoodChoice(m, m.Title())).ToList();

    public SoundtrackViewModel(MainViewModel main)
    {
        this.main = main;
        foreach (var m in Enum.GetValues<StoryMedium>()) Media.Add(new MediumChoice(m, m.Title()));
        foreach (var p in ScorePaletteInfo.All) Palettes.Add(new PaletteChoice(p, p.Title()) { IsSelected = p == ScorePalette.Auto });
        foreach (var l in Enum.GetValues<CueLength>()) Lengths.Add(new CueLengthChoice(l, l switch { CueLength.Short => "Shorter cues", CueLength.Long => "Longer cues", _ => "Standard" }) { IsSelected = l == CueLength.Standard });
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(200), DispatcherPriority.Background, (_, _) => Tick());
        main.Audio.Stopped += () => Dispatcher.UIThread.Post(StoppedPlaying);
    }

    public static Color ColorOf(Mood m) => m switch
    {
        Mood.Calm or Mood.Wonder => BoothColors.Mint,
        Mood.Joyful or Mood.Playful or Mood.Triumphant => Avalonia.Media.Color.Parse("#E8C27A"),
        Mood.Romantic => Avalonia.Media.Color.Parse("#F29BC2"),
        Mood.Sad => BoothColors.Blue,
        Mood.Mystery => BoothColors.Lilac,
        Mood.Tense or Mood.Dark => BoothColors.Haze,
        _ => BoothColors.Coral,
    };

    // ---------- what's on screen ----------

    public bool HasScore => Score is not null;
    public bool NoScore => !HasScore;
    public bool IsBusy => Busy is not null;
    public bool CanUse => !IsBusy;
    public bool HasError => Error is not null;
    public bool HasDrafts => Drafts.Count > 0;
    public bool IsGame => Score?.Medium == StoryMedium.Game;
    public bool HasExport => Exported is not null;
    public string ExportName => Exported is { } f ? Path.GetFileName(f) : "";
    public string StemsLabel => Score is { } s
        ? $"Stems for every part of every cue (the kit is about {Size(SoundtrackKit.EstimateBytes(s, true))}, or {Size(SoundtrackKit.EstimateBytes(s, false))} without)"
        : "Stems for every part of every cue";
    static string Size(long bytes) => bytes >= 1_000_000_000 ? $"{bytes / 1e9:0.0} GB" : $"{Math.Max(1, bytes / 1_000_000)} MB";
    public string Title => Score?.Title is { Length: > 0 } t ? t : "Score a story or game";
    public string ReadLine => story is not { } d || Score is not { } s ? ""
        : $"{d.SourceKind}{(d.SourceName.Length > 0 ? $" · {d.SourceName}" : "")} · {d.Words:N0} words · {d.Parts.Count} {PartsWord(d)} · {s.Cues.Count} cues · about {BoothColors.Time(s.Seconds)} of music";
    public string FeelLine => Score is not { } s || reading is not { } r ? ""
        : $"Main feeling: {s.Main.Title().ToLowerInvariant()}. Home key: {s.HomeKey.LongName}. "
          + string.Join(", ", r.Share.Where(x => x.Value >= 0.08).OrderByDescending(x => x.Value).Select(x => $"{x.Key.Title().ToLowerInvariant()} {Math.Round(x.Value * 100)}%"))
          + (s.SouthAsian ? ". It's set in South Asia, so \"Let Booth pick\" uses South Asian styles." : ".");
    public string CastLine => reading is { Characters.Count: > 0 } r ? $"Themes for {string.Join(", ", r.Characters.Take(3))}, and one for the story." : "One theme for the story; Booth found no main characters to give their own.";
    public string ExportHint => IsGame
        ? "Seamless loops at 48 kHz with loop points, explore and intense layers, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a brief."
        : Score?.Medium == StoryMedium.Book
            ? "The score as an album at 44.1 kHz, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a brief."
            : "Every cue mastered at 48 kHz, stems and MIDI for every cue, the themes as MIDI, a cue sheet for Excel and a music brief.";

    static string PartsWord(StoryDocument d) => d.Medium switch { StoryMedium.Film => "scenes", StoryMedium.Game => "levels", _ => "parts" };

    void Raise()
    {
        foreach (var n in new[]
                 {
                     nameof(HasScore), nameof(NoScore), nameof(IsBusy), nameof(CanUse), nameof(Title), nameof(ReadLine), nameof(FeelLine), nameof(CastLine),
                     nameof(IsGame), nameof(ExportHint), nameof(HasDrafts), nameof(StemsLabel),
                 })
            OnPropertyChanged(n);
    }

    partial void OnBusyChanged(string? value) => Raise();
    partial void OnErrorChanged(string? value) => OnPropertyChanged(nameof(HasError));
    partial void OnScoreChanged(Soundtrack? value) { Fill(); Raise(); }
    partial void OnExportedChanged(string? value) { OnPropertyChanged(nameof(HasExport)); OnPropertyChanged(nameof(ExportName)); if (value is not null) main.Activity.Saved(value, "Soundtrack kit"); }

    void Fill()
    {
        Stop();
        Cues.Clear();
        Themes.Clear();
        if (Score is not { } s) { Map.Clear(); return; }
        filling = true;
        foreach (var m in Media) m.IsSelected = m.Value == s.Medium;
        foreach (var p in Palettes) p.IsSelected = p.Value == s.Palette;
        ScoreTitle = s.Title;
        filling = false;
        foreach (var c in s.Cues) Cues.Add(new CueRow(this, c, MoodChoices));
        foreach (var t in s.Themes)
            Themes.Add(t.Name == "Main theme" ? $"Main theme: the story itself. Opens and closes the score, and plays in every scene without a lead character."
                : $"{t.Name}'s theme: plays when {t.Name} leads, answered by the main theme in the big moments.");
        FillMap();
    }

    void FillMap()
    {
        Map.Clear();
        if (Score is not { } s) return;
        var cues = s.Cues.Where(c => c.Layer != CueLayer.Intense).ToList();
        var total = Math.Max(1, cues.Sum(c => c.Seconds));
        foreach (var c in cues) Map.Add(new MoodBlock(c, Math.Max(10, 1000.0 * c.Seconds / total)));
    }

    // ---------- opening and leaving ----------

    public void Open()
    {
        Stop();
        Error = null;
        RefreshDrafts();
    }

    void RefreshDrafts()
    {
        Drafts.Clear();
        foreach (var d in Soundtrack.All(main.Settings.LibraryRoot).Take(8)) Drafts.Add(new ScoreDraft(d) { IsSelected = d.Id == Score?.Id });
        OnPropertyChanged(nameof(HasDrafts));
    }

    public void Stop()
    {
        work?.Cancel();
        rendering?.Cancel();
        if (main.Audio.Playing && main.Audio.PlayingFile == playingFile) main.Audio.StopPlayback();
        StoppedPlaying();
    }

    [RelayCommand] void Home() { Stop(); main.GoHomeCommand.Execute(null); }
    [RelayCommand] void PickStory() => PickStoryRequested?.Invoke();
    /// The window shows a file picker.
    public event Action? PickStoryRequested;

    [RelayCommand]
    void NewScore()
    {
        Stop();
        story = null;
        reading = null;
        Score = null;
        Exported = null;
        Pasted = "";
        RefreshDrafts();
    }

    [RelayCommand]
    void OpenDraft(ScoreDraft d)
    {
        if (!CanUse) return;
        story = null;
        reading = null;
        Exported = null;
        Score = d.Soundtrack.Copy();
        RefreshDrafts();
    }

    /// A file dropped in or picked: Booth reads it and writes the score.
    public async Task UseStory(string path)
    {
        if (!CanUse) return;
        if (!StoryReader.CanRead(path))
        {
            Error = "Booth can't read that kind of file. Drop in a script, book or level list: PDF, EPUB, Word, Excel, CSV, JSON, Fountain, Final Draft or text.";
            return;
        }
        Stop();
        StoryDocument? doc = null;
        if (!await Work("Reading your story", ct => Task.Run(() => doc = StoryReader.Read(path), ct)) || doc is null) return;
        await Read(doc);
    }

    [RelayCommand]
    async Task UsePasted()
    {
        if (!CanUse || Pasted.Trim().Length == 0) return;
        Stop();
        StoryDocument? doc = null;
        var text = Pasted;
        if (!await Work("Reading your story", ct => Task.Run(() => doc = StoryReader.FromPasted(text), ct)) || doc is null) return;
        if (doc.Words < 3) { Error = "There aren't enough words to score yet."; return; }
        await Read(doc);
    }

    async Task Read(StoryDocument doc)
    {
        StoryReading? r = null;
        if (!await Work("Reading the feelings in every scene", ct => Task.Run(() => r = ThemeReader.Read(doc), ct)) || r is null) return;
        story = doc;
        reading = r;
        Exported = null;
        filling = true;
        foreach (var m in Media) m.IsSelected = m.Value == doc.Medium;
        Layers = true;
        ScoreTitle = "";
        filling = false;
        Plan();
    }

    ScoreOptions Options() => new()
    {
        Medium = Media.FirstOrDefault(m => m.IsSelected)?.Value,
        Palette = Palettes.FirstOrDefault(p => p.IsSelected)?.Value ?? ScorePalette.Auto,
        Length = Lengths.FirstOrDefault(l => l.IsSelected)?.Value ?? CueLength.Standard,
        Layers = Layers,
        Title = ScoreTitle,
    };

    /// Writes the score again from the writing with the choices on screen. A score opened from the list has no
    /// writing behind it, so it keeps its cues and only takes a new name.
    void Plan()
    {
        if (story is null || reading is null)
        {
            if (Score is { } s0 && ScoreTitle.Trim().Length > 0) { s0.Title = ScoreTitle.Trim(); Save(); Raise(); }
            return;
        }
        var s = Spotter.Plan(story, reading, Options());
        if (Score is { } old) s.Id = old.Id;
        Score = s;
        Save();
        RefreshDrafts();
    }

    void Save()
    {
        if (Score is not { } s) return;
        try { s.Save(Soundtrack.Folder(main.Settings.LibraryRoot)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Booth couldn't save your score: {e.Message}"; }
    }

    [RelayCommand] void PickMedium(MediumChoice m) { if (!CanUse || story is null) return; foreach (var x in Media) x.IsSelected = x == m; Exported = null; Plan(); }
    [RelayCommand] void PickPalette(PaletteChoice p) { if (!CanUse || story is null) return; foreach (var x in Palettes) x.IsSelected = x == p; Exported = null; Plan(); }
    [RelayCommand] void PickLength(CueLengthChoice l) { if (!CanUse || story is null) return; foreach (var x in Lengths) x.IsSelected = x == l; Exported = null; Plan(); }
    partial void OnLayersChanged(bool value) { if (!filling && CanUse) { Exported = null; Plan(); } }
    [RelayCommand] void Rename() { if (CanUse) Plan(); }

    internal void ChangeMood(CueRow row, Mood mood)
    {
        if (Score is not { } s || !CanUse) return;
        Stop();
        Spotter.Recompose(s, row.Cue, mood);
        foreach (var r in Cues.Where(r => r.Cue.Number == row.Cue.Number)) r.Refresh(r.Cue);
        Exported = null;
        FillMap();
        Save();
        Raise();
    }


    /// Opens the cue in the composer, where every choice can be changed and the cue taken to FL Studio or Ardour.
    internal void ComposeCue(CueRow row)
    {
        if (!CanUse) return;
        Stop();
        var c = row.Cue.Composition.Copy();
        c.Id = Guid.NewGuid();
        c.Title = $"{Score?.Title} {row.Cue.Number} {row.Cue.FullTitle}".Trim();
        main.ComposeFromScore(c);
    }

    // ---------- listening ----------

    internal async Task PlayCue(CueRow row)
    {
        if (row.Playing) { Stop(); return; }
        Stop();
        rendering = new CancellationTokenSource();
        var token = rendering.Token;
        var cue = row.Cue;
        var file = Path.Combine(Path.GetTempPath(), $"booth-cue-{Guid.NewGuid():N}.wav");
        Busy = $"Playing {cue.Number}";
        try
        {
            await Task.Run(() =>
            {
                var r = SoundtrackKit.Render(cue, 44100, stems: false, token);
                // A loop plays round twice, so its seam can be heard.
                var mix = cue.Loop ? new AudioBuffer(r.Mix.SampleRate, r.Mix.Channels.Select(ch => ch.Concat(ch).ToArray()).ToArray()) : r.Mix;
                WavFile.Write(file, mix, 16);
            }, token);
        }
        catch (OperationCanceledException) { return; }
        catch (Exception e) { Error = e.Message; return; }
        finally { Busy = null; }
        if (token.IsCancellationRequested) return;
        try
        {
            Forget(playingFile);
            playingFile = file;
            main.Audio.Play(file, TimeSpan.Zero);
            row.Playing = true;
            clock.Start();
        }
        catch (Exception e) { Error = e.Message; }
    }

    void Tick()
    {
        if (!main.Audio.Playing) StoppedPlaying();
    }

    void StoppedPlaying()
    {
        if (main.Audio.Playing && main.Audio.PlayingFile == playingFile) return;
        clock.Stop();
        foreach (var c in Cues) c.Playing = false;
    }

    static void Forget(string? file)
    {
        if (file is null) return;
        try { File.Delete(file); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    // ---------- the kit ----------

    [RelayCommand]
    async Task Export()
    {
        if (!CanUse || Score is not { } s) return;
        Stop();
        var snapshot = s.Copy();
        var folder = Path.Combine(main.Settings.LibraryRoot, "Soundtrack kits");
        string? zip = null;
        Progress = 0;
        var stems = WithStems;
        var ok = await Work("Making the soundtrack kit", ct => Task.Run(() => zip = SoundtrackKit.Write(snapshot, folder, (step, done) =>
            Dispatcher.UIThread.Post(() => { if (IsBusy && step != "Done") { Busy = $"Soundtrack kit: {step}"; Progress = done * 100; } }), ct, stems), ct));
        if (ok) Exported = zip;
    }

    [RelayCommand]
    void ShowExport()
    {
        if (Exported is not { } f || !OperatingSystem.IsWindows()) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { Error = $"Your soundtrack kit is here: {f}"; }
    }

    [RelayCommand] void CancelWork() => work?.Cancel();

    async Task<bool> Work(string label, Func<CancellationToken, Task> job)
    {
        if (IsBusy) return false;
        Busy = label;
        Error = null;
        work = new CancellationTokenSource();
        var took = System.Diagnostics.Stopwatch.StartNew();
        try { await job(work.Token); main.Activity.Finished(label, took.Elapsed); return true; }
        catch (OperationCanceledException) { return false; }
        catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException or System.Xml.XmlException)
        {
            Error = e.Message; main.Activity.Failed(label, e.Message, took.Elapsed);
            return false;
        }
        catch (Exception e) { Error = $"Booth couldn't read that file: {e.Message}"; main.Activity.Failed(label, e.Message, took.Elapsed); return false; }
        finally { Busy = null; }
    }
}
