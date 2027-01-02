using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core.Music;
using Booth.Core.Orchestra;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// Colours and pictures for the players, the same on the stage, in the live waveform and in a short.
public static class OrchestraLook
{
    public static Color ColorOf(Instrument i) => i switch
    {
        Instrument.Strings => BoothColors.Lilac,
        Instrument.Brass => Color.Parse("#E8C27A"),
        Instrument.Percussion => BoothColors.Coral,
        Instrument.Synth => BoothColors.Blue,
        Instrument.LowStrings => Color.Parse("#8E7CE0"),
        Instrument.Horns => Color.Parse("#F0A35E"),
        Instrument.Woodwinds => Color.Parse("#8FE3D0"),
        Instrument.Timpani => Color.Parse("#D98C6A"),
        Instrument.Harp => Color.Parse("#F2DC8E"),
        Instrument.Choir => Color.Parse("#E7DDF7"),
        _ => BoothColors.Mint,
    };

    /// Line drawings on a 24 by 24 grid, drawn with a stroke.
    public static Geometry Icon(Instrument i) => StreamGeometry.Parse(i switch
    {
        Instrument.Strings => "M12,2 V6 M10,6 H14 M9.5,7 C6.5,8 6.5,12 8.5,13 C6,14 6,20 10,21 H14 C18,20 18,14 15.5,13 C17.5,12 17.5,8 14.5,7 Z M12,9 V19 M3,21 L21,5",
        Instrument.Brass => "M2,10 H12 C14,10 16,7 21,5 V19 C16,17 14,14 12,14 H2 Z M6,14 V18 M9,14 V18 M6,18 H9",
        Instrument.Percussion => "M4,9 A8,3 0 1 0 20,9 A8,3 0 1 0 4,9 M4,9 V16 A8,3 0 0 0 20,16 V9 M3,2 L10,8 M21,2 L14,8",
        Instrument.Synth => "M2,12 C4,3 6,3 8,12 S12,21 14,12 S18,3 20,12 L22,12 M2,21 H22",
        Instrument.LowStrings => "M12,1 V5 M10,5 H14 M9,6 C5.5,7 5.5,12 8,13 C5,14.5 5,20 10,21.5 H14 C19,20 19,14.5 16,13 C18.5,12 18.5,7 15,6 Z M12,8 V19 M12,21.5 V23.5",
        Instrument.Horns => "M6,12 A6,6 0 1 0 18,12 A6,6 0 1 0 6,12 M9,12 A3,3 0 1 0 15,12 A3,3 0 1 0 9,12 M17,8 C19,6 21,5 22,3 M17,8 L21,2 M3,20 L7,16",
        Instrument.Woodwinds => "M2,16 L20,6 L21.5,8 L3.5,18 Z M7.5,13.6 L8,14.5 M10.5,12 L11,12.9 M13.5,10.3 L14,11.2 M16.5,8.6 L17,9.5",
        Instrument.Timpani => "M3,10 H21 C21,16 17,20 12,20 C7,20 3,16 3,10 Z M6,19 L4.5,22.5 M18,19 L19.5,22.5 M6,3 L10,8 M18,3 L14,8",
        Instrument.Harp => "M5,2 V22 H9 L20,7 C18,3 11,5 5,2 M8,4 V22 M11,5.2 V19 M14,6.3 V15 M17,6.8 V11",
        Instrument.Choir => "M4,8 A2.5,2.5 0 1 0 9,8 A2.5,2.5 0 1 0 4,8 M15,8 A2.5,2.5 0 1 0 20,8 A2.5,2.5 0 1 0 15,8 M9.5,6 A2.5,2.5 0 1 0 14.5,6 A2.5,2.5 0 1 0 9.5,6 M2,20 C2,14 11,14 11,20 M13,20 C13,14 22,14 22,20 M7.5,17 C7.5,11 16.5,11 16.5,17",
        _ => "M3,5 H21 V19 H3 Z M7.5,5 V19 M12,5 V19 M16.5,5 V19 M6,5 V12 H9 V5 M15,5 V12 H18 V5",
    });

    public static IBrush Brush(Instrument i) => new SolidColorBrush(ColorOf(i));
}

/// A cue button on a player's card, drawn as a baton gesture.
public sealed partial class CueButton(InstrumentTile tile, Cue cue, string tip, string icon) : ObservableObject
{
    public Cue Cue { get; } = cue;
    public string Tip { get; } = tip;
    public Geometry Icon { get; } = StreamGeometry.Parse(icon);
    [ObservableProperty] bool isActive;
    [RelayCommand] void Give() => tile.Give(Cue);

    public static CueButton[] For(InstrumentTile t) =>
    [
        new(t, Cue.Enter, "Enter: bring this player in now", "M4,20 C8,19 12,14 14,6 M11,9 L14,5 L17,9"),
        new(t, Cue.Rest, "Rest: let this player drop out", "M5,4 C8,10 12,14 19,15 M4,20 H20"),
        new(t, Cue.TakeMotif, "Motif: hand the main theme to this player", "M8,18 A3,2.4 0 1 1 8,17.9 M11,17.5 V5 L18,7 V10 L11,8"),
        new(t, Cue.Swell, "Swell: grow louder over four bars", "M3,12 L21,5 M3,12 L21,19"),
        new(t, Cue.Accent, "Accent: a big hit on the next downbeat", "M5,6 L19,12 L5,18 M19,4 V8"),
    ];
}

/// One instrument on the stage: its picture, what its agent is doing, and the person's controls for it.
public sealed partial class InstrumentTile : ObservableObject
{
    readonly OrchestraViewModel owner;

    public InstrumentTile(OrchestraViewModel owner, Instrument instrument)
    {
        this.owner = owner;
        Instrument = instrument;
        Icon = OrchestraLook.Icon(instrument);
        Color = OrchestraLook.Brush(instrument);
        title = instrument.Title();
        job = OrchestraPalette.Hybrid.Short(instrument);
        Cues = CueButton.For(this);
    }

    public Instrument Instrument { get; }
    public Geometry Icon { get; }
    public IBrush Color { get; }
    public IReadOnlyList<CueButton> Cues { get; }
    [ObservableProperty] string title;
    [ObservableProperty] string job;

    public void Show(OrchestraPalette p) { Title = p.Title(Instrument); Job = p.Short(Instrument); }

    [ObservableProperty] string status = "waiting";

    // ---------- what the player is doing, shown by the card itself ----------
    /// Resting: the card dims. Writing: its outline pulses while its AI writes the next phrase. Playing: it glows with each note.
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(CardOpacity), nameof(StateText))] bool isResting = true;
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(StateText))] bool isWriting;
    [ObservableProperty] double ring;          // 0..1, the writing pulse
    [ObservableProperty] bool isLive;          // the band is playing
    public double CardOpacity => IsLive && IsResting ? 0.42 : Muted ? 0.4 : 1;
    public double HaloOpacity => Math.Min(0.75, Glow * 0.75);
    public double CardTint => IsLive && !IsResting ? 0.03 + 0.09 * Glow : 0;
    public string StateText => !IsLive ? "ready" : IsResting ? (IsWriting ? "resting · writing" : "resting") : IsWriting ? "playing · writing next" : "playing";
    partial void OnIsLiveChanged(bool value) { OnPropertyChanged(nameof(CardOpacity)); OnPropertyChanged(nameof(StateText)); OnPropertyChanged(nameof(CardTint)); }
    [ObservableProperty] int meter;            // 0..6
    [ObservableProperty] double glow;          // 0..1, flashes on each note
    [ObservableProperty] bool muted;
    [ObservableProperty] bool soloed;
    [ObservableProperty] bool holdsMotif;
    [ObservableProperty] double dynamic = 1;

    // ---------- cue feedback: heard at once, then confirmed when it lands on the bar ----------
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(HasCueText))] string? cueText;
    [ObservableProperty] bool cueLanded;
    public bool HasCueText => CueText is not null;
    public IBrush CueBrush => CueLanded ? new SolidColorBrush(BoothColors.Mint) : new SolidColorBrush(BoothColors.Lilac);
    partial void OnCueLandedChanged(bool value) => OnPropertyChanged(nameof(CueBrush));
    internal Cue? PendingCue;
    internal int CueBar;
    internal DateTime ClearAt = DateTime.MaxValue;

    internal void Give(Cue cue) => owner.GiveCue(this, cue);

    public double Scale => 1 + 0.14 * Glow;
    public ITransform IconTransform => new ScaleTransform(Scale, Scale);
    public double Opacity => Muted ? 0.4 : 1;
    public string MuteLabel => "M";
    public string SoloLabel => "S";

    partial void OnGlowChanged(double value)
    {
        OnPropertyChanged(nameof(Scale)); OnPropertyChanged(nameof(IconTransform));
        OnPropertyChanged(nameof(HaloOpacity)); OnPropertyChanged(nameof(CardTint));
    }
    partial void OnMutedChanged(bool value) { OnPropertyChanged(nameof(Opacity)); OnPropertyChanged(nameof(CardOpacity)); OnPropertyChanged(nameof(MuteLabel)); owner.SetMuted(Instrument, value); }
    partial void OnSoloedChanged(bool value) => OnPropertyChanged(nameof(SoloLabel));
    partial void OnDynamicChanged(double value) => owner.SetDynamic(Instrument, value);

    [RelayCommand] void ToggleMute() => Muted = !Muted;
    [RelayCommand] void ToggleSolo() => owner.ToggleSolo(this);
}

/// One section of the plan on the section strip.
public sealed partial class SectionItem(OrchestraViewModel owner, int index, PlanSection section) : ObservableObject
{
    public int Index { get; } = index;
    public PlanSection Section { get; } = section;
    public string Name => Section.Name;
    public string Detail => $"{Section.Bars} bars";
    public string EnergyTip => $"Energy {Section.Energy} of 10";
    public double Width => Math.Max(124, Section.Bars * 13);
    public double Bar => 3 + 2.1 * Section.Energy;   // height of the energy bar
    [ObservableProperty] bool isNow;
    /// How far the band is through this section, 0..1: it fills the section as it plays.
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(FillWidth))] double progress;
    [ObservableProperty] bool isPast;
    public double FillWidth => Width * Math.Clamp(Progress, 0, 1);
    [RelayCommand] void Go() => owner.GoToSection(Index);
    [RelayCommand] void EnergyUp() => owner.NudgeSection(Index, +1);
    [RelayCommand] void EnergyDown() => owner.NudgeSection(Index, -1);
}

public sealed partial class StyleChoiceItem(OrchestraStyle style) : ObservableObject
{
    public OrchestraStyle Style { get; } = style;
    public string Title => Style.Title();
    public string Blurb => Style.Blurb();
    [ObservableProperty] bool isSelected;
}

/// Realtime Orchestra: the person decides what to compose, the agents plan and play it, and the person
/// conducts while it plays. Brief → plan → play → save.
public sealed partial class OrchestraViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly OrchestraAudio audio = new();
    readonly DispatcherTimer timer;
    readonly List<PlayedNote> upcoming = [];
    IPhraseWriter? agents;
    ScoreBoard? board;
    Conductor? conductor;
    OrchestraBand? band;
    CancellationTokenSource? cts;
    DateTime energyChangedAt = DateTime.MaxValue;

    public OrchestraViewModel(MainViewModel main)
    {
        this.main = main;
        foreach (var i in InstrumentInfo.Stage) Tiles.Add(new InstrumentTile(this, i));
        PickStyle(StyleChoices[0]);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(33), DispatcherPriority.Render, (_, _) => Tick());
    }

    public ObservableCollection<InstrumentTile> Tiles { get; } = [];
    InstrumentTile TileOf(Instrument i) => Tiles.First(t => t.Instrument == i);
    public ObservableCollection<SectionItem> Sections { get; } = [];
    public List<StyleChoiceItem> StyleChoices { get; } = OrchestraStyleInfo.All.Select(s => new StyleChoiceItem(s)).ToList();
    public List<MusicalKey> Keys { get; } = MusicalKey.All.ToList();
    public List<OrchestraPreset> Presets { get; } = OrchestraPreset.All.ToList();
    int[] motif = [];

    // ---------- the brief ----------

    [ObservableProperty] StyleChoiceItem style = null!;
    [ObservableProperty] MusicalKey key = new(2, true);
    [ObservableProperty] int bpm = OrchestraStyle.EpicHybrid.Bpm();
    [ObservableProperty] int bars = 64;
    [ObservableProperty] string idea = "";

    public string BpmText => $"{Bpm} BPM";
    public string BarsText => $"{Bars} bars · {BoothColors.Time(Bars * 240.0 / Bpm)}";
    partial void OnBpmChanged(int value) { OnPropertyChanged(nameof(BpmText)); OnPropertyChanged(nameof(BarsText)); }
    partial void OnBarsChanged(int value) => OnPropertyChanged(nameof(BarsText));
    partial void OnStyleChanged(StyleChoiceItem value)
    {
        if (value is null) return;
        Bpm = value.Style.Bpm();
        if (Key.Minor != value.Style.Minor()) Key = new MusicalKey(Key.Root, value.Style.Minor());
    }

    [RelayCommand]
    void PickStyle(StyleChoiceItem s)
    {
        foreach (var c in StyleChoices) c.IsSelected = c == s;
        if (Style != s) { motif = []; PresetName = null; }
        Style = s;
    }

    /// A ready-made brief fills in everything; the person can still change any of it before planning.
    [RelayCommand]
    void UsePreset(OrchestraPreset p)
    {
        PickStyle(StyleChoices.First(c => c.Style == p.Style));
        Key = p.Key;
        Bpm = p.Bpm;
        Bars = p.Bars;
        Idea = p.Idea;
        motif = p.Motif;
        PresetName = p.Name;
    }

    [ObservableProperty] string? presetName;

    [RelayCommand] void BpmUp() => Bpm = Math.Min(160, Bpm + 4);
    [RelayCommand] void BpmDown() => Bpm = Math.Max(48, Bpm - 4);
    [RelayCommand] void BarsUp() => Bars = Math.Min(192, Bars + 16);
    [RelayCommand] void BarsDown() => Bars = Math.Max(32, Bars - 16);

    OrchestraBrief Brief() => new()
    {
        Style = Style.Style, Key = Key, Bpm = Bpm, Bars = Bars, Idea = Idea.Trim(), Motif = motif,
    };

    // ---------- where it is ----------

    [ObservableProperty] [NotifyPropertyChangedFor(nameof(IsBrief), nameof(IsPlanned), nameof(IsPlaying), nameof(IsDone), nameof(ShowsStage), nameof(ShowsWave), nameof(Eyebrow), nameof(PlayIcon), nameof(PlayTip))]
    string phase = "brief";
    public bool IsBrief => Phase == "brief";
    public bool IsPlanned => Phase == "planned";
    public bool IsPlaying => Phase == "playing";
    public bool IsDone => Phase == "done";
    public bool ShowsStage => !IsBrief;
    /// The waveform has something to show only once the band has played.
    public bool ShowsWave => IsPlaying || IsDone;
    [ObservableProperty] [NotifyPropertyChangedFor(nameof(PlayIcon), nameof(PlayTip))] bool isPaused;
    public string PlayIcon => IsPlaying && !IsPaused ? "M7,5 H10 V19 H7 Z M14,5 H17 V19 H14 Z" : "M8,5 L19,12 L8,19 Z";
    public string PlayTip => IsPlaying ? (IsPaused ? "Carry on" : "Pause") : IsDone ? "Play it again" : "Play";
    public string Eyebrow => Phase switch
    {
        "brief" => "WHAT SHALL WE COMPOSE?", "planned" => "THE MAESTRO'S PLAN · READY TO PLAY", "playing" => "PLAYING NOW", _ => "THE PERFORMANCE",
    };

    [ObservableProperty] [NotifyPropertyChangedFor(nameof(IsBusy))] string? busy;
    public bool IsBusy => Busy is not null;
    [ObservableProperty] string? error;
    [ObservableProperty] string modelLine = "";
    [ObservableProperty] string barText = "";
    [ObservableProperty] string sectionText = "";
    [ObservableProperty] string motifText = "";
    [ObservableProperty] string agentsText = "";
    [ObservableProperty] string? savedText;
    [ObservableProperty] double energy = 5;
    [ObservableProperty] bool followPlan = true;
    [ObservableProperty] SpectrumTap? tap;

    public ScorePlan? Plan { get; private set; }

    partial void OnEnergyChanged(double value) { if (!FollowPlan) energyChangedAt = DateTime.UtcNow; }
    partial void OnFollowPlanChanged(bool value)
    {
        if (board is null) return;
        board.SetEnergy(value ? null : (int)Math.Round(Energy));
        if (band is not null) conductor?.Rewrite(band.NextPlanBar + 1);
    }

    public void Open()
    {
        Stop();
        Phase = "brief";
        Error = null;
        SavedText = null;
    }

    [RelayCommand] void Back() { Stop(); main.LeaveOrchestra(); }
    [RelayCommand] void NewPiece() { Stop(); Phase = "brief"; SavedText = null; }

    /// The Maestro plans the piece: with the local model when one is picked, by rule otherwise.
    [RelayCommand]
    async Task PlanPiece()
    {
        if (IsBusy) return;
        Error = null;
        var brief = Brief();
        cts?.Cancel();
        cts = new CancellationTokenSource();
        var ct = cts.Token;
        Busy = "The Maestro is reading your brief";
        try
        {
            agents = null;
            try
            {
                if (await main.OrchestraModelAsync(LocalOrchestraAgents.Slots(brief.Band.Length), s => Dispatcher.UIThread.Post(() => Busy = s), ct) is { } m)
                {
                    agents = new LocalOrchestraAgents(m.Endpoint, m.Model);
                    ModelLine = $"🔒 Every part is written live by {m.Name}, on this PC only.";
                }
                else ModelLine = "No AI model is picked, so each player uses its own built-in parts. Pick a model on this computer under Settings › Ask Booth to hear the AI agents.";
            }
            catch (Exception e) when (e is InvalidOperationException or HttpRequestException)
            {
                ModelLine = $"The local AI didn't start ({e.Message}), so each player uses its own built-in parts.";
            }
            Busy = agents is null ? "Planning the piece" : "The Maestro is planning the piece";
            ScorePlan plan = RulePlanner.Plan(brief);
            if (agents is LocalOrchestraAgents la)
            {
                var answer = await la.PlanAsync(brief, ct);
                if (answer.Value is { } p) plan = p;
                else ModelLine += " The Maestro's plan came back unreadable, so Booth used its own.";
            }
            ShowPlan(plan);
            Phase = "planned";
        }
        catch (OperationCanceledException) { }
        finally { Busy = null; }
    }

    void ShowPlan(ScorePlan plan)
    {
        Plan = plan;
        foreach (var t in Tiles) t.Show(plan.Brief.Palette);
        Sections.Clear();
        for (var i = 0; i < plan.Sections.Count; i++) Sections.Add(new SectionItem(this, i, plan.Sections[i]));
        MotifText = "Motif: " + string.Join(" ", plan.Motif.Select(d => MusicalKey.Names[(plan.Brief.Key.Root + Booth.Core.Score.Leitmotif.Scale(plan.Brief.Key)[(d - 1) % 7]) % 12]));
        SectionText = $"{plan.Sections.Count} sections · {plan.TotalBars} bars · {plan.Brief.Key.LongName} · {plan.Brief.Bpm} BPM";
    }

    internal void NudgeSection(int index, int by)
    {
        if (Plan is null || IsPlaying) return;
        var s = Plan.Sections[index];
        var sections = Plan.Sections.ToList();
        sections[index] = s with { Energy = Math.Clamp(s.Energy + by, 0, 10) };
        ShowPlan(Plan with { Sections = sections });
    }

    // ---------- playing ----------

    [RelayCommand]
    async Task Play()
    {
        if (Plan is null || IsBusy) return;
        Stop();
        Error = null;
        SavedText = null;
        cts = new CancellationTokenSource();
        var ct = cts.Token;
        try
        {
            board = new ScoreBoard(Plan, 4);
            conductor = new Conductor(board, agents);
            band = new OrchestraBand(board, OrchestraAudio.DeviceRate());
            Tap = band.Tap;
            foreach (var t in Tiles) { t.Muted = false; t.Soloed = false; t.Dynamic = 1; t.Status = "tuning up"; }
            FollowPlan = true;
            Energy = board.EnergyAt(1);
            foreach (var item in Sections) { item.Progress = 0; item.IsPast = false; item.IsNow = false; }
            upcoming.Clear();
            audio.Start(band);
            Phase = "playing";
            timer.Start();
            // The agents write their first phrases during the two-bar count-in.
            await conductor.RehearseAsync(TimeSpan.FromSeconds(OrchestraBand.CountInBars * Plan.Brief.BarSeconds * 0.75), ct);
            _ = conductor.RunAsync(() => band?.NextPlanBar ?? 1, ct);
        }
        catch (OperationCanceledException) { }
        catch (Exception e) when (e is InvalidOperationException or PlatformNotSupportedException or NAudio.MmException or System.Runtime.InteropServices.COMException)
        {
            Stop();
            Phase = "planned";
            Error = $"Booth couldn't play through this PC's speakers: {e.Message}";
        }
    }

    /// The big round button over the stage: play, pause, carry on, play again.
    [RelayCommand]
    async Task TogglePlay()
    {
        if (IsPlaying && band is not null)
        {
            if (IsPaused)
            {
                try { audio.Start(band); IsPaused = false; }
                catch (Exception e) when (e is InvalidOperationException or PlatformNotSupportedException or System.Runtime.InteropServices.COMException)
                { Error = $"Booth couldn't play through this PC's speakers: {e.Message}"; }
            }
            else { audio.Stop(); IsPaused = true; }
            return;
        }
        await Play();
    }

    [RelayCommand]
    public void Stop()
    {
        var wasPlaying = IsPlaying;
        IsPaused = false;
        timer.Stop();
        audio.Stop();
        cts?.Cancel();
        conductor?.Dispose();
        conductor = null;
        if (wasPlaying) Phase = band?.Played.Count > 0 ? "done" : "planned";
        if (IsDone) FillShortSections();
        foreach (var t in Tiles) { t.Glow = 0; t.Meter = 0; t.Ring = 0; t.IsWriting = false; t.IsLive = false; }
    }

    void Tick()
    {
        if (band is null || board is null || conductor is null) return;
        if (band.Finished && band.Seconds > 0 && !band.Played.Any(n => n.Bar >= band.Bar)) { Stop(); return; }

        // Notes flash their instrument when they sound, not when they're planned.
        while (band.Started.TryDequeue(out var n)) upcoming.Add(n);
        var nowStep = band.Bar == 0 ? -1 : (band.Bar - 1) * 16 + band.Beat * 4;
        foreach (var t in Tiles) t.Glow *= 0.82;
        for (var k = upcoming.Count - 1; k >= 0; k--)
        {
            var n = upcoming[k];
            if ((n.Bar - 1) * 16 + n.Step > nowStep) continue;
            var tile = TileOf(n.Instrument);
            tile.Glow = Math.Max(tile.Glow, n.Velocity / 127.0);
            upcoming.RemoveAt(k);
        }
        var pulse = 0.5 + 0.5 * Math.Sin(DateTime.UtcNow.TimeOfDay.TotalSeconds * Math.PI * 1.6);
        var bar = Math.Max(1, band.PlanBar);
        foreach (var t in Tiles)
        {
            t.Meter = (int)Math.Round(6 * band.Level(t.Instrument));
            var st = conductor.Stats(t.Instrument).Status;
            t.Status = st;
            t.HoldsMotif = board.MotifHolder == t.Instrument;
            t.IsLive = band.Bar > 0;
            var now = board.PhraseAt(t.Instrument, bar);
            t.IsResting = t.Muted || now is null || now.Checked.Hits == 0;
            t.IsWriting = st == "writing";
            t.Ring = t.IsWriting ? 0.35 + 0.65 * pulse : 0;
        }

        if (band.Bar == 0) BarText = "Count-in";
        else
        {
            var (s, index, inSection) = board.Plan.At(band.PlanBar);
            BarText = $"Bar {band.PlanBar} of {board.Plan.TotalBars} · {s.Name}, bar {inSection + 1} · energy {board.EnergyAt(band.PlanBar)}";
            foreach (var item in Sections)
            {
                item.IsNow = item.Index == index;
                item.IsPast = item.Index < index;
                item.Progress = item.Index < index ? 1 : item.Index == index ? (inSection + band.Beat / 4.0) / Math.Max(1, s.Bars) : 0;
            }
        }
        if (FollowPlan && band.Bar > 0) Energy = board.EnergyAt(band.PlanBar);
        if (!FollowPlan && (DateTime.UtcNow - energyChangedAt).TotalMilliseconds > 300)
        {
            energyChangedAt = DateTime.MaxValue;
            board.SetEnergy((int)Math.Round(Energy));
            conductor.Rewrite(band.NextPlanBar + 1);
        }
        TickCues();
        SlowLine = conductor.UsesModel && conductor.Slow
            ? $"The AI answers in about {conductor.RecentSeconds:0} s, slower than a phrase lasts ({board.Plan.Brief.BarSeconds * board.PhraseBars:0} s), so only the lead and the motif keep writing and the others repeat their figures. A smaller model, or llama.cpp instead of Ollama, keeps everyone writing."
            : null;
        var stats = board.Band.Select(conductor.Stats).ToList();
        AgentsText = conductor.UsesModel
            ? $"AI phrases {stats.Sum(s => s.Written)} · repeats {stats.Sum(s => s.Repeats)} · covered by reflex {stats.Sum(s => s.Fallbacks)} · mean answer {stats.Where(s => s.Calls > 0).Select(s => s.MeanSeconds).DefaultIfEmpty(0).Average():0.0} s"
            : $"Built-in parts · {stats.Sum(s => s.Fallbacks)} phrases";
    }

    // ---------- the person's controls ----------

    internal void SetMuted(Instrument i, bool on) => board?.SetMuted(i, on);
    internal void SetDynamic(Instrument i, double v) => board?.SetDynamic(i, v);

    internal void ToggleSolo(InstrumentTile tile)
    {
        var on = !tile.Soloed;
        foreach (var t in Tiles) t.Soloed = on && t == tile;
        board?.SetSolo(on ? tile.Instrument : null);
    }

    internal void GiveCue(InstrumentTile tile, Cue cue)
    {
        if (board is null || band is null || !IsPlaying) { tile.CueText = "Cues work while the band plays"; tile.CueLanded = false; tile.ClearAt = DateTime.UtcNow.AddSeconds(3); return; }
        var i = tile.Instrument;
        var now = Math.Max(1, band.PlanBar);
        board.Give(i, cue, now);
        var lands = band.NextPlanBar;
        // Enter and the motif take over the phrase the player is in: the reflex plays at once, the agent writes what follows.
        if (cue is Cue.Enter or Cue.TakeMotif) conductor?.Rewrite(Math.Max(1, lands - (lands - 1) % board.PhraseBars), i);
        else if (cue is Cue.Rest) conductor?.Rewrite(lands + 1, i);
        if (cue == Cue.Enter) tile.Muted = false;
        if (cue != Cue.Rest && board.RoleOverride(i) == PartRole.Rest) board.ClearRole(i);
        foreach (var c in tile.Cues) c.IsActive = c.Cue == cue;
        tile.PendingCue = cue;
        tile.CueBar = lands;
        tile.CueLanded = false;
        tile.ClearAt = DateTime.MaxValue;
        tile.CueText = $"{Name(cue)} from bar {lands}";
        CueLine = $"Heard: {tile.Title.ToLowerInvariant()}, {Name(cue).ToLowerInvariant()} from bar {lands}.";
    }

    static string Name(Cue c) => c switch
    {
        Cue.Enter => "Enter", Cue.Rest => "Rest", Cue.TakeMotif => "Take the motif", Cue.Swell => "Swell", _ => "Accent",
    };

    static string Landed(Cue c) => c switch
    {
        Cue.Enter => "In ✓", Cue.Rest => "Resting ✓", Cue.TakeMotif => "Has the motif ✓", Cue.Swell => "Swelling ✓", _ => "Hit ✓",
    };

    [ObservableProperty] string? cueLine;
    [ObservableProperty] string? slowLine;

    /// Confirms each cue on the bar it lands on, then clears it a few seconds later.
    void TickCues()
    {
        if (band is null) return;
        foreach (var t in Tiles)
        {
            if (t.PendingCue is { } cue && !t.CueLanded && band.PlanBar >= t.CueBar)
            {
                t.CueLanded = true;
                t.CueText = Landed(cue);
                t.Glow = 1;
                // A rest stays shown while the player rests; the others clear after a moment.
                t.ClearAt = cue == Cue.Rest ? DateTime.MaxValue : DateTime.UtcNow.AddSeconds(cue == Cue.Swell ? 8 : 3);
                CueLine = $"{t.Title}: {Landed(cue).TrimEnd(' ', '✓').ToLowerInvariant()}, from bar {t.CueBar}.";
            }
            if (DateTime.UtcNow >= t.ClearAt)
            {
                t.CueText = null;
                t.PendingCue = null;
                t.ClearAt = DateTime.MaxValue;
                foreach (var c in t.Cues) c.IsActive = false;
            }
        }
    }

    internal void GoToSection(int index)
    {
        if (band is null || board is null || !IsPlaying) return;
        band.JumpTo(board.Plan.StartBar(index));
    }

    [RelayCommand] void NextSection() { if (band is not null && board is not null) GoToSection(Math.Min(board.Plan.Sections.Count - 1, board.Plan.At(Math.Max(1, band.PlanBar)).Index + 1)); }

    [RelayCommand]
    void Climax()
    {
        if (board is null) return;
        var peak = board.Plan.Sections.Select((s, i) => (s.Energy, i)).Max().i;
        GoToSection(peak);
    }

    [RelayCommand]
    void Hit()
    {
        if (board is null || band is null) return;
        foreach (var i in board.Band) board.Give(i, Cue.Accent, Math.Max(1, band.PlanBar));
    }

    // ---------- saving ----------

    /// What has been played so far: the whole piece when it's done, the part up to now while it plays.
    List<PlayedNote> Performance() => band?.Played ?? [];

    public bool CanSave => IsPlaying || IsDone;
    [ObservableProperty] string? lastSaved;
    [ObservableProperty] bool saving;
    [RelayCommand] void OpenSaved() => Files.Open(LastSaved);
    [RelayCommand] void ShowSaved() => Files.Reveal(LastSaved);
    [RelayCommand] Task SeeExports() => main.OpenExportsCommand.ExecuteAsync(null);
    partial void OnPhaseChanged(string value) => OnPropertyChanged(nameof(CanSave));

    [RelayCommand] Task SaveWav() => SaveAs("wav");
    [RelayCommand] Task SaveMp3() => SaveAs("mp3");
    [RelayCommand] Task SaveMidi() => SaveAs("mid");

    async Task SaveAs(string kind)
    {
        if (Plan is null || IsBusy) return;
        var notes = Performance();
        if (notes.Count == 0) { Error = "Nothing has played yet, so there's nothing to save."; return; }
        var name = $"Orchestra {Plan.Brief.Style.Title()} {DateTime.Now:yyyy-MM-dd HHmm}";
        var folder = main.OrchestraFolder;
        var brief = Plan.Brief;
        var partial = IsPlaying ? " (what has played so far)" : "";
        Busy = kind switch { "mp3" => "Making the MP3", "mid" => "Saving the MIDI", _ => "Saving the WAV" } + partial;
        Saving = true;
        Error = null;
        try
        {
            var file = Path.Combine(folder, name + "." + kind);
            await Task.Run(() =>
            {
                Directory.CreateDirectory(folder);
                switch (kind)
                {
                    case "mid":
                        OrchestraExport.SaveMidi(file, name, notes, brief);
                        break;
                    case "mp3":
                    {
                        var tmp = Path.Combine(Path.GetTempPath(), $"booth-orchestra-{Guid.NewGuid():N}.wav");
                        try
                        {
                            OrchestraExport.SaveWav(tmp, notes, brief.Bpm, 48000, brief.Palette, bits: 16);
                            AudioIO.ToMp3(tmp, file);
                        }
                        finally { try { File.Delete(tmp); } catch (IOException) { } }
                        break;
                    }
                    default:
                        OrchestraExport.SaveWav(file, notes, brief.Bpm, palette: brief.Palette);
                        break;
                }
            });
            SavedText = $"Saved {Path.GetFileName(file)}{partial}."
                + (kind == "mid" ? " Open it in FL Studio to play it with your own instruments." : "");
            LastSaved = file;
            main.Activity.Saved(file, kind switch { "mid" => "MIDI", "mp3" => "MP3", _ => "WAV" });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException or PlatformNotSupportedException)
        {
            Error = $"Booth couldn't save the {kind.ToUpperInvariant()}: {e.Message}";
        }
        finally { Busy = null; Saving = false; }
    }

    // ---------- a short for social media ----------

    /// The sections that were played, for the short's picker.
    public ObservableCollection<SectionChoice> ShortSections { get; } = [];
    [ObservableProperty] SectionChoice? shortSection;
    [ObservableProperty] double shortProgress;
    [ObservableProperty] bool makingShort;

    void FillShortSections()
    {
        ShortSections.Clear();
        if (band is null || Plan is null) return;
        var map = band.BarMap;
        var played = map.Values.ToHashSet();
        for (var k = 0; k < Plan.Sections.Count; k++)
        {
            var start = Plan.StartBar(k);
            if (!Enumerable.Range(start, Plan.Sections[k].Bars).Any(played.Contains)) continue;
            var secs = Math.Min(60, Plan.Sections[k].Bars * Plan.Brief.BarSeconds);
            ShortSections.Add(new SectionChoice(k, $"{Plan.Sections[k].Name} · {BoothColors.Time(secs)}", Plan.Sections[k].Energy));
        }
        // The loudest section makes the best short.
        ShortSection = ShortSections.OrderByDescending(c => c.Energy).FirstOrDefault();
    }

    [RelayCommand] Task MakeShort() => MakeShortAs(video: true);
    [RelayCommand] Task MakeShortAudio() => MakeShortAs(video: false);

    async Task MakeShortAs(bool video)
    {
        if (band is null || Plan is null || ShortSection is not { } pick || IsBusy) return;
        var plan = Plan;
        var notes = OrchestraExport.Section(band.Played, band.BarMap, plan, pick.Index);
        if (notes.Count == 0) { Error = "That section wasn't played, so it can't go into a short."; return; }
        var section = plan.Sections[pick.Index];
        var name = $"Orchestra short {section.Name} {DateTime.Now:yyyy-MM-dd HHmm}";
        var folder = main.OrchestraFolder;
        Error = null;
        Busy = "Rendering the section";
        MakingShort = true;
        ShortProgress = 0;
        cts?.Cancel();
        cts = new CancellationTokenSource();
        var ct = cts.Token;
        try
        {
            var render = await Task.Run(() =>
            {
                var r = OrchestraBand.RenderOfflineDetailed(notes, plan.Brief.Bpm, 48000, 2, plan.Brief.Palette, ShortVideo.Fps);
                r.Fade(0.3, 1.5);
                return r;
            }, ct);
            Directory.CreateDirectory(folder);
            var mp3 = Path.Combine(folder, name + ".mp3");
            if (video)
            {
                Busy = "Drawing the video";
                var mp4 = Path.Combine(folder, name + ".mp4");
                var card = new ShortVideo.Card(plan.Brief.Style.Title(), $"{section.Name} · {plan.Brief.Key.LongName} · {plan.Brief.Bpm} BPM",
                    InstrumentInfo.All.Where(i => notes.Any(n => n.Instrument == i)).Take(9)
                        .Select(i => (plan.Brief.Palette.Title(i), OrchestraLook.ColorOf(i))).ToList());
                try
                {
                    await ShortVideo.WriteAsync(mp4, render, card, new Progress<double>(p => ShortProgress = p), ct);
                    SavedText = $"Made {Path.GetFileName(mp4)}: a {BoothColors.Time(render.Seconds)} vertical video ready for Reels, Shorts or TikTok.";
                    LastSaved = mp4;
                    main.Activity.Saved(mp4, "Video short");
                    return;
                }
                catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or PlatformNotSupportedException or ArgumentException or NotSupportedException)
                {
                    try { File.Delete(mp4); } catch (IOException) { }
                    Error = $"This PC couldn't write the video ({e.Message}), so Booth made the short as an MP3 instead.";
                }
            }
            Busy = "Making the MP3";
            await Task.Run(() =>
            {
                var tmp = Path.Combine(Path.GetTempPath(), $"booth-short-{Guid.NewGuid():N}.wav");
                try
                {
                    OrchestraExport.SaveWav(tmp, render, 16);
                    AudioIO.ToMp3(tmp, mp3);
                }
                finally { try { File.Delete(tmp); } catch (IOException) { } }
            }, ct);
            SavedText = $"Made {Path.GetFileName(mp3)}, {BoothColors.Time(render.Seconds)} long.";
            LastSaved = mp3;
            main.Activity.Saved(mp3, "Audio short");
        }
        catch (OperationCanceledException) { }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException or PlatformNotSupportedException)
        {
            Error = $"Booth couldn't make the short: {e.Message}";
        }
        finally { Busy = null; MakingShort = false; }
    }
}

/// A played section someone can turn into a short.
public sealed record SectionChoice(int Index, string Label, int Energy)
{
    public override string ToString() => Label;
}

