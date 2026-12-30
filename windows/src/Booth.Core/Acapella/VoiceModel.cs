using System.Security.Cryptography;
using Booth.Core.Agent;

namespace Booth.Core.Acapella;

/// The file that knows what a singing voice sounds like inside a finished song. It is too big to come with Booth, so it is
/// fetched once, the first time someone wants a vocal out of a song. After that nothing goes online.
///
/// Mel-Band RoFormer, trained and released by Kimberley Jensen under the MIT license, as an ONNX file made by audiojs.
public static class VoiceModel
{
    /// One exact version, so what is downloaded can't change under us.
    public const string Url = "https://huggingface.co/audiojs/mel-roformer/resolve/c1aba02c00a0bee852d6754fe6ede8164f90a4b3/mel-roformer.fp16.onnx";
    public const long Bytes = 464_050_097;
    public const string Sha256 = "adcbbb826f12453fbb86652b503242d565a9c81cdef1bca2fe0e54752eba91ef";

    public static string Folder => Path.Combine(LocalCatalog.BoothFolder, "voice-model");
    public static string File => Path.Combine(Folder, "mel-roformer.fp16.onnx");

    /// Only a file whose contents were checked gets this name, so its size is enough here.
    public static bool IsReady => IsWhole(File);
    static bool IsWhole(string file) => new FileInfo(file) is { Exists: true, Length: Bytes };

    /// Downloads it and checks it. A stopped download carries on where it was.
    public static async Task<string> GetAsync(IProgress<(string Text, double Fraction)> progress, CancellationToken ct)
    {
        if (IsReady) return File;
        Directory.CreateDirectory(Folder);
        if (new DriveInfo(Path.GetFullPath(Folder)).AvailableFreeSpace < Bytes * 1.2)
            throw new InvalidOperationException($"Booth needs {LocalCatalog.Size((long)(Bytes * 1.2))} of free disk space for this download.");
        var unchecked_ = File + ".new";
        try { await LocalCatalog.DownloadFileAsync(Url, unchecked_, "Downloading", progress, ct); }
        catch (HttpRequestException e) { throw new InvalidOperationException("The download didn't work. Check your internet connection and try again.", e); }
        progress.Report(("Checking the download", -1));
        string sum;
        await using (var f = System.IO.File.OpenRead(unchecked_)) sum = Convert.ToHexString(await SHA256.HashDataAsync(f, ct));
        if (!sum.Equals(Sha256, StringComparison.OrdinalIgnoreCase))
        {
            System.IO.File.Delete(unchecked_);
            throw new InvalidOperationException("The download arrived damaged, so Booth threw it away. Try again.");
        }
        System.IO.File.Move(unchecked_, File, true);
        return File;
    }

}
