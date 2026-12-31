using System.Collections.ObjectModel;
using Avalonia.Threading;
using Booth.Core.Live;
using Booth.Core.Model;
using Booth.Core.Music;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

public sealed class LiveChoice(LiveSound v) : Choice<LiveSound>(v, v.Name) { public string About => Value.About; }

/// "Live on the mic", in Tune a vocal: the singer picks a sound and hears themselves through it while they sing.
public sealed partial class LiveVoiceViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly TuneViewModel tuner;
    readonly LiveMonitor monitor;
    readonly DispatcherTimer clock;
    readonly SilentMicWatch silence = new(3);
    LiveSettings settings;
    string root, scale;

    [ObservableProperty] bool running;
    [ObservableProperty] bool recording;
    [ObservableProperty] double level;
    [ObservableProperty] string? error;
    [ObservableProperty] string? note;
    [ObservableProperty] string sungNote = "";
    [ObservableProperty] string heardNote = "";
    [ObservableProperty] string delayText = "";
    [ObservableProperty] string delayHint = "";
    [ObservableProperty] string recordedTime = "0:00";
    /// The last take: as the singer heard it, and as they sang it.
    [ObservableProperty] string? changedFile;
    [ObservableProperty] bool playingChanged;
    [ObservableProperty] bool playingPlain;
    string? plainFile;

    public ObservableCollection<LiveChoice> Voices { get; } = [.. LiveSound.Voices.Select(v => new LiveChoice(v))];
    public ObservableCollection<LiveChoice> Styles { get; } = [.. LiveSound.Styles.Select(v => new LiveChoice(v))];
    public string[] Roots => MusicalKey.Names;
    public string[] Scales { get; } = [.. VoiceScale.All.Select(s => s.Name)];
    public MicPickerViewModel MicPicker => main.MicPicker;

    public LiveVoiceViewModel(MainViewModel main, TuneViewModel tuner)
    {
        (this.main, this.tuner) = (main, tuner);
        var s = main.Settings;
        root = MusicalKey.Names[((s.LiveRoot % 12) + 12) % 12];
        scale = VoiceScale.All.FirstOrDefault(x => x.Name == s.LiveScale)?.Name ?? VoiceScale.All[^1].Name;
        var sound = LiveSound.Find(s.LiveSound);
        settings = InKey(new LiveSettings(sound) { Amount = Math.Clamp(s.LiveAmount, 0, 1), Tune = Math.Clamp(s.LiveTune ?? sound.Tune, 0, 1), Space = Math.Clamp(s.LiveSpace, 0, 2) });
        monitor = new LiveMonitor(settings) { Volume = (float)Math.Clamp(s.LiveVolume, 0, 1) };
        monitor.Failed += why => Dispatcher.UIThread.Post(() => { if (Running) { Stop(); Error = why; } });
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(50), DispatcherPriority.Background, (_, _) => Tick());
        clock.Stop();
        main.Audio.Stopped += () => Dispatcher.UIThread.Post(() => { if (!main.Audio.Playing) PlayingChanged = PlayingPlain = false; });
        Mark();
    }

    public string StartLabel => Running ? "Stop" : "Start";
    public string RecordLabel => Recording ? "Stop recording" : "Record";
    public bool Idle => !Running;
    public bool HasTake => ChangedFile is not null && !Recording;
    public string TakeName => ChangedFile is { } f ? Path.GetFileNameWithoutExtension(f) : "";
    public string PlayChangedLabel => PlayingChanged ? "Stop" : "As you heard it";
    public string PlayPlainLabel => PlayingPlain ? "Stop" : "As you sang it";
    partial void OnRunningChanged(bool value) { OnPropertyChanged(nameof(StartLabel)); OnPropertyChanged(nameof(Idle)); }
    partial void OnRecordingChanged(bool value) { OnPropertyChanged(nameof(RecordLabel)); OnPropertyChanged(nameof(HasTake)); }
    partial void OnChangedFileChanged(string? value) { OnPropertyChanged(nameof(HasTake)); OnPropertyChanged(nameof(TakeName)); }
    partial void OnPlayingChangedChanged(bool value) => OnPropertyChanged(nameof(PlayChangedLabel));
    partial void OnPlayingPlainChanged(bool value) => OnPropertyChanged(nameof(PlayPlainLabel));

    // ---------- the sound ----------

    LiveSettings InKey(LiveSettings s)
    {
        var v = VoiceScale.All.First(x => x.Name == scale);
        var r = Array.IndexOf(MusicalKey.Names, root);
        return s with { Key = new MusicalKey(r, v.IsMinor), Notes = v.From(r) };
    }

    void Set(LiveSettings s)
    {
        monitor.Settings = settings = s;
        var kept = main.Settings;
        (kept.LiveSound, kept.LiveAmount, kept.LiveTune, kept.LiveSpace) = (s.Sound.Name, s.Amount, s.Tune, s.Space);
        (kept.LiveRoot, kept.LiveScale) = (s.Key.Root, scale);
        Mark();
    }

    void Mark()
    {
        foreach (var c in Voices.Concat(Styles)) c.IsSelected = c.Value.Name == settings.Sound.Name;
        foreach (var n in new[] { nameof(Amount), nameof(AmountText), nameof(CanAmount), nameof(Tune), nameof(TuneText), nameof(Space), nameof(SpaceText), nameof(CanSpace), nameof(NeedsKey), nameof(SoundName) })
            OnPropertyChanged(n);
    }

    public string SoundName => settings.Sound.Name;
    [RelayCommand] void PickSound(LiveChoice c) => Set(InKey(new LiveSettings(c.Value)));

    /// "My own voice" has nothing to go towards.
    public bool CanAmount => settings.Sound != LiveSound.Voices[0];
    public bool CanSpace => settings.Sound.Echo > 0 || settings.Sound.Room > 0;
    public double Amount { get => settings.Amount * 100; set { if (Math.Abs(value - Amount) > 0.05) Set(settings with { Amount = value / 100 }); } }
    public string AmountText => $"{Amount:0}%";
    public double Tune { get => settings.Tune * 100; set { if (Math.Abs(value - Tune) > 0.05) Set(settings with { Tune = value / 100 }); } }
    public string TuneText => settings.Tune switch { <= 0.01 => "Off", < 0.5 => "Gentle", < 0.9 => "Tight", _ => "Hard" };
    public double Space { get => settings.Space * 100; set { if (Math.Abs(value - Space) > 0.05) Set(settings with { Space = value / 100 }); } }
    public string SpaceText => $"{Space:0}%";
    public double Volume
    {
        get => monitor.Volume * 100;
        set { monitor.Volume = (float)(value / 100); main.Settings.LiveVolume = value / 100; OnPropertyChanged(); OnPropertyChanged(nameof(VolumeText)); }
    }
    public string VolumeText => Volume < 1 ? "Off" : $"{Volume:0}%";

    /// Tuning to every one of the twelve notes can land on a wrong one.
    public bool NeedsKey => settings.Tune > 0.01 && scale == VoiceScale.All[^1].Name;
    public string Root { get => root; set { if (value is not null && value != root) { root = value; Set(InKey(settings)); OnPropertyChanged(); } } }
    public string Scale { get => scale; set { if (value is not null && value != scale) { scale = value; Set(InKey(settings)); OnPropertyChanged(); } } }

    // ---------- singing ----------

    [RelayCommand] void Toggle() { if (Running) Stop(); else Start(); }

    void Start()
    {
        Error = Note = null;
        main.Audio.StopPlayback();
        PlayingChanged = PlayingPlain = false;
        main.Audio.StopListening();   // the mic list may have it open for its level
        DelayText = "Measuring the delay";
        DelayHint = "";
        silence.Reset();
        try { monitor.Start(AudioIO.MicName); }
        catch (Exception e) when (e is InvalidOperationException or PlatformNotSupportedException) { Error = e.Message; return; }
        Running = true;
        clock.Start();
    }

    /// Also when the singer leaves the screen.
    public void Stop()
    {
        EndTake();
        clock.Stop();
        monitor.Stop();
        if (PlayingChanged || PlayingPlain) main.Audio.StopPlayback();
        PlayingChanged = PlayingPlain = false;
        if (Running) main.Settings.Save();
        Running = false;
        Level = 0;
        SungNote = HeardNote = "";
        Note = null;
    }

    void Tick()
    {
        var peak = monitor.TakePeak();
        Level = Math.Max(Math.Min(1, peak * 1.4), Level * 0.8);
        silence.Feed(peak, clock.Interval.TotalSeconds);
        (SungNote, HeardNote) = (Name(monitor.Sung), Name(monitor.Heard));
        if (Recording) RecordedTime = BoothColors.Time(monitor.RecordedSeconds);
        Note = silence.Silent ? Mics.SilentNote(AudioIO.MicName)
            : monitor.Wireless ? $"{monitor.PhonesName} is wireless. That adds a tenth of a second or more that Booth can't take away, so use headphones with a cable to sing."
            : null;
        if (monitor.Delay is not { } d) return;
        DelayText = $"{d.Total:0} ms behind you";
        DelayHint = (d.Total switch
        {
            < 15 => "Close enough that it feels like your own voice.",
            < 30 => "You may notice it on fast lines.",
            _ => "You'll hear yourself late. An audio interface with headphones plugged into it is usually much faster.",
        }) + $"\n\nBooth's own part is {d.Voice + d.Queue:0} ms, the rest is Windows and the sound card. Measured from the mic to the headphone output; what the devices add inside can't be seen from here."
           + (d.Gaps > 0 ? $"\nGaps so far: {d.Gaps}" : "");
    }

    static string Name(double midi) => double.IsNaN(midi) ? "" : Booth.Core.Audio.SungNotes.NoteName((int)Math.Round(midi));

    // ---------- takes ----------

    [RelayCommand]
    void Record()
    {
        if (Recording) { EndTake(); return; }
        if (!Running) Start();
        if (!Running) return;
        try
        {
            var (changed, plain) = main.Producer.NextLiveTake(settings.Sound.Name);
            monitor.StartRecording(changed, plain);
            (ChangedFile, plainFile) = (changed, plain);
            RecordedTime = "0:00";
            Recording = true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Booth couldn't start recording: {e.Message}"; }
    }

    void EndTake()
    {
        if (!Recording) return;
        try { monitor.StopRecording(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Booth couldn't save the whole take: {e.Message}"; }
        Recording = false;
    }

    [RelayCommand] void PlayChanged() => Play(ChangedFile, !PlayingChanged, changed: true);
    [RelayCommand] void PlayPlain() => Play(plainFile, !PlayingPlain, changed: false);

    void Play(string? file, bool on, bool changed)
    {
        // Never through the open mic.
        if (Running) Stop();
        main.Audio.StopPlayback();
        PlayingChanged = PlayingPlain = false;
        if (!on || file is null) return;
        try { main.Audio.Play(file); }
        catch (Exception e) { Error = e.Message; return; }
        if (changed) PlayingChanged = main.Audio.Playing; else PlayingPlain = main.Audio.Playing;
    }

    /// The take as it was sung goes to the tuner, where single notes can be fixed.
    [RelayCommand]
    async Task TuneTake()
    {
        if (plainFile is not { } f) return;
        Stop();
        tuner.IsLive = false;
        await tuner.UseVocal(f);
    }

    [RelayCommand]
    void ShowTake()
    {
        if (ChangedFile is not { } f || !OperatingSystem.IsWindows()) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { Error = $"Your take is here: {f}"; }
    }
}
