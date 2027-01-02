using System.Collections.ObjectModel;
using Avalonia.Threading;
using Booth.Core;
using Booth.Core.Acapella;
using Booth.Core.Agent;
using Booth.Core.Audio;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

public enum SongPart { Voice, Music, Song }
public sealed class SplitChoice(SongPart v, string t) : Choice<SongPart>(v, t);

/// "Extract a vocal": drop in a finished song and get the singing on its own. It has its own screen, needs no
/// music program, and after one download it needs no internet either.
public sealed partial class AcapellaViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly DispatcherTimer clock;
    CancellationTokenSource? work;

    [ObservableProperty] SplitSong? split;
    [ObservableProperty] WavePicture? picture;
    /// A song waiting for the singer's yes to the download.
    [ObservableProperty] string? waiting;
    [ObservableProperty] string? busy;
    [ObservableProperty] string? busyDetail;
    /// 0 to 100, or below 0 when there's nothing to count yet.
    [ObservableProperty] double percent = -1;
    [ObservableProperty] string? error;
    [ObservableProperty] bool dragging;
    [ObservableProperty] bool playing;
    [ObservableProperty] double position;
    [ObservableProperty] string? saved;
    [ObservableProperty] SongPart hearing;

    public ObservableCollection<SplitChoice> Parts { get; } = [new(SongPart.Voice, "Vocal"), new(SongPart.Music, "Music"), new(SongPart.Song, "Whole song")];

    public AcapellaViewModel(MainViewModel main)
    {
        this.main = main;
        Parts[0].IsSelected = true;
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(40), DispatcherPriority.Background, (_, _) => { if (main.Audio.Playing) Position = Math.Min(Seconds, main.Audio.Heard); });
        clock.Stop();
        main.Audio.Stopped += () => Dispatcher.UIThread.Post(() => { if (!main.Audio.Playing) StoppedPlaying(); });
        main.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MainViewModel.EngineReady)) { OnPropertyChanged(nameof(CanBuild)); OnPropertyChanged(nameof(BuildHint)); } };
    }

    // ---------- what's on screen ----------

    public const string Name = "Extract a vocal";
    public string Title => Split?.Name ?? Name;
    public bool HasSplit => Split is not null && !IsBusy;
    public bool IsBusy => Busy is not null;
    public bool CanUse => !IsBusy;
    public bool AsksDownload => Waiting is not null && !IsBusy;
    public bool AsksSong => Split is null && Waiting is null && !IsBusy;
    public bool CanWork => HasSplit;
    public bool HasError => Error is not null;
    public bool NoVoice => Split is { HasVoice: false };
    public bool Counting => Percent >= 0;
    public bool NotCounting => !Counting;
    public string PercentText => Counting ? $"{Percent:0}%" : "";
    public string Facts => Split is { } s ? $"{BoothColors.Time(s.Song.Seconds)} · 44.1 kHz stereo" : "";
    public bool HasSaved => Saved is not null;
    public string SavedText => Saved is { } f ? $"Saved {Path.GetFileName(f)}" : "";
    public string PlayLabel => Playing ? "Stop" : "Listen";
    public double Seconds => Split?.Song.Seconds ?? 0;
    public string TimeText => $"{BoothColors.Time(Position)} / {BoothColors.Time(Seconds)}";
    public string DownloadText => $"Booth needs one extra download to hear voices inside a song: {LocalCatalog.Size(VoiceModel.Bytes)}, once. "
                                  + "After that this works without internet, and your songs never leave this computer.";
    public bool CanBuild => CanWork && main.EngineReady;
    public string BuildHint => main.EngineReady ? "Starts a new song with this vocal in it." : $"The studio isn't ready: {main.EngineStatus}.";

    void Raise()
    {
        foreach (var n in new[]
                 {
                     nameof(Title), nameof(HasSplit), nameof(IsBusy), nameof(CanUse), nameof(AsksDownload), nameof(AsksSong), nameof(CanWork), nameof(NoVoice), nameof(Facts),
                     nameof(Seconds), nameof(TimeText), nameof(CanBuild), nameof(BuildHint),
                 })
            OnPropertyChanged(n);
    }

    partial void OnBusyChanged(string? value) => Raise();
    partial void OnSplitChanged(SplitSong? value) => Raise();
    partial void OnWaitingChanged(string? value) => Raise();
    partial void OnErrorChanged(string? value) => OnPropertyChanged(nameof(HasError));
    partial void OnPercentChanged(double value) { OnPropertyChanged(nameof(Counting)); OnPropertyChanged(nameof(NotCounting)); OnPropertyChanged(nameof(PercentText)); }
    partial void OnPlayingChanged(bool value) => OnPropertyChanged(nameof(PlayLabel));
    partial void OnPositionChanged(double value) => OnPropertyChanged(nameof(TimeText));
    partial void OnSavedChanged(string? value) { OnPropertyChanged(nameof(HasSaved)); OnPropertyChanged(nameof(SavedText)); if (value is not null) main.Activity.Saved(value, "Acapella"); }

    // ---------- opening and leaving ----------

    public void Open() { Stop(); if (!IsBusy) Error = null; }

    /// Leaving the screen stops the sound. A song being worked on carries on: it can take minutes.
    public void Stop()
    {
        if (Playing) main.Audio.StopPlayback();
        StoppedPlaying();
    }

    [RelayCommand] void Home() { Stop(); main.GoHomeCommand.Execute(null); }
    [RelayCommand] void PickSong() => PickSongRequested?.Invoke();
    /// The window shows a file picker.
    public event Action? PickSongRequested;
    [RelayCommand] void Cancel() => work?.Cancel();

    /// A file dropped in or picked.
    public async Task UseSong(string path)
    {
        if (!CanUse) return;
        if (!QuickVocalViewModel.IsAudio(path)) { Error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return; }
        Stop();
        Error = null;
        if (!VoiceModel.IsReady) { Waiting = path; return; }
        await TakeApart(path);
    }

    [RelayCommand] void NotNow() => Waiting = null;

    [RelayCommand]
    async Task Download()
    {
        if (Waiting is not { } path || !CanUse) return;
        if (!await Work("Downloading", ct => VoiceModel.GetAsync(new Progress<(string Text, double Fraction)>(p => { BusyDetail = p.Text; Percent = p.Fraction < 0 ? -1 : p.Fraction * 100; }), ct))) return;
        Waiting = null;
        await TakeApart(path);
    }

    async Task TakeApart(string path)
    {
        var called = Path.GetFileNameWithoutExtension(path);
        var tmp = Path.Combine(Path.GetTempPath(), "booth-acapella-" + Guid.NewGuid().ToString("N"));
        SplitSong? made = null;
        WavePicture? drawn = null;
        var ok = await Work("Taking the vocal out", ct =>
        {
            BusyDetail = "Getting ready";
            // Reports that come in after a cancel belong to no one.
            var progress = new Progress<ExtractProgress>(p => { if (!ct.IsCancellationRequested) { Percent = p.Fraction * 100; BusyDetail = TimeLeft(p.Left); } });
            return Task.Run(() =>
            {
                try
                {
                    var song = WavFile.Read(AudioIO.ToWav(path, tmp));
                    made = main.Producer.TakeApart(called, song, (trial, stop) => VoiceNet.Open(VoiceModel.File, trial, stop), progress, ct);
                    drawn = WavePicture.Of(made.Song, made.Voice);
                }
                finally { if (Directory.Exists(tmp)) Directory.Delete(tmp, true); }
            }, ct);
        });
        if (!ok || made is null) return;
        (Split, Picture, Position, Saved) = (made, drawn, 0, null);
        Pick(SongPart.Voice);
    }

    static string TimeLeft(TimeSpan? left) => left switch
    {
        null => "Listening to the song",
        { TotalSeconds: < 50 } => "Less than a minute left",
        { } t => Math.Ceiling(t.TotalMinutes) is var m && m <= 1 ? "About a minute left" : $"About {m:0} minutes left",
    };

    async Task<bool> Work(string label, Func<CancellationToken, Task> job)
    {
        if (IsBusy) return false;
        (Percent, BusyDetail, Error, Busy) = (-1, null, null, label);
        using var mine = work = new CancellationTokenSource();
        var took = System.Diagnostics.Stopwatch.StartNew();
        try { await job(mine.Token); main.Activity.Finished(label, took.Elapsed); return true; }
        catch (OperationCanceledException) { return false; }
        catch (Exception e) { Error = e.Message; main.Activity.Failed(label, e.Message, took.Elapsed); return false; }
        finally { work = null; Busy = null; }
    }

    // ---------- listening ----------

    [RelayCommand]
    void Play()
    {
        if (Playing) { Stop(); return; }
        Listen(Position >= Seconds - 0.2 ? 0 : Position);
    }

    /// Switches between the vocal, the music and the song at the same spot.
    [RelayCommand]
    void PickPart(SplitChoice p)
    {
        if (!CanWork) return;
        Pick(p.Value);
        Listen(Playing ? main.Audio.Heard : Position);
    }

    void Pick(SongPart part)
    {
        Hearing = part;
        foreach (var p in Parts) p.IsSelected = p.Value == part;
    }

    [RelayCommand]
    void Seek(double seconds)
    {
        Position = seconds;
        if (Playing) Listen(seconds);
    }

    void Listen(double from)
    {
        if (!CanWork || Split is not { } s) return;
        try
        {
            main.Audio.Play(Hearing switch { SongPart.Voice => s.VoiceFile, SongPart.Music => s.MusicFile, _ => s.SongFile }, TimeSpan.FromSeconds(from));
            Playing = main.Audio.Playing;
            if (Playing) clock.Start();
        }
        catch (Exception e) { Error = e.Message; }
    }

    void StoppedPlaying()
    {
        clock.Stop();
        Playing = false;
        if (Position >= Seconds - 0.3) Position = 0;
    }

    // ---------- saving ----------

    [RelayCommand] Task Save() => SaveAs("acapella", s => s.Voice, ".wav", null);
    [RelayCommand] Task SaveMp3() => SaveAs("acapella", s => s.Voice, ".mp3", AudioIO.ToMp3);
    [RelayCommand] Task SaveMusic() => SaveAs("without vocal", s => s.Music, ".wav", null);

    async Task<string?> SaveAs(string what, Func<SplitSong, AudioBuffer> part, string ext, Action<string, string>? convert)
    {
        if (!CanWork || Split is not { } s) return null;
        Stop();
        string? file = null;
        await Work("Saving", _ => Task.Run(() => file = main.Producer.SavePart(s.Name, part(s), what, ext, convert)));
        return Saved = file;
    }

    /// The vocal goes on to "Tune a vocal".
    [RelayCommand]
    async Task Tune()
    {
        if (!CanWork || Split is not { } s) return;
        Stop();
        await main.TuneFile(s.VoiceFile, $"{s.Name} acapella");
    }

    /// The vocal becomes the first take of a new song in the studio.
    [RelayCommand]
    async Task Build()
    {
        if (!CanBuild || Split is not { } s) return;
        if (await SaveAs("acapella", x => x.Voice, ".wav", null) is { } file) main.StartFromTuned(file, s.Name);
    }

    [RelayCommand]
    void ShowSaved()
    {
        if (Saved is not { } f || !OperatingSystem.IsWindows()) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { Error = $"Your file is here: {f}"; }
    }
}
