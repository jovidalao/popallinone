using System.Runtime.InteropServices;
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
        StorageFile? picture;
        try { picture = file is null ? null : await StorageFile.GetFileFromPathAsync(file); }
        catch (Exception e) when (e is COMException or UnauthorizedAccessException or IOException)
        {
            throw new PopException(L("Could not prepare the screenshot for Windows Share.", "无法准备待分享的截图。"), inner: e);
        }
        var holder = new Holder(about);
        holder.Appear(about.Middle(), false);
        nint window = holder.Native.Handle;
        void Leave() => holder.Dispatcher.BeginInvoke(holder.Leave);
        var requested = false;
        try
        {
            var manager = DataTransferManagerInterop.GetForWindow(window);
            manager.DataRequested += (_, e) =>
            {
                requested = true;
                var data = e.Request.Data;
                data.Properties.Title = title;
                if (link is not null) data.SetWebLink(link);
                if (text is not null) data.SetText(text);
                if (picture is not null) { data.SetStorageItems([picture]); data.SetBitmap(RandomAccessStreamReference.CreateFromFile(picture)); }
                data.ShareCompleted += (_, _) => Leave();
                data.ShareCanceled += (_, _) => Leave();
                data.Destroyed += (_, _) => Leave();
            };
            DataTransferManagerInterop.ShowShareUIForWindow(window);
            // If Windows ignores or closes the share sheet without firing callbacks, do not leak the invisible holder window.
            _ = Task.Delay(TimeSpan.FromSeconds(5)).ContinueWith(_ => { if (!requested) Leave(); });
        }
        catch (Exception e) when (e is COMException or UnauthorizedAccessException or NotSupportedException)
        {
            Leave();
            throw new PopException(L("Windows Share is not available right now.", "当前无法打开 Windows 分享面板。"), inner: e);
        }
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
