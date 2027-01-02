using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core;
using Booth.Core.Breakdown;
using Booth.Core.Music;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// One part of the track on the timeline, as wide as it is long.
public sealed partial class PartBlock(BreakdownViewModel owner, TrackSection section, double width) : ObservableObject
{
    public TrackSection Section { get; } = section;
    public string Name => Section.Name;
    public string Bars => $"{Section.Bars} bars";
    public string Start => TrackNotes.Time(Section.StartSeconds);
    public string About => Section.Part.About();
    public string Tip => $"{Name} · bar {Section.StartBar} · {Start} · {Bars}\n{About}\n"
                         + string.Join(", ", new[] { Section.Drums ? "drums" : null, Section.Bass ? "bass" : null, "chords" }.Where(x => x is not null));
    public double Width { get; } = width;
    /// The louder the part, the taller its block.
    public double Height => 36 + 64 * Section.Energy;
    public IBrush Color => new SolidColorBrush(Section.Part switch
    {
        TrackPart.Chorus or TrackPart.Drop => BoothColors.Coral,
        TrackPart.Build => Avalonia.Media.Color.Parse("#E8C27A"),
        TrackPart.Breakdown or TrackPart.Bridge => BoothColors.Mint,
        TrackPart.Verse => BoothColors.Lilac,
        _ => BoothColors.Haze,
    });
    [ObservableProperty] bool playing;
    [RelayCommand] void Play() => owner.PlayPart(this);
}

/// One layer the track was split into, with its own play button.
public sealed partial class LayerRow(BreakdownViewModel owner, string name, double share, string? file) : ObservableObject
{
    public string Name { get; } = name;
    public string Share { get; } = $"{Math.Round(share * 100)}%";
    public double Fill { get; } = Math.Clamp(share, 0.02, 1) * 100;
    [ObservableProperty] string? file = file;
    [ObservableProperty] bool playing;
    public bool HasFile => File is not null;
    partial void OnFileChanged(string? value) => OnPropertyChanged(nameof(HasFile));
    [RelayCommand] void Play() => owner.PlayLayer(this);
}

public sealed class DistanceChoice(InspirationDistance v, string t) : Choice<InspirationDistance>(v, t)
{
    public string About => Value.About();
}
public sealed class LengthChoice(InspirationLength v, string t) : Choice<InspirationLength>(v, t);
public sealed class GenrePick(Genre? v, string t) : Choice<Genre?>(v, t);

/// "Break down a track": drop in a finished song, see it the way a DJ hears it, and get a new instrumental shaped like it.
/// It has its own screen and asks no AI anything. Only the last step needs the studio program (the band plays there).
public sealed partial class BreakdownViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly DispatcherTimer clock;
    CancellationTokenSource? work;
    double playUntil = double.MaxValue;

    [ObservableProperty] TrackProfile? track;
    /// The track as Booth reads it (a WAV), for playing it and its parts. Never part of the new song.
    [ObservableProperty] string? wav;
    [ObservableProperty] string? busy;
    [ObservableProperty] string? error;
    [ObservableProperty] bool dragging;
    [ObservableProperty] double position;
    [ObservableProperty] string newTitle = "";

    public ObservableCollection<PartBlock> Parts { get; } = [];
    public ObservableCollection<LayerRow> Layers { get; } = [];
    public ObservableCollection<string> Notes { get; } = [];
    public ObservableCollection<DistanceChoice> Distances { get; } = [];
    public ObservableCollection<LengthChoice> Lengths { get; } = [];
    public ObservableCollection<GenrePick> StyleChoices { get; } = [];
    public ObservableCollection<string> Taken { get; } = [];
    public ObservableCollection<string> Own { get; } = [];

    public BreakdownViewModel(MainViewModel main)
    {
        this.main = main;
        foreach (var d in Enum.GetValues<InspirationDistance>()) Distances.Add(new DistanceChoice(d, d.Title()) { IsSelected = d == InspirationDistance.Close });
        foreach (var l in Enum.GetValues<InspirationLength>()) Lengths.Add(new LengthChoice(l, l.Title()) { IsSelected = l == InspirationLength.Full });
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(100), DispatcherPriority.Background, (_, _) => Tick());
        main.Audio.Stopped += () => Dispatcher.UIThread.Post(StoppedPlaying);
        main.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MainViewModel.EngineReady)) RaiseMake(); };
    }

    // ---------- what's on screen ----------

    public bool HasTrack => Track is not null;
    public bool NoTrack => !HasTrack;
    public bool IsBusy => Busy is not null;
    public bool CanUse => !IsBusy;
    public bool HasError => Error is not null;
    public string Title => Track?.Name ?? "Break down a track";
    public string Facts => Track is not { } t ? "" : string.Join(" · ", new[]
    {
        $"{t.Bpm:0.#} BPM", t.Key is { } k ? $"{k.LongName} ({t.Camelot})" : "No clear key", TrackNotes.Time(t.Seconds), $"{t.Bars} bars",
    });
    public string StyleLine => Track?.BestStyle is { } s ? $"Sounds most like {s.Genre.Title().ToLowerInvariant()}: {Lower(s.Why)}." : "";
    static string Lower(string s) => s.Length == 0 ? s : char.ToLowerInvariant(s[0]) + s[1..];
    public string Shape => Track is { } t ? TrackNotes.Shape(t) : "";
    public string GrooveLine => Track is { } t ? $"Groove: {t.Groove.Summary}." : "";
    public bool CanSplit => HasTrack && CanUse && Layers.All(l => !l.HasFile);
    public bool HasLayerFiles => Layers.Any(l => l.HasFile);
    public bool CanMake => HasTrack && CanUse && main.EngineReady && main.Producer.CanPlayBand;
    public string MakeHint => main.EngineReady && main.Producer.CanPlayBand
        ? "Booth's band plays it through " + main.EngineName + ". The track itself stays out of your song."
        : $"Booth's band plays through FL Studio or Ardour, and the studio isn't ready: {main.EngineStatus}.";
    public string TimeText => $"{TrackNotes.Time(Position)} / {TrackNotes.Time(Track?.Seconds ?? 0)}";
    public bool Playing => main.Audio.Playing && main.Audio.PlayingFile is { } f && (f == Wav || Layers.Any(l => l.File == f));
    public string PlayLabel => Parts.Any(p => p.Playing) || (Playing && main.Audio.PlayingFile == Wav) ? "Stop" : "Play the track";
    InspirationDistance Distance => Distances.First(d => d.IsSelected).Value;
    InspirationLength Length => Lengths.First(d => d.IsSelected).Value;
    Genre? Genre => StyleChoices.FirstOrDefault(d => d.IsSelected)?.Value;

    void Raise()
    {
        foreach (var n in new[]
                 {
                     nameof(HasTrack), nameof(NoTrack), nameof(IsBusy), nameof(CanUse), nameof(Title), nameof(Facts), nameof(StyleLine), nameof(Shape),
                     nameof(GrooveLine), nameof(CanSplit), nameof(HasLayerFiles), nameof(TimeText), nameof(Playing), nameof(PlayLabel),
                 })
            OnPropertyChanged(n);
        RaiseMake();
    }

    void RaiseMake() { OnPropertyChanged(nameof(CanMake)); OnPropertyChanged(nameof(MakeHint)); }

    partial void OnBusyChanged(string? value) => Raise();
    partial void OnErrorChanged(string? value) => OnPropertyChanged(nameof(HasError));
    partial void OnTrackChanged(TrackProfile? value) { Fill(); Raise(); }
    partial void OnPositionChanged(double value) => OnPropertyChanged(nameof(TimeText));

    void Fill()
    {
        Parts.Clear();
        Layers.Clear();
        Notes.Clear();
        StyleChoices.Clear();
        if (Track is not { } t) return;
        var total = Math.Max(1, t.Sections.Sum(s => s.Bars));
        // The timeline is 1000 wide; the view scales it to fit.
        foreach (var s in t.Sections) Parts.Add(new PartBlock(this, s, Math.Max(24, 1000.0 * s.Bars / total)));
        Layers.Add(new LayerRow(this, "Drums", t.Layers.Drums, null));
        Layers.Add(new LayerRow(this, "Bass", t.Layers.Bass, null));
        Layers.Add(new LayerRow(this, "Music", t.Layers.Music, null));
        foreach (var n in TrackNotes.For(t)) Notes.Add(n);
        StyleChoices.Add(new GenrePick(null, t.BestStyle is { } b ? $"Let Booth pick ({b.Genre.Title()})" : "Let Booth pick") { IsSelected = true });
        foreach (var g in GenreInfo.All) StyleChoices.Add(new GenrePick(g, g.Title()));
        Plan();
    }

    /// What the new instrumental takes from the track and what is Booth's own, for the choices made now.
    void Plan()
    {
        Taken.Clear();
        Own.Clear();
        if (Track is not { } t) return;
        var plan = InspirationPlan.From(t, Choice());
        foreach (var x in plan.Taken) Taken.Add(x);
        foreach (var x in plan.Own) Own.Add(x);
    }

    InspirationChoice Choice() => new() { Distance = Distance, Genre = Genre, Length = Length };

    // ---------- opening and leaving ----------

    public void Open()
    {
        Stop();
        Error = null;
    }

    public void Stop()
    {
        work?.Cancel();
        if (Playing) main.Audio.StopPlayback();
        StoppedPlaying();
    }

    [RelayCommand] void Home() { Stop(); main.GoHomeCommand.Execute(null); }
    [RelayCommand] void PickTrack() => PickTrackRequested?.Invoke();
    /// The window shows a file picker.
    public event Action? PickTrackRequested;

    /// A file dropped in or picked: Booth reads it and breaks it down.
    public async Task UseTrack(string path)
    {
        if (!CanUse) return;
        if (!QuickVocalViewModel.IsAudio(path)) { Error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return; }
        Stop();
        var name = Path.GetFileNameWithoutExtension(path);
        var p = main.Producer;
        TrackProfile? heard = null;
        string? file = null;
        var ok = await Work("Listening to the track", ct => Task.Run(() =>
        {
            file = AudioIO.ToWav(path, Path.Combine(p.BreakdownFolder(name), "Track"));
            heard = p.BreakDown(file, name, ct);
        }, ct));
        if (!ok || heard is null) return;
        Wav = file;
        Track = heard;
        NewTitle = "";
    }

    [RelayCommand]
    async Task SplitLayers()
    {
        if (!CanSplit || Wav is not { } file || Track is not { } t) return;
        Stop();
        List<string>? paths = null;
        if (!await Work("Splitting the drums, bass and music", ct => Task.Run(() => paths = main.Producer.SplitLayers(file, t.Name, ct), ct)) || paths is null) return;
        for (var i = 0; i < Layers.Count && i < paths.Count; i++) Layers[i].File = paths[i];
        if (paths.FirstOrDefault() is { } first) main.Activity.Saved(first, "Layers");
        Raise();
    }

    [RelayCommand]
    void ShowLayers()
    {
        if (Layers.FirstOrDefault(l => l.HasFile)?.File is not { } f || !OperatingSystem.IsWindows()) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { Error = "Booth couldn't open the folder."; }
    }

    [RelayCommand]
    void PickDistance(DistanceChoice c) { foreach (var d in Distances) d.IsSelected = d == c; Plan(); }

    [RelayCommand]
    void PickLength(LengthChoice c) { foreach (var d in Lengths) d.IsSelected = d == c; Plan(); }

    [RelayCommand]
    void PickStyle(GenrePick c) { foreach (var d in StyleChoices) d.IsSelected = d == c; Plan(); }

    /// The new instrumental, as a studio song of its own.
    [RelayCommand]
    async Task Make()
    {
        if (!CanMake || Track is not { } t) return;
        Stop();
        Core.Model.Song? made = null;
        var title = NewTitle;
        if (!await Work("Writing your instrumental", async ct => made = await main.Producer.StartFromTrackAsync(t, Choice(), title, ct)) || made is null) return;
        main.ShowFromBreakdown(made);
    }

    async Task<bool> Work(string label, Func<CancellationToken, Task> job)
    {
        if (IsBusy) return false;
        Busy = label;
        Error = null;
        work = new CancellationTokenSource();
        var took = System.Diagnostics.Stopwatch.StartNew();
        try { await job(work.Token); main.Activity.Finished(label, took.Elapsed); return true; }
        catch (OperationCanceledException) { return false; }
        catch (Exception e) { Error = e.Message; main.Activity.Failed(label, e.Message, took.Elapsed); return false; }
        finally { Busy = null; }
    }

    // ---------- listening ----------

    [RelayCommand]
    void PlayTrack()
    {
        if (PlayLabel == "Stop") { Stop(); return; }
        if (Wav is { } f) Play(f, 0, double.MaxValue);
    }

    public void PlayPart(PartBlock part)
    {
        if (part.Playing) { Stop(); return; }
        if (Wav is not { } f) return;
        Play(f, part.Section.StartSeconds, part.Section.StartSeconds + part.Section.Seconds);
        part.Playing = true;
    }

    public void PlayLayer(LayerRow layer)
    {
        if (layer.Playing) { Stop(); return; }
        if (layer.File is not { } f) return;
        Play(f, Math.Max(0, Position < (Track?.Seconds ?? 0) - 1 ? Position : 0), double.MaxValue);
        layer.Playing = true;
    }

    void Play(string file, double from, double until)
    {
        Stop();
        try
        {
            main.Audio.Play(file, TimeSpan.FromSeconds(from));
            playUntil = until;
            Position = from;
            clock.Start();
        }
        catch (Exception e) { Error = e.Message; }
        Raise();
    }

    void Tick()
    {
        if (!main.Audio.Playing) { StoppedPlaying(); return; }
        Position = main.Audio.Position.TotalSeconds;
        if (Position >= playUntil) Stop();
    }

    void StoppedPlaying()
    {
        clock.Stop();
        playUntil = double.MaxValue;
        foreach (var p in Parts) p.Playing = false;
        foreach (var l in Layers) l.Playing = false;
        Raise();
    }
}
