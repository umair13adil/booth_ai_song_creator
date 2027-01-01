using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Threading;
using Booth.Core.Music;
using Booth.Core.Orchestra;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// Colours and pictures for the five instruments, the same on the stage and in the spectrogram.
public static class OrchestraLook
{
    public static Color ColorOf(Instrument i) => i switch
    {
        Instrument.Strings => BoothColors.Lilac,
        Instrument.Brass => Color.Parse("#E8C27A"),
        Instrument.Percussion => BoothColors.Coral,
        Instrument.Synth => BoothColors.Blue,
        _ => BoothColors.Mint,
    };

    /// Line drawings on a 24 by 24 grid, drawn with a stroke.
    public static Geometry Icon(Instrument i) => StreamGeometry.Parse(i switch
    {
        Instrument.Strings => "M12,2 V6 M10,6 H14 M9.5,7 C6.5,8 6.5,12 8.5,13 C6,14 6,20 10,21 H14 C18,20 18,14 15.5,13 C17.5,12 17.5,8 14.5,7 Z M12,9 V19 M3,21 L21,5",
        Instrument.Brass => "M2,10 H12 C14,10 16,7 21,5 V19 C16,17 14,14 12,14 H2 Z M6,14 V18 M9,14 V18 M6,18 H9",
        Instrument.Percussion => "M4,9 A8,3 0 1 0 20,9 A8,3 0 1 0 4,9 M4,9 V16 A8,3 0 0 0 20,16 V9 M3,2 L10,8 M21,2 L14,8",
        Instrument.Synth => "M2,12 C4,3 6,3 8,12 S12,21 14,12 S18,3 20,12 L22,12 M2,21 H22",
        _ => "M3,5 H21 V19 H3 Z M7.5,5 V19 M12,5 V19 M16.5,5 V19 M6,5 V12 H9 V5 M15,5 V12 H18 V5",
    });

    public static IBrush Brush(Instrument i) => new SolidColorBrush(ColorOf(i));
}

/// One instrument on the stage: its picture, what its agent is doing, and the person's controls for it.
public sealed partial class InstrumentTile(OrchestraViewModel owner, Instrument instrument) : ObservableObject
{
    public Instrument Instrument { get; } = instrument;
    [ObservableProperty] string title = instrument.Title();
    [ObservableProperty] string job = OrchestraPalette.Hybrid.Short(instrument);
    public Geometry Icon { get; } = OrchestraLook.Icon(instrument);
    public IBrush Color { get; } = OrchestraLook.Brush(instrument);
    public void Show(OrchestraPalette p) { Title = p.Title(Instrument); Job = p.Short(Instrument); }

    [ObservableProperty] string status = "waiting";
    [ObservableProperty] int meter;            // 0..6
    [ObservableProperty] double glow;          // 0..1, flashes on each note
    [ObservableProperty] bool muted;
    [ObservableProperty] bool soloed;
    [ObservableProperty] bool holdsMotif;
    [ObservableProperty] double dynamic = 1;

    public double Scale => 1 + 0.14 * Glow;
    public ITransform IconTransform => new ScaleTransform(Scale, Scale);
    public double Opacity => Muted ? 0.35 : 1;
    public string MuteLabel => Muted ? "Muted" : "Mute";
    public string SoloLabel => Soloed ? "Solo on" : "Solo";

    partial void OnGlowChanged(double value) { OnPropertyChanged(nameof(Scale)); OnPropertyChanged(nameof(IconTransform)); }
    partial void OnMutedChanged(bool value) { OnPropertyChanged(nameof(Opacity)); OnPropertyChanged(nameof(MuteLabel)); owner.SetMuted(Instrument, value); }
    partial void OnSoloedChanged(bool value) => OnPropertyChanged(nameof(SoloLabel));
    partial void OnDynamicChanged(double value) => owner.SetDynamic(Instrument, value);

    [RelayCommand] void ToggleMute() => Muted = !Muted;
    [RelayCommand] void ToggleSolo() => owner.ToggleSolo(this);
    [RelayCommand] void Cue(string cue) => owner.GiveCue(Instrument, Enum.Parse<Cue>(cue));
}

/// One section of the plan on the section strip.
public sealed partial class SectionItem(OrchestraViewModel owner, int index, PlanSection section) : ObservableObject
{
    public int Index { get; } = index;
    public PlanSection Section { get; } = section;
    public string Name => Section.Name;
    public string Detail => $"{Section.Bars} bars · energy {Section.Energy}";
    public double Width => Math.Max(70, Section.Bars * 9);
    public double Bar => 6 + 5.4 * Section.Energy;   // height of the energy bar
    [ObservableProperty] bool isNow;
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

/// Realtime Orchestra (Labs): the person decides what to compose, the agents plan and play it, and the person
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
        foreach (var i in InstrumentInfo.All) Tiles.Add(new InstrumentTile(this, i));
        PickStyle(StyleChoices[0]);
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(33), DispatcherPriority.Render, (_, _) => Tick());
    }

    public ObservableCollection<InstrumentTile> Tiles { get; } = [];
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

    [ObservableProperty] [NotifyPropertyChangedFor(nameof(IsBrief), nameof(IsPlanned), nameof(IsPlaying), nameof(IsDone), nameof(ShowsStage), nameof(Eyebrow))]
    string phase = "brief";
    public bool IsBrief => Phase == "brief";
    public bool IsPlanned => Phase == "planned";
    public bool IsPlaying => Phase == "playing";
    public bool IsDone => Phase == "done";
    public bool ShowsStage => !IsBrief;
    public string Eyebrow => Phase switch
    {
        "brief" => "WHAT SHALL WE COMPOSE?", "planned" => "THE MAESTRO'S PLAN", "playing" => "PLAYING NOW", _ => "THE PERFORMANCE",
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
                if (await main.OrchestraModelAsync(brief.Band.Length + 1, s => Dispatcher.UIThread.Post(() => Busy = s), ct) is { } m)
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

    [RelayCommand]
    public void Stop()
    {
        var wasPlaying = IsPlaying;
        timer.Stop();
        audio.Stop();
        cts?.Cancel();
        conductor?.Dispose();
        conductor = null;
        if (wasPlaying) Phase = band?.Played.Count > 0 ? "done" : "planned";
        foreach (var t in Tiles) { t.Glow = 0; t.Meter = 0; }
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
            var tile = Tiles[(int)n.Instrument];
            tile.Glow = Math.Max(tile.Glow, n.Velocity / 127.0);
            upcoming.RemoveAt(k);
        }
        foreach (var t in Tiles)
        {
            t.Meter = (int)Math.Round(6 * band.Level(t.Instrument));
            t.Status = conductor.Stats(t.Instrument).Status;
            t.HoldsMotif = board.MotifHolder == t.Instrument;
        }

        if (band.Bar == 0) BarText = "Count-in";
        else
        {
            var (s, index, inSection) = board.Plan.At(band.PlanBar);
            BarText = $"Bar {band.PlanBar} of {board.Plan.TotalBars} · {s.Name}, bar {inSection + 1} · energy {board.EnergyAt(band.PlanBar)}";
            foreach (var item in Sections) item.IsNow = item.Index == index;
        }
        if (FollowPlan && band.Bar > 0) Energy = board.EnergyAt(band.PlanBar);
        if (!FollowPlan && (DateTime.UtcNow - energyChangedAt).TotalMilliseconds > 300)
        {
            energyChangedAt = DateTime.MaxValue;
            board.SetEnergy((int)Math.Round(Energy));
            conductor.Rewrite(band.NextPlanBar + 1);
        }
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

    internal void GiveCue(Instrument i, Cue cue)
    {
        if (board is null || band is null) return;
        board.Give(i, cue, Math.Max(1, band.PlanBar));
        // A new role changes what the agent should write next, so the phrases after this one are written again.
        if (cue is Cue.Enter or Cue.Rest or Cue.TakeMotif) conductor?.Rewrite(band.NextPlanBar + 1, i);
        if (cue is Cue.Enter or Cue.Rest)
            foreach (var t in Tiles) if (t.Instrument == i && cue == Cue.Enter) t.Muted = false;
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

    [RelayCommand]
    async Task Save()
    {
        if (band is null || Plan is null || IsBusy) return;
        var notes = band.Played;
        if (notes.Count == 0) return;
        var name = $"Orchestra {DateTime.Now:yyyy-MM-dd HHmm}";
        var folder = main.OrchestraFolder;
        Busy = "Saving the performance";
        try
        {
            var brief = Plan.Brief;
            await Task.Run(() =>
            {
                OrchestraExport.SaveWav(Path.Combine(folder, name + ".wav"), notes, brief.Bpm, palette: brief.Palette);
                OrchestraExport.SaveMidi(Path.Combine(folder, name + ".mid"), name, notes, brief);
            });
            SavedText = $"Saved {name}.wav and {name}.mid in {folder}. Open the MIDI in FL Studio to play it with your own instruments.";
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Booth couldn't save the performance: {e.Message}"; }
        finally { Busy = null; }
    }
}
