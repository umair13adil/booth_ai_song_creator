namespace Booth.App;

// "Extract a vocal": its own screen and view model. The rest of the app only opens it and takes the vocal on from there.
public sealed partial class MainViewModel
{
    public AcapellaViewModel Acapella { get; private set; } = null!;
    public bool IsAcapella => Screen == Screen.Acapella;

    void InitAcapella()
    {
        Acapella = new AcapellaViewModel(this);
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsAcapella) Acapella.Stop(); };
        PropertyChanged += (_, e) => { if (e.PropertyName == nameof(Screen)) OnPropertyChanged(nameof(IsAcapella)); };
    }

    void ShowAcapella()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Acapella.Open();
        Screen = Screen.Acapella;
    }

    /// Opens "Tune a vocal" with a vocal already in it.
    internal Task TuneFile(string file, string name)
    {
        ShowTune();
        return IsTune ? Tuner.UseVocal(file, name) : Task.CompletedTask;
    }

    /// A song dropped on the window while this screen is open.
    public bool TakesSongDrops => IsAcapella && Acapella.CanUse && !HasSheet && !IsConfirmSheet && !Tours.IsOpen;
}
