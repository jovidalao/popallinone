using System.Globalization;
using System.Windows;
using System.Windows.Threading;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Media.SpeechSynthesis;
using Windows.Storage.Streams;

namespace PopAllInOne.App;

/// Reads a text aloud, with a voice of Windows or with one from a server. One text at a time. Lives on the interface thread.
internal sealed class SpeechPlayer
{
    private const string SpeedKey = "speech.speed";

    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private CancellationTokenSource? reading;
    private MediaPlayer? sound;
    private (string Provider, string Text)? now;

    public bool IsActive => now is not null;
    public bool IsLoading { get; private set; }
    public bool IsPaused { get; private set; }
    /// 1 is the pace from the settings. Kept for the next text: who listens fast always does.
    public double Speed { get; private set; } = double.TryParse(Remembered.Get(SpeedKey), CultureInfo.InvariantCulture, out var saved) && SpeechService.Speeds.Contains(saved) ? saved : 1;
    public event Action? Changed;

    public static IReadOnlyList<SpeechVoice> Voices => [.. SpeechSynthesizer.AllVoices.Select(v => new SpeechVoice(v.Id, v.DisplayName, v.Language))];

    /// The same text once more stops it. Returns false if starting playback failed.
    public async Task<bool> Speak(string said, SpeechProvider provider)
    {
        var next = (provider.Id, said.Trim());
        var isSame = now == next;
        Stop();
        if (isSame || next.Item2.Length == 0) return true;
        var mine = reading = new();
        (now, IsLoading) = (next, true);
        Changed?.Invoke();
        try
        {
            var source = await Task.Run(() => provider.Kind == SpeechKind.SystemVoice ? OfWindows(next.Item2, provider) : OfServer(next.Item2, provider, mine.Token), mine.Token);
            if (mine != reading) { source.Dispose(); return true; }
            sound = new() { AudioCategory = MediaPlayerAudioCategory.Speech, AutoPlay = false };
            sound.CommandManager.IsEnabled = false; // this is no music for the volume panel of Windows
            sound.MediaOpened += (player, _) => player.PlaybackSession.PlaybackRate = Speed;
            sound.MediaEnded += (_, _) => ui.BeginInvoke(() => { if (mine == reading) Stop(); });
            sound.MediaFailed += (_, _) => ui.BeginInvoke(() => { if (mine == reading) Fail(L("Failed to play returned audio data.", "无法播放返回的音频数据")); });
            sound.Source = source;
            IsLoading = false;
            sound.Play();
            Changed?.Invoke();
            return true;
        }
        catch (OperationCanceledException) { return true; }
        catch (PopException e) { if (mine == reading) Fail(e.Message); return false; }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            Trace.Note(e);
            if (mine == reading) Fail(L("Windows speech synthesis failed. Check your installed voices and audio device.", "Windows 语音合成失败，请检查已安装的语音与音频设备。"));
            return false;
        }
    }

    private void Fail(string reason)
    {
        Stop();
        Toast.Warn(L($"Speech failed: {reason}", $"朗读失败：{reason}"));
    }

    public void TogglePause()
    {
        if (sound is null) return;
        IsPaused = !IsPaused;
        if (IsPaused) sound.Pause(); else sound.Play();
        Changed?.Invoke();
    }

    /// One step faster. After the fastest it starts again.
    public void NextSpeed()
    {
        Speed = SpeechService.Speeds[(SpeechService.Speeds.ToList().IndexOf(Speed) + 1) % SpeechService.Speeds.Count];
        Remembered.Set(SpeedKey, Speed.ToString(CultureInfo.InvariantCulture));
        sound?.PlaybackSession.PlaybackRate = Speed;
        Changed?.Invoke();
    }

    public void Stop()
    {
        if (now is null) return;
        reading?.Cancel();
        var old = sound;
        (reading, sound, now, IsLoading, IsPaused) = (null, null, null, false, false);
        if (old is not null)
        {
            var oldSource = old.Source as IDisposable;
            old.Pause();
            old.Source = null;
            oldSource?.Dispose();
            old.Dispose();
        }
        Changed?.Invoke();
    }

    private static async Task<MediaSource> OfWindows(string text, SpeechProvider provider)
    {
        using var voice = new SpeechSynthesizer();
        var chosen = SpeechService.Pick(text, Voices, provider.VoiceIdentifier);
        if (chosen is not null && SpeechSynthesizer.AllVoices.FirstOrDefault(v => v.Id == chosen.Id) is { } matched) voice.Voice = matched;
        else if (SpeechSynthesizer.AllVoices.Count == 0) throw new PopException(L("Windows has no voice installed. Add one in Windows Settings › Time & language › Speech.", "Windows 没有安装语音，请在「Windows 设置 › 时间和语言 › 语音」中添加"));
        voice.Options.SpeakingRate = SpeechService.Rate(provider.SpeechRate, 1);
        var stream = await voice.SynthesizeTextToStreamAsync(text);
        return MediaSource.CreateFromStream(stream, stream.ContentType);
    }

    private static async Task<MediaSource> OfServer(string text, SpeechProvider provider, CancellationToken cancel)
    {
        var data = await SpeechService.Fetch(text, provider, cancel);
        var stream = new InMemoryRandomAccessStream();
        await stream.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(data));
        stream.Seek(0);
        return MediaSource.CreateFromStream(stream, data.AsSpan() switch
        {
            [(byte)'R', (byte)'I', (byte)'F', (byte)'F', ..] => "audio/wav", [(byte)'O', (byte)'g', (byte)'g', ..] => "audio/ogg", [(byte)'f', (byte)'L', (byte)'a', (byte)'C', ..] => "audio/flac", _ => "audio/mpeg"
        });
    }
}
