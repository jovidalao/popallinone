using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Streams;
using Rectangle = System.Drawing.Rectangle;

namespace PopAllInOne.App;

/// The share window of Windows.
internal static class Sharing
{
    /// `file`: a picture. Windows ties the share window to one of ours, so there is an empty one until it is closed.
    public static async Task Show(string title, string? text, Uri? link, string? file, Rectangle about)
    {
        var picture = file is null ? null : await StorageFile.GetFileFromPathAsync(file);
        var holder = new Holder(about);
        holder.Appear(about.Middle(), false);
        nint window = holder.Native.Handle;
        var manager = DataTransferManagerInterop.GetForWindow(window);
        void Leave() => holder.Dispatcher.BeginInvoke(holder.Leave);
        manager.DataRequested += (_, e) =>
        {
            var data = e.Request.Data;
            data.Properties.Title = title;
            if (link is not null) data.SetWebLink(link);
            if (text is not null) data.SetText(text);
            if (picture is not null) { data.SetStorageItems([picture]); data.SetBitmap(RandomAccessStreamReference.CreateFromFile(picture)); }
            data.ShareCompleted += (_, _) => Leave();
            data.ShareCanceled += (_, _) => Leave();
            data.Destroyed += (_, _) => Leave();
        };
        try { DataTransferManagerInterop.ShowShareUIForWindow(window); }
        catch { Leave(); throw; }
    }

    private sealed class Holder : Floating
    {
        public Holder(Rectangle about) : base(true)
        {
            (Content, Place) = (new System.Windows.Controls.Border { Width = 1, Height = 1 }, size => new(about.Middle(), size));
        }
    }
}
