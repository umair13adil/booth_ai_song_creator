using Booth.Core.Model;

namespace Booth.App;

// "Tune a vocal": its own screen and view model. The rest of the app only opens it and can build a song around what it saves.
public sealed partial class MainViewModel
{
    public TuneViewModel Tuner { get; private set; } = null!;
    public bool IsTune => Screen == Screen.Tune;

    void InitTune()
    {
        Tuner = new TuneViewModel(this);
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsTune) { Tuner.Stop(); Tuner.Live.Stop(); } };
        PropertyChanged += (_, e) => { if (e.PropertyName == nameof(Screen)) OnPropertyChanged(nameof(IsTune)); };
    }

    void ShowTune()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Tuner.Open();
        Screen = Screen.Tune;
    }

    /// Another screen in all but name, so a walkthrough may be due.
    internal void TunerModeChanged() => OnPropertyChanged(nameof(IsTune));

    /// The same start as "Use a vocal I have", with the tuned file already in.
    internal void StartFromTuned(string file, string name)
    {
        if (IsBusy) return;
        StopAll();
        Steps.Clear();
        Transcript.Clear();
        Song = Producer.StartGuided(name, "", NewGenre, GuideSource.File, fresh: true);
        ImportFile(file, backing: false);
        RefreshSongs();
        Screen = Screen.Guide;
    }

    /// A vocal dropped on the window while the tuning screen is open.
    public bool TakesVocalDrops => IsTune && Tuner.IsFile && Tuner.CanUse && !HasSheet && !IsConfirmSheet && !Tours.IsOpen;
}
