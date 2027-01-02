using System.Collections.ObjectModel;
using System.Diagnostics;
using Avalonia.Threading;
using Booth.Core.Audio;
using Booth.Core.Composer;
using Booth.Core.Model;
using Booth.Core.Music;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace Booth.App;

/// A template card on the composer screen.
public sealed partial class TemplateCard(ComposerTemplate t) : ObservableObject
{
    public ComposerTemplate Template { get; } = t;
    public string Title => Template.Title;
    public string About => Template.About;
    public string Facts => $"{Template.Genre.Title()} · {Template.Key.Name} · {Template.Bpm} BPM";
    public string Mood => Template.Mood;
    [ObservableProperty] bool isSelected;
}

public sealed class TemplateGroup(string title, IEnumerable<TemplateCard> cards)
{
    public string Title { get; } = title;
    public IReadOnlyList<TemplateCard> Cards { get; } = cards.ToList();
}

/// One section of the song in the composer's list, with its own Listen button.
public sealed partial class ComposerSection(Section s, string chords, string start) : ObservableObject
{
    public Section Section { get; } = s;
    public string Name => Section.Name;
    public string Bars => Section.Bars == 1 ? "1 bar" : $"{Section.Bars} bars";
    public string Start { get; } = start;
    public string Chords { get; } = chords;
    [ObservableProperty] bool isPlaying;
}

/// One part's level and mute on the composer's mixer.
public sealed partial class ComposerFader(ComposerViewModel owner, ComposerPart part) : ObservableObject
{
    public ComposerPart Part { get; } = part;
    public string Title => Part.Title();
    [ObservableProperty] double level;
    [ObservableProperty] bool on = true;
    [ObservableProperty] bool isAvailable = true;
    internal bool Filling;
    partial void OnLevelChanged(double value) { if (!Filling) owner.SetLevel(Part, value); }
    partial void OnOnChanged(bool value) { if (!Filling) owner.SetOn(Part, value); }
}

public sealed class FormChoice(ComposerForm f) : Choice<string>(f.Id, f.Title)
{
    public string About { get; } = f.About;
}

public sealed class ComposerKey(MusicalKey v, string t) : Choice<MusicalKey>(v, t);
public sealed class KitChoice(DrumKit v, string t) : Choice<DrumKit>(v, t);
public sealed class VoiceChoice((int Low, int High) v, string t) : Choice<(int Low, int High)>(v, t);
public sealed class DraftChoice(Composition c) : Choice<Guid>(c.Id, c.Title.Length > 0 ? c.Title : c.TemplateTitle.Length > 0 ? c.TemplateTitle : "Untitled")
{
    public Composition Composition { get; } = c;
}

/// Compose first: a singer with no DAW skills builds a whole song before they sing, one plain step at a time.
/// Every change is heard at once on Booth's own band, with no music program, and the song then goes three ways:
/// sing on it now (Quick Vocal), take it to the studio (FL Studio or Ardour, the band already built), or a producer pack.
public sealed partial class ComposerViewModel : ObservableObject
{
    readonly MainViewModel main;
    readonly DispatcherTimer clock, settle;
    Composition c = Composition.From(ComposerTemplates.All[0]);
    CancellationTokenSource? rendering;
    bool filling;
    /// Where the file that is playing starts in the song, and the bars it covers.
    double playingFrom;
    int playingBars, playingStartBar = 1;
    string? playingFile;
    bool playingSection;

    AudioIO Audio => main.Audio;

    public ObservableCollection<TemplateGroup> Templates { get; } = [];
    public ObservableCollection<GenreChoice> StyleChoices { get; } = [];
    public ObservableCollection<FormChoice> Forms { get; } = [];
    public ObservableCollection<ComposerSection> Sections { get; } = [];
    public ObservableCollection<ComposerKey> Keys { get; } = [];
    public ObservableCollection<StyleChoice> Grooves { get; } = [];
    public ObservableCollection<KitChoice> Kits { get; } = [];
    public ObservableCollection<TextChoice> ChordChoices { get; } = [];
    public ObservableCollection<VoiceChoice> Voices { get; } =
    [
        new((45, 62), "Low voice"), new((55, 72), "Middle voice"), new((60, 77), "High voice"),
    ];
    public ObservableCollection<ComposerFader> Faders { get; } = [];
    public ObservableCollection<TextChoice> Masters { get; } = [];
    public ObservableCollection<DraftChoice> Drafts { get; } = [];

    [ObservableProperty] string? busy;
    /// Booth is getting what the singer asked to hear ready. Everything stays usable meanwhile.
    [ObservableProperty] string? preparing;
    [ObservableProperty] bool playing;
    [ObservableProperty] double position;
    [ObservableProperty] string? exported;
    [ObservableProperty] string songTitle = "";
    [ObservableProperty] double targetSeconds = 180;
    [ObservableProperty] double bpm = 100;
    [ObservableProperty] ComposerKey? key;
    [ObservableProperty] bool lift;
    [ObservableProperty] bool strings;
    [ObservableProperty] bool stringsThroughout;
    [ObservableProperty] bool heldKeys;
    [ObservableProperty] bool introBuild;
    [ObservableProperty] bool dropBeforeChorus;
    [ObservableProperty] bool holdEnding;
    [ObservableProperty] bool guideTune;
    [ObservableProperty] double fills;
    /// Play the song without the guide tune, as the producer's instrumental.
    [ObservableProperty] bool withTune = true;

    public ComposerViewModel(MainViewModel main)
    {
        this.main = main;
        foreach (var (family, templates) in ComposerTemplates.Families)
            Templates.Add(new TemplateGroup(family.Title(), templates.Select(t => new TemplateCard(t))));
        foreach (var (_, genres) in Styles.Families)
            foreach (var g in genres) StyleChoices.Add(new GenreChoice(g, g.Title()));
        foreach (var f in ComposerForms.All) Forms.Add(new FormChoice(f));
        foreach (var k in MusicalKey.All.OrderBy(k => k.Minor).ThenBy(k => k.Root)) Keys.Add(new ComposerKey(k, k.LongName));
        for (var i = 0; i < Progressions.VariantCount; i++) ChordChoices.Add(new TextChoice(i.ToString(), $"Chords {(char)('A' + i)}"));
        foreach (var p in ComposerPartInfo.All) Faders.Add(new ComposerFader(this, p));
        foreach (var m in Mastering.Styles) Masters.Add(new TextChoice(m, Mastering.Title(m)));
        clock = new DispatcherTimer(TimeSpan.FromMilliseconds(80), DispatcherPriority.Background, (_, _) => Tick());
        clock.Stop();
        // A change while the song plays is heard once the singer stops moving things.
        settle = new DispatcherTimer(TimeSpan.FromMilliseconds(450), DispatcherPriority.Background, (_, _) => { settle!.Stop(); _ = PlayAgain(); });
        settle.Stop();
        Audio.Stopped += () => Dispatcher.UIThread.Post(OnPlaybackEnded);
        main.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MainViewModel.EngineReady)) OnPropertyChanged(nameof(CanStudio)); };
    }

    // ---------- what's on screen ----------

    public Composition Composition => c;
    public string Title => c.Title.Length > 0 ? c.Title : "Compose a song";
    public bool IsBusy => Busy is not null;
    public bool IsPreparing => Preparing is not null && Busy is null;
    partial void OnPreparingChanged(string? value) => OnPropertyChanged(nameof(IsPreparing));
    public bool CanUse => !IsBusy;
    public bool CanStudio => main.EngineReady && CanUse;
    public string StudioHint => main.EngineReady
        ? "The band you composed goes into FL Studio or Ardour with real instruments, ready to record on."
        : "Needs FL Studio or Ardour. Sing on it now works without them.";
    public bool HasDrafts => Drafts.Count > 1;
    public string StyleLine => $"{c.Genre.Title()} · {c.Genre.Recipe().Family.Title()}";
    public string FormAbout => c.Shape.About;
    public string LengthText
    {
        get
        {
            var a = c.ToArrangement();
            return $"{BoothColors.Time(a.TotalBars * a.BarSeconds)} · {a.TotalBars} bars · {a.Sections.Count} sections";
        }
    }
    public string TargetText => $"About {BoothColors.Time(TargetSeconds)}";
    public (double Low, double High) TempoRange => c.Genre.Recipe().Tempo;
    public string TempoText => $"{c.Bpm} BPM · {c.Genre.Title()} usually sits between {TempoRange.Low:0} and {TempoRange.High:0}";
    public string ChordLine
    {
        get
        {
            var a = c.ToArrangement();
            return string.Join("   ", a.Sections.Where(s => s.Kind is SectionKind.Verse or SectionKind.Chorus).DistinctBy(s => s.Kind)
                .Select(s => $"{s.Kind}: {string.Join(" ", a.ChordsFor(s).Select(ch => ch.NameIn(a.Key)))}"));
        }
    }
    public bool StringsOn => Strings;
    public string PlayLabel => Playing && !playingSection ? "Stop" : "Play the whole song";
    public string NowPlaying
    {
        get
        {
            if (!Playing) return "";
            var a = c.ToArrangement();
            var bar = Math.Clamp(playingStartBar + (int)(Math.Max(0, Position) / a.BarSeconds), 1, a.TotalBars);
            var sec = Arranger.SectionAt(bar, a);
            return $"{sec.Name} · bar {bar} · {BoothColors.Time(playingFrom + Position)}";
        }
    }
    public string TuneHint => GuideTune
        ? "A simple tune Booth wrote over your chords, in your range. Hum it, change it, or put your own words to it. It isn't in the beat you sing over."
        : "No guide tune. Turn it on for a melody idea to learn.";

    partial void OnBusyChanged(string? value)
    {
        OnPropertyChanged(nameof(IsBusy));
        OnPropertyChanged(nameof(CanUse));
        OnPropertyChanged(nameof(CanStudio));
        OnPropertyChanged(nameof(IsPreparing));
    }

    partial void OnPlayingChanged(bool value)
    {
        OnPropertyChanged(nameof(PlayLabel));
        OnPropertyChanged(nameof(NowPlaying));
        if (!value) foreach (var s in Sections) s.IsPlaying = false;
    }

    partial void OnPositionChanged(double value) => OnPropertyChanged(nameof(NowPlaying));

    // ---------- opening ----------

    /// Opens the newest unfinished composition, or a new one from the first template.
    public void Open()
    {
        Stop();
        Exported = null;
        RefreshDrafts();
        var last = Drafts.FirstOrDefault()?.Composition;
        Use(last ?? Composition.From(ComposerTemplates.All[0]), save: last is null);
    }

    /// Opens a composition that came back from a song (its composition.json).
    public void Open(Composition existing)
    {
        Stop();
        Exported = null;
        Use(existing);
    }

    void RefreshDrafts()
    {
        Drafts.Clear();
        foreach (var d in Composition.Drafts(Composition.DraftsFolder(main.Settings.LibraryRoot)).Take(12)) Drafts.Add(new DraftChoice(d));
        OnPropertyChanged(nameof(HasDrafts));
    }

    void Use(Composition next, bool save = true)
    {
        c = next;
        if (save) Save();
        RefreshDrafts();
        Fill();
    }

    /// Puts the composition on screen.
    void Fill()
    {
        filling = true;
        try
        {
            SongTitle = c.Title;
            TargetSeconds = c.TargetSeconds;
            Bpm = c.Bpm;
            Key = Keys.FirstOrDefault(k => k.Value == c.Key);
            Lift = c.Lift;
            Strings = c.Strings;
            StringsThroughout = c.StringsThroughout;
            HeldKeys = c.HeldKeys;
            IntroBuild = c.IntroBuild;
            DropBeforeChorus = c.DropBeforeChorus;
            HoldEnding = c.Ending == ComposerEnding.Hold;
            GuideTune = c.GuideTune;
            Fills = c.Fills * 100;
            foreach (var g in Templates.SelectMany(t => t.Cards)) g.IsSelected = g.Template.Id == c.TemplateId;
            foreach (var s in StyleChoices) s.IsSelected = s.Value == c.Genre;
            foreach (var f in Forms) f.IsSelected = f.Value == c.Form;
            foreach (var ch in ChordChoices) ch.IsSelected = ch.Value == c.Chords.ToString();
            foreach (var m in Masters) m.IsSelected = m.Value == c.Master;
            foreach (var v in Voices) v.IsSelected = v.Value.Low == c.LowNote && v.Value.High == c.HighNote;
            foreach (var d in Drafts) d.IsSelected = d.Value == c.Id;
            Grooves.Clear();
            var recipe = c.Genre.Recipe();
            if (c.Groove is not null) Grooves.Add(new StyleChoice(c.Drums, c.Groove.Percussion is { } p ? $"{char.ToUpperInvariant(p[0])}{p[1..]} groove" : "Sheet groove") { IsSelected = true });
            foreach (var d in recipe.Grooves) Grooves.Add(new StyleChoice(d, d.Title()) { IsSelected = c.Groove is null && d == c.Drums });
            Kits.Clear();
            foreach (var k in new[] { recipe.Kit, recipe.OtherKit }.Append(c.Kit).Distinct()) Kits.Add(new KitChoice(k, k.Name()) { IsSelected = k == c.Kit });
            foreach (var f in Faders)
            {
                f.Filling = true;
                f.Level = c.Level(f.Part);
                f.On = !c.Muted.Contains(f.Part);
                f.IsAvailable = f.Part switch { ComposerPart.Strings => c.Strings, ComposerPart.Melody => c.GuideTune, _ => true };
                f.Filling = false;
            }
        }
        finally { filling = false; }
        RefreshSong();
    }

    /// The parts of the screen that follow from the composition: the section list, length, tempo and chords.
    void RefreshSong()
    {
        var a = c.ToArrangement();
        var chords = a.ChordPerBar;
        Sections.Clear();
        foreach (var s in a.Sections)
        {
            var row = string.Join(" ", Enumerable.Range(s.StartBar, s.Bars).Where(b => b - 1 < chords.Length).Take(8).Select(b => chords[b - 1].NameIn(a.Key)));
            Sections.Add(new ComposerSection(s, row + (s.Bars > 8 ? " …" : ""), BoothColors.Time((s.StartBar - 1) * a.BarSeconds)));
        }
        foreach (var n in new[] { nameof(Title), nameof(StyleLine), nameof(FormAbout), nameof(LengthText), nameof(TargetText),
                     nameof(TempoText), nameof(ChordLine), nameof(StringsOn), nameof(TuneHint) })
            OnPropertyChanged(n);
    }

    /// Something changed: save it, show it, and, while the song plays, hear it.
    void Changed(bool refill = false)
    {
        if (filling) return;
        Exported = null;
        if (refill) Fill(); else RefreshSong();
        Save();
        if (Playing) { settle.Stop(); settle.Start(); }
    }

    void Save()
    {
        try { c.Save(Composition.DraftsFolder(main.Settings.LibraryRoot)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { main.Error = $"Booth couldn't save your composition: {e.Message}"; }
    }

    // ---------- 1. a starting point ----------

    [RelayCommand]
    void PickTemplate(TemplateCard card)
    {
        if (!CanUse) return;
        var next = Composition.From(card.Template);
        // A new starting point keeps the singer's name and voice.
        next.Id = c.Id;
        next.Title = c.Title;
        next.LowNote = c.LowNote;
        next.HighNote = c.HighNote;
        next.Created = c.Created;
        c = next;
        Changed(refill: true);
    }

    [RelayCommand]
    void PickStyle(GenreChoice g)
    {
        if (!CanUse || g.Value == c.Genre) return;
        c.UseStyle(g.Value);
        c.TemplateId = "";
        c.TemplateTitle = "";
        Changed(refill: true);
    }

    [RelayCommand]
    void NewComposition()
    {
        if (!CanUse) return;
        Stop();
        var next = Composition.From(ComposerTemplates.All[0]);
        (next.LowNote, next.HighNote) = (c.LowNote, c.HighNote);
        Use(next);
    }

    [RelayCommand]
    void OpenDraft(DraftChoice d)
    {
        if (!CanUse || d.Value == c.Id) return;
        Stop();
        Use(Composition.Load(Path.Combine(Composition.DraftsFolder(main.Settings.LibraryRoot), d.Value.ToString("N") + ".json")) ?? d.Composition, save: false);
    }

    partial void OnSongTitleChanged(string value)
    {
        if (filling) return;
        c.Title = value.Trim();
        OnPropertyChanged(nameof(Title));
        Save();
    }

    // ---------- 2. shape and length ----------

    [RelayCommand] void PickForm(FormChoice f) { if (!CanUse) return; c.Form = f.Value; foreach (var x in Forms) x.IsSelected = x == f; Changed(); }
    partial void OnTargetSecondsChanged(double value) { if (filling) return; c.TargetSeconds = Math.Round(value / 15) * 15; Changed(); }

    // ---------- 3. key, tempo, band ----------

    partial void OnBpmChanged(double value) { if (filling) return; c.Bpm = Math.Clamp((int)Math.Round(value), 50, 180); Changed(); }
    partial void OnKeyChanged(ComposerKey? value) { if (filling || value is null) return; c.Key = value.Value; Changed(); }
    [RelayCommand] void PickGroove(StyleChoice s) { if (!CanUse) return; if (c.Groove is not null && s.IsSelected) return; c.Groove = null; c.Drums = s.Value; Changed(refill: true); }
    [RelayCommand] void PickKit(KitChoice k) { if (!CanUse) return; c.Kit = k.Value; Changed(refill: true); }
    [RelayCommand] void PickChords(TextChoice t) { if (!CanUse) return; c.Chords = int.Parse(t.Value); foreach (var x in ChordChoices) x.IsSelected = x == t; Changed(); }
    partial void OnLiftChanged(bool value) { if (filling) return; c.Lift = value; Changed(); }
    partial void OnStringsChanged(bool value) { if (filling) return; c.Strings = value; Changed(refill: true); }
    partial void OnStringsThroughoutChanged(bool value) { if (filling) return; c.StringsThroughout = value; Changed(); }
    partial void OnHeldKeysChanged(bool value) { if (filling) return; c.HeldKeys = value; Changed(); }
    partial void OnIntroBuildChanged(bool value) { if (filling) return; c.IntroBuild = value; Changed(); }
    partial void OnDropBeforeChorusChanged(bool value) { if (filling) return; c.DropBeforeChorus = value; Changed(); }
    partial void OnHoldEndingChanged(bool value) { if (filling) return; c.Ending = value ? ComposerEnding.Hold : ComposerEnding.Groove; Changed(); }
    partial void OnFillsChanged(double value) { if (filling) return; c.Fills = Math.Clamp(value / 100, 0, 1); Changed(); }

    // ---------- 4. the guide tune ----------

    partial void OnGuideTuneChanged(bool value) { if (filling) return; c.GuideTune = value; Changed(refill: true); }
    [RelayCommand] void AnotherTune() { if (!CanUse) return; c.TuneVariant++; c.GuideTune = true; Changed(refill: true); }
    [RelayCommand] void PickVoice(VoiceChoice v) { if (!CanUse) return; (c.LowNote, c.HighNote) = v.Value; Changed(refill: true); }

    // ---------- 5. mix and polish ----------

    internal void SetLevel(ComposerPart p, double db) { c.Levels[p] = Math.Round(db, 1); Changed(); }
    internal void SetOn(ComposerPart p, bool on) { if (on) c.Muted.Remove(p); else c.Muted.Add(p); Changed(); }
    [RelayCommand] void PickMaster(TextChoice m) { if (!CanUse) return; c.Master = m.Value; foreach (var x in Masters) x.IsSelected = x == m; Changed(); }
    [RelayCommand] void ResetMix() { if (!CanUse) return; c.Levels = ComposerPartInfo.All.ToDictionary(p => p, p => p.DefaultLevel()); c.Muted.Clear(); Changed(refill: true); }
    partial void OnWithTuneChanged(bool value) { if (Playing) { settle.Stop(); settle.Start(); } }

    // ---------- listening ----------

    [RelayCommand(AllowConcurrentExecutions = true)]
    async Task Play()
    {
        if (Playing && !playingSection) { Stop(); return; }
        await PlayBars(1, null, section: false);
    }

    [RelayCommand(AllowConcurrentExecutions = true)]
    async Task PlaySection(ComposerSection s)
    {
        if (Playing && playingSection && s.IsPlaying) { Stop(); return; }
        await PlayBars(s.Section.StartBar, s.Section.EndBar, section: true);
        foreach (var x in Sections) x.IsPlaying = x.Section.StartBar == s.Section.StartBar && Playing;
    }

    /// Plays from `from` (a bar) up to `to`, rendering only that much: a section is ready in a moment.
    async Task PlayBars(int from, int? to, bool section, double skipSeconds = 0)
    {
        rendering?.Cancel();
        var stop = rendering = new CancellationTokenSource();
        var snapshot = c.Copy();
        var tune = WithTune;
        var label = section ? "Playing the section" : from > 1 ? "Playing your change" : "Playing your song";
        string? file = null;
        SketchRender? r = null;
        Preparing = label;
        try
        {
            file = Path.Combine(Path.GetTempPath(), $"booth-compose-{Guid.NewGuid():N}.wav");
            r = await Task.Run(() =>
            {
                var render = Booth.Core.Composer.SketchSynth.Render(snapshot, from, to, master: true, withTune: tune, ct: stop.Token);
                WavFile.Write(file, render.Mix, 16);
                return render;
            }, stop.Token);
        }
        catch (OperationCanceledException) { return; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { main.Error = e.Message; return; }
        finally { if (rendering == stop) Preparing = null; }
        if (stop.IsCancellationRequested || r is null) return;
        Audio.StopPlayback();
        Forget(playingFile);
        playingFile = file;
        playingFrom = r.StartSeconds;
        playingStartBar = from;
        playingSection = section;
        var a = snapshot.ToArrangement();
        playingBars = (to ?? a.TotalBars + 1) - from;
        Audio.Play(file, TimeSpan.FromSeconds(skipSeconds));
        Position = skipSeconds;
        Playing = Audio.Playing;
        if (Playing) clock.Start();
    }

    /// The song changed while it played: carry on from the bar it had got to, with the change in.
    async Task PlayAgain()
    {
        if (!Playing) return;
        var a = c.ToArrangement();
        var heard = Audio.Position.TotalSeconds;
        var bar = Math.Clamp(playingStartBar + (int)(heard / a.BarSeconds), 1, a.TotalBars);
        if (playingSection)
        {
            var sec = Sections.FirstOrDefault(s => s.IsPlaying)?.Section;
            if (sec is not null) { await PlayBars(sec.StartBar, sec.EndBar, section: true); foreach (var x in Sections) x.IsPlaying = x.Section == sec && Playing; }
            return;
        }
        await PlayBars(bar, null, section: false);
    }

    void Tick()
    {
        if (!Audio.Playing) { clock.Stop(); return; }
        Position = Audio.Position.TotalSeconds;
    }

    void OnPlaybackEnded()
    {
        if (Audio.Playing || !Playing) return;
        // Another file may have taken over; only the one Booth played last counts.
        if (Audio.PlayingFile is { } f && f != playingFile) return;
        Playing = false;
        Position = 0;
        clock.Stop();
    }

    public void Stop()
    {
        rendering?.Cancel();
        Preparing = null;
        settle.Stop();
        clock.Stop();
        if (Playing) Audio.StopPlayback();
        Playing = false;
        Position = 0;
    }

    static void Forget(string? file)
    {
        if (file is null) return;
        try { File.Delete(file); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    // ---------- finishing ----------

    /// Sing on it now: the instrumental goes to Quick Vocal as the beat. Nothing else to install.
    [RelayCommand]
    async Task SingOnIt()
    {
        if (!CanUse) return;
        Stop();
        var snapshot = c.Copy();
        var folder = Path.Combine(Composition.DraftsFolder(main.Settings.LibraryRoot), "Beats");
        var name = string.Concat((snapshot.Title.Length > 0 ? snapshot.Title : "My composed song").Split(Path.GetInvalidFileNameChars()));
        var beat = Path.Combine(folder, $"{name} (instrumental).wav");
        var ok = await Work("Making your beat", () => Task.Run(() =>
        {
            Directory.CreateDirectory(folder);
            WavFile.Write(beat, Booth.Core.Composer.SketchSynth.Render(snapshot, master: true, withTune: false).Mix, 24);
        }));
        if (!ok) return;
        await main.SingOnComposedAsync(beat, snapshot);
    }

    /// Take it to the studio: an ordinary Booth song with the composed band already built, in FL Studio or Ardour.
    [RelayCommand]
    async Task ToStudio()
    {
        if (!CanStudio) return;
        Stop();
        await main.StudioFromComposedAsync(c.Copy());
    }

    /// The producer pack: mastered mixes, stems, MIDI, a song sheet and a page that explains them, in one ZIP.
    [RelayCommand]
    async Task ExportPack()
    {
        if (!CanUse) return;
        Stop();
        var snapshot = c.Copy();
        var folder = Path.Combine(main.Settings.LibraryRoot, "Producer packs");
        string? zip = null;
        await Work("Making the producer pack", () => Task.Run(() => zip = ProducerPack.Write(snapshot, folder,
            step => Dispatcher.UIThread.Post(() => { if (IsBusy && step != "Done") Busy = $"Producer pack: {step.ToLowerInvariant()}"; }))));
        Exported = zip;
    }

    [RelayCommand]
    void ShowExport()
    {
        if (Exported is not { } f || !OperatingSystem.IsWindows()) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{f}\"") { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { main.Error = $"Your producer pack is here: {f}"; }
    }

    public bool HasExport => Exported is not null;
    public string ExportName => Exported is { } f ? Path.GetFileName(f) : "";
    partial void OnExportedChanged(string? value) { OnPropertyChanged(nameof(HasExport)); OnPropertyChanged(nameof(ExportName)); if (value is not null) main.Activity.Saved(value); }

    async Task<bool> Work(string label, Func<Task> work)
    {
        if (IsBusy) return false;
        Busy = label;
        main.Error = null;
        var took = System.Diagnostics.Stopwatch.StartNew();
        try { await work(); main.Activity.Finished(label, took.Elapsed); return true; }
        catch (Exception e) { main.Error = e.Message; main.Activity.Failed(label, e.Message, took.Elapsed); return false; }
        finally { Busy = null; }
    }

    [RelayCommand] void Home() { Stop(); main.GoHomeCommand.Execute(null); }
}
