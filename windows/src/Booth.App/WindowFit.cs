using Avalonia;
using Avalonia.Controls;

namespace Booth.App;

/// Keeps the window inside the screen's working area (the part the taskbar leaves free). Sizes in a layout are before Windows'
/// display scaling, so 1440x920 is 1800x1150 pixels at 125% and wouldn't fit a 1920x1080 screen.
public static class WindowFit
{
    /// The size to open at and the smallest size allowed, for a working area and a window frame in the same units as `want`.
    public static (Size Size, Size Min) For(Size want, Size min, Size area, Size frame)
    {
        var room = new Size(Math.Max(1, area.Width - frame.Width), Math.Max(1, area.Height - frame.Height));
        return (new(Math.Min(want.Width, room.Width), Math.Min(want.Height, room.Height)),
                new(Math.Min(min.Width, room.Width), Math.Min(min.Height, room.Height)));
    }

    /// Where the window goes so that all of it is on screen: in the middle of the working area. In pixels.
    public static PixelPoint Middle(PixelRect area, PixelSize window) =>
        new(area.X + Math.Max(0, (area.Width - window.Width) / 2), area.Y + Math.Max(0, (area.Height - window.Height) / 2));

    /// How tall the pitch lane is on the recording screen: what the rest of the column leaves over, so nothing below it is pushed out of view.
    public static double Lane(double room, double others) => Math.Clamp(Math.Floor(room - others), 60, 210);

    /// Called once the window is on a screen, so its scaling and frame are known.
    public static void Apply(Window w)
    {
        if (w.WindowState != WindowState.Normal || (w.Screens.ScreenFromWindow(w) ?? w.Screens.Primary) is not { } screen) return;
        var scale = screen.Scaling > 0 ? screen.Scaling : 1;
        var area = screen.WorkingArea;
        var frame = w.FrameSize is { } f ? new Size(Math.Max(0, f.Width - w.ClientSize.Width), Math.Max(0, f.Height - w.ClientSize.Height)) : new Size(16, 39);
        var want = new Size(w.Width, w.Height);
        var (size, min) = For(want, new(w.MinWidth, w.MinHeight), new(area.Width / scale, area.Height / scale), frame);
        (w.MinWidth, w.MinHeight) = (min.Width, min.Height);
        if (size == want) return;
        (w.Width, w.Height) = (size.Width, size.Height);
        w.Position = Middle(area, PixelSize.FromSize(new Size(size.Width + frame.Width, size.Height + frame.Height), scale));
    }
}
