using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace PopAllInOne;

public enum SecretStatus { Present, NotFound, Unavailable }

public interface ISecretVault
{
    /// Throws when the store cannot be read at all, which is not the same as "not there".
    (byte[] Secret, string Host)? Read(string name);
    void Write(string name, byte[] secret, string host);
    void Delete(string name);
}

/// API keys and the key of the history, kept in Windows Credential Manager. A key is bound to the server it was saved for,
/// so that editing a Base URL never sends it somewhere else.
public static class Secrets
{
    private static readonly Lock Gate = new();
    private static readonly Dictionary<string, (SecretStatus Status, string Host)> Cache = [];
    private static ISecretVault vault = OperatingSystem.IsWindows() ? new CredentialVault() : new MemoryVault();

    public static ISecretVault Vault
    {
        get { lock (Gate) return vault; }
        set { lock (Gate) { vault = value; Cache.Clear(); Revision++; } }
    }

    /// Grows with every change, so that a page that shows which keys exist knows when to look again.
    public static int Revision { get; private set; }

    /// `scheme://host[:port]` in lowercase, or "" for an address without a host, such as a command.
    public static string Host(string destination) =>
        Uri.TryCreate(destination.Trim(), UriKind.Absolute, out var uri) && uri.Host.Length > 0
            ? $"{uri.Scheme}://{uri.Host.ToLowerInvariant()}{(uri.IsDefaultPort ? "" : ":" + uri.Port)}" : "";

    public static void Save(string key, string id, string destination = "")
    {
        key = key.Trim();
        if (key.Length == 0) throw new PopException(L("API Key cannot be empty. Click Clear to remove it.", "API Key 不能为空；如需删除请点「清除」"));
        try { Vault.Write(id, Encoding.UTF8.GetBytes(key), Host(destination)); }
        finally { Changed(); }
    }

    public static SecretStatus Status(string id) => Look(id).Status;
    public static bool Has(string id) => Status(id) == SecretStatus.Present;

    /// The server a saved key belongs to when `destination` is another one.
    public static string? BoundElsewhere(string id, string destination)
    {
        var (status, bound) = Look(id);
        var host = Host(destination);
        return status == SecretStatus.Present && bound.Length > 0 && host.Length > 0 && host != bound ? bound : null;
    }

    /// Null when there is no key, or when it belongs to another server than `destination`.
    public static string? Read(string id, string? destination = null)
    {
        (byte[] Secret, string Host)? entry;
        try { entry = Vault.Read(id); }
        catch (Exception e) when (e is not PopException) { return null; }
        if (entry is not { } found || Encoding.UTF8.GetString(found.Secret) is not { Length: > 0 } key) return null;
        if (destination is null || Host(destination) is not { Length: > 0 } host || found.Host == host) return key;
        if (found.Host.Length > 0) return null;
        // Saved without an address: it belongs to the first one it is used for.
        try { Vault.Write(id, found.Secret, host); Changed(); } catch (Exception) { }
        return key;
    }

    /// Throws unless the key is gone afterwards.
    public static void Delete(string id)
    {
        try { Vault.Delete(id); }
        catch (Exception e) { throw new PopException(L($"Windows refused to delete the key: {e.Message}", $"Windows 拒绝删除密钥：{e.Message}")); }
        finally { Changed(); }
    }

    /// The key that encrypts the history on this computer. Null when Windows does not give one: then nothing may be written.
    public static byte[]? HistoryKey()
    {
        const string name = "history.index-key-v1";
        lock (Gate)
            try
            {
                if (vault.Read(name) is { } entry) return entry.Secret.Length == 32 ? entry.Secret : null;
                vault.Write(name, RandomNumberGenerator.GetBytes(32), "");
                return vault.Read(name)?.Secret is { Length: 32 } created ? created : null;
            }
            catch (Exception) { return null; }
    }

    private static (SecretStatus Status, string Host) Look(string id)
    {
        lock (Gate) if (Cache.TryGetValue(id, out var known)) return known;
        (SecretStatus, string) entry;
        try { entry = Vault.Read(id) is { } found ? (SecretStatus.Present, found.Host) : (SecretStatus.NotFound, ""); }
        catch (Exception) { return (SecretStatus.Unavailable, ""); }
        lock (Gate) Cache[id] = entry;
        return entry;
    }

    private static void Changed() { lock (Gate) { Cache.Clear(); Revision++; } }
}

/// For tests, and for running the shared code on another system.
public sealed class MemoryVault : ISecretVault
{
    private readonly Dictionary<string, (byte[], string)> entries = [];
    public (byte[] Secret, string Host)? Read(string name) { lock (entries) return entries.TryGetValue(name, out var e) ? e : null; }
    public void Write(string name, byte[] secret, string host) { lock (entries) entries[name] = (secret, host); }
    public void Delete(string name) { lock (entries) entries.Remove(name); }
}

/// Generic credentials of this user on this computer: encrypted by Windows, not taken along to other computers.
public sealed class CredentialVault : ISecretVault
{
    private const int NotFound = 1168, Generic = 1, LocalMachine = 2, MaxBytes = 5 * 512;
    private static string Target(string name) => "PopAllInOne:" + name;

    public (byte[] Secret, string Host)? Read(string name)
    {
        if (!CredReadW(Target(name), Generic, 0, out var pointer))
        {
            var error = Marshal.GetLastPInvokeError();
            return error == NotFound ? null : throw new System.ComponentModel.Win32Exception(error);
        }
        try
        {
            var credential = Marshal.PtrToStructure<Credential>(pointer);
            var secret = new byte[credential.BlobSize];
            if (secret.Length > 0) Marshal.Copy(credential.Blob, secret, 0, secret.Length);
            return (secret, Marshal.PtrToStringUni(credential.UserName) ?? "");
        }
        finally { CredFree(pointer); }
    }

    public void Write(string name, byte[] secret, string host)
    {
        if (secret.Length > MaxBytes) throw new PopException(L("This key is too long for Windows Credential Manager.", "密钥太长，Windows 凭据管理器无法保存。"));
        var blob = Marshal.AllocHGlobal(secret.Length);
        var target = Marshal.StringToHGlobalUni(Target(name));
        var user = Marshal.StringToHGlobalUni(host);
        try
        {
            Marshal.Copy(secret, 0, blob, secret.Length);
            var credential = new Credential { Type = Generic, TargetName = target, BlobSize = secret.Length, Blob = blob, Persist = LocalMachine, UserName = user };
            if (!CredWriteW(in credential, 0)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastPInvokeError());
        }
        finally
        {
            Marshal.Copy(new byte[secret.Length], 0, blob, secret.Length);
            Marshal.FreeHGlobal(blob);
            Marshal.FreeHGlobal(target);
            Marshal.FreeHGlobal(user);
        }
    }

    public void Delete(string name)
    {
        if (!CredDeleteW(Target(name), Generic, 0) && Marshal.GetLastPInvokeError() is var error and not NotFound) throw new System.ComponentModel.Win32Exception(error);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Credential
    {
        public int Flags, Type;
        public nint TargetName, Comment;
        public long LastWritten;
        public int BlobSize;
        public nint Blob;
        public int Persist, AttributeCount;
        public nint Attributes, TargetAlias, UserName;
    }

    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool CredReadW(string target, int type, int flags, out nint credential);
    [DllImport("advapi32", SetLastError = true)] private static extern bool CredWriteW(in Credential credential, int flags);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool CredDeleteW(string target, int type, int flags);
    [DllImport("advapi32")] private static extern void CredFree(nint credential);
}
