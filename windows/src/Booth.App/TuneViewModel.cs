using System.Collections.ObjectModel;
using Avalonia.Threading;
using Booth.Core.Audio;
using Booth.Core.Model;
using Booth.Core.Music;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

public sealed class LookChoice(TuneLook v) : Choice<TuneLook>(v, v.Name) { public string About => Value.About; }
public sealed class HarmonyPick(HarmonyStyle v, string t) : Choice<HarmonyStyle>(v, t);
/// A vocal sound to put on after tuning. Null is none.
public sealed class FinishPick(string? v, string t) : Choice<string?>(v, t);

/// One of the twelve notes: lit when the voice may land on it.
public sealed partial class NoteKey(TuneViewModel owner, int note) : ObservableObject
{
    public int Note { get; } = note;
    public string Name => MusicalKey.Names[Note];
    [ObservableProperty] bool isOn;
    [RelayCommand] void Toggle() => owner.ToggleNote(this);
}

/// "Tune a vocal": drop in any recording of a voice, put it in tune, from hardly noticeable to robotic, and save it. It has its
/// own screen, needs no music program and asks no AI anything.
public sealed partial class TuneViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly DispatcherTimer clock, rest;
    CancellationTokenSource? work;
    bool filling;

    [ObservableProperty] VocalTake? take;
    [ObservableProperty] string name = "";
    [ObservableProperty] TuneSettings settings = new();
    [ObservableProperty] PitchPicture? picture;
    [ObservableProperty] string? busy;
    [ObservableProperty] string? error;
    [ObservableProperty] bool dragging;
    /// Listening to the recording as it was sung, to compare. What is saved is always tuned.
    [ObservableProperty] bool plain;
    [ObservableProperty] bool playing;
    [ObservableProperty] double position;
    [ObservableProperty] string? saved;
    [ObservableProperty] int? selected;
    [ObservableProperty] double viewFrom;
    [ObservableProperty] double viewSpan = 8;

    public ObservableCollection<LookChoice> Looks { get; } = [];
    public ObservableCollection<NoteKey> NoteKeys { get; } = [];
    public ObservableCollection<HarmonyPick> Harmonies { get; } = [];
    public ObservableCollection<FinishPick> Finishes { get; } = [];
    public string[] Roots => MusicalKey.Names;
    public const string OwnNotes = "My own notes";
    public string[] Scales { get; } = [.. VoiceScale.All.Select(s => s.Name), OwnNotes];

    public TuneViewModel(MainViewModel main)
    {
        this.main = main;
        foreach (var l in TuneLook.All) Looks.Add(new LookChoice(l));
        for (var n = 0; n < 12; n++) NoteKeys.Add(new NoteKey(this, n));
        foreach (var h in Enum.GetValues<HarmonyStyle>()) Harmonies.Add(new HarmonyPick(h, h.Title()));
        Finishes.Add(new FinishPick(null, "None, just tuned"));
        foreach (var p in VocalSound.QuickPresets) Finishes.Add(new FinishPick(p.Name, p.Name));
        Live = new LiveVoiceViewModel(main, this);
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(40), DispatcherPriority.Background, (_, _) => Tick());
        clock.Stop();
        // The sound is made again once the sliders rest.
        rest = new DispatcherTimer(TimeSpan.FromMilliseconds(300), DispatcherPriority.Background, (_, _) => { rest!.Stop(); _ = Rested(); });
        rest.Stop();
        main.Audio.Stopped += () => Dispatcher.UIThread.Post(() => { if (!main.Audio.Playing) StoppedPlaying(); });
        main.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MainViewModel.EngineReady)) { OnPropertyChanged(nameof(CanBuild)); OnPropertyChanged(nameof(BuildHint)); } };
    }

    // ---------- a recording, or live ----------

    /// Singing through the voice changer, instead of working on a recording.
    public LiveVoiceViewModel Live { get; }
    [ObservableProperty] bool isLive;
    public bool IsFile => !IsLive;
    partial void OnIsLiveChanged(bool value)
    {
        if (value) { Stop(); Error = null; } else Live.Stop();
        OnPropertyChanged(nameof(IsFile));
        OnPropertyChanged(nameof(ShowsTake));
        Raise();
        main.TunerModeChanged();
    }
    [RelayCommand] void ShowLive() { if (CanUse) IsLive = true; }
    [RelayCommand] void ShowFile() => IsLive = false;

    // ---------- what's on screen ----------

    public string Title => ShowsTake ? Name : "Tune a vocal";
    public bool ShowsTake => HasTake && !IsLive;
    public bool HasTake => Take is not null;
    public bool NoTake => !HasTake;
    public bool IsBusy => Busy is not null;
    public bool CanUse => !IsBusy;
    public bool CanWork => HasTake && CanUse;
    public bool HasError => Error is not null;
    public string Facts => Take is not { } t ? "" : string.Join(" · ", new[]
        { BoothColors.Time(t.Audio.Seconds), t.Key is { } k ? $"sounds like {k.LongName}" : "no clear key", $"{Picture?.Notes.Count ?? 0} notes" });
    /// "On average your held notes sit 24 cents off. A semitone is 100."
    public string InTune => Off is not { } off ? "" : off < 8 ? $"Your held notes are already very close: {off:0} cents off on average. A semitone is 100."
        : $"Your held notes are {off:0} cents off on average. A semitone is 100.";
    double? Off => Take is null || Picture is not { } p ? null : VoiceTuner.CentsOff(p.Notes);
    /// More than a voice in the file: tuning would grab the wrong notes.
    public bool NotAlone => Take is { Clear: < VocalTake.ClearEnough };
    public bool HasSaved => Saved is not null;
    public string SavedText => Saved is { } f ? $"Saved {Path.GetFileName(f)}" : "";
    public string PlayLabel => Playing ? "Stop" : "Listen";
    public bool WithTuning => !Plain;
    public double Seconds => Take?.Audio.Seconds ?? 0;
    public string TimeText => $"{BoothColors.Time(Position)} / {BoothColors.Time(Seconds)}";
    public double ViewMax => Math.Max(0, Seconds - ViewSpan);
    public bool CanBuild => CanWork && main.EngineReady;
    public string BuildHint => main.EngineReady ? "Starts a new song with the tuned vocal in it." : $"The studio isn't ready: {main.EngineStatus}.";

    void Raise()
    {
        foreach (var n in new[]
                 {
                     nameof(Title), nameof(HasTake), nameof(ShowsTake), nameof(NoTake), nameof(IsBusy), nameof(CanUse), nameof(CanWork), nameof(Facts), nameof(InTune), nameof(NotAlone),
                     nameof(Seconds), nameof(TimeText), nameof(ViewMax), nameof(CanBuild), nameof(BuildHint),
                 })
            OnPropertyChanged(n);
    }

    partial void OnBusyChanged(string? value) => Raise();
    partial void OnErrorChanged(string? value) => OnPropertyChanged(nameof(HasError));
    partial void OnPlainChanged(bool value) => OnPropertyChanged(nameof(WithTuning));
    partial void OnPlayingChanged(bool value) => OnPropertyChanged(nameof(PlayLabel));
    partial void OnPositionChanged(double value) => OnPropertyChanged(nameof(TimeText));
    partial void OnSavedChanged(string? value) { OnPropertyChanged(nameof(HasSaved)); OnPropertyChanged(nameof(SavedText)); if (value is not null) main.Activity.Saved(value, "Tuned vocal"); }
    partial void OnViewSpanChanged(double value) { OnPropertyChanged(nameof(ViewMax)); ViewFrom = Math.Clamp(ViewFrom, 0, ViewMax); }
    partial void OnSelectedChanged(int? value) => RaiseNote();

    // ---------- opening and leaving ----------

    public void Open() { Stop(); Error = null; }

    public void Stop()
    {
        work?.Cancel();
        rest.Stop();
        Keep();
        if (Playing) main.Audio.StopPlayback();
        StoppedPlaying();
    }

    /// Changes are kept as they're made, so the same recording can be dropped in again another day.
    void Keep()
    {
        if (Take is not { } t || !unkept) return;
        try { main.Producer.KeepTuning(Name, t, Settings); unkept = false; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Booth couldn't keep these settings: {e.Message}"; }
    }
    bool unkept;

    [RelayCommand] void Home() { Stop(); Live.Stop(); main.GoHomeCommand.Execute(null); }
    [RelayCommand] void PickVocal() => PickVocalRequested?.Invoke();
    /// The window shows a file picker.
    public event Action? PickVocalRequested;

    /// A file dropped in or picked.
    public async Task UseVocal(string path, string? name = null)
    {
        if (!CanUse) return;
        if (!QuickVocalViewModel.IsAudio(path)) { Error = "Booth can't use that file. Drop in an MP3, WAV or M4A."; return; }
        Stop();
        var tmp = Path.Combine(Path.GetTempPath(), "booth-tune-" + Guid.NewGuid().ToString("N"));
        var called = name ?? Path.GetFileNameWithoutExtension(path);
        VocalTake? heard = null;
        TuneSettings? before = null;
        var ok = await Work("Listening to your vocal", ct => Task.Run(() =>
        {
            try
            {
                heard = VocalTake.Listen(WavFile.Read(AudioIO.ToWav(path, tmp)), ct);
                before = main.Producer.KeptTuning(called, heard);
            }
            finally { if (Directory.Exists(tmp)) Directory.Delete(tmp, true); }
        }, ct));
        if (!ok || heard is null) return;
        (Take, Name) = (heard, called);
        (Plain, Position, Saved, Selected, ViewFrom, unkept) = (false, 0, null, null, 0, false);
        ViewSpan = Math.Min(8, heard.Audio.Seconds);
        var key = heard.Key ?? new MusicalKey(0, false);
        // With no clear key, only the nearest note is safe.
        Settings = before ?? TuneLook.All[0].On(new TuneSettings { Key = key, Notes = heard.Key is null ? VoiceScale.All[^1].From(0) : null });
        Draw();
    }

    async Task<bool> Work(string label, Func<CancellationToken, Task> job)
    {
        if (IsBusy) return false;
        Busy = label;
        Error = null;
        var mine = work = new CancellationTokenSource();
        var took = System.Diagnostics.Stopwatch.StartNew();
        try { await job(mine.Token); main.Activity.Finished(label, took.Elapsed); return true; }
        catch (OperationCanceledException) { return false; }
        catch (Exception e) { Error = e.Message; main.Activity.Failed(label, e.Message, took.Elapsed); return false; }
        finally { Busy = null; }
    }

    // ---------- the settings ----------

    void Set(TuneSettings s)
    {
        if (filling || Take is null) return;
        Settings = s;
        Saved = null;
        unkept = true;
        Draw();
        rest.Stop();
        rest.Start();
    }

    /// Fills the screen in from the settings. That isn't the singer moving anything.
    void Draw()
    {
        if (Take is not { } t) return;
        filling = true;
        try
        {
            Picture = new PitchPicture(t.Pitch.From(Settings.A4).Midi, t.TunedPitch(Settings), t.Notes(Settings), Settings.Fixes, Allowed, t.Audio.Seconds);
            foreach (var l in Looks) l.IsSelected = l.Value.Is(Settings);
            foreach (var n in NoteKeys) n.IsOn = Allowed[n.Note];
            foreach (var h in Harmonies) h.IsSelected = h.Value == Settings.Harmony;
            foreach (var f in Finishes) f.IsSelected = f.Value == Settings.Finish;
            foreach (var n in new[]
                     {
                         nameof(Speed), nameof(SpeedText), nameof(Amount), nameof(AmountText), nameof(Vibrato), nameof(VibratoText), nameof(Strict), nameof(Root), nameof(Scale),
                         nameof(A4), nameof(Clean), nameof(HarmonyLevel), nameof(HasHarmony), nameof(HasFixes),
                     })
                OnPropertyChanged(n);
            Raise();
            RaiseNote();
        }
        finally { filling = false; }
    }

    [RelayCommand] void PickLook(LookChoice l) => Set(l.Value.On(Settings));

    /// The slider goes from slow on the left to instant on the right.
    public double Speed { get => TuneSettings.MaxSpeedMs - Settings.SpeedMs; set { if (Moved(value, Speed)) Set(Settings with { SpeedMs = Math.Round(TuneSettings.MaxSpeedMs - value) }); } }
    public string SpeedText => Settings.SpeedMs < 1 ? "Instant" : $"{Settings.SpeedMs:0} ms";
    public double Amount { get => Settings.Amount * 100; set { if (Moved(value, Amount)) Set(Settings with { Amount = value / 100 }); } }
    public string AmountText => $"{Amount:0}%";
    public double Vibrato { get => Settings.Vibrato * 100; set { if (Moved(value, Vibrato)) Set(Settings with { Vibrato = value / 100 }); } }
    public string VibratoText => $"{Vibrato:0}%";
    public bool Strict { get => Settings.Strict; set { if (value != Strict) Set(Settings with { Strict = value }); } }
    public bool Clean { get => Settings.Clean; set { if (value != Clean) Set(Settings with { Clean = value }); } }
    public decimal? A4 { get => (decimal)Settings.A4; set { if (value is { } v && Moved((double)v, Settings.A4)) Set(Settings with { A4 = Math.Clamp((double)v, TuneSettings.MinA4, TuneSettings.MaxA4) }); } }
    public double HarmonyLevel { get => Settings.HarmonyLevel * 100; set { if (Moved(value, HarmonyLevel)) Set(Settings with { HarmonyLevel = value / 100 }); } }
    public bool HasHarmony => Settings.Harmony != HarmonyStyle.None;
    static bool Moved(double a, double b) => Math.Abs(a - b) > 0.05;

    [RelayCommand] void PickHarmony(HarmonyPick h) => Set(Settings with { Harmony = h.Value });
    [RelayCommand] void PickFinish(FinishPick f) => Set(Settings with { Finish = f.Value });

    // ---------- the key ----------

    bool[] Allowed => Settings.Notes is { Count: 12 } n ? [.. n] : VoiceScale.Of(Settings.Key).From(Settings.Key.Root);

    public string Root
    {
        get => MusicalKey.Names[Settings.Key.Root];
        set { if (!filling && value is not null && value != Root) SetScale(Array.IndexOf(MusicalKey.Names, value), VoiceScale.Find(Settings.Key.Root, Allowed) ?? VoiceScale.Of(Settings.Key)); }
    }

    public string Scale
    {
        get => VoiceScale.Find(Settings.Key.Root, Allowed)?.Name ?? OwnNotes;
        set { if (!filling && VoiceScale.All.FirstOrDefault(s => s.Name == value) is { } s && value != Scale) SetScale(Settings.Key.Root, s); }
    }

    void SetScale(int root, VoiceScale s)
    {
        var key = new MusicalKey(root, s.IsMinor);
        Set(Settings with { Key = key, Notes = s == VoiceScale.Of(key) ? null : s.From(root) });
    }

    public void ToggleNote(NoteKey k)
    {
        var notes = Allowed;
        notes[k.Note] = !notes[k.Note];
        if (notes.Any(x => x)) Set(Settings with { Notes = notes });   // the last one stays: a voice has to land somewhere
    }

    // ---------- one note ----------

    SungNote? Note => Picture?.Notes.FirstOrDefault(n => n.From == Selected);
    NoteFix? Fix => Selected is { } s ? Settings.Fixes.GetValueOrDefault(s) : null;
    public bool HasNote => Note is not null;
    public bool NoNote => !HasNote;
    public bool HasFix => Fix is not null;
    public bool HasFixes => Settings.Fixes.Count > 0;
    public string NoteText => Note is not { } n ? "" : Fix switch
    {
        { AsSung: true } => $"{SungName(n)}, left as you sang it",
        { Note: { } to } => $"{SungName(n)}, moved to {SungNotes.NoteName(to)} by you",
        _ => $"{SungName(n)}, going to {SungNotes.NoteName(n.Target)}",
    };
    /// "C#4 +18 cents": the note it's nearest to, and how far from it.
    static string SungName(SungNote n)
    {
        var near = (int)Math.Round(n.Centre);
        var cents = (int)Math.Round(100 * (n.Centre - near));
        return $"You sang {SungNotes.NoteName(near)}{(cents == 0 ? "" : $" {(cents > 0 ? "+" : "−")}{Math.Abs(cents)} cents")}";
    }

    void RaiseNote() { foreach (var n in new[] { nameof(HasNote), nameof(NoNote), nameof(HasFix), nameof(NoteText) }) OnPropertyChanged(n); }

    void SetFix(int note, NoteFix? fix)
    {
        var fixes = Settings.Fixes.ToDictionary(f => f.Key, f => f.Value);
        if (fix is null) fixes.Remove(note); else fixes[note] = fix;
        Set(Settings with { Fixes = fixes });
    }

    [RelayCommand] void SelectNote(SungNote n) => Selected = n.From;
    [RelayCommand] void MoveNote(NoteMove m) { Selected = m.Note.From; SetFix(m.Note.From, new NoteFix(m.To)); }
    [RelayCommand] void NoteUp() { if (Note is { } n) SetFix(n.From, new NoteFix(n.Target + 1)); }
    [RelayCommand] void NoteDown() { if (Note is { } n) SetFix(n.From, new NoteFix(n.Target - 1)); }
    [RelayCommand] void NoteAsSung() { if (Note is { } n) SetFix(n.From, new NoteFix(AsSung: true)); }
    [RelayCommand] void NoteReset() { if (Note is { } n) SetFix(n.From, null); }
    [RelayCommand] void ResetNotes() => Set(Settings with { Fixes = new Dictionary<int, NoteFix>() });
    [RelayCommand] void ZoomIn() => Zoom(0.5);
    [RelayCommand] void ZoomOut() => Zoom(2);

    void Zoom(double by)
    {
        var middle = ViewFrom + ViewSpan / 2;
        ViewSpan = Math.Clamp(ViewSpan * by, 1, Math.Max(1, Math.Min(60, Seconds)));
        ViewFrom = Math.Clamp(middle - ViewSpan / 2, 0, ViewMax);
    }

    // ---------- listening ----------

    [RelayCommand]
    async Task Play()
    {
        if (Playing) { Stop(); return; }
        await Listen(Position >= Seconds - 0.2 ? 0 : Position);
    }

    [RelayCommand] Task HearTuned() => Compare(false);
    [RelayCommand] Task HearSung() => Compare(true);

    /// Switches between tuned and as sung at the same spot.
    async Task Compare(bool toPlain)
    {
        if (!CanWork) return;
        Plain = toPlain;
        await Listen(null);
    }

    [RelayCommand]
    async Task Seek(double seconds)
    {
        Position = seconds;
        if (Playing) await Listen(seconds);
    }

    /// Plays from a moment, or from where it is by the time the sound is ready.
    async Task Listen(double? from)
    {
        if (Take is not { } t) return;
        var s = Settings;
        var (tuned, sung) = ("", "");
        if (!await Work("Tuning", ct => Task.Run(() => (tuned, sung) = main.Producer.TunePreview(Name, t, s, ct), ct)) || Take != t) return;
        try
        {
            var at = from ?? (Playing ? main.Audio.Heard : Position);
            main.Audio.Play(Plain ? sung : tuned, TimeSpan.FromSeconds(at));
            Playing = main.Audio.Playing;
            if (Playing) clock.Start();
        }
        catch (Exception e) { Error = e.Message; }
        // A slider moved while this was being made.
        if (Playing && !ReferenceEquals(s, Settings)) { rest.Stop(); rest.Start(); }
    }

    /// The sliders rest: keep them, and carry on listening with the new sound.
    async Task Rested()
    {
        if (IsBusy) { rest.Start(); return; }
        Keep();
        if (Playing) await Listen(null);
    }

    void Tick()
    {
        if (!main.Audio.Playing) return;
        Position = Math.Min(Seconds, main.Audio.Heard);
        // The picture turns its page when the playhead leaves it.
        if (Position > ViewFrom + ViewSpan * 0.95 || Position < ViewFrom) ViewFrom = Math.Clamp(Position - ViewSpan * 0.05, 0, ViewMax);
    }

    void StoppedPlaying()
    {
        clock.Stop();
        Playing = false;
        if (Position >= Seconds - 0.3) Position = 0;
    }

    // ---------- saving ----------

    [RelayCommand] Task Save() => SaveAs("Saving your vocal", ".wav", null);
    [RelayCommand] Task SaveMp3() => SaveAs("Saving your MP3", ".mp3", AudioIO.ToMp3);

    async Task<string?> SaveAs(string label, string ext, Action<string, string>? convert)
    {
        if (!CanWork || Take is not { } t) return null;
        Stop();
        var s = Settings;
        string? file = null;
        await Work(label, ct => Task.Run(() => file = main.Producer.SaveTuned(Name, t, s, ext, convert, ct), ct));
        if (file is not null) unkept = false;
        return Saved = file;
    }

    /// The tuned vocal becomes the first take of a new song in the studio.
    [RelayCommand]
    async Task Build()
    {
        if (!CanBuild) return;
        if (await SaveAs("Saving your vocal", ".wav", null) is { } file) main.StartFromTuned(file, Name);
    }

    [RelayCommand]
    void ShowSaved()
    {
        if (Saved is not { } f || !OperatingSystem.IsWindows()) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { Error = $"Your vocal is here: {f}"; }
    }
}
