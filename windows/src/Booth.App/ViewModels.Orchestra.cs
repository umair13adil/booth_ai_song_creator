using Booth.Core.Agent;
using CommunityToolkit.Mvvm.ComponentModel;

namespace Booth.App;

// Realtime Orchestra (Labs): its own screen and view model. The rest of the app only opens it.
public sealed partial class MainViewModel
{
    public OrchestraViewModel Orchestra { get; private set; } = null!;
    public bool IsOrchestra => Screen == Screen.Orchestra;
    [ObservableProperty] bool settingsLabs;

    void InitOrchestra()
    {
        Orchestra = new OrchestraViewModel(this);
        PropertyChanging += (_, e) => { if (e.PropertyName == nameof(Screen) && IsOrchestra) Orchestra.Stop(); };
        PropertyChanged += (_, e) => { if (e.PropertyName == nameof(Screen)) OnPropertyChanged(nameof(IsOrchestra)); };
    }

    void ShowOrchestra()
    {
        if (IsBusy) return;
        FlushLyrics();
        StopAll();
        Song = null;
        Orchestra.Open();
        Screen = Screen.Orchestra;
    }

    internal void LeaveOrchestra() => Screen = Screen.Start;

    /// The local model picked for Ask Booth, started with a slot for every agent. Null when none is picked.
    internal async Task<(string Endpoint, string Model, string Name)?> OrchestraModelAsync(int slots, Action<string> status, CancellationToken ct)
    {
        if (Settings.LocalModelId is null) return null;
        var m = await FindLocalModelAsync(ct);
        var (endpoint, model) = await LocalRuntime.EnsureAsync(m, status, ct, slots);
        return (endpoint, model, m.Name);
    }

    internal string OrchestraFolder => Path.Combine(Settings.LibraryRoot, "Orchestra");
}
