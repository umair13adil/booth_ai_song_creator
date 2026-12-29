using Avalonia.Controls;

namespace Booth.App.Views;

public partial class RecordView : UserControl
{
    public RecordView()
    {
        InitializeComponent();
        LayoutUpdated += (_, _) => FitPitch();
    }

    /// DesiredSize includes margins. The rest of the column doesn't depend on the lane's height, so this settles in one more pass.
    void FitPitch()
    {
        if (!IsEffectivelyVisible || Columns.Bounds.Height <= 0) return;
        var height = WindowFit.Lane(Columns.Bounds.Height, RecordRow.DesiredSize.Height + Page.DesiredSize.Height - Pitch.DesiredSize.Height);
        if (Pitch.Height != height) Pitch.Height = height;
    }
}
