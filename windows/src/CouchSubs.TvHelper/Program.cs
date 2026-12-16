// SPDX-License-Identifier: AGPL-3.0-only
// Mac uygulamasının Samsung ve Android TV kurulumu için çağırdığı yardımcı. Windows uygulaması aynı kitaplığı
// (CouchSubs.TvInstall) doğrudan kullanır. Her satır bir JSON olaydır:
//   {"event":"progress","step":"signing"}   {"event":"login","url":"https://…"}   {"event":"approve"}
//   {"event":"done","version":"0.7.0","installed":true}   {"event":"error","code":"Unreachable","message":"…"}
//   {"event":"found","hosts":["192.168.1.40"]}

using System.IO.Compression;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json.Nodes;
using CouchSubs.TvInstall;
using CouchSubs.TvInstall.Android;
using CouchSubs.TvInstall.Samsung;
using TizenSdb.SigningManager;

// TizenInstaller konsola yazar ve kurulum sırasında Console.Out yakalanır; olaylar her zaman gerçek çıktıya gider.
var output = new StreamWriter(Console.OpenStandardOutput()) { AutoFlush = true };
var gate = new object();

void Emit(string name, params (string Key, JsonNode? Value)[] fields)
{
    var json = new JsonObject { ["event"] = name };
    foreach (var (key, value) in fields) json[key] = value;
    lock (gate) output.WriteLine(json.ToJsonString());
}

string Option(string name) =>
    args.SkipWhile(a => a != name).Skip(1).FirstOrDefault()
    ?? throw new ArgumentException($"{name} eksik");

string? OptionalArg(string name) => args.SkipWhile(a => a != name).Skip(1).FirstOrDefault();

// Kurulum günlüğü (Mac: ~/Library/Logs/CouchSubs/tvinstall.log); verilmezse yazılmaz.
var log = new InstallLog(args.SkipWhile(a => a != "--log").Skip(1).FirstOrDefault());

using var cancel = new CancellationTokenSource();
Console.CancelKeyPress += (_, e) => { e.Cancel = true; cancel.Cancel(); };
// Mac uygulaması kapanırsa yardımcı da kapansın: girdi kapanınca iptal et.
_ = Task.Run(async () =>
{
    try { await Console.OpenStandardInput().CopyToAsync(Stream.Null); } catch (IOException) { }
    if (args.Contains("--exit-with-input")) cancel.Cancel();
});

try
{
    switch (args.FirstOrDefault())
    {
        case "android-scan":
        {
            var hosts = await AndroidTvInstaller.ScanAsync(cancellationToken: cancel.Token);
            Emit("found", ("hosts", new JsonArray([.. hosts.Select(h => (JsonNode?)JsonValue.Create(h))])));
            return 0;
        }

        case "android-install":
        {
            void Approve() => Emit("approve");
            // Kablosuz hata ayıklama (Android 11+, #1433): --port TV'de yazan bağlantı portu, --pair-port eşleme penceresinin
            // portu; 6 haneli kod komut satırında görünmesin diye COUCHSUBS_ADB_PAIR_CODE ortam değişkeninden okunur ve
            // günlüğe yazılmaz. --port yoksa 5555 ya da bu TV'nin hatırlanan kablosuz hata ayıklama portu.
            var host = Option("--host");
            var keyDirectory = Option("--key-dir");
            var port = int.TryParse(OptionalArg("--port"), out var given) && given is > 0 and <= 65535
                ? given : await AdbWireless.PortForAsync(host, keyDirectory, log: log.Write);
            var pairCode = Environment.GetEnvironmentVariable("COUCHSUBS_ADB_PAIR_CODE") is { } code ? AdbPairing.Digits(code) : "";
            AdbPairingCode? pairing = int.TryParse(OptionalArg("--pair-port"), out var pairPort) && pairPort is > 0 and <= 65535 && pairCode.Length > 0
                ? new AdbPairingCode(pairPort, pairCode) : null;
            var installer = new AndroidTvInstaller(host, keyDirectory, port)
            {
                Pairing = pairing,
                OnApprovalNeeded = Approve,
                // TV'de Play sayfası açılmaz (PlayListed verilmez): Play'deki sürüm geride, Play kopyası başka anahtarla
                // imzalı; Play'den kurulunca TV eski sürümde kalıp hep "güncelle" deniyordu (16 Ara). APK ile kurulur.
                OnPlayOpened = () => Emit("progress", ("step", "play")),
                // --replace-foreign: kullanıcı "Kaldırıp Kur" dedi; yoksa başka imzalı uygulamada ForeignApp hatası döner.
                ReplaceForeign = args.Contains("--replace-foreign"),
            };
            // TV'den kaldırılıp kaydı kalan uygulama da kurulur; --open: güncel uygulama da açılır ("yeniden kur").
            var (version, installed) = await AndroidTvApp.EnsureInstalledAsync(installer, host, keyDirectory,
                Option("--package"), Option("--version"), args.Contains("--open"), Approve, log.Write, cancel.Token);
            Emit("done", ("version", version), ("installed", installed));
            return 0;
        }

        case "android-pair":
        {
            // Yalnız eşleme (#1433): formda bağlantı portu yok ve Mac ağda bulamadı. Kod COUCHSUBS_ADB_PAIR_CODE'dan.
            var pairCode = Environment.GetEnvironmentVariable("COUCHSUBS_ADB_PAIR_CODE") is { } given ? AdbPairing.Digits(given) : "";
            if (!int.TryParse(Option("--pair-port"), out var pairPort) || pairPort is <= 0 or > 65535 || pairCode.Length == 0)
                throw new ArgumentException("--pair-port ya da kod eksik");
            await AdbWireless.PairOnlyAsync(Option("--host"), new AdbPairingCode(pairPort, pairCode), Option("--key-dir"), log.Write, cancel.Token);
            Emit("done", ("version", ""), ("installed", false));
            return 0;
        }

        case "android-open":
        {
            // Çeviri başlarken Mac'in bekçisi kurulu TV uygulamasını Mac'in adresiyle açar; TV onay sorarsa beklenmez
            // (NotApproved), ADB kapalıysa Unreachable.
            // --restart: uygulama çalışıyor ama bağlanmadı; kapatılıp (am force-stop) temiz açılır (Samsung'daki samsung-open
            // --restart ile aynı, #1248).
            var started = await AndroidTvInstaller.OpenAsync(Option("--host"), Option("--key-dir"),
                args.SkipWhile(a => a != "--params").Skip(1).FirstOrDefault(), args.Contains("--restart"), log: log.Write,
                cancellationToken: cancel.Token);
            Emit("done", ("version", started), ("installed", true));
            return 0;
        }

        case "samsung-install":
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromMinutes(1) };
            var installer = new SamsungTvInstaller(Option("--host"), Option("--profiles"), new SamsungCertificates(http, log))
            {
                Log = log,
                Progress = step => Emit("progress", ("step", step)),
                ReplaceForeign = args.Contains("--replace-foreign"),
                // Tarayıcıyı Mac uygulaması açar; giriş geri dönüşünü burası dinler.
                SignIn = token => SamsungLogin.SignInAsync(url =>
                {
                    log.Write($"Giriş sayfası açılsın diye Mac uygulamasına gönderildi: {url}");
                    Emit("login", ("url", url));
                }, TimeSpan.FromMinutes(10), token),
            };
            // TV'deki sürüm yeniyse kurulmaz; Mac uygulaması TV'deki sürümü saklar.
            var (version, installed) = await installer.EnsureInstalledAsync(Option("--package"), Option("--version"), cancel.Token);
            Emit("done", ("version", version), ("installed", installed));
            return 0;
        }

        case "samsung-open":
        {
            // Bekçi kurulu TV uygulamasını geliştirici bağlantısıyla (sdb, was_execute) açar; "installed" uygulama çalışıyor
            // mu, "state" TV'nin yanıtı (launched: yeni açıldı, resumed: zaten çalışıyordu, failed). --restart: önce kapatır.
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
            var installer = new SamsungTvInstaller(Option("--host"), Option("--profiles"), new SamsungCertificates(http, log)) { Log = log };
            var opened = await installer.OpenAsync(args.Contains("--restart"), cancel.Token);
            Emit("done", ("version", ""), ("installed", opened != SamsungAppLaunch.Failed), ("state", opened.ToString().ToLowerInvariant()));
            return 0;
        }

        case "self-test":
            // Yayın derlemesinde XML imzasının AOT ile çalıştığını doğrular (scripts/build-tv-helper.sh).
            await SelfTestAsync();
            Emit("done", ("version", "self-test"), ("installed", false));
            return 0;

        default:
            Console.Error.WriteLine("kullanım: couchsubs-tv-helper android-scan | android-install --host IP --package APK --version V --key-dir DİZİN [--port P] [--pair-port P (kod: COUCHSUBS_ADB_PAIR_CODE)] [--open] [--replace-foreign] | android-pair --host IP --key-dir DİZİN --pair-port P (kod: COUCHSUBS_ADB_PAIR_CODE) | android-open --host IP --key-dir DİZİN [--params JSON] [--restart] | samsung-install --host IP --package WGT --version V --profiles DİZİN [--log DOSYA] [--replace-foreign] | samsung-open --host IP --profiles DİZİN [--log DOSYA] [--restart] | self-test");
            return 2;
    }
}
catch (AndroidInstallException error)
{
    Emit("error", ("code", error.Error.ToString()), ("message", error.Message));
    return 1;
}
catch (SamsungInstallException error)
{
    Emit("error", ("code", error.Error.ToString()), ("message", error.Detail ?? error.Error.ToString()));
    return 1;
}
catch (TvStepTimeoutException error)
{
    // Android TV kurulumu iki denemede de takıldı: Mac "Kurulum sırasında TV bağlantısı koptu" ve "Tekrar dene" gösterir.
    Emit("error", ("code", "ConnectionLost"), ("message", TvStall.GaveUp(error)));
    return 1;
}
catch (Exception error) when (error is not OperationCanceledException)
{
    // Beklenmeyen hata da sessiz kalmasın: türü ve iletisi kullanıcıya, yığın günlüğe.
    log.Write($"Yardımcıda beklenmeyen hata: {error}");
    Emit("error", ("code", "InstallFailed"), ("message", $"{error.GetType().Name}: {error.Message}"));
    return 1;
}

static async Task SelfTestAsync()
{
    var dir = Directory.CreateTempSubdirectory("couchsubs-selftest").FullName;
    try
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=CouchSubs self-test", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var withKey = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        var p12 = Path.Combine(dir, "test.p12");
        await File.WriteAllBytesAsync(p12, new X509Certificate2Collection { withKey }.ExportPkcs12(
            new PbeParameters(PbeEncryptionAlgorithm.TripleDes3KeyPkcs12, HashAlgorithmName.SHA1, 2048), "x"));
        // Kayıtlı sertifikanın okunduğunu da sına: macOS'ta okunamayınca ikinci kurulumdan itibaren her kurulum
        // genel hatayla duruyordu.
        File.Copy(p12, Path.Combine(dir, "author.p12"));
        File.Copy(p12, Path.Combine(dir, "distributor.p12"));
        await File.WriteAllTextAsync(Path.Combine(dir, "password.txt"), "x");
        if (!SigningProfile.In(dir).IsValid(DateTime.UtcNow.AddHours(-23)))
            throw new InvalidOperationException("kayıtlı sertifika okunamadı");
        var wgt = Path.Combine(dir, "app.wgt");
        using (var zip = ZipFile.Open(wgt, ZipArchiveMode.Create))
        {
            await using var entry = zip.CreateEntry("config.xml").Open();
            await entry.WriteAsync("<widget/>"u8.ToArray());
        }
        await TizenWgtSigner.ReSignWgtWithCertsInPlace(wgt, p12, p12, "x");
        using var signed = ZipFile.OpenRead(wgt);
        if (signed.GetEntry("author-signature.xml") is null || signed.GetEntry("signature1.xml") is null)
            throw new InvalidOperationException("imza dosyaları oluşmadı");
    }
    finally
    {
        Directory.Delete(dir, recursive: true);
    }
    // Kablosuz hata ayıklama: SPAKE2 iki tarafta aynı anahtarı verir, TLS sertifikası (BouncyCastle) AOT'ta da üretilir.
    var alice = new Spake2(alice: true, "123456"u8.ToArray());
    var bob = new Spake2(alice: false, "123456"u8.ToArray());
    if (alice.Finish(bob.Message) is not { } shared || !shared.AsSpan().SequenceEqual(bob.Finish(alice.Message)))
        throw new InvalidOperationException("SPAKE2 anahtarları eşleşmedi");
    using var adbKey = RSA.Create(2048);
    if (AdbTlsClient.SelfSignedCertificate(adbKey).Length == 0) throw new InvalidOperationException("ADB TLS sertifikası üretilmedi");
    using var cipher = new AdbPairing.PairingCipher(shared);
    if (cipher.Encrypt([1, 2, 3]).Length != 19) throw new InvalidOperationException("AES-GCM");
}
