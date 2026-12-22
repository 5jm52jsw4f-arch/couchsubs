// SPDX-License-Identifier: AGPL-3.0-only

using System.ComponentModel;
using CouchSubs.App.Theme;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using CouchSubs.Core;
using CouchSubs.Core.LgTv;
using CouchSubs.Shell;

namespace CouchSubs.App.Views.Steps;

/// <summary>TV uygulamasını geliştirici moduyla kurma adımları (LG, Samsung, Android TV). Yapılacak bir şey yoksa görünmez.</summary>
public partial class TvAppCard : UserControl
{
    // Kullanıcı TV'de geliştirici modunu açınca kendiliğinden devam eder.
    private readonly DispatcherTimer devModeWatch = new() { Interval = TimeSpan.FromSeconds(3) };
    private AppController? controller;

    public TvAppCard()
    {
        InitializeComponent();
        devModeWatch.Tick += async (_, _) =>
        {
            if (controller is not null) await controller.RefreshTvAppAsync();
        };
        Loaded += (_, _) =>
        {
            controller = DataContext as AppController;
            if (controller is null) return;
            controller.PropertyChanged += OnChanged;
            System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += OnNetworkChanged;
            Show(controller.TvApp);
        };
        Unloaded += (_, _) =>
        {
            devModeWatch.Stop();
            System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged -= OnNetworkChanged;
            if (controller is not null) controller.PropertyChanged -= OnChanged;
        };
    }

    private void OnChanged(object? sender, PropertyChangedEventArgs e)
    {
        // Tv: TV adresi değişince Samsung adımındaki "Host PC IP" de yeniden seçilir.
        if (e.PropertyName is nameof(AppController.TvApp) or nameof(AppController.DevModeHoursLeft) or nameof(AppController.Tv)
            or nameof(AppController.CanReinstallTvApp))
            Dispatcher.Invoke(() => Show(controller!.TvApp));
    }

    /// <summary>Wi-Fi değişti, VPN açıldı/kapandı: gösterilen "Host PC IP" eski adreste kalmasın.</summary>
    private void OnNetworkChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        if (controller is not null) Show(controller.TvApp);
    });

    private static Visibility Visible(bool shown) => shown ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// TV henüz eşleşmemişken ön koşul listesinin markası (bulunan ilk TV; Mac TVSetupStep.needsChecklist). Null ise liste
    /// yalnız TV uygulaması durumuna göre görünür.
    /// </summary>
    public TvBrand? FallbackBrand
    {
        get => fallbackBrand;
        set
        {
            if (fallbackBrand == value) return;
            fallbackBrand = value;
            if (controller is not null) Show(controller.TvApp);
        }
    }

    private TvBrand? fallbackBrand;

    /// <summary>
    /// Kart bu sayfada gösterilebilir mi (Ayarlar › Çıkış Ekranları: altyazı TV'de gösteriliyorsa). False ise yapılacak iş
    /// olsa da görünmez. Kart başka bir kartın içine konmaz; gizlenince arkada boş kart kalmasın.
    /// </summary>
    public bool Shown
    {
        get => (bool)GetValue(ShownProperty);
        set => SetValue(ShownProperty, value);
    }

    public static readonly DependencyProperty ShownProperty = DependencyProperty.Register(nameof(Shown), typeof(bool), typeof(TvAppCard),
        new PropertyMetadata(true, (d, _) => ((TvAppCard)d).Refresh()));

    private void Refresh()
    {
        if (controller is not null) Show(controller.TvApp);
        else if (!Shown) Visibility = Visibility.Collapsed;
    }

    private void Show(TvAppState state)
    {
        var text = Localizer.Current;
        var paired = controller?.Tv is not null;
        var brand = controller?.Tv?.Brand ?? fallbackBrand ?? TvBrand.Lg;
        var devModeOff = state.Kind == TvAppKind.DevModeOff;
        // TV bu bilgisayarı kabul etmediyse de adımlar (Host PC IP satırı bu bilgisayarın adresiyle) görünür (#343).
        var hostPcProblem = state.Kind == TvAppKind.Failed && state.Error is DevModeError.Unreachable or DevModeError.HostPcMismatch;
        // Eşleşmeden önce, bulunan TV'nin markasına göre ön koşullar (yalnız maddeler; parola alanı eşleşince).
        var preview = !paired && fallbackBrand is not null && state.Kind == TvAppKind.Unknown;
        LgSteps.Visibility = Visible((devModeOff || preview) && brand == TvBrand.Lg);
        SamsungSteps.Visibility = Visible((devModeOff || hostPcProblem || preview) && brand == TvBrand.Samsung);
        AndroidSteps.Visibility = Visible((devModeOff || preview) && brand == TvBrand.AndroidTv);
        // Kablosuz hata ayıklama formu (#1433): eşli Android TV'de hata ayıklama kapalı görünürken ya da bağlantı/eşleme
        // hatasında. Adres alanı boşsa TV'nin adresiyle dolar (port TV'den yazılır).
        var wireless = paired && brand == TvBrand.AndroidTv && (devModeOff || (state.Kind == TvAppKind.Failed && ShowsWirelessFor(state.Error)));
        WirelessSteps.Visibility = Visible(wireless);
        if (wireless && WirelessAddress.Text.Length == 0 && controller?.Tv?.Host is { Length: > 0 } tvHost) WirelessAddress.Text = tvHost;
        if (!wireless) WirelessProblem.Visibility = Visibility.Collapsed;
        HostUnit.Visibility = SamsungSteps.Visibility;
        AndroidChoice.Visibility = Visible(state.Kind == TvAppKind.ChooseAndroidTv);
        AndroidHosts.Children.Clear();
        var choices = state.Kind == TvAppKind.ChooseAndroidTv && state.Hosts is { } found ? found : Array.Empty<string>();
        foreach (var host in choices)
        {
            var choose = new Button
            {
                HorizontalAlignment = HorizontalAlignment.Left,
                Content = text["Install on the TV at %@"].Replace("%@", host),
            };
            choose.SetResourceReference(StyleProperty, "CompactButton");
            choose.Click += async (_, _) =>
            {
                if (controller is not null) await controller.ChooseAndroidTvAsync(host);
            };
            AndroidHosts.Children.Add(choose);
        }
        // Parola alanı LG'nin geliştirici modu adımlarında da görünür: CouchSubs geliştirici modunu göremese de TV'de Key
        // Server ve parola açıksa kullanıcı takılmaz (#94). Anahtar ancak "TV'ye kur"a basılınca istenir.
        PassphraseArea.Visibility = Visible(state.Kind == TvAppKind.NeedsPassphrase || (devModeOff && brand == TvBrand.Lg));
        OpenAgain.Visibility = Visible(state.Kind == TvAppKind.SignIn);
        if (state.Kind != TvAppKind.SignIn) CopyLink.Content = text["Copy the link"];
        Retry.Visibility = Visible(state.Kind == TvAppKind.Failed);
        // Uygulama "hazır" görünüp TV'de yoksa ya da açılmıyorsa (TV uygulaması bağlı değil) yeniden kurulabilir.
        Reinstall.Visibility = Visible(state.Kind == TvAppKind.UpToDate && controller?.CanReinstallTvApp == true);
        SamsungHostStep.Text = text["3. Turn Developer mode On, type this computer's address as Host PC IP: %@ and press OK."]
            .Replace("%@", controller?.ComputerAddress ?? "?");
        HostAddress.Text = controller?.ComputerAddress ?? "?";
        HostUnit.Title = text["This computer's address (Host PC IP): %@"].Replace("%@", "").TrimEnd(' ', ':');
        // Wi-Fi ve Ethernet ikisi de bağlıysa ya da birden çok ağ varsa diğer adresler de yazılır.
        HostUnit.Hint = brand == TvBrand.Samsung && controller?.OtherComputerAddresses is { Length: > 0 } others
            ? text.Format(TvAppMessages.OtherAddressesLine, string.Join(", ", others))
            : null;

        Status.Text = state.Kind switch
        {
            TvAppKind.Working => text["Installing the TV app…"],
            TvAppKind.UpToDate => string.Format(text["The TV app is ready (version %@)."].Replace("%@", "{0}"), state.Version),
            TvAppKind.DevModeOff => brand switch
            {
                TvBrand.Lg => text["The TV app is not installed. CouchSubs can install it once Developer Mode is on."],
                TvBrand.Samsung => text["The TV app is not installed. CouchSubs installs it once Developer Mode is on."],
                _ => text["The TV app is not installed. CouchSubs installs it over the network once debugging is on."],
            },
            TvAppKind.NeedsPassphrase => text["Developer Mode is on. One last step to install the TV app:"],
            TvAppKind.SignIn => text["The Samsung account page opened in your browser. Finish signing in there. If you do not see it, switch to the browser or press Open the page again."],
            TvAppKind.ApproveOnTv => text["Look at the TV: it asks whether to allow debugging from this computer."],
            TvAppKind.PressInstallOnTv => text["The Google Play page opened on the TV: press Install (or Update) with the TV remote. The app opens by itself once it is installed."],
            TvAppKind.ChooseAndroidTv => text["More than one Android TV with debugging on was found on the network. Which one is yours?"],
            _ => "",
        };
        Detail.Text = state.Kind switch
        {
            TvAppKind.SignIn => text["Samsung signs the app for your TV with your free Samsung account."] + " " +
                                text["No account? You can create a free one on the same page. If the browser asks to allow access to devices on your network, allow it."],
            TvAppKind.ApproveOnTv => text["Tick “Always allow from this computer” and choose Allow. The app then installs by itself."],
            TvAppKind.UpToDate when brand == TvBrand.Lg => controller?.DevModeHoursLeft is { } hours
                ? text["Developer Mode: %lld hours left. CouchSubs extends it by itself each time you use it."].Replace("%lld", hours.ToString())
                : text["CouchSubs extends Developer Mode by itself each time you use it."],
            TvAppKind.UpToDate when brand == TvBrand.Samsung => text[TvAppMessages.SourceSwitchTip],
            _ => "",
        };
        Detail.Visibility = Visible(Detail.Text.Length > 0);
        // Durum kartı yalnız bilgi veren ya da etkileşim gereken durumlarda (Hata kutusu ayrı).
        StatusCard.Visibility = Visible(state.Kind is TvAppKind.SignIn or TvAppKind.ApproveOnTv or TvAppKind.PressInstallOnTv
            or TvAppKind.ChooseAndroidTv or TvAppKind.NeedsPassphrase or TvAppKind.DevModeOff or TvAppKind.Working
            || (state.Kind == TvAppKind.UpToDate && (Detail.Text.Length > 0 || Reinstall.Visibility == Visibility.Visible)));
        Checklist.Visibility = Visible(LgSteps.Visibility == Visibility.Visible || SamsungSteps.Visibility == Visibility.Visible
            || AndroidSteps.Visibility == Visibility.Visible || PassphraseArea.Visibility == Visibility.Visible
            || WirelessSteps.Visibility == Visibility.Visible);
        // Hata kutusu: başlık (ne oldu) ve TvAppMessages'ın açıklaması (neden ve çözüm; paragraflar boş satırla ayrılır).
        ProblemBox.Title = state.Error is { } error ? text[ErrorTitle(error)] : null;
        ProblemBox.Message = TvAppMessages.Problem(state, brand, text, Services.LiveServices.TvInstallLogPath, controller?.ComputerAddress);
        ShowLog.Visibility = Visible(state.Error is not null);
        Visibility = Visible(Shown && (StatusCard.Visibility == Visibility.Visible || Checklist.Visibility == Visibility.Visible
            || ProblemBox.Visibility == Visibility.Visible));
        // Host PC IP düzeltilip TV yeniden başlayınca da kendiliğinden devam eder.
        if (devModeOff || (brand == TvBrand.Samsung && state.Error == DevModeError.HostPcMismatch)) devModeWatch.Start();
        else devModeWatch.Stop();
        if (state.Error == DevModeError.ForeignApp) Dispatcher.BeginInvoke(() => AskToReplaceForeign(state));
    }

    /// <summary>Kablosuz hata ayıklama formunun hata kutusunun altında da görüneceği hatalar (Mac TVAppState.showsWirelessForm).</summary>
    internal static bool ShowsWirelessFor(DevModeError? error) =>
        error is DevModeError.Unreachable or DevModeError.NotPaired or DevModeError.PairingFailed or DevModeError.TvNotResponding;

    /// <summary>Kurulum hatalarının kısa başlığı (ne oldu; Mac TVErrorTitle); ayrıntı ve çözüm TvAppMessages.Problem'de.</summary>
    private static string ErrorTitle(DevModeError error) => error switch
    {
        DevModeError.Unreachable or DevModeError.HostPcMismatch => "The TV Didn't Respond",
        DevModeError.DevConnectionClosed => "The TV Refused the Connection",
        DevModeError.TvNotResponding => "The TV Isn't Responding",
        DevModeError.KeyServerOff => "Key Server Is Off",
        DevModeError.WrongPassphrase => "Wrong Passphrase",
        DevModeError.KeyRefused => "The TV Refused the Key",
        DevModeError.TooOld => "This TV Is Too Old",
        DevModeError.SignInFailed => "Samsung Sign-In Didn't Complete",
        DevModeError.CertificateFailed => "No Signing Certificate",
        DevModeError.NotApproved => "Debugging Wasn't Allowed",
        DevModeError.NotEnoughSpace => "The TV Is Out of Space",
        DevModeError.CertificateMismatch => "An Old Copy Is on the TV",
        DevModeError.CertificateRejected => "The TV Rejected the Certificate",
        DevModeError.TvClockWrong => "The TV's Clock Is Behind",
        DevModeError.PackageBlocked => "The TV Blocks CouchSubs",
        DevModeError.ConnectionLost => "The Connection Dropped",
        DevModeError.ForeignApp => "Another App Is Installed",
        DevModeError.NotPaired => "The TV Doesn't Know This Computer",
        DevModeError.PairingFailed => "Pairing Didn't Work",
        DevModeError.PlayUpdate => "Update It From the TV's Play Store",
        _ => "The TV App Couldn't Be Installed",
    };

    /// <summary>Son sorulan ForeignApp durumu: kart her yenilendiğinde (ve iki kart birden açıksa) pencere bir kez çıkar.</summary>
    private static TvAppState? askedForeign;

    /// <summary>
    /// TV'de CouchSubs'ın kimliğiyle başka uygulama var: kaldırıp CouchSubs'ı kurmak için onay ister. "Vazgeç"te hiçbir şey
    /// silinmez; kartta aynı metin ve "Yeniden dene" kalır.
    /// </summary>
    private async void AskToReplaceForeign(TvAppState state)
    {
        if (ReferenceEquals(askedForeign, state) || controller is null || !ReferenceEquals(controller.TvApp, state)) return;
        askedForeign = state;
        var text = Localizer.Current;
        // Açılır kart: "Kaldırıp Kur" amber ana eylem, "Vazgeç" ikincil.
        var replace = Controls.DesignDialog.Confirm(Window.GetWindow(this), text[TvAppMessages.ForeignAppTitle], text[TvAppMessages.ForeignAppMessage],
            text[TvAppMessages.ForeignAppConfirm], text[TvAppMessages.ForeignAppCancel]);
        if (replace && controller is not null) await controller.ReplaceForeignTvAppAsync();
    }

    /// <summary>Parola yazılmadan "TV'ye kur" pasif ve altında nedeni yazılır (#1788; Mac ile aynı). Eskiden düğme basılıp hiçbir şey yapmıyordu.</summary>
    private void OnPassphraseChanged(object sender, TextChangedEventArgs e)
    {
        if (InstallWithPassphrase is null || PassphraseNeeded is null) return;
        var empty = string.IsNullOrWhiteSpace(Passphrase.Text);
        InstallWithPassphrase.IsEnabled = !empty;
        PassphraseNeeded.Visibility = Visible(empty);
    }

    private async void OnInstall(object sender, RoutedEventArgs e)
    {
        if (controller is not null && !string.IsNullOrWhiteSpace(Passphrase.Text))
            await controller.InstallTvAppAsync(Passphrase.Text);
    }

    /// <summary>"Eşleştir ve kur": formdaki adres, eşleme adresi ve kodla kurulum (kod tek kullanımlık; sonra silinir).</summary>
    private async void OnWirelessInstall(object sender, RoutedEventArgs e)
    {
        if (controller is null) return;
        WirelessInstall.IsEnabled = false;
        try
        {
            var problem = await controller.InstallAndroidTvWirelessAsync(WirelessAddress.Text, WirelessPairAddress.Text, WirelessCode.Text);
            WirelessProblem.Text = problem is null ? "" : Localizer.Current[problem];
            WirelessProblem.Visibility = Visible(problem is not null);
            // Kod tek kullanımlık: eşleşme yapıldıysa (port eksik olsa da) silinir.
            if (problem is null || problem == AndroidWireless.PairedNeedPortMessage) WirelessCode.Text = "";
        }
        finally
        {
            WirelessInstall.IsEnabled = true;
        }
    }

    private async void OnRetry(object sender, RoutedEventArgs e)
    {
        if (controller is not null) await controller.RefreshTvAppAsync();
    }

    private async void OnReinstall(object sender, RoutedEventArgs e)
    {
        if (controller is not null) await controller.ReinstallTvAppAsync();
    }

    private void OnOpenAgain(object sender, RoutedEventArgs e)
    {
        if (controller?.TvApp.Url is { } url) controller.OpenInBrowser(url);
    }

    /// <summary>Tarayıcı açılmazsa bağlantı başka bir tarayıcıya yapıştırılabilir.</summary>
    private void OnCopyLink(object sender, RoutedEventArgs e)
    {
        if (controller?.TvApp.Url is not { } url) return;
        try { Clipboard.SetText(url.AbsoluteUri); }
        catch (System.Runtime.InteropServices.COMException) { return; } // pano başka bir uygulamada kilitli
        CopyLink.Content = Localizer.Current["Copied"];
    }

    /// <summary>Kurulum günlüğünü Explorer'da seçili gösterir; dosya henüz yoksa klasörünü açar.</summary>
    private void OnShowLog(object sender, RoutedEventArgs e)
    {
        var path = Services.LiveServices.TvInstallLogPath;
        try
        {
            if (System.IO.File.Exists(path)) Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
            else Process.Start(new ProcessStartInfo(System.IO.Path.GetDirectoryName(path)!) { UseShellExecute = true });
        }
        catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException) { }
    }

    private void OnGuide(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("https://github.com/yorulmazsinan/couchsubs/blob/main/docs/tv-kurulum.md#android-tv--google-tv") { UseShellExecute = true });
}
