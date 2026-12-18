// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Shell;

/// <summary>
/// Xbox'ta açık olan oturumun kimliği kalıcı tutulur (#1876). Kapatılamayan oturum yalnız köprünün (node) belleğindeydi:
/// uygulama çökünce, güncellenirken ya da bilgisayar kapanınca kimlik kayboluyor, oturum Xbox hizmetinde kapatılmadan
/// kalıyordu. Artık kimlik "start" yanıtında yazılır, oturum kapatılınca silinir; kalan kimlik bir sonraki "start"ta önce
/// kapatılır. Yalnız bu uygulamanın açtığı oturumun kimliği yazılır, jeton yazılmaz. iPhone/Mac'teki XboxOpenSession.swift
/// ve Android'deki XboxOpenSession.kt ile aynı kurallar.
/// </summary>
public sealed class XboxOpenSession(Func<string?> load, Action<string?> save)
{
    private readonly object gate = new();

    /// <summary>Açılıp kapatıldığı bilinmeyen oturum (yoksa null). "start" başarılı olana ya da oturum kapatılana dek kalır.</summary>
    public string? Leftover { get { lock (gate) return Read(); } }

    /// <summary>Yeni oturum açıldı: öncekinin yerine geçer (önceki "start"ta kapatılmaya çalışılmıştı, sonsuza dek denenmez).</summary>
    public void Opened(string? id)
    {
        if (string.IsNullOrEmpty(id)) return;
        lock (gate) Write(id);
    }

    /// <summary>Oturum Xbox hizmetinde kapatıldı. Bu arada yeni oturum açıldıysa onun kaydı kalır.</summary>
    public void Closed(string? id)
    {
        lock (gate)
            if (!string.IsNullOrEmpty(id) && Read() == id) Write(null);
    }

    // Kilitli ya da yazılamayan dosya yayını durdurmaz.
    private string? Read()
    {
        try { return load() is { Length: > 0 } id ? id : null; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    private void Write(string? id)
    {
        try { save(id); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }
}
