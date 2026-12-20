// SPDX-License-Identifier: AGPL-3.0-only
// Ana ekran, çeviri sürüyor ekranı, yatay altyazı ekranı ve kullanım turu (tuvaldeki Telefon · 7–10).

import CouchSubsCore
import RemotePlay
import SwiftUI
import Translation
import UIKit

/// Ana ekrandan açılan sayfalar.
enum Route: Hashable {
    case settings, profile, packs, target, ps5, psn, about, history
    /// Konsol türü (PlayStation ya da Xbox Beta).
    case platform
    /// TV uygulamasını bu telefondan kurmak; `tvUpdate` ana ekrandaki güncellemeyi kendiliğinden başlatır.
    case tvInstall, tvUpdate
    /// Ayarlar'ın bölümleri ve alt sayfaları (Mac'teki Ayarlar menüsüyle aynı sıra; eski bölüm kimlikleri
    /// `PhoneSettingsSection.route(legacy:)` ile yeni yere).
    case settingsPage(PhoneSettingsSection)
}

extension Route {
    /// Sayfanın altında reklam şeridi: uygulama ve ayar sayfalarında var; kurulum adımlarında (konsol, giriş, eşleme, TV
    /// kurulumu) yok.
    var showsAdBand: Bool {
        switch self {
        case .settings, .profile, .packs, .target, .about, .history, .settingsPage: true
        case .ps5, .psn, .platform, .tvInstall, .tvUpdate: false
        }
    }
}

extension Array where Element == Route {
    /// Yığının tepesindeki ekran `route` ise onu kapatır; kapattıysa `true` döner. `removeLast()` yerine kullanılır:
    /// kapanma animasyonu sürerken düğmeye ikinci kez dokunulunca (ya da geri kaydırmayla aynı anda) yığın çoktan
    /// boşalmış olur; `removeLast()` boş yığında uygulamayı kapatır, tepede başka ekran varsa onu da kapatırdı.
    @discardableResult
    mutating func pop(_ route: Route) -> Bool {
        guard last == route else { return false }
        removeLast()
        return true
    }
}

/// Turun vurguladığı öğeler.
enum TourTarget: Int, CaseIterable {
    case start, target, packs, profile
}

struct TourAnchorKey: PreferenceKey {
    static let defaultValue: [TourTarget: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourTarget: Anchor<CGRect>], nextValue: () -> [TourTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func tourTarget(_ target: TourTarget) -> some View {
        anchorPreference(key: TourAnchorKey.self, value: .bounds) { [target: $0] }
    }
}

/// Ana ekranın ortak üst satırı: logo ve sağda durum hapı (Hazır, Çeviri sürüyor · süre). Geçmiş ve Ayarlar alttaki cam
/// sekme çubuğunda (Perde).
struct HomeHeader<Status: View>: View {
    @ViewBuilder var status: Status

    var body: some View {
        HStack(spacing: Mobile.Space.gap) {
            DSBrand()
            Spacer(minLength: Mobile.Space.inline)
            status
        }
        .frame(height: Mobile.Control.icon)
    }
}

// MARK: - 8 Ana ekran

/// Apple çevirisinin dil paketi henüz indirilmedi: "İndir" sistemin indirme penceresini açar.
/// `.translationTask` yalnız yapılandırma değişince çalışır: eskiden ikinci basış aynı yapılandırmayı verdiği için hiçbir
/// şey olmuyor, hata da `try?` ile yutuluyordu (TestFlight). Her basışta yapılandırma geçersiz kılınıp görev yeniden
/// başlatılır, hata karonun altında söylenir.
@available(iOS 26, *)
private struct LanguagePackTile: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var download: TranslationSession.Configuration?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Tile {
            Text("The English–Turkish language pack is not downloaded yet.").font(Mobile.TypeScale.headline)
            Button("Download") {
                error = nil
                working = true
                let source = Locale.Language(identifier: model.settings.sourceLanguage)
                let target = Locale.Language(identifier: model.settings.targetLanguage)
                if download?.source == source, download?.target == target {
                    download?.invalidate()
                } else {
                    download = TranslationSession.Configuration(source: source, target: target)
                }
            }
            .buttonStyle(.mobileSecondary)
            .disabled(working)
            if let error { MobileNote(text: error) }
        }
        .translationTask(download) { session in
            do {
                try await session.prepareTranslation()
            } catch {
                self.error = String(format: String(localized: "The language pack could not be downloaded (%@). Try again, or download it in Settings › Apps › Translate."),
                                    error.localizedDescription)
            }
            working = false
            await model.refreshTranslatorStatus()
        }
    }
}

struct HomeScreen: View {
    @EnvironmentObject private var model: PhoneModel
    @EnvironmentObject private var app: AppModel
    @Binding var path: [Route]

    var body: some View {
        MobileScreen {
            // Durum tek yerde: büyük başlık ("Hazır"). Sağ üstte ayrıca durum hapı yok.
            HomeHeader { EmptyView() }
        } content: {
            ScreenTitle(title: model.canStart ? "Ready" : "Almost ready",
                        message: model.canStart ? LocalizedStringKey(ConsoleText.readyBody(xbox: model.isXbox)) : "Finish the setup to start translating.")
            // Perde: TV önizlemesi kahraman alan; altyazının nerede görüneceğini gösterir, dokununca hedef seçilir.
            Button { path.append(.target) } label: {
                DSPerdePreview(line: String(localized: "Subtitles will appear here while you play.")) {
                    DSStatusChip(LocalizedStringKey(targetName), tone: .glass, dot: false,
                                 icon: model.settings.output == .computer ? "iphone" : "tv")
                }
            }
            .buttonStyle(DSFocusPlainStyle(cornerRadius: DS.radius("preview")))
            .accessibilityLabel(Text("Subtitles"))
            .accessibilityValue(Text(verbatim: targetName))
            BentoGrid {
                // PS5 karosu eşlemeyi açar; kurulum atlandıysa buradan eşlenir (PSN girişi yoksa önce giriş).
                Button { path.append(.ps5) } label: {
                    if model.isXbox {
                        let ready = model.xboxConsole != nil && model.xboxSignedIn
                        StatTile(symbol: "gamecontroller.fill", tint: .ok, label: "Xbox · Beta",
                                 value: model.xboxConsole.map { $0.name.isEmpty ? "Xbox" : $0.name } ?? String(localized: "Choose your Xbox"),
                                 live: ready, status: ready ? "Ready" : "Not set up", statusOK: ready)
                    } else {
                        StatTile(symbol: "gamecontroller.fill", tint: .ok, label: "PS5",
                                 value: model.console.map { $0.name.isEmpty ? "PS5" : $0.name } ?? String(localized: "Pair the PS5"),
                                 live: model.console != nil, status: model.console != nil ? "Paired" : "Not set up",
                                 statusOK: model.console != nil)
                    }
                }
                .buttonStyle(DSFocusPlainStyle())
                Button { path.append(.target) } label: {
                    // Durum rozeti "Hazır" değil, anlamlı kısa bilgi: TV'nin markası (LG, Samsung, Android TV) ya da yeri.
                    StatTile(symbol: model.settings.output == .computer ? "iphone" : "tv", tint: .accent, label: "Subtitles",
                             value: targetName, status: targetStatus, statusOK: targetReady)
                }
                .buttonStyle(DSFocusPlainStyle())
                .tourTarget(.target)
                packsTile
                    .bentoWide()
                    .tourTarget(.packs)
                // Çeviri motoru ve son oturum durum değil bilgi: iki satırlı tek bilgi karosu (TASARIM.md › Telefon ana ekranı).
                Tile(spacing: 0) {
                    Button { path.append(.settingsPage(.translation)) } label: { MobileInfoRow(title: "Translation", value: engineName) }
                    RowDivider()
                    Button { path.append(.history) } label: { MobileInfoRow(title: "Last session", value: lastSession) }
                }
                .buttonStyle(.plain)
                .bentoWide()
            }
            if let running = model.tvAppStaleRunning {
                // LG: paket güncel ama TV eski sürümü çalıştırmayı sürdürüyor (kapatıp açtıktan sonra da).
                MobileNote(text: String(format: String(localized: "CouchSubs on the TV is still running an old version (%@). On the TV, close CouchSubs and open it again."), running))
            } else if let update = model.tvAppUpdate {
                TVAppUpdateTile(update: update) { path.append(.tvUpdate) }
            } else if model.tvAppMissing {
                Button { path.append(.tvInstall) } label: {
                    InfoTile(symbol: "arrow.down.app", title: "Install the TV app from this phone", caption: "Samsung · LG · Android TV", chevron: true)
                }
                .buttonStyle(.plain)
            }
            // Dil paketi yalnız Apple çevirisinin kullanılabildiği sistemde (iOS 26 ve sonrası) istenir.
            if model.translatorStatus == .needsDownload, #available(iOS 26, *) {
                LanguagePackTile()
            }
            if model.readingStuck {
                MobileNote(text: String(localized: "Text reading got stuck. It usually recovers within a minute or two: the system prepares its text model after the first launch or an update. Keep CouchSubs open. If it doesn't recover, close CouchSubs and open it again."))
            }
            // Çevrimiçi motor (DeepL, yapay zekâ) çeviremiyorsa gerçek nedeni söylenir; yerel yedeğin bu iPhone'da
            // olmaması onu gizlemez (GitHub #1322, Mac ile aynı).
            if model.isRunning, model.onlineIssue != nil {
                MobileNote(text: OnlineIssueText.notice(model.onlineIssue, engine: model.settings.onlineEngine, server: model.settings.localAIServer,
                                                        keychainFailure: String(localized: "The API key could not be saved to this iPhone's keychain."),
                                                        freeTranslation: Translator.isAvailable))
            } else if model.translatorStatus == .unsupported, !Translator.isAvailable {
                MobileNote(text: String(localized: "Apple's free translation needs iOS 26 or later. Game packs, DeepL and AI translation work on this device."))
            }
            LogShareButton()
            DeveloperSignature()
        } bottom: {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                Task { await model.start() }
            } label: {
                Label("Start Translating", systemImage: "play.fill")
            }
            .buttonStyle(.mobilePrimary)
            .disabled(model.isStarting || !model.canStart)
            .tourTarget(.start)
            // Kurulum bitmeden de uygulama örnek görüntülerle denenebilir.
            if !model.canStart { DemoModeButton(kind: .ghost) }
        }
        .perdeAmbient()
        .task {
            app.analytics.screen("home")
            await model.refreshTranslatorStatus()
            await model.checkTVApp()
        }
    }

    /// Oyun paketleri karosu (yalnız paket simgesi mor): başlık ve not tek satır, sağda `›`; paketler kapalıysa nötr
    /// "Kapalı" etiketi.
    private var packsTile: some View {
        Button { path.append(.packs) } label: {
            Tile {
                HStack(spacing: Mobile.Space.gap) {
                    // Perde kapak yığını: oyun enerjisi kapaklarda.
                    PerdeCoverStack(titles: coverTitles)
                    VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                        Text("Instant subtitles with ready packs").font(Mobile.TypeScale.headline).lineLimit(1)
                        Text(model.installedPacks.isEmpty ? String(localized: "GTA V, RDR2, Mafia and 3 more games")
                             : PacksScreen.summary(model.installedPacks))
                            .font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !model.settings.gamePacks { MobilePill(text: String(localized: "Off")) }
                    RowChevron()
                }
            }
        }
        .buttonStyle(DSFocusPlainStyle())
    }

    /// Kapak yığınının oyunları: kurulu paketler, yoksa uygulamayla gelen ilk üç oyun.
    private var coverTitles: [String] {
        let shelf = GameCatalog.packShelf(model.installedPacks).map(\.title)
        return shelf.isEmpty ? ["Grand Theft Auto V", "Red Dead Redemption 2", "Mafia"] : shelf
    }

    /// Altyazı karosunun rozeti: TV'nin markası; telefon ve OBS'te nerede göründüğü; TV yoksa "Kurulmadı".
    private var targetStatus: String {
        switch model.settings.output {
        case .computer: return String(localized: "On this screen")
        case .obs: return "OBS"
        default:
            guard targetReady, let tv = model.tv else { return String(localized: "Not set up") }
            return TargetScreen.brandName(tv.brand)
        }
    }

    /// Altyazının gideceği yer hazır mı (TV seçiliyse eşlenmiş TV var mı).
    private var targetReady: Bool {
        model.settings.output == .computer || model.settings.output == .obs || model.hasTV
    }

    private var targetName: String {
        if model.settings.output == .computer { return String(localized: "This phone") }
        if model.settings.output == .obs { return String(localized: "OBS only (stream)") }
        if model.settings.output == .both, model.hasTV { return String(format: String(localized: "%@ and this phone"), model.tv?.name ?? "TV") }
        return model.hasTV ? model.tv?.name ?? "TV" : String(localized: "Not set up")
    }

    private var engineName: String {
        model.settings.translationEngine == .free ? String(localized: "Free") : model.settings.translationEngine.displayName
    }

    private var lastSession: String {
        guard let seconds = model.lastSessionSeconds else { return "—" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

// MARK: - 9 Çeviri sürüyor

struct RunningScreen: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// Ayarlar › Geçiş Animasyonları kapalıyken de yalnız kısa solma.
    @Environment(\.dsMotionOff) private var motionOff
    private var reduceMotion: Bool { systemReduceMotion || motionOff }
    @Binding var path: [Route]
    @State private var showSubtitles = false
    @State private var flash = false

    var body: some View {
        MobileScreen {
            HomeHeader {
                // Canlı = kırmızı nabız (ekrandaki tek sürekli animasyon); bağlanırken amber.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    DSStatusChip(LocalizedStringKey(String(format: String(localized: "Translating · %@"), elapsed(at: context.date))),
                                 tone: model.sessionState == .streaming ? .live : .amber)
                        .monospacedDigit()
                }
            }
        } content: {
            if model.packsActive && !model.demoMode {
                MobilePill(text: String(localized: "Ready translation"), kind: .pro)
            }
            if model.demoMode {
                DemoModeHeader()
            } else {
                if model.sessionState != .streaming {
                    // Saniyede bir yenilenir: "Bağlanıyor…" 30 sn'yi geçince altında nedeni çıkar.
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        MobileNote(text: model.ps5StatusText, tone: Mobile.Palette.secondary)
                    }
                    // Oturum yeniden denemeyi bıraktıysa hemen, süren denemelerde 45 sn sonra: uygulamayı kapatıp açmadan
                    // bağlantı baştan kurulur (ReconnectOffer; Android ile aynı).
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if model.offersReconnect(now: context.date) {
                            Button { model.reconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                                .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                        }
                    }
                }
                // İlk altyazı gelene kadar ve bağlantı koptuğunda: kolu açınca PS5'te ana hesap seçilmeli (GitHub #231).
                if MainAccountTip.isVisible(ps5: !model.isXbox, demo: model.demoMode, hasSubtitle: !model.recentLines.isEmpty,
                                            streaming: model.sessionState == .streaming) {
                    MobileNote(text: String(localized: "To play without the connection dropping: 1. On the PS5, start the game with your MAIN account first. 2. Then start translating. 3. Don't switch users during the game; when you turn on the controller, choose your MAIN account. Don't play with the second account CouchSubs signs in with, or the controller will turn off by itself or won't work in the game."),
                               tone: Mobile.Palette.secondary)
                }
                // Görüntü bir dakikadır geliyor ama hiç altyazı satırı okunmadı (GitHub #503, #566, #572; SubtitleOffTip).
                // Otomatik ekran yazısı beta.63'te açık geliyordu; bir kez kapatıldı, kullanıcıya söylenir.
                if model.showsAutoScreenTextNotice {
                    MobileNote(text: String(localized: "Automatic on-screen text translation was turned off; you can turn it on in Settings › Reading › On-Screen Text."),
                               tone: Mobile.Palette.secondary)
                }
                // Telefon çevirisi kapalıyken GTA 6'nın telefon listesi altyazı yolunda atıldı (#1202): oturumda bir kez.
                if model.showsGamePhoneHint {
                    MobileNote(text: String(localized: "The phone translation is off. Turn it on?"), tone: Mobile.Palette.secondary)
                    HStack(spacing: Mobile.Space.gap) {
                        Button("Turn On") { model.enableGamePhone() }.buttonStyle(.mobileSecondary)
                        Button("No") { model.dismissGamePhoneHint() }.buttonStyle(.mobileSecondary)
                    }
                }
                if model.showsSubtitleOffTip {
                    MobileNote(text: String(localized: "Turn on the game's own subtitles: CouchSubs reads the English subtitles on screen, not the audio."),
                               tone: Mobile.Palette.secondary)
                }
                GameSection(choice: model.gameChoice, areas: model.gameAreas)
            }
            Tile {
                Text("Now").font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                if let current = model.recentLines.first {
                    Text(verbatim: current.translation)
                        .font(Mobile.TypeScale.subtitle(landscape: false, scale: scale))
                        .foregroundStyle(Mobile.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        // Azaltılmış harekette yalnız solarak gelir.
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
                    HStack {
                        Text(verbatim: current.source).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.tertiary)
                        Spacer()
                        if current.fromPack { Text("ready translation").font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.pro) }
                    }
                    // Son satırın ölçümleri: küçük, sessiz, sabit genişlikte rakamlar.
                    if let metrics = model.lastMetrics {
                        Text(verbatim: metrics.summary)
                            .font(Mobile.TypeScale.caption.monospacedDigit())
                            .foregroundStyle(Mobile.Palette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .accessibilityLabel(Text("Measurements"))
                            .accessibilityValue(Text(verbatim: metrics.summary))
                    }
                } else {
                    Text("Subtitles will appear here while you play.").font(Mobile.TypeScale.body).foregroundStyle(Mobile.Palette.secondary)
                }
            }
            // Yeni satır: amber vurgu kısa sürede söner (hareket azaltılmışken yok).
            .overlay {
                RoundedRectangle(cornerRadius: Mobile.Radius.tile, style: .continuous)
                    .strokeBorder(Color.dsAmber, lineWidth: 1.5)
                    .opacity(flash ? 0.9 : 0)
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.18), value: model.recentLines.first?.id)
            .onChange(of: model.recentLines.first?.id) { _ in
                guard !reduceMotion else { return }
                flash = true
                withAnimation(.easeOut(duration: 0.9)) { flash = false }
            }
            if model.recentLines.count > 1 {
                Tile(spacing: 0) {
                    ForEach(Array(model.recentLines.dropFirst().prefix(8).enumerated()), id: \.element.id) { index, line in
                        if index > 0 { RowDivider() }
                        HStack(alignment: .top, spacing: Mobile.Space.gap) {
                            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                                // Önceki çeviri 17 pt normal ve ikincil renkte, altında küçük özgün metin (Mac ile aynı;
                                // TASARIM.md › Yazı): canlı satır tek vurgu olarak kalır.
                                Text(verbatim: line.translation).font(Mobile.TypeScale.headline.weight(.regular))
                                    .foregroundStyle(Mobile.Palette.secondary)
                                Text(verbatim: line.source).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                            }
                            Spacer()
                            // Kaynak işareti: düz yazı ("hazır" mor, motor adı üçüncül), hap değil.
                            Text(verbatim: line.fromPack ? String(localized: "ready") : engineName)
                                .font(Mobile.TypeScale.caption)
                                .foregroundStyle(line.fromPack ? Mobile.Palette.pro : Mobile.Palette.tertiary)
                        }
                        .padding(.vertical, Mobile.Space.gap)
                    }
                }
            }
            BentoGrid {
                Tile {
                    Text("From ready translation").font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                    Text(verbatim: "\(model.sessionPackLines) / \(model.sessionLines)").font(Font.dsMonoValue)
                }
                Tile {
                    Text(model.settings.output.showsOnTV ? "TV" : "Screen").font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                    Text(verbatim: model.settings.output.showsOnTV ? model.tvStatusText
                         : model.settings.output == .obs ? String(localized: "OBS only (stream)") : String(localized: "This phone"))
                        .font(Mobile.TypeScale.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            // TV uygulaması sürümünü çeviri başında, altyazı akışına bağlanınca bildirir: eskiyse güncelleme önerisi çeviri
            // ekranında da görünür. Önceden yalnız ana ekrandaydı, çeviri sürerken hiç görülmüyordu; TV'de 0.9.71 kalmıştı
            // (GitHub #1199). Mac, Windows ve Android ile aynı.
            if model.settings.output.showsOnTV, !model.demoMode {
                if let running = model.tvAppStaleRunning {
                    MobileNote(text: String(format: String(localized: "CouchSubs on the TV is still running an old version (%@). On the TV, close CouchSubs and open it again."), running))
                } else if let update = model.tvAppUpdate {
                    TVAppUpdateTile(update: update) { path.append(.tvUpdate) }
                }
            }
            // TV uygulaması bağlı değil: CouchSubs TV'de nerede bulunur (markaya göre), otomatik açma neden olmadı ve
            // "Otomatik açmayı dene" (Windows, Mac ve Android ile aynı).
            if model.settings.output.showsOnTV, !model.demoMode, model.tvClients == 0, let tv = model.tv {
                Tile {
                    Text(LocalizedStringKey(TVOpenText.openOnTV(tv.brand))).font(Mobile.TypeScale.body)
                        .fixedSize(horizontal: false, vertical: true)
                    // 8787 başka bir uygulamadaysa TV bu telefonu adres verilmeden bulamayabilir (#1709; Mac, Windows, Android ile aynı).
                    if model.serverPortBusy {
                        MobileNote(text: String(localized: String.LocalizationValue(TVOpenText.serverPortBusyReason)))
                    }
                    // Samsung uygulamayı açılır açılmaz kendi konsol girişine geçip kapatıyor: Anynet+ uyarısı (CS-NP2RR2).
                    if model.sourceSwitchLoop {
                        MobileNote(text: String(localized: String.LocalizationValue(SamsungSourceSwitch.warning)))
                    } else if model.tvOpenProblem != nil, let drift = model.hostPcDrift {
                        // Samsung'da Host PC IP bu telefonun şimdiki adresi değilse genel neden yerine iki adres ve sabit IP önerisi.
                        MobileNote(text: String(format: String(localized: String.LocalizationValue(TVOpenText.hostPcChangedReason)), drift.device, drift.hostPcIp))
                    } else if model.tvOpenProblem != nil, model.lgDevModeExpired {
                        // LG'de TV yanıt verdiği hâlde geliştirici modu kapalı: Developer Mode süresi dolmuş olabilir (#1725).
                        MobileNote(text: String(localized: String.LocalizationValue(TVOpenText.lgDevModeExpiredReason)))
                    } else if let reason = TVOpenText.reason(model.tvOpenProblem) {
                        MobileNote(text: String(localized: String.LocalizationValue(reason)))
                    }
                    Button { model.retryTVOpen() } label: { Label(LocalizedStringKey(TVOpenText.tryButton), systemImage: "arrow.clockwise") }
                        .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                }
            }
            // TV uygulaması 30 saniyede bağlanmadıysa ne yapılacağı (tanı satırı günlüklere yazılır).
            if model.settings.output.showsOnTV, model.tvWaitingLong, model.tvClients == 0 {
                MobileNote(text: String(localized: "The TV app has not connected. Open CouchSubs on the TV and keep the phone and the TV on the same Wi-Fi (not a guest network). If the TV shows a 6-digit code, approve it in the window that opens on this phone. If it still waits, check that CouchSubs is allowed in Settings › Privacy & Security › Local Network on this iPhone, then stop and start translating again."))
            } else if model.settings.output.showsOnTV, model.testTVNotConnected, model.tvClients == 0 {
                // "Test on TV" TV'ye gitmedi: TV'deki 6 haneli kod bir yere yazılmaz, bu telefonda onaylanır.
                MobileNote(text: String(localized: "The test subtitle did not reach the TV because the TV app is not connected. Open CouchSubs on the TV. If the TV shows a 6-digit code, don't type it anywhere: approve it in the “Pair this TV?” window that opens on this phone, then test again."))
            }
            // #1303: arka plandayken TV bağlantısı koptu; altyazı yalnız telefonda kalıyordu (Android ile aynı not).
            if model.settings.output.showsOnTV, model.tvLostWhileAway, !model.demoMode {
                Tile {
                    MobileNote(text: String(localized: "Keep CouchSubs open: the TV lost the connection while CouchSubs was in the background, so subtitles stayed on the phone. Keep the app on screen while you play; it reconnects to the TV by itself."))
                    Button { model.dismissTVLostWhileAway() } label: { Text("OK") }
                        .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                }
            }
            // "Arka planda sürdür (Resim içinde resim)": bu önizleme uygulamadan çıkınca küçük pencereye geçer (BackgroundPiP).
            if model.backgroundPiP && BackgroundPiP.isSupported {
                BackgroundPiPTile()
            } else {
                Text("Keep CouchSubs open on the screen while you play, or turn on “Keep translating in the background” in Profile. iOS stops the connection when the app goes to the background; the screen stays on while translating.")
                    .dsMuted()
            }
            LogShareButton()
        } bottom: {
            // İkincil eylemler tek satırda küçük düğmeler; "Çeviriyi durdur" altta tam genişlikte.
            if model.settings.output.showsOnComputer || model.settings.output.showsOnTV || model.sessionState == .streaming {
                HStack(spacing: Mobile.Space.gap) {
                    if model.settings.output.showsOnComputer || model.demoMode {
                        Button { showSubtitles = true } label: { Label("Subtitle screen", systemImage: "rectangle.landscape.rotate") }
                            .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                    }
                    if model.settings.output.showsOnTV {
                        Button { model.sendTestSubtitle() } label: { Label("Test on TV", systemImage: "tv") }
                            .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                    }
                    if model.sessionState == .streaming {
                        ScreenTranslateButton()
                    }
                }
            }
            // "Ekranı Karart" (#1584): çeviri sürer, ekran siyaha döner; dokununca açılır.
            if model.canDimScreen { DimScreenButton() }
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if model.demoMode { model.exitDemo() } else { model.stop() }
            } label: {
                if model.demoMode {
                    Text("Exit Demo Mode")
                } else {
                    // Perde: kırmızı yumuşak hap + nabız noktası.
                    Text("Stop Translating")
                }
            }
            .buttonStyle(DSButtonStyle(kind: model.demoMode ? .stop : .live))
        }
        .fullScreenCover(isPresented: $showSubtitles) { SubtitleScreen() }
        // Deneme modunda örnek görüntü bu ekranda görünsün diye altyazı ekranı kendiliğinden açılmaz.
        .onAppear {
            if model.settings.output == .computer && !model.demoMode { showSubtitles = true }
            #if DEBUG
            // Hata ayıklama: COUCHSUBS_SUBTITLES=1 ile altyazı ekranı kendiliğinden açılır (simülatör ekran görüntüleri).
            if ProcessInfo.processInfo.environment["COUCHSUBS_SUBTITLES"] == "1" { showSubtitles = true }
            #endif
        }
    }

    private var scale: Double { Double(model.settings.style.fontSize) / Double(SubtitleStyle().fontSize) }

    private var engineName: String {
        model.settings.translationEngine == .free ? String(localized: "Free") : model.settings.translationEngine.displayName
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(model.runningSince ?? date)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// Çalışma ekranındaki canlı önizleme: oyun görüntüsü ve canlı altyazı. Uygulamadan çıkınca aynı görüntü Resim içinde
/// resim penceresinde sürer; düğme pencereyi hemen açar.
struct BackgroundPiPTile: View {
    @ObservedObject private var pip = BackgroundPiP.shared

    var body: some View {
        Tile {
            PiPPreview()
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Mobile.Radius.control))
                .accessibilityHidden(true)
            Text("If you leave CouchSubs, this picture and the live subtitle continue in a small window and translation keeps going. If you close the small window, iOS pauses CouchSubs.")
                .font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if pip.isPossible && !pip.isActive {
                Button { pip.startManually() } label: { Label("Open small window", systemImage: "pip.enter") }
                    .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
            }
        }
    }
}

// MARK: - 10 Yatay altyazı ekranı

struct SubtitleScreen: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    /// Ekran yatay mı; "Ekranı döndür" düğmesi dikeye ve geri çevirir.
    @State private var landscape = true
    /// Bu açılışın döndürme numarası (`Orientation.hold`).
    @State private var orientationToken = 0
    /// Parmakla verilen yazı boyu çarpanı ve yer (varsayılan yerden ekran yüksekliğine oranla kaydırma); kalıcıdır, TV'nin
    /// yazı boyuna dokunmaz (bkz. PhoneSubtitleLayout; Android'de aynı ayarlar).
    @AppStorage("couchsubs.phoneSubtitleScale") private var phoneScale = 1.0
    @AppStorage("couchsubs.phoneSubtitleOffset") private var phoneOffset = 0.0
    @GestureState private var dragged: CGFloat = 0
    @GestureState private var pinched: CGFloat = 1
    @State private var screenHeight: CGFloat = 0
    /// Altyazının taşınmadan önceki yeri ve altyazı alanının yüksekliği (#1903: taşınan altyazı ekrandan çıkmaz).
    @State private var subtitleFrame: CGRect = .zero
    @State private var areaHeight: CGFloat = 0

    /// Sürükleme ve iki parmak hareketi sürerken anlık değerler; bitince kaydedilir.
    private var liveScale: Double { PhoneSubtitleLayout.scale(from: phoneScale, magnification: Double(pinched)) }
    private var liveOffset: Double { PhoneSubtitleLayout.offset(from: phoneOffset, moved: Double(dragged), height: Double(screenHeight)) }

    private static let subtitleSpace = "subtitleScreen"

    private var placeGesture: some Gesture {
        SimultaneousGesture(
            DragGesture(minimumDistance: 10)
                .updating($dragged) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    phoneOffset = PhoneSubtitleLayout.offset(from: phoneOffset, moved: Double(value.translation.height), height: Double(screenHeight))
                },
            MagnificationGesture()
                .updating($pinched) { value, state, _ in state = value }
                .onEnded { value in phoneScale = PhoneSubtitleLayout.scale(from: phoneScale, magnification: Double(value)) })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { screenHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { screenHeight = $0 }
                })
            // "Arka planda sürdür" açıkken PiP katmanı altyazının arkasında, tam ekran ve neredeyse saydam: kullanıcı
            // görmez (siyah zeminde %1), iOS ise görünür sayar; bu ekrandan çıkınca görüntü küçük pencerede sürer.
            if model.backgroundPiP && BackgroundPiP.isSupported {
                PiPPreview()
                    .ignoresSafeArea()
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Mobile.Space.inline) {
                ForEach(Array(model.phoneLines.enumerated()), id: \.element.id) { index, line in
                    // Uzun çeviri en çok 3 satıra dengeli bölünür; sığmazsa yazı biraz küçülür (bkz. SubtitleWrap).
                    let wrapped = line.wrapped
                    // Önceki satır soldurulmaz, ikincil yazı renginde olur (TASARIM.md › Yazı). Konuşana göre renk
                    // açıksa güncel satırdaki "Mattia: …" o konuşanın renginde (bkz. SpeakerColors).
                    let previous = index < model.phoneLines.count - 1
                    Self.subtitleText(wrapped.text, colored: model.settings.speakerColors && !previous && !line.paragraphs,
                                      base: previous ? Mobile.Palette.secondary : textColor, book: model.speakerBook,
                                      wholeLine: model.settings.style.nameColorMode == .line)
                        .font(Mobile.TypeScale.subtitle(landscape: true, scale: scale * CGFloat(wrapped.scale)))
                        .fontWeight(model.settings.style.bold ? .bold : nil)
                        .opacity(line.fading ? 0.4 : 1)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                }
            }
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { subtitleFrame = proxy.frame(in: .named(Self.subtitleSpace)) }
                    .onChange(of: proxy.frame(in: .named(Self.subtitleSpace))) { subtitleFrame = $0 }
            })
            .padding(.horizontal, Mobile.Space.screen)
            .padding(.bottom, Mobile.Space.screen * 2)
            // Parmakla yukarı ya da aşağı taşınır (ekranın en çok %40'ı); yazı ekrandan çıkmaz, altı kesilmez (#1903).
            .offset(y: CGFloat(PhoneSubtitleLayout.shift(liveOffset * Double(screenHeight), top: Double(subtitleFrame.minY),
                                                         bottom: Double(subtitleFrame.maxY), area: Double(areaHeight))))
            // Ek alanların (görev, telefon, bildirim) çevirisi oyundaki yerinde küçük kutuda (TV'deki gibi).
            GeometryReader { proxy in
                // "Ekranı çevir" ekrandayken onun yazılarının yerindeki ek alan kutusu çizilmez: aynı yazı iki kez üst üste
                // görünmesin (#827).
                ForEach(model.phoneRegions.filter { region in
                    region.items == nil
                        && (region.box.map { box in !model.screenItems.contains { ScreenTranslation.overlap(box, $0.box) >= ScreenTranslation.coverShare } } ?? true)
                }) { region in
                    let box = region.box ?? TextBox(left: 0.6, top: 0.05, right: 0.95, bottom: 0.2)
                    Text(verbatim: region.text)
                        .font(Mobile.TypeScale.caption)
                        .foregroundStyle(Mobile.Palette.text)
                        .padding(Mobile.Space.titleToBody)
                        // "Köşeli" seçiliyse kutu düz dikdörtgen (TV ile aynı, #1613).
                        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: model.settings.style.corner(6)))
                        .frame(maxWidth: max(120, proxy.size.width * (box.right - box.left)), alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .position(x: proxy.size.width * (box.left + box.right) / 2, y: proxy.size.height * box.top + 24)
                }
            }
            .gameFrame(Self.pad)
            .allowsHitTesting(false)
            // Bloklu ek alanlar (GTA 6 telefonunun mesajları, kendiliğinden bulunan ekran yazısı) ve "Ekranı çevir" sonuçları:
            // her çeviri kendi yazısının yerinde, aynı boyda ve özgün yazının stilinde (zemin ve yazı rengi, kalınlık, hiza;
            // TV ve Android'deki gibi). Telefonun her mesajı kendi balonunun üstünde, balonun renginde; eskiden bütün sohbet
            // telefonun üstünde tek siyah kutuda birleşiyordu. "Ekranı çevir" ekrandayken onun yerindeki bloklar çizilmez (#827).
            // Yanda Panel'de GTA 6 telefonunun mesajları telefonun yanındaki sohbet panelinde (Mac, Windows, Android, TV ile
            // aynı çizim; `PhonePanelView`), panel dışındaki yazılar kendi yerinde.
            let placed = PhoneModel.placedItems(model.phoneRegions, screen: model.screenItems)
            let panel = ScreenPhoneCard.panel(placed)
            GeometryReader { proxy in
                if let panel { PhonePanelInFrame(panel, size: proxy.size, minFont: 12) }
                // Kareden ölçülmüş öğeler yerinde birebir (TV, Mac, Windows, Android ile aynı: `ScreenFit.exact`).
                ExactScreenText(items: (panel?.outside ?? placed).filter { $0.paint != nil }, size: proxy.size)
                ForEach(Array((panel?.outside ?? placed).filter { $0.paint == nil }.enumerated()), id: \.offset) { _, item in
                  if ScreenFit.takesPart(item) {
                    Self.fittedBlock(item, size: proxy.size)
                  } else {
                    let box = item.box
                    let backdrop = ScreenPhoneCard.isBackdrop(item)
                    let width = backdrop ? proxy.size.width * (box.right - box.left) : max(60, proxy.size.width * (box.right - box.left))
                    let height = proxy.size.height * (box.bottom - box.top)
                    let size = max(10, min(28, proxy.size.height * item.lineHeight * 0.8))
                    let alignment: TextAlignment = switch item.look?.align {
                    case .center: .center
                    case .right: .trailing
                    default: .leading
                    }
                    let frameAlignment: Alignment = switch item.look?.align {
                    case .center: .center
                    case .right: .trailing
                    default: .leading
                    }
                    Text(verbatim: backdrop ? "" : item.translation)
                        .font(.system(size: size, weight: item.look?.bold == true ? .bold : .semibold))
                        .foregroundStyle(Self.screenColor(item.style?.foreground) ?? Mobile.Palette.text)
                        .multilineTextAlignment(alignment)
                        .padding(Mobile.Space.hair)
                        .frame(width: width, alignment: frameAlignment)
                        .frame(minHeight: backdrop ? height : 0)
                        .background((Self.screenColor(item.style?.background) ?? .black).opacity(item.look == nil && item.style == nil ? 0.85 : 1),
                                    in: RoundedRectangle(cornerRadius: model.settings.style.corner(4)))
                        .fixedSize(horizontal: false, vertical: true)
                        .position(x: proxy.size.width * box.left + width / 2,
                                  y: proxy.size.height * (box.top + box.bottom) / 2)
                  }
                }
            }
            .gameFrame(Self.pad)
            .allowsHitTesting(false)
            // Hizalı telefon paneli solarak gelir ve gider (TV, Mac, Windows, Android ile aynı).
            .animation(.easeOut(duration: 0.25), value: panel == nil)
            VStack(spacing: Mobile.Space.micro) {
                Text("Drag the subtitle up or down; pinch to change the text size.")
                Text("Keep the phone screen on while you play; translation stops when the screen turns off. Keep it plugged in.")
            }
            .font(Mobile.TypeScale.caption)
            .foregroundStyle(Mobile.Palette.tertiary)
            .multilineTextAlignment(.center)
            .padding(.bottom, Mobile.Space.inline)
            .allowsHitTesting(false)
            // Altyazı ekrandayken ipucu gizlenir; altyazı ekranın altını da kullanır (#1903, Android ile aynı).
            .opacity(model.phoneLines.isEmpty ? 1 : 0)
        }
        .coordinateSpace(name: Self.subtitleSpace)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { areaHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { areaHeight = $0 }
        })
        .contentShape(Rectangle())
        .gesture(placeGesture)
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: Mobile.Space.inline) {
                MobilePill(text: statusText, live: model.sessionState == .streaming)
                if model.sessionState != .streaming {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if model.offersReconnect(now: context.date) {
                            Button { model.reconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                                .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
                        }
                    }
                }
            }
            .padding(Mobile.Space.screen)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Mobile.Space.inline) {
                // Telefon kendiliğinden dönmezse (yön kilidi, iOS isteği geri çevirdi) elle döndürülür (#559). iPad'de yok:
                // çoklu görevi açık iPad uygulamasında iOS yön isteğini yok sayar, tablet elle döndürülür.
                if !Self.pad {
                    IconButton(symbol: "rotate.right", label: "Rotate screen") {
                        landscape.toggle()
                        Orientation.request(Orientation.subtitleMask(landscape: landscape))
                    }
                }
                if model.sessionState == .streaming {
                    IconButton(symbol: model.screenState == .idle ? "text.viewfinder" : "xmark.circle",
                               label: model.screenState == .idle ? "Translate screen" : "Remove screen translations") {
                        model.translateScreen()
                    }
                }
                IconButton(symbol: "xmark", label: "Close") { dismiss() }
            }
            .padding(Mobile.Space.screen)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Altyazı ekranı siyah zeminde: açık görünümde de yazı ve düğmeler koyu dilde çizilir.
        .environment(\.colorScheme, .dark)
        .onAppear {
            landscape = true
            orientationToken = Orientation.hold()
            Orientation.request(.landscape)
        }
        .onDisappear {
            Orientation.release(orientationToken)
        }
    }

    /// iPad: oyun karesi (16:9) ekranın ortasında, kenarlarda siyah pay; ek alanlar ve ekran yazıları bu çerçevede oyundaki
    /// yerlerine çizilir. 4:3 iPad ekranında tüm ekrana yayılsalar dikeyde kayarlardı. iPhone'da (yatayda ~19,5:9, 16:9'a
    /// yakın) eskisi gibi tüm ekran.
    private static var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var statusText: String {
        if model.demoMode { return String(localized: "Demo mode") }
        guard model.sessionState == .streaming else { return model.ps5StatusText }
        // Xbox'ta "PS5 bağlı" yazmasın: bağlı konsolun türü söylenir.
        if model.isXbox {
            return model.packsActive ? String(localized: "Xbox connected · ready translation") : String(localized: "Xbox connected")
        }
        return model.packsActive ? String(localized: "PS5 connected · ready translation") : String(localized: "PS5 connected")
    }

    private var scale: Double { Double(model.settings.style.fontSize) / Double(SubtitleStyle().fontSize) * liveScale }

    /// "#RRGGBB" → renk; geçersizse nil.
    /// Özgün stilli ekran yazısı TV ve Mac ile aynı yerleşimle (`ScreenFit.lines`): yazı boyu satır yüksekliğinin 0,95'i;
    /// kutu özgün yazının genişliğinde kalır, yana hiç genişlemez. Türkçe uzunsa yatayda biraz sıkışır, sonra küçülür, sonra
    /// satır kırılıp kutu aşağı uzar: yandaki tuş simgesi görünür kalır (#1203).
    @ViewBuilder
    static func fittedBlock(_ item: ScreenTranslation.Item, size: CGSize) -> some View {
        let line = max(1, item.lineHeight * size.height)
        let baseSize = line * 0.95
        let boxHeight = max(0, item.box.bottom - item.box.top) * size.height
        let bold = item.look?.bold == true
        let left = item.box.left * size.width, width = max(1, item.box.right - item.box.left) * size.width
        let fit = ScreenFit.lines(item.translation, width: width, rows: item.rows,
                                  floor: ScreenFit.floor(fontSize: baseSize, screenHeight: size.height)) {
            ScreenFit.textWidth($0, size: baseSize, bold: bold)
        }
        let fontSize = baseSize * fit.scale
        let pitch = max(boxHeight / CGFloat(max(1, fit.lines.count)), fontSize * 1.05)
        let height = max(boxHeight, pitch * CGFloat(fit.lines.count))
        let alignment: Alignment = switch item.look?.align {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
        let anchor: UnitPoint = switch item.look?.align {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
        VStack(alignment: alignment.horizontal, spacing: 0) {
            ForEach(Array(fit.lines.enumerated()), id: \.offset) { _, text in
                Text(verbatim: text)
                    .font(.system(size: fontSize, weight: bold ? .bold : .semibold))
                    .foregroundStyle(screenColor(item.style?.foreground) ?? Mobile.Palette.text)
                    .lineLimit(1)
                    .fixedSize()
                    .scaleEffect(x: fit.squeeze, y: 1, anchor: anchor)
                    .frame(width: width, height: pitch, alignment: alignment)
            }
        }
        .frame(width: width, alignment: alignment)
        .frame(minHeight: boxHeight)
        .background(screenColor(item.style?.background) ?? .black)
        .position(x: left + width / 2, y: item.box.top * size.height + height / 2)
    }

    private static func screenColor(_ hex: String?) -> Color? {
        guard let hex, let rgb = SpeakerColors.rgb(hex) else { return nil }
        return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Ayarlar › Altyazı Görünümü › Yazı Rengi (TV ile aynı renk; eski kayıtta beyaz ya da sarı).
    private var textColor: Color {
        SubtitlePalette.color(SubtitlePalette.textHex(model.settings.style)) ?? Mobile.Palette.text
    }

    /// Konuşana göre renkli altyazı: adlı satır (bölünmüş devamıyla) konuşanın renginde, diğerleri `base` renginde.
    /// `wholeLine` (Karakter Adı › Tüm Satır): ad ve cümle o konuşanın renginde.
    private static func subtitleText(_ text: String, colored: Bool, base: Color, book: SpeakerColorBook? = nil,
                                     wholeLine: Bool = false) -> Text {
        guard colored else { return Text(verbatim: text).foregroundColor(base) }
        return SpeakerColors.segments(in: text, book: book, wholeLine: wholeLine).reduce(Text(verbatim: "")) { result, segment in
            let rgb = segment.color.flatMap(SpeakerColors.rgb)
            let color = rgb.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) } ?? base
            return result + Text(verbatim: segment.text).foregroundColor(color)
        }
    }

    // Parlaklık kısılmaz: altyazı ekranı açıkken parlaklık 0,4'e indiriliyordu, kullanıcı ekranı karanlık buluyordu (#559).
    // Ekran çeviri sürerken zaten kararmaz (PhoneModel.keepScreenAwake).
}

/// Altyazı ekranı açılınca telefon yataya döner. Uygulamanın izin verdiği yönler (`allowed`, AppDelegate okur) önce
/// isteğe daraltılır, sonra iOS'tan dönüş istenir: yalnız `requestGeometryUpdate` çağrısı ekran sunulurken bazı
/// telefonlarda geri çevriliyor, ekran dik kalıyordu (#559).
@MainActor
enum Orientation {
    /// Uygulamanın genelde izin verdiği yönler (Info.plist ile aynı): iPhone'da dik ve iki yatay, iPad'de dört yön.
    static var standard: UIInterfaceOrientationMask { UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown }
    /// AppDelegate `supportedInterfaceOrientationsFor` ile bunu döner.
    static var allowed: UIInterfaceOrientationMask = standard

    /// "Ekranı döndür" düğmesinin istediği yön.
    nonisolated static func subtitleMask(landscape: Bool) -> UIInterfaceOrientationMask { landscape ? .landscape : .portrait }

    /// Altyazı ekranının her açılışı yeni bir numara alır. Kapatıp hemen yeniden açınca eski ekranın `onDisappear`'ı yeni
    /// ekranın `onAppear`'ından sonra gelebiliyor; eskiden bu geç `release` yeni ekranı dike çeviriyor, ekran yan dönmüyordu
    /// (TestFlight, X). Eski ekranın bırakması artık yalnız kendi isteğini geri alır.
    private static var holder = 0

    /// Altyazı ekranı açıldı: döndürmeyi bu ekran yönetir; dönen numara `release(_:)`'e verilir.
    static func hold() -> Int {
        holder += 1
        return holder
    }

    static func request(_ mask: UIInterfaceOrientationMask) {
        allowed = mask
        apply(mask)
        // Ekran sunulma animasyonu sürerken gelen istek yok sayılabiliyor: kısa süre sonra bir kez daha istenir.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if allowed == mask { apply(mask) }
        }
    }

    /// Altyazı ekranı kapandı: uygulama yine her yöne döner, telefon dike geçer (iPad olduğu yönde kalır: masada ya da
    /// standında yatay duran tablet zorla dikeye çevrilmez). Bu arada yeni altyazı ekranı açıldıysa (numara değiştiyse) onun
    /// yönüne dokunulmaz.
    static func release(_ token: Int) {
        guard token == holder else { return }
        allowed = standard
        apply(UIDevice.current.userInterfaceIdiom == .pad ? standard : .portrait)
    }

    private static func apply(_ mask: UIInterfaceOrientationMask) {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                RemotePlayLog.write("Ekran yönü değişmedi: \(error.localizedDescription)")
            }
        }
    }
}

// MARK: - 7 Kullanım turu (ilk açılışta bir kez, 4 adım)

struct CoachTour: View {
    let anchors: [TourTarget: Anchor<CGRect>]
    /// Konsol Xbox seçiliyse ilk adım "Xbox'ta oyunu açtıktan sonra" der (#1470).
    var xbox = false
    let onFinish: () -> Void
    @State private var step = 0

    private var steps: [(title: LocalizedStringKey, text: LocalizedStringKey)] {
        [
            ("Start translating here", LocalizedStringKey(ConsoleText.tourStart(xbox: xbox))),
            ("Where the subtitles appear", "On the TV over the game, or on this phone. Tap to change it."),
            ("Ready packs", "In popular games the subtitles come from ready translations, without waiting."),
            ("Profile and settings", "Your devices, PSN account and translation settings are here."),
        ]
    }

    var body: some View {
        GeometryReader { proxy in
            let target = TourTarget(rawValue: step) ?? .start
            let rect = anchors[target].map { proxy[$0].insetBy(dx: -6, dy: -6) }
            ZStack(alignment: .topLeading) {
                // %72 karartma, vurgulanan öğenin çevresinde delik ve düz amber halka (parıltı yok).
                Color.black.opacity(0.72)
                    .reverseMask {
                        if let rect {
                            RoundedRectangle(cornerRadius: Mobile.Radius.control).frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }
                if let rect {
                    RoundedRectangle(cornerRadius: Mobile.Radius.control)
                        .strokeBorder(Mobile.Palette.accent, lineWidth: 2)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                card
                    .padding(.horizontal, Mobile.Space.screen)
                    .frame(maxWidth: .infinity)
                    .position(x: proxy.size.width / 2, y: cardY(rect: rect, height: proxy.size.height))
            }
        }
        .ignoresSafeArea()
        .transition(.opacity)
    }

    private func cardY(rect: CGRect?, height: CGFloat) -> CGFloat {
        guard let rect else { return height / 2 }
        // Kart vurgulanan öğenin karşı yarısında durur.
        return rect.midY > height / 2 ? max(140, rect.minY - 120) : min(height - 140, rect.maxY + 120)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Mobile.Space.gap) {
            HStack {
                Text(verbatim: "\(step + 1) / \(steps.count)").font(Mobile.TypeScale.caption).monospacedDigit()
                    .foregroundStyle(Mobile.Palette.secondary)
                Spacer()
                Button("Skip", action: onFinish).buttonStyle(.mobileGhost)
            }
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(steps[step].title).font(Mobile.TypeScale.title)
                Text(steps[step].text).font(Mobile.TypeScale.body).foregroundStyle(Mobile.Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                PageDots(count: steps.count, current: step)
                Spacer()
                Button(step == steps.count - 1 ? "Done" : "Next") {
                    if step == steps.count - 1 { onFinish() } else { withAnimation { step += 1 } }
                }
                .buttonStyle(MobileButtonStyle(kind: .primary))
                .frame(width: 120)
            }
        }
        .padding(Mobile.Space.tile)
        .background(Mobile.Palette.surface2, in: RoundedRectangle(cornerRadius: Mobile.Radius.tile))
        .overlay(RoundedRectangle(cornerRadius: Mobile.Radius.tile).strokeBorder(Mobile.Palette.border))
    }
}

extension View {
    /// Verilen şekli görünümden oyar (turdaki delik).
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle().overlay { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}

/// "Ekranı çevir": oyun ekranının tamamını çevirir; çeviri sürerken ya da sonuçlar ekrandayken dokununca kaldırır.
/// Çeviri sürüyor ekranının alt satırında küçük düğme.
struct ScreenTranslateButton: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            model.translateScreen()
        } label: {
            switch model.screenState {
            case .idle: Label("Translate screen", systemImage: "text.viewfinder")
            case .working: Label("Translating the screen…", systemImage: "hourglass")
            case .shown: Label("Remove screen translations", systemImage: "xmark.circle")
            }
        }
        .buttonStyle(MobileButtonStyle(kind: .secondary, compact: true))
    }
}

extension View {
    /// iPad altyazı ekranında oyun karesinin (16:9) çerçevesi: ekranın ortasına sığdırılır. `on` false ise tüm ekran.
    @ViewBuilder func gameFrame(_ on: Bool) -> some View {
        if on {
            aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            self
        }
    }
}
