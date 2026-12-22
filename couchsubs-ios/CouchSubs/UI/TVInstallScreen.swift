// SPDX-License-Identifier: AGPL-3.0-only
// TV uygulamasını bilgisayarsız, bu iPhone'dan kurmak ve güncellemek (Android'deki TvInstallScreen, AndroidTvInstallScreen,
// LgInstallScreen ile aynı akış). Ayarlar'dan, altyazı hedefi ekranından ve ana ekrandaki güncelleme kartından açılır.

import CouchSubsCore
import SafariServices
import SwiftUI
import WebKit

struct TVInstallScreen: View {
    @EnvironmentObject private var model: PhoneModel
    /// Ana ekrandaki "TV uygulamasını güncelle": o TV'nin kurulumu kendiliğinden başlar.
    var update: TVAppUpdate?
    /// Kurulum bitince "Ana ekrana geç" (Android'deki onDone); verilmezse ekran kapanır.
    var onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var brand: TVBrand?
    @State private var working = false

    private func finish() { if let onDone { onDone() } else { dismiss() } }

    var body: some View {
        MobileScreen {
            BackHeader(title: LocalizedStringKey(TVText.title))
        } content: {
            if let brand {
                if !working {
                    SegmentedTabs(options: [TVBrand.samsung: "Samsung", .lg: "LG", .androidTV: "Android TV"], selection: Binding(
                        get: { brand }, set: { self.brand = $0 }))
                }
                switch brand {
                case .samsung: SamsungInstallSection(update: update?.brand == .samsung ? update : nil, working: $working, onDone: finish)
                case .androidTV: AndroidTVInstallSection(update: update?.brand == .androidTV ? update : nil, working: $working, onDone: finish)
                case .lg: LGInstallSection(update: update?.brand == .lg ? update : nil, working: $working, onDone: finish)
                }
            } else {
                InstallSearching()
            }
        } bottom: {
            EmptyView()
        }
        // Kurulum adımı: ortam ışığı (boşta çok yavaş; kurulumda reklam yok).
        .perdeAmbient()
        // Ekran altyazı hedefi sayfasından açılır pencere olarak da açılır: açan sayfanın sekme çubuğu ve reklam şeridi
        // pencereye geçmez; klavye açılınca alt çubuk değişip yazı alanının yeri kaymaz (gezinmeyle açıldığındaki gibi).
        .environment(\.perdeTabBar, nil)
        .environment(\.mobileAdBand, false)
        // Tanı: "IP ve port kutusuna dokununca klavye açılmıyor" (X, 27 Kas). Klavyenin açılıp kapandığı tvinstall.log'a yazılır;
        // dokunuş alana ulaşmıyorsa satır hiç olmaz, odak hemen düşüyorsa açıldı/kapandı art arda görünür.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            InstallLog.shared.write("TV kurulumu: klavye açıldı")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            InstallLog.shared.write("TV kurulumu: klavye kapandı")
        }
        .task {
            guard brand == nil else { return }
            // Marka: güncellenen TV, bu telefonun kurduğu TV, eşlenen TV; yoksa ağda ilk görülen TV.
            if let known = update?.brand ?? model.installedTVApp?.brand ?? model.tv?.brand {
                brand = known
            } else {
                brand = await model.discoverTVs().first?.brand ?? .samsung
            }
        }
    }
}

// MARK: - Ortak parçalar

/// Kurulum adımının metni.
func installStepText(_ step: InstallStep) -> String {
    switch step {
    case .pairing: TVText.stepPairing
    case .approveOnTV: TVText.stepApprove
    case .key: TVText.stepKey
    case .openPlay: TVText.stepPlay
    case .connecting: TVText.stepConnecting
    case .reading: TVText.stepReading
    case .signIn: TVText.stepSignin
    case .certificate: TVText.stepCertificate
    case .signing: TVText.stepSigning
    case .installing: TVText.stepInstalling
    case .uninstalling: TVText.stepUninstalling
    case .launching: TVText.stepLaunching
    }
}

/// TV'de CouchSubs kimliğini kullanan başka bir uygulama var: kullanıcıya sorulur. "Kaldırıp Kur" o uygulamayı kaldırıp
/// CouchSubs'ı kurar; "Vazgeç" hiçbir şeyi silmez, ekran aynı uyarıyla hata durumunda kalır ("Yeniden dene" yine sorar).
extension View {
    func foreignAppAlert(isPresented: Binding<Bool>, onReplace: @escaping () -> Void) -> some View {
        alert(Text(verbatim: TVText.foreignTitle), isPresented: isPresented) {
            Button(role: .destructive, action: onReplace) { Text(verbatim: TVText.foreignReplace) }
            Button(role: .cancel) {} label: { Text(verbatim: TVText.cancel) }
        } message: {
            Text(verbatim: TVText.foreignMessage)
        }
    }
}

/// Telefonun TV ile aynı ağdaki adresi (Samsung'da Host PC IP olarak yazılır).
func phoneAddress(near host: String?) -> String? { NetworkAddress.near(host?.isEmpty == false ? host : nil) }

/// TV'nin adresi yazılan alan (Android'deki TvAddressField ile aynı): etiket adresin TV'de nerede yazdığını söyler, altında
/// bu telefonun adresi durur. İki kullanıcı TV'nin kutusuna telefonun/bilgisayarın adresini yazmıştı (#343); aynısı
/// yazılınca kurulum düğmesi kapanır ve uyarı çıkar.
struct TVAddressField: View {
    let label: String
    @Binding var text: String
    var placeholder: String? = TVText.addressExample
    // .decimalPad Türkçe telefonda nokta yerine virgül gösteriyor; adreste nokta yazılamıyordu (TestFlight).
    var keyboard: UIKeyboardType = .numbersAndPunctuation

    var body: some View {
        let phone = phoneAddress(near: nil)
        VStack(alignment: .leading, spacing: Mobile.Space.hair) {
            Text(verbatim: label).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
            TextField(placeholder ?? label, text: $text)
                .textFieldStyle(MobileFieldStyle()).keyboardType(keyboard).autocorrectionDisabled().textInputAutocapitalization(.never)
            if NetworkAddress.isOwnAddress(text, own: phone) {
                MobileNote(text: TVText.addressIsPhone)
            } else if let phone {
                Text(verbatim: TVText.addressNotPhone(phone)).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
            }
        }
    }
}

/// Ağın /24 bölümünde `port`u açık adresler (Android'deki gibi en çok 32 paralel deneme).
func scanSubnet(port: UInt16, near host: String?) async -> [String] {
    guard let phone = phoneAddress(near: host), let dot = phone.lastIndex(of: ".") else { return [] }
    let prefix = phone[..<dot]
    let addresses = (1...254).map { "\(prefix).\($0)" }.filter { $0 != phone }
    return await withTaskGroup(of: String?.self) { group in
        var found: [String] = []
        var next = 0
        func add() {
            guard next < addresses.count else { return }
            let address = addresses[next]
            next += 1
            group.addTask { PosixSocket.isOpen(host: address, port: port, timeout: 0.7) ? address : nil }
        }
        for _ in 0..<32 { add() }
        while let result = await group.next() {
            if let result { found.append(result) }
            add()
        }
        return found.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
    }
}

/// Kurulum, bloklayan kodu arka planda çalıştırır; adımlar ana iş parçacığına gelir.
func runInstall<T: Sendable>(_ work: @escaping @Sendable (@escaping @Sendable (InstallStep) -> Void) throws -> T,
                             progress: @escaping @MainActor (InstallStep) -> Void) async throws -> T {
    try await Task.detached(priority: .userInitiated) {
        try work { step in Task { @MainActor in progress(step) } }
    }.value
}

// MARK: - Samsung

struct SamsungInstallSection: View {
    @EnvironmentObject private var model: PhoneModel
    let update: TVAppUpdate?
    @Binding var working: Bool
    let onDone: () -> Void
    @State private var candidates: [(tv: LGTV, info: SamsungTvInfo?)]?
    @State private var host = ""
    @State private var manual = false
    @State private var phase = TVInstallPhase.idle
    @State private var login: SamsungLogin.Listener?
    @State private var started = false
    @State private var foreignApp = false

    var body: some View {
        InstallIntro(body1: TVText.body, note: TVText.samsungNote)
        InstallListTitle(text: TVText.tvs, searching: candidates == nil)
        if let candidates {
            if candidates.isEmpty { MobileNote(text: TVText.none) }
            ForEach(candidates, id: \.tv.host) { item in
                Button { if !phase.isWorking { host = item.tv.host } } label: {
                    InstallCandidateRow(name: item.info?.name ?? item.tv.name, detail: [item.info?.model, item.tv.host].compactMap { $0 }.joined(separator: " · "),
                                        status: developerState(item.info), selected: host == item.tv.host)
                }
                .buttonStyle(.plain)
            }
        } else {
            InstallSearching()
        }
        if manual {
            TVAddressField(label: TVText.address, text: $host)
        } else if !phase.isWorking {
            Button(TVText.notFound) { manual = true }.buttonStyle(.mobileGhost)
        }
        InstallSteps(title: TVText.stepsTitle, steps: [TVText.step1, TVText.step2, TVText.step3],
                     highlight: phoneAddress(near: host) ?? TVText.phoneIpUnknown, after: [TVText.step4])
        InfoBox(text: TVText.signinNote, tone: Mobile.Palette.secondary)
        // Mac ve Windows'taki Samsung TV kartıyla aynı not (Anynet+ / HDMI-CEC, CS-NP2RR2).
        InfoBox(text: TVText.sourceSwitch, tone: Mobile.Palette.secondary)
        InstallResult(phase: phase)
        Group {
            if phase.isDone {
                Button(TVText.goHome, action: onDone).buttonStyle(.mobilePrimary)
            } else {
                Button(phase == .idle || phase.isWorking ? TVText.button : TVText.retry) { install() }
                    .buttonStyle(.mobilePrimary)
                    .disabled(phase.isWorking || host.trimmingCharacters(in: .whitespaces).isEmpty
                              || NetworkAddress.isOwnAddress(host, own: phoneAddress(near: nil)))
            }
        }
            .task { await search() }
            .sheet(isPresented: Binding(get: { login != nil }, set: { if !$0 { login?.close(); login = nil } })) {
                SamsungSignInSheet { login?.close(); login = nil }
            }
            .foreignAppAlert(isPresented: $foreignApp) { install(replaceForeign: true) }
    }

    private func developerState(_ info: SamsungTvInfo?) -> (String, Bool)? {
        guard let mode = info?.developerMode else { return nil }
        if !mode { return (TVText.devOff, false) }
        if let ip = info?.developerIp, let phone = phoneAddress(near: host), ip != phone { return (TVText.devOtherIp(ip), false) }
        return (TVText.devOn, true)
    }

    private func search() async {
        guard candidates == nil else { return }
        if let update { host = update.host }
        var found = await SamsungDiscovery.search()
        if let known = model.tv, known.brand == .samsung, !known.host.isEmpty, !found.contains(where: { $0.host == known.host }) { found.insert(known, at: 0) }
        var list: [(tv: LGTV, info: SamsungTvInfo?)] = []
        for tv in found { list.append((tv, await SamsungTvInfo.fetch(host: tv.host))) }
        candidates = list
        if host.isEmpty, let first = list.first { host = first.tv.host }
        if list.isEmpty { manual = true }
        if update != nil, !started {
            started = true
            install()
        }
    }

    private func install(replaceForeign: Bool = false) {
        // Virgüllü yazım ("192,168,1,5"), "http://…" ya da port temizlenir (LG ve Mac'teki gibi).
        let typed = host.trimmingCharacters(in: .whitespaces)
        let typedTarget = ManualAddress.normalize(typed) ?? typed.replacingOccurrences(of: ",", with: ".")
        guard !typedTarget.isEmpty else { return }
        phase = .working(.connecting)
        working = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                working = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            // Kayıtlı TV'nin adresi hiç yanıt vermiyorsa TV ağda yeniden aranır; bulunursa kurulum yeni adresle sürer (LG ile aynı).
            guard let target = await model.relocateForInstall(host: typedTarget, brand: .samsung) else {
                phase = .failed(text: TVText.tvNotResponding + "\n\n" + TVText.tvNotRespondingHint)
                return
            }
            if target != typedTarget { host = target }
            do {
                let result = try await runInstall({ progress in
                    try SamsungInstaller(host: target, signIn: {
                        // Giriş sayfası açılır; Samsung jetonu bu telefondaki dinleyiciye gönderince devam edilir.
                        let listener = try SamsungLogin.Listener()
                        DispatchQueue.main.async { login = listener }
                        defer { DispatchQueue.main.async { login = nil } }
                        return try listener.await(timeout: 600)
                    }, progress: progress).ensureInstalled(wgt: { try TVPackages.samsungPackage() }, version: TVPackages.samsungVersion,
                                                           replaceForeign: replaceForeign)
                }, progress: { step in if phase.isWorking { phase = .working(step) } })
                phase = .done(version: result.version, installed: result.installed)
                await model.tvAppInstalled(brand: .samsung, host: target, port: nil, version: result.version)
            } catch let failure as SamsungInstallFailure where failure.error == .foreignApp {
                phase = .failed(text: TVText.foreignMessage)
                foreignApp = true
            } catch let failure as SamsungInstallFailure {
                let phone = phoneAddress(near: target)
                // TV'ye 26101 kapalıysa 8001'den geliştirici modu yeniden sorulur: neden ayar mı, yeniden başlatma mı (#524).
                let refusal: SamsungRefusal
                if failure.error == .unreachable, let info = await SamsungTvInfo.fetch(host: target) {
                    refusal = SamsungDeveloperInfo.refusal(developerMode: info.developerMode, developerIp: info.developerIp, device: phone, tv: target)
                    InstallLog.shared.write("TV 8001: developerMode=\(info.developerMode.map { $0 ? "1" : "0" } ?? "?"), developerIP=\(info.developerIp ?? "?"), telefon=\(phone ?? "?") → \(refusal)")
                } else if failure.error == .unreachable {
                    // TV 8001'de yanıt vermese de farklı ağ adreslerden görülür.
                    refusal = SamsungDeveloperInfo.refusal(developerMode: nil, developerIp: nil, device: phone, tv: target)
                } else {
                    refusal = .unknown
                }
                phase = .failed(text: failureText(failure, phone: phone, refusal: refusal))
            } catch {
                phase = .failed(text: TVText.errFailed + "\n\n" + TVText.details("\(error)"))
            }
        }
    }

    private func failureText(_ failure: SamsungInstallFailure, phone: String?, refusal: SamsungRefusal = .unknown) -> String {
        var text: String = switch failure.error {
        case .unreachable:
            switch refusal {
            case .differentNetworks(let tv, let device): TVText.errOtherNetwork(tv, device)
            case .notRestarted: TVText.errNotRestarted(phone ?? "?")
            // Adres modemde her seferinde değişiyorsa (X, 3 kişi) kalıcı çözüm: sabit IP, rastgele Wi-Fi adresi kapalı.
            case .otherHostIp(let ip): TVText.errOtherIp(ip, phone ?? "?") + "\n\n"
                + String(localized: String.LocalizationValue(TVOpenText.fixedAddressHint))
            case .developerModeOff: TVText.errDevOff(phone ?? "?")
            case .unknown: TVText.errUnreachable(phone ?? "?")
            }
        case .tooOld: TVText.errTooOld
        case .loginFailed: TVText.errLogin
        case .certificateFailed: TVText.errCertificate
        case .notEnoughSpace: TVText.errSpace
        case .certificateMismatch: TVText.errMismatch
        case .certificateRejected: TVText.errRejected
        case .tvClockWrong: TVText.errClock
        case .packageBlocked: TVText.errBlocked
        // TV kurulum sırasında HDMI-CEC yüzünden başka kaynağa geçerse bağlantı kopar (Mac ve Windows ile aynı).
        case .connectionLost: TVText.errConnection + "\n\n" + TVText.sourceSwitch
        case .installFailed: TVText.errFailed
        case .foreignApp: TVText.foreignMessage
        }
        // Kurulum bağlantısı reddedildi ("IP hatası", #1158): hangi menüde ne yapılacağı bu cihazın adresiyle tek satırda.
        if failure.error == .unreachable { text += "\n\n" + TVText.hostPcSteps(phone ?? phoneAddress(near: nil) ?? "?") }
        if let detail = failure.detail, !detail.isEmpty { text += "\n\n" + TVText.details(detail) }
        if failure.error == .installFailed || failure.error == .certificateRejected { text += "\n\n" + TVText.maintenance }
        // TV'nin kendi "Samsung sunucusuna bağlanılamıyor (AS400)" uyarısı (Samsung 7 Series 2018, 21 Kas; Mac/Windows/Android ile aynı).
        if [.installFailed, .certificateRejected, .unreachable].contains(failure.error) { text += "\n\n" + TVText.samsungServer }
        return text
    }
}

/// Samsung'un giriş sayfası (uygulama içinde): sayfa jetonu bu telefonun localhost'undaki dinleyiciye gönderir.
struct SamsungSignInSheet: View {
    let onClose: () -> Void
    @State private var safari = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Mobile.Space.gap) {
                IconButton(symbol: "xmark", label: "Close", action: onClose)
                Text(verbatim: TVText.signinTitle).font(Mobile.TypeScale.title)
                Spacer()
                IconButton(symbol: "safari", label: "Safari") { safari = true }
            }
            .padding(Mobile.Space.screen)
            SamsungWebView(url: SamsungLogin.authorizeURL)
        }
        .background(Mobile.Palette.bg)
        .sheet(isPresented: $safari) { SafariView(url: SamsungLogin.authorizeURL) }
    }
}

struct SamsungWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.isOpaque = false
        view.backgroundColor = UIColor(Mobile.Palette.bg)
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Safari görünümü: uygulama önde kaldığı için localhost dinleyicisi girişi yine alır.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

// MARK: - Android TV

struct AndroidTVInstallSection: View {
    @EnvironmentObject private var model: PhoneModel
    let update: TVAppUpdate?
    @Binding var working: Bool
    let onDone: () -> Void
    @State private var candidates: [(host: String, debugging: Bool)]?
    @State private var address = ""
    @State private var wireless = false
    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var phase = TVInstallPhase.idle
    @State private var replaceNeeded = false
    @State private var foreignApp = false
    /// 5555'e bağlanılamadı: "Kablosuz hata ayıklamayla dene" gösterilir (GitHub #478).
    @State private var offerWireless = false
    @State private var started = false

    /// Kullanıcı "Play Store yok mu? Hata ayıklamayla kur"a bastı.
    @State private var showDebug = false

    /// Önerilen yol TV'nin Play Store'u (22 Ara); hata ayıklama bölümü güncellemeden ya da hata ayıklamayla kurulmuş TV'den
    /// gelindiyse açık başlar (Android'deki AndroidTvSetup.opensDebugPath ile aynı).
    private var debugPath: Bool {
        AndroidTVSetup.opensDebugPath(fromUpdate: update != nil, hasInstalledTV: model.installedTVApp?.brand == .androidTV) || showDebug
    }

    var body: some View {
        InstallIntro(body1: TVText.androidBody, note: TVText.androidPlayNote)
        InstallSteps(title: TVText.androidPlayTitle, steps: [TVText.androidPlayStep1, TVText.androidPlayStep2, TVText.androidPlayStep3])
        if debugPath {
            debugSection
        } else {
            Button(TVText.androidDebugOpen) { showDebug = true }.buttonStyle(.mobileSecondary)
            Button(TVText.androidPlayDone) {
                model.tvAppInstalledFromStore()
                onDone()
            }
            .buttonStyle(.mobilePrimary)
        }
    }

    @ViewBuilder private var debugSection: some View {
        Group {
            SectionTitle(LocalizedStringKey(TVText.androidDebugTitle))
            Text(verbatim: TVText.androidNote).dsMuted()
        }
        InstallListTitle(text: TVText.androidTvs, searching: candidates == nil)
        if let candidates {
            if candidates.isEmpty { MobileNote(text: TVText.androidNone) }
            ForEach(candidates, id: \.host) { item in
                Button {
                    guard !phase.isWorking else { return }
                    address = item.host
                    wireless = AdbMode.prefersWireless(legacyAdbReachable: item.debugging)
                } label: {
                    InstallCandidateRow(name: "Android TV", detail: item.host,
                                        status: item.debugging ? (TVText.androidDebugOn, true) : (TVText.androidDebugOff, false),
                                        selected: AndroidTvInstaller.parseAddress(address)?.0 == item.host)
                }
                .buttonStyle(.plain)
            }
        } else {
            InstallSearching()
        }
        SettingUnit(title: LocalizedStringKey(TVText.androidMode)) {
            SegmentedTabs(options: [false: LocalizedStringKey(TVText.androidModeNetwork), true: LocalizedStringKey(TVText.androidModeWireless)],
                          selection: $wireless)
        }
        TVAddressField(label: wireless ? TVText.androidAddressWireless : TVText.androidAddress, text: $address,
                       placeholder: wireless ? nil : TVText.addressExample, keyboard: .numbersAndPunctuation)
        if wireless {
            TextField(TVText.androidPairAddress, text: $pairAddress)
                .textFieldStyle(MobileFieldStyle()).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
            TextField(TVText.androidPairCode, text: $pairCode).textFieldStyle(MobileFieldStyle()).keyboardType(.numberPad)
        }
        InstallSteps(title: TVText.androidStepsTitle,
                     steps: wireless ? [TVText.androidStep1, TVText.androidWirelessStep2, TVText.androidWirelessStep3]
                        : [TVText.androidStep1, TVText.androidStep2, TVText.androidStep3])
        if offerWireless, !wireless, case .failed = phase {
            // Eskiden yalnız genel "TV yanıt vermedi" yazısı vardı; 5555 kapalı TV'de çözüm kablosuz hata ayıklamadır.
            InstallErrorBox(text: TVText.androidErrLegacyClosed)
            Button(TVText.androidTryWireless) { switchToWireless() }.buttonStyle(.mobileSecondary)
        } else {
            InstallResult(phase: phase)
        }
        if replaceNeeded, !phase.isWorking {
            Button(TVText.androidReplace) { install(allowReplace: true) }.buttonStyle(.mobileDestructive)
        }
        Group {
            if phase.isDone {
                Button(TVText.goHome, action: onDone).buttonStyle(.mobilePrimary)
            } else {
                Button(phase == .idle || phase.isWorking ? TVText.button : TVText.retry) { install() }
                    .buttonStyle(.mobilePrimary)
                    .disabled(phase.isWorking || address.trimmingCharacters(in: .whitespaces).isEmpty
                              || NetworkAddress.isOwnAddress(address, own: phoneAddress(near: nil)))
            }
        }
            .task { await search() }
            .foreignAppAlert(isPresented: $foreignApp) { install(replaceForeign: true) }
            .onChange(of: wireless) { on in InstallLog.shared.write("TV kurulumu (Android TV): \(on ? "kablosuz hata ayıklama" : "ağ üzerinden hata ayıklama") seçildi") }
    }

    private func search() async {
        guard candidates == nil else { return }
        InstallLog.shared.write("TV kurulumu (Android TV): ekran açıldı")
        if let update { address = update.port.map { "\(update.host):\($0)" } ?? update.host }
        let known = [update?.host, model.installedTVApp?.brand == .androidTV ? model.installedTVApp?.host : nil,
                     model.tv?.brand == .androidTV ? model.tv?.host : nil].compactMap { $0 }.filter { !$0.isEmpty }
        if update != nil, !started {
            started = true
            install()
        }
        let open = await scanSubnet(port: AdbConnection.defaultPort, near: known.first)
        var list = open.map { (host: $0, debugging: true) }
        for host in known where !list.contains(where: { $0.host == host }) { list.insert((host, false), at: 0) }
        candidates = list
        // 5555'i açık TV yoksa bilinen TV seçilir ve kablosuz hata ayıklama sekmesi açılır (GitHub #478).
        if address.isEmpty, let first = list.first(where: { $0.debugging }) ?? list.first {
            address = first.host
            wireless = AdbMode.prefersWireless(legacyAdbReachable: first.debugging)
        }
    }

    /// 5555'e bağlanılamadı: kablosuz hata ayıklama sekmesine geçilir, TV'nin adresi kalır (port TV'den yazılır).
    private func switchToWireless() {
        wireless = true
        address = AdbMode.hostOnly(address)
        offerWireless = false
        phase = .idle
    }

    private func install(allowReplace: Bool = false, replaceForeign: Bool = false) {
        // Kablosuz hata ayıklamada port yazılmazsa (0) ağda aranır (#1433; aşağıda AdbDiscovery.resolvePort).
        guard let initial = AndroidTvInstaller.parseAddress(address, defaultPort: wireless ? 0 : AdbConnection.defaultPort), wireless || initial.1 > 0 else {
            phase = .failed(text: TVText.androidNeedPort)
            return
        }
        let code = pairCode.filter(\.isNumber)
        var pairing: AndroidTvInstaller.Pairing?
        if wireless, !code.isEmpty {
            guard let pair = AndroidTvInstaller.parseAddress(pairAddress, defaultPort: 0), pair.1 > 0 else {
                phase = .failed(text: TVText.androidNeedPairPort)
                return
            }
            pairing = AndroidTvInstaller.Pairing(port: pair.1, code: code)
        }
        let selectedPairing = pairing
        let usedWireless = wireless
        replaceNeeded = false
        offerWireless = false
        phase = .working(pairing != nil ? .pairing : .connecting)
        working = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                working = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            // Kayıtlı Android TV'nin adresi hiç yanıt vermiyorsa ağda hata ayıklaması açık TV aranır (LG ve Samsung ile aynı).
            // Kablosuz hata ayıklamada port TV'den yazıldığı için adres değiştirilmez.
            var resolved = initial
            if !usedWireless, initial.1 == AdbConnection.defaultPort {
                let near = initial.0
                guard let host = await model.relocateForInstall(host: initial.0, brand: .androidTV, search: {
                    await scanSubnet(port: AdbConnection.defaultPort, near: near).map { LGTV(name: "Android TV", host: $0, brand: .androidTV) }
                }) else {
                    phase = .failed(text: TVText.tvNotResponding + "\n\n" + TVText.tvNotRespondingHint)
                    return
                }
                if host != initial.0 {
                    resolved = (host, initial.1)
                    address = host
                }
            }
            var found = resolved
            var installPairing = selectedPairing
            if usedWireless, resolved.1 == 0 {
                // Formda bağlantı portu yok: ağda (mDNS) aranır; bulunamazsa kod varsa yalnız eşlenir (kod boşa gitmesin) ve
                // port istenir. Windows, Mac ve Android'le aynı sıra (AdbDiscovery.resolvePort).
                let host = resolved.0
                let pairing = selectedPairing
                do {
                    let resolution = try await AdbDiscovery.resolvePort(port: 0, pairs: pairing != nil, discover: {
                        let port = await AdbDiscovery.findConnectPort(host: host)
                        InstallLog.shared.write("TV kurulumu (Android TV): formda port yok; ağda (mDNS) " + (port.map { "bulundu: \(host):\($0)" } ?? "bulunamadı"))
                        return port
                    }, pair: {
                        try await Task.detached { try AndroidTvInstaller(host: host, port: 0, pairing: pairing).pairOnly() }.value
                    })
                    switch resolution {
                    case .needPort:
                        phase = .failed(text: TVText.androidNeedPort)
                        return
                    case .pairedNeedPort:
                        pairCode = ""
                        phase = .failed(text: TVText.androidPairedNeedPort)
                        return
                    case .port(let port, let pairs):
                        found = (host, UInt16(port))
                        installPairing = pairs ? pairing : nil
                        if !pairs { pairCode = "" }
                        address = "\(host):\(port)"
                    }
                } catch let failure as AndroidInstallFailure {
                    phase = .failed(text: failureText(failure))
                    return
                } catch {
                    phase = .failed(text: TVText.androidErrPairing)
                    return
                }
            }
            if found.1 != 0, found.1 != AdbConnection.defaultPort {
                // Kablosuz hata ayıklamanın portu TV yeniden başlayınca değişir (#1757, CS-DS23XU: kayıtlı 41153 reddediliyor,
                // TV 38981'de): yazılan port bağlantı kabul etmiyorsa aynı adreste ağda (mDNS) aranır. Windows, Mac, Android ile aynı.
                let (host, port) = found
                let moved = await Task.detached { () -> UInt16? in
                    if let socket = try? PosixSocket.connect(host: host, port: port, timeout: 1.5) {
                        socket.close()
                        return nil
                    }
                    return await AndroidTVKeeper.followPortOnNetwork(host, port)
                }.value
                if let moved {
                    InstallLog.shared.write(AdbDiscovery.portChangedLine(old: Int(port), new: Int(moved)))
                    found = (host, moved)
                    address = "\(host):\(moved)"
                }
            }
            let target = found
            let chosenPairing = installPairing
            do {
                guard TVPackages.androidVersion != nil else { throw AndroidInstallFailure(error: .packageMissing) }
                // Uygulama telefonun adresiyle açılır: TV telefonu ağda aramadan bağlanır.
                let launchParams = await model.androidLaunchParams(host: target.0)
                let result = try await runInstall({ progress in
                    let installer = AndroidTvInstaller(host: target.0, port: target.1, pairing: chosenPairing, progress: progress)
                    installer.launchParams = launchParams
                    return try installer
                        .ensureInstalled(apk: { try TVPackages.androidPackage() }, version: TVPackages.androidVersion, allowReplace: allowReplace,
                                         replaceForeign: replaceForeign)
                }, progress: { step in if phase.isWorking { phase = .working(step) } })
                phase = .done(version: result.version, installed: result.installed)
                await model.tvAppInstalled(brand: .androidTV, host: target.0, port: target.1 == AdbConnection.defaultPort ? nil : target.1, version: result.version)
            } catch let failure as AndroidInstallFailure {
                replaceNeeded = failure.error == .replaceNeeded
                foreignApp = failure.error == .foreignApp
                offerWireless = AdbMode.offersWireless(wireless: usedWireless, error: failure.error)
                phase = .failed(text: failureText(failure))
            } catch {
                phase = .failed(text: TVText.errFailed + "\n\n" + TVText.details("\(error)"))
            }
        }
    }

    /// Kaldırıp kurmadan sonra da TV "imza tutmuyor" dedi: `pm uninstall` TV'de işe yaramadı. 0.9.18 ve önceki TV
    /// paketleri her derlemede değişen geliştirme anahtarıyla imzalıydı; bunlar yalnız kaldırılıp yeniden kurularak güncellenir.
    private func mustRemoveOnTV(_ failure: AndroidInstallFailure) -> Bool {
        failure.error == .installFailed && AndroidTvInstaller.needsReplace(failure.detail ?? "")
    }

    private func failureText(_ failure: AndroidInstallFailure) -> String {
        let advice: String = switch failure.error {
        case .unreachable: TVText.androidErrUnreachable
        case .notApproved: TVText.androidErrNotApproved
        case .notPaired: TVText.androidErrNotPaired
        case .pairingFailed: TVText.androidErrPairing
        case .replaceNeeded: failure.installedFromPlay ? TVText.androidErrPlayCopy : TVText.androidErrOtherCopy
        case .notEnoughSpace: TVText.errSpace
        case .connectionLost: TVText.errConnection
        case .packageMissing: TVText.errPackageMissing
        case .foreignApp: TVText.foreignMessage
        // Kaldırıp kurma denendi ama TV eski kopyayı kaldırmadı (imza yine tutmuyor): kullanıcı TV'de elle kaldırır.
        case .installFailed: mustRemoveOnTV(failure) ? TVText.androidErrRemoveManually : TVText.errFailed
        }
        guard failure.error != .replaceNeeded, failure.error != .foreignApp, !mustRemoveOnTV(failure), let detail = failure.detail, !detail.isEmpty else { return advice }
        return advice + "\n\n" + TVText.details(detail)
    }
}

// MARK: - Ana ekrandaki güncelleme kartı

/// TV'deki uygulama telefondaki paketten eski: tek dokunuşla güncellenir (kurulum ekranı açılır ve kendiliğinden başlar).
struct TVAppUpdateTile: View {
    let update: TVAppUpdate
    let action: () -> Void

    var body: some View {
        Tile(emphasis: .selected) {
            HStack(spacing: Mobile.Space.inline) {
                MobileTileIcon(symbol: "arrow.triangle.2.circlepath", tint: .accent)
                Text(verbatim: TVText.updateTitle).font(Mobile.TypeScale.headline)
            }
            // Play'den kurulmuş TV uygulaması (TV 0.9.149+ bildirir) TV'deki Play Store'dan güncellenir; telefon kurmayı önermez.
            if update.fromPlay {
                Text(verbatim: TVText.updatePlay(update.installed)).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
            } else {
                Text(verbatim: TVText.updateVersions(update.installed, update.bundled)).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                Button(TVText.updateButton, action: action).buttonStyle(.mobileSecondary)
            }
        }
    }
}
