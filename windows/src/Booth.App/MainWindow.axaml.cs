using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;

namespace Booth.App;

public partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        SizeChanged += (_, e) => { Classes.Set("narrow", e.NewSize.Width < 1400); Classes.Set("short", e.NewSize.Height < 880); };
        Opened += (_, _) => WindowFit.Apply(this);
        // Tunnel so the player keys work wherever focus is, except while typing.
        AddHandler(KeyDownEvent, OnKey, RoutingStrategies.Tunnel);
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DragOverEvent, (_, e) =>
        {
            var take = DataContext is MainViewModel { TakesDrops: true } && BeatIn(e) is not null;
            var track = DataContext is MainViewModel { TakesTrackDrops: true } && BeatIn(e) is not null;
            var story = DataContext is MainViewModel { TakesStoryDrops: true } && BeatIn(e) is not null;
            var vocal = DataContext is MainViewModel { TakesVocalDrops: true } && BeatIn(e) is not null;
            var whole = DataContext is MainViewModel { TakesSongDrops: true } && BeatIn(e) is not null;
            e.DragEffects = take || track || story || vocal || whole ? DragDropEffects.Copy : DragDropEffects.None;
            if (DataContext is MainViewModel vm) { vm.Quick.Dragging = take; vm.Breakdown.Dragging = track; vm.Soundtrack.Dragging = story; vm.Tuner.Dragging = vocal; vm.Acapella.Dragging = whole; }
        });
        AddHandler(DragDrop.DragLeaveEvent, (_, _) => { if (DataContext is MainViewModel vm) { vm.Quick.Dragging = false; vm.Breakdown.Dragging = false; vm.Soundtrack.Dragging = false; vm.Tuner.Dragging = false; vm.Acapella.Dragging = false; } });
        AddHandler(DragDrop.DropEvent, (_, e) =>
        {
            if (DataContext is not MainViewModel vm) return;
            vm.Quick.Dragging = false;
            vm.Breakdown.Dragging = false;
            vm.Soundtrack.Dragging = false;
            vm.Tuner.Dragging = false;
            vm.Acapella.Dragging = false;
            if (vm.TakesSongDrops && BeatIn(e) is { } whole) { _ = vm.Acapella.UseSong(whole); return; }
            if (vm.TakesVocalDrops && BeatIn(e) is { } vocal) { _ = vm.Tuner.UseVocal(vocal); return; }
            if (vm.TakesStoryDrops && BeatIn(e) is { } story) { _ = vm.Soundtrack.UseStory(story); return; }
            if (vm.TakesTrackDrops && BeatIn(e) is { } track) { _ = vm.Breakdown.UseTrack(track); return; }
            if (vm.TakesDrops && BeatIn(e) is { } path) _ = vm.DropBeat(path);
        });
        _ = new TourHost(this);   // after the keys above: the newest handler runs first, so an open walkthrough takes the keys
    }

    /// The file being dragged over Booth. Quick Vocal says so when it isn't sound.
    static string? BeatIn(DragEventArgs e) => e.Data.GetFiles()?.FirstOrDefault()?.TryGetLocalPath();

    /// Player shortcuts: Space play/pause, ←/→ 10 s, Shift+←/→ part, Home top, L loop, M mute, ↑/↓ volume, Esc close.
    void OnKey(object? sender, KeyEventArgs e)
    {
        if (DataContext is not MainViewModel vm) return;
        if (vm.FitOpen) { if (e.Key == Key.Escape) { vm.CloseFitCommand.Execute(null); e.Handled = true; } return; }
        if (e.Key == Key.Escape && (vm.HasSheet || vm.IsConfirmSheet)) { vm.CloseSheetCommand.Execute(null); e.Handled = true; return; }
        if (vm.InBooth && !vm.IsConfirmSheet)
        {
            // Space is the tap key while tapping; it never stops a recording.
            switch (e.Key)
            {
                case Key.Escape: vm.LeaveBoothCommand.Execute(null); break;
                case Key.Space or Key.T when vm.Tapping: vm.TapLineCommand.Execute(null); break;
                case Key.Back when vm.Tapping: vm.UntapCommand.Execute(null); break;
                case Key.Space when !vm.Recording: vm.BoothPlayCommand.Execute(null); break;
                case Key.R when !vm.Tapping: vm.BoothRecordCommand.Execute(null); break;
                case Key.Home when !vm.Recording && !vm.Tapping: vm.SeekSeconds(0); break;
                case Key.OemPlus or Key.Add: vm.BoothBiggerCommand.Execute(null); break;
                case Key.OemMinus or Key.Subtract: vm.BoothSmallerCommand.Execute(null); break;
                default: return;
            }
            e.Handled = true;
            return;
        }
        if (vm.BoothOpen) { if (e.Key == Key.Escape && !vm.IsConfirmSheet) { vm.CloseBoothSheetCommand.Execute(null); e.Handled = true; } return; }
        if (vm.LyricsOpen) { if (e.Key == Key.Escape) { vm.CloseLyricsCommand.Execute(null); e.Handled = true; } return; }
        if (FocusManager?.GetFocusedElement() is TextBox or AutoCompleteBox or NumericUpDown or ComboBox) return;
        // Three ideas: 1, 2 and 3 switch between them at the same spot.
        if (vm.IsIdeas && !vm.HasSheet && !vm.IsConfirmSheet && e.KeyModifiers == KeyModifiers.None && e.Key is (>= Key.D1 and <= Key.D3) or (>= Key.NumPad1 and <= Key.NumPad3))
        {
            vm.PlayIdeaNumber(e.Key >= Key.NumPad1 ? e.Key - Key.NumPad0 : e.Key - Key.D0);
            e.Handled = true;
            return;
        }
        // Live on the mic: Space starts and stops, R records.
        if (vm.IsTune && vm.Tuner.IsLive && !vm.HasSheet && !vm.IsConfirmSheet && !vm.Setup.IsOpen && e.KeyModifiers == KeyModifiers.None && e.Key is (Key.Space or Key.R))
        {
            if (e.Key == Key.R) vm.Tuner.Live.RecordCommand.Execute(null);
            // Never the end of a take by accident.
            else if (!vm.Tuner.Live.Recording) vm.Tuner.Live.ToggleCommand.Execute(null);
            e.Handled = true;
            return;
        }
        // Tune a vocal: Space listens and stops, the arrows change the picked note.
        if (vm.IsTune && !vm.HasSheet && !vm.IsConfirmSheet && !vm.Setup.IsOpen && e.KeyModifiers == KeyModifiers.None && vm.Tuner.ShowsTake && vm.Tuner.CanWork)
        {
            if (e.Key == Key.Space) vm.Tuner.PlayCommand.Execute(null);
            else if (e.Key is Key.Up or Key.Down && vm.Tuner.HasNote && FocusManager?.GetFocusedElement() is PitchMap) (e.Key == Key.Up ? vm.Tuner.NoteUpCommand : vm.Tuner.NoteDownCommand).Execute(null);
            else return;
            e.Handled = true;
            return;
        }
        if (vm.IsAcapella && !vm.HasSheet && !vm.IsConfirmSheet && !vm.Setup.IsOpen && e.KeyModifiers == KeyModifiers.None && e.Key == Key.Space && vm.Acapella.CanWork)
        {
            vm.Acapella.PlayCommand.Execute(null);
            e.Handled = true;
            return;
        }
        // Quick Vocal: R records and stops, Space plays the mix. Space never stops a recording.
        if (vm.IsQuick && !vm.HasSheet && !vm.IsConfirmSheet && !vm.Setup.IsOpen && e.KeyModifiers == KeyModifiers.None && e.Key is Key.R or Key.Space)
        {
            if (e.Key == Key.R) vm.Quick.RecordCommand.Execute(null);
            else if (!vm.Quick.Recording) vm.Quick.PlayCommand.Execute(null);
            e.Handled = true;
            return;
        }
        if (!vm.ShowPlayer || vm.HasSheet || vm.IsConfirmSheet || e.KeyModifiers.HasFlag(KeyModifiers.Control) || e.KeyModifiers.HasFlag(KeyModifiers.Alt)) return;
        var shift = e.KeyModifiers.HasFlag(KeyModifiers.Shift);
        if (vm.Setup.IsOpen) return;   // the player is behind the assistant
        switch (e.Key)
        {
            case Key.Space: vm.PlayPauseCommand.Execute(null); break;
            case Key.Left when shift: vm.PrevPartCommand.Execute(null); break;
            case Key.Right when shift: vm.NextPartCommand.Execute(null); break;
            case Key.Left: vm.SkipBackCommand.Execute(null); break;
            case Key.Right: vm.SkipForwardCommand.Execute(null); break;
            case Key.Home: vm.SeekSeconds(0); break;
            case Key.L: vm.ToggleLoopCommand.Execute(null); break;
            case Key.M: vm.ToggleOutputMuteCommand.Execute(null); break;
            case Key.Up: vm.VolumeUpCommand.Execute(null); break;
            case Key.Down: vm.VolumeDownCommand.Execute(null); break;
            default: return;
        }
        e.Handled = true;
    }

    protected override void OnClosing(WindowClosingEventArgs e)
    {
        base.OnClosing(e);
        (DataContext as MainViewModel)?.CloseBoothSheetCommand.Execute(null);
        (DataContext as MainViewModel)?.FlushLyrics();
        (DataContext as MainViewModel)?.Tuner.Live.Stop();   // a take still running is finished, not cut off
    }

    protected override void OnDataContextChanged(EventArgs e)
    {
        base.OnDataContextChanged(e);
        if (DataContext is not MainViewModel vm) return;
        vm.PickFileRequested += backing => _ = PickAsync(vm, backing);
        vm.Quick.PickBeatRequested += () => _ = PickBeatAsync(vm);
        vm.Breakdown.PickTrackRequested += () => _ = PickTrackAsync(vm);
        vm.Tuner.PickVocalRequested += () => _ = PickVocalAsync(vm);
        vm.Acapella.PickSongRequested += () => _ = PickSongAsync(vm);
        vm.Soundtrack.PickStoryRequested += () => _ = PickStoryAsync(vm);
        vm.PickLyricsFileRequested += () => _ = PickLyricsAsync(vm);
        vm.PropertyChanged += (_, a) =>
        {
            if (a.PropertyName != nameof(MainViewModel.InBooth)) return;
            if (vm.InBooth) { before = WindowState; WindowState = WindowState.FullScreen; Focus(); }
            else WindowState = before == WindowState.FullScreen ? WindowState.Normal : before;
        };
    }
    WindowState before;

    async Task PickLyricsAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose your lyrics",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Text") { Patterns = ["*.txt", "*.md"] }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) vm.OpenLyricsText(path);
    }

    async Task PickBeatAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose your beat",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Audio") { Patterns = QuickVocalViewModel.AudioFiles.Select(x => "*" + x).ToList() }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await vm.DropBeat(path);
    }

    async Task PickTrackAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose a track to break down",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Audio") { Patterns = QuickVocalViewModel.AudioFiles.Select(x => "*" + x).ToList() }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await vm.Breakdown.UseTrack(path);
    }

    async Task PickVocalAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose a vocal to tune",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Audio") { Patterns = QuickVocalViewModel.AudioFiles.Select(x => "*" + x).ToList() }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await vm.Tuner.UseVocal(path);
    }

    async Task PickSongAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose a song to take the vocal from",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Audio") { Patterns = QuickVocalViewModel.AudioFiles.Select(x => "*" + x).ToList() }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await vm.Acapella.UseSong(path);
    }

    async Task PickStoryAsync(MainViewModel vm)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Choose a script, book, story or level list",
            AllowMultiple = false,
            FileTypeFilter =
            [
                new FilePickerFileType("Stories, scripts and level lists") { Patterns = Booth.Core.Score.StoryReader.Extensions.Select(x => "*" + x).ToList() },
                new FilePickerFileType("All files") { Patterns = ["*.*"] },
            ],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await vm.Soundtrack.UseStory(path);
    }

    async Task PickAsync(MainViewModel vm, bool backing)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = backing ? "Choose the song to sing over" : "Choose your vocal",
            AllowMultiple = false,
            FileTypeFilter = [new FilePickerFileType("Audio") { Patterns = ["*.wav", "*.mp3", "*.m4a", "*.aac", "*.flac", "*.wma"] }],
        });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) vm.ImportFile(path, backing);
    }
}
