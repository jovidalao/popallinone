using System.Security.Cryptography;

namespace PopAllInOne;

/// AES-256-GCM with a header that says what kind of file it is. The header is checked together with the rest.
internal static class Sealed
{
    public static byte[] Seal(ReadOnlySpan<byte> plain, byte[] key, ReadOnlySpan<byte> header)
    {
        var sealedBytes = new byte[header.Length + 12 + plain.Length + 16];
        var all = sealedBytes.AsSpan();
        header.CopyTo(all);
        var nonce = all.Slice(header.Length, 12);
        RandomNumberGenerator.Fill(nonce);
        using var aes = new AesGcm(key, 16);
        aes.Encrypt(nonce, plain, all.Slice(header.Length + 12, plain.Length), all[^16..], header);
        return sealedBytes;
    }

    /// Throws `CryptographicException` for another key, or when a single bit was changed.
    public static byte[] Open(ReadOnlySpan<byte> all, byte[]? key, ReadOnlySpan<byte> header)
    {
        if (key is null || all.Length < header.Length + 28 || !all.StartsWith(header)) throw new CryptographicException();
        var plain = new byte[all.Length - header.Length - 28];
        using var aes = new AesGcm(key, 16);
        aes.Decrypt(all.Slice(header.Length, 12), all.Slice(header.Length + 12, plain.Length), all[^16..], plain, header);
        return plain;
    }
}

/// The pictures of captures. Encrypted ones and plain PNGs are told apart by their first bytes.
public static class CaptureFiles
{
    private static ReadOnlySpan<byte> Header => "PAIOIMG1"u8;

    /// Used while Windows does not give out the saved key: a picture is never written as it is then, it is only unreadable after a restart.
    internal static readonly byte[] SessionKey = RandomNumberGenerator.GetBytes(32);

    public static byte[] Read(string path)
    {
        var file = File.ReadAllBytes(path);
        if (!file.AsSpan().StartsWith(Header)) return file;
        try { return Sealed.Open(file, Secrets.HistoryKey(), Header); }
        catch (CryptographicException) { return Sealed.Open(file, SessionKey, Header); }
    }

    public static void Write(string path, byte[] png, byte[]? key) => WriteWhole(path, key is null ? png : Sealed.Seal(png, key, Header));

    public static bool IsEncrypted(string path)
    {
        Span<byte> start = stackalloc byte[8];
        try { using var file = File.OpenRead(path); return file.ReadAtLeast(start, 8, throwOnEndOfStream: false) == 8 && start.SequenceEqual(Header); }
        catch (IOException) { return false; }
    }

    /// True when the file's encryption does not match `key` — including captures sealed with the temporary `SessionKey` while Windows withheld the real key.
    public static bool NeedsRewrite(string path, byte[]? key)
    {
        var encrypted = IsEncrypted(path);
        if (encrypted != (key is not null)) return true;
        if (!encrypted || key is null || ReferenceEquals(key, SessionKey)) return false;
        try { Sealed.Open(File.ReadAllBytes(path), key, Header); return false; }
        catch (CryptographicException) { return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    /// The file is never half written: after a crash there is the old one or the new one.
    public static void WriteWhole(string path, byte[] data)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var next = $"{path}.{Guid.NewGuid():N}.tmp";
        try
        {
            using (var file = new FileStream(next, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { file.Write(data); file.Flush(flushToDisk: true); }
            // Windows refuses while somebody reads the old file, and virus scanners and backups do that all the time.
            for (var attempt = 0; ; attempt++)
                try { File.Move(next, path, overwrite: true); return; }
                catch (Exception e) when (attempt < 40 && e is (IOException or UnauthorizedAccessException)) { Thread.Sleep(25); }
        }
        catch
        {
            try { File.Delete(next); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            throw;
        }
    }
}
