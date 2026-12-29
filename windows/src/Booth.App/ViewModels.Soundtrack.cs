using Booth.Core.Composer;

namespace Booth.App;

// "Score a story or game": its own screen and view model, like the breakdown. The rest of the app only opens it, and
// takes a cue into the composer when the person wants to change it there.
public sealed partial class MainViewModel
{
    public SoundtrackViewModel Soundtrack { get; private set; } = null!;
    public bool IsSoundtrack => Screen == Screen.Soundtrack;

    void InitSoundtrack()
    {
        Soundtrack = new SoundtrackViewModel(this);
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsSoundtrack) Soundtrack.Stop(); };
        PropertyChanged += (_, e) => { if (e.PropertyName == nameof(Screen)) OnPropertyChanged(nameof(IsSoundtrack)); };
    }

    void ShowSoundtrack()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Soundtrack.Open();
        Screen = Screen.Soundtrack;
    }

    /// A cue of the score, opened in the composer to change, sing on or take to the studio.
    internal void ComposeFromScore(Composition c)
    {
        StopAll();
        Composer.Open(c);
        Screen = Screen.Compose;
    }

    /// A story dropped on the window while the soundtrack screen is open.
    public bool TakesStoryDrops => IsSoundtrack && Soundtrack.CanUse && !HasSheet && !IsConfirmSheet;
}
