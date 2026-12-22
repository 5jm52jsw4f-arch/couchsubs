// SPDX-License-Identifier: AGPL-3.0-only

using CouchSubs.Core;
using CouchSubs.Core.LgTv;

namespace CouchSubs.Shell;

/// <summary>TV uygulaması kurulamayınca gösterilen metin: ne yapılacağı, ayrıntı ve (Samsung'da) gönderilecek günlük.</summary>
public static class TvAppMessages
{
    /// <summary>Samsung'u tam yeniden başlatma: güç tuşu TV Samsung logosuyla yeniden açılana kadar basılı tutulur; TV kapanınca
    /// bırakılırsa yalnız bekleme moduna geçer ve sdb açılmaz (#524, #484).</summary>
    public const string RestartTip =
        "To restart a Samsung TV fully, hold the power button on the remote until the TV turns off and comes back on with the Samsung logo (about 5 seconds), or unplug it for 30 seconds. Letting go when it turns off only puts it on standby.";

    /// <summary>TV uygulaması açıkken Samsung kendi kendine başka kaynağa geçiyorsa (HDMI-CEC).</summary>
    public const string SourceSwitchTip =
        "If the TV keeps switching to HDMI 1 or another source while the CouchSubs TV app is open, turn off Anynet+ (HDMI-CEC) and Auto Source Switching on the TV: Settings › All Settings › Connection › External Device Manager.";

    /// <summary>TV'deki Host PC IP bu bilgisayarınki değil: iki adres ve ne yapılacağı (#343).</summary>
    public const string HostPcMismatchMessage =
        "The TV's Host PC IP is %1$@, but this computer's address is %2$@. In the TV's Developer Mode window, set Host PC IP to %2$@ and restart the TV fully (hold the power button until the Samsung logo appears, about 5 seconds).";

    /// <summary>Samsung bağlantı hatalarında Host PC IP'ye yazılacak adres.</summary>
    public const string ComputerAddressLine = "This computer's address (Host PC IP): %@";
    /// <summary>Samsung kurulum bağlantısı reddedilince ("IP hatası", #1158): menü, iki ayar ve bu cihazın adresi tek satırda.</summary>
    public const string HostPcStepsLine = "On the TV: Apps › press 1 2 3 4 5 › Developer mode On, Host PC IP = this device's IP (%@), then restart the TV.";
    /// <summary>Bu bilgisayarın Host PC IP için gösterilenden başka ev ağı adresleri varsa (Wi-Fi ve Ethernet ikisi de bağlı).</summary>
    public const string OtherAddressesLine = "If the TV does not accept this address, try one of this computer's other addresses: %@";

    /// <summary>
    /// TV'de CouchSubs'ın kimliğiyle (Android paket adı, LG uygulama kimliği, Samsung paket kimliği) başka bir uygulama kurulu.
    /// Soru penceresinin başlığı, metni ve düğmeleri; Mac, iPhone ve Android'dekiyle aynı.
    /// </summary>
    public const string ForeignAppTitle = "Another App Is Installed";
    public const string ForeignAppMessage = "Another app on this TV is using the CouchSubs identity. Remove it and install CouchSubs?";
    public const string ForeignAppConfirm = "Remove And Install";
    public const string ForeignAppCancel = "Cancel";

    /// <summary>LG: Key Server yanıt veriyor ama 9922 reddediyor (#200, #1116); Mac, iPhone ve Android'dekiyle aynı.</summary>
    public const string DevConnectionClosedMessage =
        "Developer mode looks on (the TV's Key Server answers), but the TV refuses the install connection. Unplug the TV for 30 seconds and plug it back in (or press RESTART in the Developer Mode app), then open the Developer Mode app, check that Dev Mode Status is on, turn on Key Server and try again. On some TVs that use webOS Hub this connection may be closed in the TV's software; the TV app then cannot be installed this way.";

    /// <summary>Kayıtlı adreste TV hiç yanıt vermiyor ve ağda da bulunamadı (TvReach; Mac, iPhone ve Android ile aynı).</summary>
    public const string TvNotRespondingMessage = "The TV isn't responding at this address (is it on and on the same network?)";

    /// <summary>Eşli TV kartında "TV'yi Eşleştir" ya da "Deneme Altyazısı Gönder" TV'ye ulaşamayınca (adres yazılır).</summary>
    public const string TvNotRespondingAtMessage = "The TV isn't responding at %@. Its address may have changed.";

    /// <summary>LG "ipk verified failed" (-5) ve TV'nin saati çok geride; Mac, iPhone ve Android'dekiyle aynı.</summary>
    public const string LgClockWrongMessage =
        "The TV's date and time are wrong, so it rejected the TV app package (ipk verified failed). On the TV, open Settings › General › System › Time & Timer › Time, turn off Set Automatically, enter today's date and time, then restart the TV and try again.";

    /// <summary>LG "ipk verified failed" (-5), TV'nin saati yerinde ya da okunamadı; Mac, iPhone ve Android'dekiyle aynı.</summary>
    public const string LgVerifyFailedMessage =
        "The TV could not verify the TV app package (ipk verified failed). Check that the TV's date and time are right (Settings › General › System › Time & Timer), unplug the TV for 30 seconds, plug it back in and try again. If it fails again, send us the reason below.";

    /// <summary>
    /// Android 11+ kablosuz hata ayıklama (#1433): TV bu bilgisayarı tanımıyor / eşleme olmadı / 5555 kapalı. Telefonlardaki
    /// kurulum ekranının metinleriyle aynı anlam; Mac'tekiyle aynı.
    /// </summary>
    public const string NotPairedMessage =
        "The TV does not know this computer. With wireless debugging, pair first: press “Pair device with pairing code” on the TV, type the address and the code from that window and try again.";
    public const string PairingFailedMessage =
        "Pairing failed: the code is wrong or the pairing window on the TV closed. Open the window again, type the new code and port and try again.";
    public const string LegacyPortClosedMessage =
        "If the TV runs Android 11 or later (for example a Google TV), its USB/network debugging port (5555) may be closed: turn on Developer options › Wireless debugging on the TV and use Connect with a pairing code below.";

    /// <summary>
    /// Android TV: TV'deki CouchSubs Google Play'den kurulmuş ve eski (22 Ara); kaldırılmaz, güncellemesi TV'deki Play Store'dan.
    /// Mac'teki playUpdate metniyle aynı.
    /// </summary>
    public const string PlayUpdateMessage =
        "CouchSubs on the TV was installed from Google Play, so it is updated from the Play Store on the TV too. Open the Play Store on the TV, search for “CouchSubs” and choose Update (a new version can take a few hours to show up on Play). Only the TV app this computer installs has Overlay mode: if you want it, uninstall CouchSubs on the TV (Settings › Apps › See all apps › CouchSubs › Uninstall) and install it here again.";

    /// <summary>Android TV'ye ulaşılamadı: TV uygulaması Play Store'dan kurulduysa hata ayıklama gerekmez (Mac ile aynı).</summary>
    public const string PlayStoreHint = "If you installed the TV app from the Play Store on the TV, update it from the Play Store too; no debugging is needed.";

    /// <summary>Hata iletisinin sonunda günlük dosyasını söyleyen satır.</summary>
    public const string SendLogLine = "If this keeps happening, send us this file: %@";

    /// <param name="samsungLog">Kurulum günlüğünün yolu; üç markanın hatalarında da metnin sonunda yazar (önceden yalnız Samsung).</param>
    /// <param name="computerAddress">TV'nin göreceği bu bilgisayar adresi; Samsung "TV kabul etmedi" hatasında yazılır.</param>
    public static string Problem(TvAppState state, TvBrand brand, Localizer text, string samsungLog, string? computerAddress = null)
    {
        if (state.Error is not { } error) return "";
        // Soru penceresinin metni; "Vazgeç"ten sonra kartta da bu kalır ("Yeniden dene" yine sorar).
        if (error == DevModeError.ForeignApp) return text[ForeignAppMessage];
        var samsung = brand == TvBrand.Samsung;
        if (error == DevModeError.HostPcMismatch)
            // Adres modemde her seferinde değişiyorsa (X, 3 kişi) kalıcı çözüm: sabit IP (Mac kartıyla aynı).
            return text.Format(HostPcMismatchMessage, state.HostPcIp ?? "?", state.ComputerAddress ?? computerAddress ?? "?")
                + "\n\n" + text[TvOpenText.FixedAddressHint];
        var result = text[Key(error, brand)];
        // LG "ipk verified failed" (-5): saat yerindeyse de ne yapılacağı söylenir (Mac, iPhone, Android aynı).
        if (brand == TvBrand.Lg && error == DevModeError.InstallFailed && state.Reason is { } verify && DevModeInstaller.IsPackageVerifyFailure(verify))
            result = text[LgVerifyFailedMessage];
        if (samsung && error == DevModeError.Unreachable && !string.IsNullOrWhiteSpace(computerAddress))
            result += "\n\n" + text.Format(ComputerAddressLine, computerAddress);
        if (samsung && error == DevModeError.Unreachable)
            result += "\n\n" + text.Format(HostPcStepsLine, string.IsNullOrWhiteSpace(computerAddress) ? "?" : computerAddress);
        // Android TV'ye ulaşılamadı: yeni TV'lerde 5555 kapalıdır, çözüm kablosuz hata ayıklama (#1433; Mac ile aynı).
        if (brand == TvBrand.AndroidTv && error == DevModeError.Unreachable)
            // Play Store'dan kurulmuş TV uygulamasında hata ayıklama gerekmez (22 Ara; Mac ile aynı).
            result += "\n\n" + text[LegacyPortClosedMessage] + "\n\n" + text[PlayStoreHint];
        if (state.Reason is { } reason)
            result += $"\n\n{text[samsung ? "Details:" : "TV says:"]} {reason}";
        if (!samsung) return result + "\n\n" + text.Format(SendLogLine, samsungLog);
        if (error is DevModeError.InstallFailed or DevModeError.CertificateRejected)
            result += "\n\n" + text["If the TV shows “Server under maintenance”, it cannot reach Samsung's servers: check the TV's internet connection and its date and time, restart the TV and try again."];
        // TV'nin kendi "Samsung sunucusuna bağlanılamıyor (AS400)" uyarısı (Samsung 7 Series 2018, 21 Kas; Mac/iPhone/Android ile aynı).
        if (error is DevModeError.Unreachable or DevModeError.InstallFailed or DevModeError.CertificateRejected)
            result += "\n\n" + text[TvOpenText.SamsungServerHint];
        // Samsung kısa basışta yalnız bekleme moduna geçer; "yeniden başlatın" diyen hatalarda nasıl yapılacağı yazılır.
        if (error is DevModeError.Unreachable or DevModeError.InstallFailed or DevModeError.CertificateRejected)
            result += "\n\n" + text[RestartTip];
        // TV kurulum sırasında HDMI-CEC yüzünden başka kaynağa geçerse bağlantı kopar.
        if (error is DevModeError.ConnectionLost)
            result += "\n\n" + text[SourceSwitchTip];
        return result + "\n\n" + text.Format(SendLogLine, samsungLog);
    }

    /// <summary>LG'de eşleşme bağlantısı kurulamadı (Mac/iPhone TVStep ile aynı katalog anahtarı; #1725).</summary>
    public const string LgConnectAppsMessage =
        "The TV did not accept the connection. On the TV, turn on LG Connect Apps (Settings › Network; on newer TVs it is called Mobile TV On), make sure the TV is on and on the same network, then press Connect again.";

    /// <summary>
    /// TV'ye bağlanılamayınca ne yapılacağı. Samsung'da izin kutusu süresinde onaylanmadıysa ya da TV reddettiyse bunu
    /// söyler; önceden hepsi "TV yanıt vermedi" diyordu ve kullanıcı kutu çıkana kadar körlemesine yeniden deniyordu.
    /// </summary>
    public static string PairingProblem(Exception error, TvBrand brand, Localizer text)
    {
        const string noAnswer = "The TV did not respond. Make sure it is on and on the same network.";
        if (brand == TvBrand.Samsung)
        {
            if (error is SsapException { Reason: "rejected" })
                return text["The TV refused the connection. Allow CouchSubs in Settings › General › External Device Manager › Device Connection Manager › Device List on the TV, then press Connect again."];
            // Bağlantı kuruldu ama izin 60 saniyede gelmedi (ya da TV bekletip kapattı).
            if (error is OperationCanceledException || error is SsapException { Reason: "cannot connect" })
                return text["The TV's permission box was not accepted within 60 seconds. If no box appeared, open the TV's home screen and press Connect again. If CouchSubs was denied before, allow it in Settings › General › External Device Manager › Device Connection Manager › Device List."];
            return text[noAnswer];
        }
        // LG kumanda kapıları (3001/3000) bağlanmadı: webOS'ta LG Connect Apps (yeni TV'lerde Mobile TV On) kapalıyken TV
        // bağlantıyı kabul etmez, izin sorusu hiç çıkmaz (#1725, OLED55B7V-Z webOS 3.5; ayar açılınca eşleşti).
        if (brand == TvBrand.Lg && error is SsapException { Reason: "cannot connect" }) return text[LgConnectAppsMessage];
        // TV yanıt verdi ama reddetti ya da süre doldu: gerçek nedeni göster.
        return error is SsapException ssap && ssap.Reason != "cannot connect" ? $"{text[noAnswer]} ({ssap.Reason})" : text[noAnswer];
    }

    /// <summary>Hatanın ne yapılacağını söyleyen metninin anahtarı (İngilizcesi).</summary>
    public static string Key(DevModeError error, TvBrand brand) => error switch
    {
        DevModeError.KeyServerOff => "Key Server is off. Turn it on in the Developer Mode app and keep the app on screen.",
        DevModeError.WrongPassphrase => "The passphrase is not correct. Check it on the TV screen.",
        DevModeError.KeyRefused => "The TV refused the key. Open Key Server and type the passphrase again.",
        DevModeError.Unreachable when brand == TvBrand.Samsung =>
            "The TV did not accept this computer. In the TV's Developer Mode window, check that Host PC IP is this computer's address, then restart the TV.",
        DevModeError.HostPcMismatch => HostPcMismatchMessage,
        DevModeError.Unreachable => "The TV did not respond. Make sure it is on and on the same network.",
        DevModeError.NotPaired => NotPairedMessage,
        DevModeError.PairingFailed => PairingFailedMessage,
        DevModeError.DevConnectionClosed => DevConnectionClosedMessage,
        DevModeError.TvNotResponding => TvNotRespondingMessage,
        DevModeError.ToolMissing => "Windows' OpenSSH Client is missing. Add it in Settings › System › Optional features and try again.",
        DevModeError.TooOld => "This Samsung TV is too old for the CouchSubs TV app (2016 models and later are supported).",
        DevModeError.SignInFailed => "Samsung sign-in did not complete. Try again and finish signing in on the page that opens.",
        DevModeError.CertificateFailed => "Samsung did not issue the signing certificate. Try again in a few minutes.",
        DevModeError.NotApproved => "Debugging was not allowed on the TV. Try again and choose Allow on the TV.",
        DevModeError.NotEnoughSpace => "The TV is out of free space. Remove an app you do not use from the TV and try again.",
        DevModeError.CertificateMismatch =>
            "A CouchSubs TV app signed on another computer is still on the TV and could not be removed. On the TV, open Apps, select CouchSubs, delete it and try again.",
        DevModeError.CertificateRejected =>
            "The TV did not accept the signing certificate. Make sure the TV is connected to the internet (it checks the certificate with Samsung) and its date and time are right (Settings › General › System Manager › Time), then try again. CouchSubs gets a new certificate, so you sign in to Samsung once more.",
        DevModeError.TvClockWrong when brand == TvBrand.Lg => LgClockWrongMessage,
        DevModeError.TvClockWrong =>
            "The TV's clock is behind, so the new certificate is not valid for it yet. Set the TV's date and time (Settings › General › System Manager › Time) or wait a few minutes, then try again.",
        DevModeError.PackageBlocked =>
            "The TV refuses CouchSubs because an earlier CouchSubs is still registered on it (Tizen error 118, -22), even if it no longer appears among the apps. If CouchSubs is among the TV's apps, delete it there and try again. Otherwise reset Smart Hub (Settings › Support › Device Care › Self Diagnosis › Reset Smart Hub; menu names differ a little by model) and try again. Resetting Smart Hub also removes the other apps you downloaded.",
        DevModeError.ConnectionLost =>
            "The connection to the TV dropped during the install. Keep the TV on and on the same network as this computer, then try again.",
        DevModeError.ForeignApp => ForeignAppMessage,
        DevModeError.PlayUpdate => PlayUpdateMessage,
        _ => "The TV app could not be installed. Try again; if it fails again, send us the reason below.",
    };
}
