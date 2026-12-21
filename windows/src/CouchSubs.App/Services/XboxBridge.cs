// SPDX-License-Identifier: AGPL-3.0-only

using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using CouchSubs.Core;
using CouchSubs.Shell;

namespace CouchSubs.App.Services;

/// <summary>Private JSON-lines connection to the bundled Xbox home streaming helper.</summary>
internal sealed class XboxBridge : IDisposable
{
    /// <summary>Yanıt bekleyen istekler, gönderildikleri köprü süreciyle: kapanan süreç yalnız kendi isteklerini düşürür.</summary>
    private readonly ConcurrentDictionary<int, (Process Owner, TaskCompletionSource<JsonElement> Reply)> pending = new();
    private readonly SemaphoreSlim writes = new(1, 1);
    private Process? process;
    private int nextId;
    private string? loadedToken;

    /// <summary>Xbox'ta açık olan oturumun kalıcı kaydı (DPAPI ile şifreli; #1876).</summary>
    public XboxOpenSession OpenSession { get; } = new(
        () => SecureStore.Default.Load<string>(StoreKeys.XboxOpenSession),
        id => { if (id is null) SecureStore.Default.Remove(StoreKeys.XboxOpenSession); else SecureStore.Default.Save(StoreKeys.XboxOpenSession, id); });

    /// <summary>Yanıt bekleyen istekler hatayla biter (<paramref name="owner"/> verilirse yalnız o sürecinkiler).</summary>
    private void FailPending(Exception error, Process? owner = null)
    {
        foreach (var (id, item) in pending)
            if ((owner is null || ReferenceEquals(item.Owner, owner)) && pending.TryRemove(id, out var removed)) removed.Reply.TrySetException(error);
    }

    private void EnsureStarted()
    {
        if (process is { HasExited: false }) return;
        FailPending(new IOException(Localizer.Current["The Xbox streaming component restarted."]));
        process?.Dispose();
        var folder = Path.Combine(AppContext.BaseDirectory, "xbox-bridge");
        var script = Path.Combine(folder, "bridge.cjs");
        if (!File.Exists(script)) throw new FileNotFoundException(Localizer.Current["The Xbox streaming component is missing."], script);
        var executable = Path.Combine(folder, "node.exe");
        if (!File.Exists(executable))
        {
            // Local source builds use the developer's Node. Release packages carry node.exe.
            executable = "node";
        }
        var info = new ProcessStartInfo(executable)
        {
            UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            // Node her zaman UTF-8 yazar ve okur. Kodlama verilmezse .NET sistemin kod sayfasını (Türkçe Windows'ta 857/1254)
            // kullanır ve konsol adındaki "ı" bozulur: "Oturma Odası" → "Oturma OdasA+" (#223). Girişte BOM yazılmaz.
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            StandardInputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false),
        };
        info.ArgumentList.Add(script);
        var started = ChildProcessGuard.Start(info) ?? throw new InvalidOperationException(Localizer.Current["The Xbox streaming component couldn't start."]);
        process = started;
        // Yanıtlar iş havuzunda okunur. Eskiden arayüz iş parçacığında okunuyordu: uygulama kapanırken o iş parçacığı
        // oturumun kapanmasını beklediği için yanıt hiç okunamıyor, 2 sn boşa bekleniyordu (#1876).
        _ = Task.Run(() => ReadRepliesAsync(started));
        _ = Task.Run(() => WatchExitAsync(started));
        loadedToken = null;
    }

    /// <summary>
    /// Köprü (node) beklenmedik kapanırsa çıkış kodu ve hata çıktısının sonu günlüğe yazılır; eskiden hata çıktısı
    /// okunup atılıyordu ve yayının neden kesildiği görünmüyordu. Belirtece benzeyen uzun diziler gizlenir.
    /// </summary>
    private async Task WatchExitAsync(Process running)
    {
        try
        {
            var errors = await running.StandardError.ReadToEndAsync();
            await running.WaitForExitAsync();
            if (process is null) return; // Clear() ile bilerek kapatıldı.
            var tail = XboxStop.RedactBridgeOutput(errors);
            SubtitleLog.Write($"[Xbox] köprü kapandı: çıkış kodu {running.ExitCode}{(tail.Length > 0 ? ", hata çıktısı: " + tail : "")}");
        }
        catch
        {
            // Süreç bu arada atıldı; yazılacak bir şey yok.
        }
    }

    private async Task ReadRepliesAsync(Process running)
    {
        try
        {
            while (await running.StandardOutput.ReadLineAsync() is { } line)
            {
                using var document = JsonDocument.Parse(line);
                var root = document.RootElement;
                if (!root.TryGetProperty("id", out var id) || !pending.TryRemove(id.GetInt32(), out var waiting)) continue;
                var completion = waiting.Reply;
                if (root.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.String)
                    completion.TrySetException(new InvalidOperationException(error.GetString()));
                else if (root.TryGetProperty("value", out var value)) completion.TrySetResult(value.Clone());
                else completion.TrySetResult(default);
            }
        }
        catch (Exception error)
        {
            FailPending(error, running);
        }
        finally
        {
            FailPending(new IOException(Localizer.Current["The Xbox streaming component closed."]), running);
        }
    }

    public async Task<JsonElement> CallAsync(string command, object? args = null)
    {
        if (command == "stop" && process is not { HasExited: false }) return default;
        EnsureStarted();
        var running = process ?? throw new IOException(Localizer.Current["The Xbox session was reset."]);
        var id = Interlocked.Increment(ref nextId);
        var completion = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        pending[id] = (running, completion);
        await writes.WaitAsync().ConfigureAwait(false);
        try
        {
            await running.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new { id, command, args })).ConfigureAwait(false);
            await running.StandardInput.FlushAsync().ConfigureAwait(false);
        }
        catch
        {
            pending.TryRemove(id, out _);
            throw;
        }
        finally { writes.Release(); }
        try
        {
            return await completion.Task.WaitAsync(command == "loginPoll" ? TimeSpan.FromMinutes(16) : TimeSpan.FromSeconds(90)).ConfigureAwait(false);
        }
        catch (TimeoutException)
        {
            pending.TryRemove(id, out _);
            throw new TimeoutException(Localizer.Current.Format("The Xbox service didn't answer the '%@' request.", command));
        }
    }

    public async Task RestoreAsync(string token)
    {
        EnsureStarted();
        if (loadedToken == token) return;
        using var parsed = JsonDocument.Parse(token);
        await CallAsync("restore", new { userToken = parsed.RootElement });
        loadedToken = token;
    }

    public void Dispose()
    {
        CloseSessions("uygulama kapanıyor");
        Clear();
        writes.Dispose();
    }

    /// <summary>
    /// Uygulama kapanıyor ya da güncellenip yeniden açılıyor: köprü öldürülmeden önce açık Xbox oturumu (ve kapatılamamış
    /// eski oturum) Xbox hizmetinde kapatılır; en çok <see cref="XboxCloseWait.ExitLimit"/> beklenir. Eskiden köprü hemen öldürülüyordu: oturum Xbox'ta
    /// açık kalıyor, sonraki bağlantı reddediliyor ve Xbox'ı yeniden başlatmak gerekiyordu.
    /// </summary>
    public void CloseSessions(string occasion)
    {
        if (process is not { HasExited: false }) return;
        try
        {
            // Arayüz iş parçacığı beklerken yanıt oraya dönmesin diye iş havuzunda.
            var closing = Task.Run(() => CallAsync("shutdown"));
            if (!closing.Wait(XboxCloseWait.ExitLimit))
            {
                SubtitleLog.Write($"[Xbox] {occasion}: oturum kapatma yanıtı gelmedi");
                return;
            }
            var result = closing.Result;
            if (result.ValueKind != JsonValueKind.Object || !result.TryGetProperty("sessions", out var sessions) || sessions.GetInt32() == 0) return;
            var closed = result.TryGetProperty("closed", out var count) ? count.GetInt32() : 0;
            if (closed == sessions.GetInt32()) OpenSession.Closed(OpenSession.Leftover);
            SubtitleLog.Write($"[Xbox] {occasion}: " + XboxCloseWait.ExitLine(sessions.GetInt32(), closed));
        }
        catch (Exception error)
        {
            SubtitleLog.Write($"[Xbox] {occasion}: oturum kapatılamadı: {XboxStop.Shorten(error.GetBaseException().Message)}");
        }
    }

    public void Clear()
    {
        // Önce alan boşaltılır: bilerek kapatılan köprünün çıkışı (WatchExitAsync, başka iş parçacığı) günlüğe yazılmaz.
        var running = process;
        process = null;
        if (running is { HasExited: false }) running.Kill();
        running?.Dispose();
        loadedToken = null;
        FailPending(new IOException(Localizer.Current["The Xbox session was reset."]));
    }
}

public sealed class XboxService : IXboxService, IDisposable
{
    private readonly XboxBridge bridge = new();
    public event Action<string>? TokenUpdated;
    public event Action? SignInExpired;
    public void Clear() => bridge.Clear();
    public void CloseSessionsForUpdate() => bridge.CloseSessions("güncelleme uygulanıyor");

    public async Task<XboxLoginChallenge> BeginLoginAsync()
    {
        var result = await bridge.CallAsync("loginStart");
        return new XboxLoginChallenge(result.GetProperty("code").GetString()!,
            new Uri(result.GetProperty("url").GetString()!), result.GetProperty("expiresIn").GetInt32());
    }

    public async Task<string> CompleteLoginAsync()
    {
        var result = await bridge.CallAsync("loginPoll");
        return result.GetProperty("userToken").GetRawText();
    }

    public async Task<IReadOnlyList<XboxConsole>> DiscoverAsync(string token)
    {
        JsonElement result;
        try
        {
            await bridge.RestoreAsync(token);
            result = await bridge.CallAsync("consoles");
        }
        catch (Exception error) when (MicrosoftSignIn.Expired(error.Message))
        {
            // Yenileme jetonu kesin reddedildi (#1910): jeton silinir, Xbox listesi yerine yeniden giriş istenir.
            SubtitleLog.Write(MicrosoftSignIn.LogLine);
            SignInExpired?.Invoke();
            throw new InvalidOperationException(MicrosoftSignIn.Message(Localizer.Current), error);
        }
        if (result.TryGetProperty("userToken", out var refreshed)) TokenUpdated?.Invoke(refreshed.GetRawText());
        return result.GetProperty("consoles").EnumerateArray().Select(item => new XboxConsole(
            item.GetProperty("id").GetString()!, item.GetProperty("name").GetString() ?? "Xbox",
            item.GetProperty("model").GetString() ?? "Xbox", item.GetProperty("streamingEnabled").GetBoolean())).ToArray();
    }

    public CouchSubs.RemotePlay.IStreamSession MakeStream(XboxConsole console, string token, bool legacyFrameRate, bool playAudio) =>
        new XboxStreamSession(bridge, console, token, refreshed => TokenUpdated?.Invoke(refreshed), legacyFrameRate, playAudio,
            () => SignInExpired?.Invoke());

    public void Dispose() => bridge.Dispose();
}
