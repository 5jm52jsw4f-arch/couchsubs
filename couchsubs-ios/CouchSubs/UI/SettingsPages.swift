// SPDX-License-Identifier: AGPL-3.0-only
// Ayarlar'ın bölümleri (sadeleştirilmiş, 30 Kas 2026): Çeviri · Altyazı · Okuma · Cihazlar · Uygulama, Uygulama içinden
// Gelişmiş (core SettingsGroup; Mac, Windows ve Android ile aynı ad ve sıra). Alt sayfalar: Türkçe Seslendirme, Ek Alanlar,
// Oyun Profilleri; Paketler kendi sayfasında (Route.packs). Her seçimin altında ne yaptığını söyleyen bir satır var.
// Android'de aynı bölümler ve metinler (ui/SettingsPages.kt); fark scripts/parity-check.py'de denetlenir.

import CouchSubsCore
import RemotePlay
import SwiftUI

/// Ayarlar'ın sayfaları: beş ana bölüm (SettingsGroup.main), Gelişmiş ve alt sayfalar.
enum PhoneSettingsSection: String, Hashable, CaseIterable {
    case translation, subtitles, reading, devices, app, advanced
    case dubbing, extraAreas, gameProfiles

    /// Ayarlar kökündeki beş bölüm (dört platformda aynı sıra).
    static let main: [PhoneSettingsSection] = SettingsGroup.main.map(PhoneSettingsSection.init)

    init(_ group: SettingsGroup) {
        switch group {
        case .translation: self = .translation
        case .subtitles: self = .subtitles
        case .reading: self = .reading
        case .devices: self = .devices
        case .app: self = .app
        case .advanced: self = .advanced
        }
    }

    /// Eski bölüm kimliğinin (basics, appearance, advanced, area, packs, dubbing, outputs, console; eski bağlantılar,
    /// bildirimler, hata ayıklama rotaları) yeni yeri. Ayrı sayfası olanlar o sayfayı açar (Oyun Paketleri → Paketler,
    /// Türkçe Seslendirme → kendi sayfası); ötekiler `SettingsGroup.of(legacySection:)` ile yeni bölümü.
    static func route(legacy id: String) -> Route? {
        switch id.lowercased() {
        case "packs": return .packs
        case "dubbing": return .settingsPage(.dubbing)
        default: return SettingsGroup.of(legacySection: id).map { .settingsPage(PhoneSettingsSection($0)) }
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .translation: "Translation"
        case .subtitles: "Subtitles"
        case .reading: "Reading"
        case .devices: "Devices"
        case .app: "App"
        case .advanced: "Advanced"
        case .dubbing: "Turkish Dubbing"
        case .extraAreas: "Extra Areas"
        case .gameProfiles: "Game Profiles"
        }
    }

    var hint: LocalizedStringKey {
        switch self {
        case .translation: "Engine, Speed, Packs"
        case .subtitles: "Where, Look"
        case .reading: "Area, On-Screen Text"
        case .devices: "Console, TV, OBS"
        case .app: "Theme, Privacy, Help"
        case .advanced: "Technical Settings"
        case .dubbing: "Voices and characters."
        case .extraAreas: "Other parts of the screen you want translated."
        case .gameProfiles: "Areas saved separately for each game."
        }
    }

    var icon: String {
        switch self {
        case .translation: "character.bubble"
        case .subtitles: "textformat.size"
        case .reading: "viewfinder"
        case .devices: "tv"
        case .app: "gearshape"
        case .advanced: "gearshape.2"
        case .dubbing: "waveform"
        case .extraAreas: "rectangle.dashed"
        case .gameProfiles: "person.crop.rectangle.stack"
        }
    }

    var tint: Color {
        switch self {
        case .translation, .reading: .dsAmber
        case .subtitles, .devices: .dsPeach
        case .app, .gameProfiles: .dsOlive
        case .advanced: .dsLive
        case .dubbing: .dsPlum
        case .extraAreas: .dsTeal
        }
    }

    var route: Route { .settingsPage(self) }
}

/// Ayarlar menüsündeki bölüm satırı: renkli simge karesi, ad ve alt yazı (Mac'teki NavRow).
struct SettingsSectionRow: View {
    let section: PhoneSettingsSection

    var body: some View {
        HStack(spacing: Mobile.Space.gap) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.radius("chip"), style: .continuous).fill(section.tint.opacity(0.16))
                Image(systemName: section.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(section.tint)
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(section.title).font(Mobile.TypeScale.headline).foregroundStyle(Mobile.Palette.text)
                Text(section.hint).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Mobile.Space.inline)
            RowChevron()
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// Başka sayfaya giden satır: başlık, altında bir satır açıklama, sağda ok (Paketler ›, Ek Alanlar › …).
struct SettingsLinkRow: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    var detail: String?

    var body: some View {
        HStack(spacing: Mobile.Space.gap) {
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(title).font(Mobile.TypeScale.headline).foregroundStyle(Mobile.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(hint).dsMuted()
            }
            Spacer(minLength: Mobile.Space.inline)
            if let detail {
                Text(verbatim: detail).font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.secondary).lineLimit(1)
            }
            RowChevron()
        }
        .frame(minHeight: Mobile.Control.row)
        .padding(.vertical, Mobile.Space.inline)
        .contentShape(Rectangle())
    }
}

/// Bir ayar bölümünün sayfası.
struct SettingsPageScreen: View {
    let section: PhoneSettingsSection
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel
    @EnvironmentObject private var app: AppModel

    var body: some View {
        MobileScreen {
            BackHeader(title: section.title)
        } content: {
            switch section {
            case .translation: TranslationPage(path: $path)
            case .subtitles: SubtitlesPage(path: $path)
            case .reading: ReadingPage()
            case .devices: DevicesPage(path: $path)
            case .app: AppPage(path: $path)
            case .advanced: AdvancedPage()
            case .dubbing: DubbingTile()
            case .extraAreas: ExtraAreasTile()
            case .gameProfiles:
                AreaProfileTile(areas: model.gameAreas)
                GameProfilesTile(areas: model.gameAreas)
            }
            DeveloperSignature()
        } bottom: {
            EmptyView()
        }
        .onAppear { app.analytics.screen("settings_" + section.rawValue) }
    }
}

/// Açık/kapalı ayar: anahtar solda (yeni dil), başlık ve altında isteğe bağlı açıklama (Mac'teki DSSwitchRow).
struct SettingSwitch: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(title).font(Mobile.TypeScale.headline).fixedSize(horizontal: false, vertical: true)
                if let subtitle { Text(subtitle).dsMuted() }
            }
        }
    }
}

/// Seçimin hazır değerlere uymadığı ("Özel (Eski Ayarınız)"): seçilemez, yalnız gösterilir; altında ne olduğu.
private struct CustomChoiceNote: View {
    let hint: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: Mobile.Space.hair) {
            Text("Custom (Your Earlier Setting)").font(Mobile.TypeScale.headline).foregroundStyle(Mobile.Palette.accentText)
            Text(hint).dsMuted()
        }
        .padding(.top, Mobile.Space.controlToHint)
    }
}

/// Alt alta seçenekler: her birinde ad ve altında ne yaptığı (uzun Türkçe adlar sekmeye sığmıyordu).
private struct ChoiceOptions<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: LocalizedStringKey, hint: LocalizedStringKey)]

    var body: some View {
        VStack(spacing: Mobile.Space.gap) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                        Text(option.title).font(Mobile.TypeScale.headline)
                        Text(option.hint).dsMuted()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(DSOptionStyle(selected: selection == option.value))
            }
        }
    }
}

// MARK: - Çeviri

private struct TranslationPage: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        EngineTile()
        Tile(spacing: Mobile.Space.unit) {
            let pace = Binding<TranslationPace?>(get: { model.settings.translationPace }, set: { model.settings.translationPace = $0 })
            VStack(alignment: .leading, spacing: 0) {
                Text("Speed").font(Mobile.TypeScale.headline).padding(.bottom, Mobile.Space.inline)
                DSTabs(selection: pace, items: [(TranslationPace?.some(.fast), "Fast"), (TranslationPace?.some(.balanced), "Balanced"), (TranslationPace?.some(.accurate), "Accurate")])
                if let explanation = pace.wrappedValue?.explanation {
                    Text(explanation).dsMuted().padding(.top, Mobile.Space.controlToHint)
                } else {
                    CustomChoiceNote(hint: "The wait times were changed by hand in Advanced. Pick one above to use a ready setting.")
                }
            }
            // Oyun dili İngilizce değilken paketler hiç kullanılmaz (CS-23K2TN); Mac, Windows ve Android'de aynı not.
            VStack(alignment: .leading, spacing: Mobile.Space.controlToHint) {
                SettingUnit(title: "Game Language", hint: model.settings.translationEngine != .free
                            ? "Online engines only translate English games. Other game languages use the free translation." : "Translated into Turkish.") {
                    DSSelect(selection: $model.settings.sourceLanguage,
                             options: [("en", String(localized: "English")), ("ja", String(localized: "Japanese")), ("de", String(localized: "German")),
                                       ("fr", String(localized: "French")), ("es", String(localized: "Spanish"))])
                }
                if model.settings.sourceLanguage != "en" {
                    Text("Game packs are only used for English games.").dsMuted()
                }
            }
        }
        Tile(spacing: Mobile.Space.unit) {
            SettingUnit(title: "Game Packs", hint: packsHint) {
                DSTabs(selection: $model.settings.gamePacksChoice,
                       items: [(GamePacksChoice.off, "Off"), (.on, "On"), (.packOnly, "Pack Only")])
            }
            SettingSwitch(title: "Ask Which Game I'm Playing",
                          subtitle: "If no pack recognises the game, asked once two minutes after translation starts.",
                          isOn: $model.settings.askGame)
        }
        Tile(spacing: 0) {
            NavigationLink(value: Route.packs) {
                SettingsLinkRow(title: "Packs", hint: "Downloaded games and their translations.",
                                detail: model.installedPacks.isEmpty ? nil : "\(model.installedPacks.count)")
            }
            RowDivider()
            NavigationLink(value: Route.settingsPage(.dubbing)) {
                SettingsLinkRow(title: "Turkish Dubbing", hint: "Voices and characters.")
            }
        }
        .buttonStyle(.plain)
    }

    private var packsHint: LocalizedStringKey {
        switch model.settings.gamePacksChoice {
        case .off: "Every line is translated live."
        case .on: "Known games use their ready translation; other lines are translated live."
        case .packOnly: "Show only subtitles matched in a game pack. Skip lines without a match."
        }
    }
}

// MARK: - Altyazı

private struct SubtitlesPage: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel
    @State private var sent = false

    var body: some View {
        // Altyazının nerede gösterileceği tek yerde (eski Çıkış Ekranları sekmesi, Profil › Altyazı hedefi ve Cihazlar).
        Tile(spacing: Mobile.Space.gap) {
            SectionTitle("Show Subtitles On")
            ForEach([SubtitleOutput.tv, .computer, .both, .obs], id: \.self) { output in
                Button { choose(output) } label: {
                    VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                        Text(title(output)).font(Mobile.TypeScale.headline)
                        Text(hint(output)).dsMuted()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(DSOptionStyle(selected: model.settings.output == output))
            }
        }
        SubtitleLookTiles()
        if model.settings.output.usesPlacement {
            // TV'de çevirinin yeri (Mac ve Windows'taki Yeri seçimi, Android ile aynı): üstünde/altında seçilince oyundaki
            // İngilizce altyazı da görünür; sabit yerde yükseklik kaydırıcıyla ayarlanır, bırakınca TV'de örnek altyazı çıkar.
            Tile(spacing: Mobile.Space.unit) {
                SettingUnit(title: "Turkish Placement", hint: placementHint(model.settings.style.placement)) {
                    Text("On the TV and in OBS: where the Turkish line sits next to the English subtitle.").dsMuted()
                        .padding(.bottom, Mobile.Space.inline)
                    SegmentedTabs(options: [SubtitlePlacement.cover: "Cover", .above: "Above", .below: "Below", .fixed: "Fixed"],
                                  selection: $model.settings.style.placement)
                }
                // "Sıkı örtü" yalnız Örtsün'de (OverlayCover.tightCoverShown; Mac, Windows, Android ile aynı).
                if OverlayCover.tightCoverShown(placement: model.settings.style.placement) {
                    SettingSwitch(title: "Tight cover (no padding)",
                                  subtitle: "The box fits the English line exactly; the text sits close to the edge.",
                                  isOn: $model.settings.style.tightCover)
                }
                if model.settings.style.placement == .fixed {
                    DSSliderRow(title: "Height on screen", valueText: "%\(model.settings.style.bottomPercent)",
                                value: Binding(get: { Double(model.settings.style.bottomPercent) },
                                               set: { model.settings.style.bottomPercent = Int($0.rounded()) }), range: 0...85, step: 1,
                                hint: "A sample subtitle appears on the TV when you let go of the slider. In fixed position you can also move subtitles with the ▲ and ▼ buttons on the TV remote.") { editing in
                        if !editing { model.sendTestSubtitle() }
                    }
                }
            }
        }
        Tile(spacing: Mobile.Space.gap) {
            if sent {
                DSSuccessBadge(text: "Sent", fullWidth: true)
            } else {
                Button("Send Test Subtitle") {
                    model.sendTestSubtitle()
                    sent = true
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, fullWidth: true))
            }
            Text("Shows a sample line wherever the subtitles go.").dsMuted()
            if model.settings.output.showsOnTV, model.testTVNotConnected, model.tvClients == 0 {
                MobileNote(text: String(localized: "The test subtitle did not reach the TV because the TV app is not connected. Open CouchSubs on the TV. If the TV shows a 6-digit code, don't type it anywhere: approve it in the “Pair this TV?” window that opens on this phone, then test again."))
            }
        }
        .task(id: sent) {
            guard sent else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            sent = false
        }
    }

    /// Seçili yerin tek satır açıklaması (Mac ve Windows ile aynı metinler); yer seçimi TV'de ve OBS'te geçerli.
    private func placementHint(_ placement: SubtitlePlacement) -> LocalizedStringKey {
        switch placement {
        case .cover: "The Turkish line covers the English subtitle."
        case .above: "The Turkish line sits just above the English subtitle."
        case .below: "The Turkish line sits just below the English subtitle."
        case .fixed: "The Turkish line always stays at the height you choose."
        }
    }

    /// TV gerektiren seçim TV eşli değilken önce TV seçimini açar.
    private func choose(_ output: SubtitleOutput) {
        model.settings.output = output
        if output.showsOnTV, !model.hasTV { path.append(.target) }
    }

    private func title(_ output: SubtitleOutput) -> LocalizedStringKey {
        switch output {
        case .tv: "TV"
        case .computer: "This Phone"
        case .both: "Both"
        case .obs: "Stream Only (OBS)"
        }
    }

    private func hint(_ output: SubtitleOutput) -> LocalizedStringKey {
        switch output {
        case .tv: "Subtitles are shown on the TV."
        case .computer: "Subtitles are shown on this phone's screen."
        case .both: "Subtitles are shown on the TV and on this phone's screen."
        case .obs: "Only for streaming: subtitles go to the OBS overlay."
        }
    }
}

// MARK: - Okuma

private struct ReadingPage: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        AreaTile(resetTitle: "Reset Areas")
        Tile(spacing: Mobile.Space.unit) {
            // Ekran yazıları: yedi eski anahtarın yerine tek seçim (ScreenTextChoice). Eski değerler uymuyorsa Özel görünür,
            // seçilemez, dokunulmaz.
            let choice = model.settings.screenTextChoice
            VStack(alignment: .leading, spacing: Mobile.Space.gap) {
                SectionTitle("On-Screen Text")
                ChoiceOptions(selection: $model.settings.screenTextChoice, options: [
                    (.off, "Off", "Only the subtitles are translated."),
                    (.missionAndHelp, "Objectives and Tips", "Objective and help boxes on the screen are translated too."),
                    (.all, "All", "Menus and every other text on the screen are translated too."),
                ])
                if choice == .custom {
                    CustomChoiceNote(hint: "Your earlier choice of text types is kept. Pick one above to change it.")
                }
                // Görev ve İpuçları'nın alt anahtarı (#1662; `screenTextHelp`): kapalıyken tuş çubukları, sekme adları ve
                // yardım kutuları çevrilmez, görev kartı çevrilir. Mac, Windows ve Android'de aynı yerde.
                if choice == .missionAndHelp {
                    SettingSwitch(title: "Translate button prompts too",
                                  subtitle: "When off, button bars like Add Marker and Set Destination, tab names and help boxes are not translated; objective cards still are.",
                                  isOn: $model.settings.translatesButtonPrompts)
                }
                // Okuma alanı Tam ekranken otomatik ekran yazısı çalışmaz (`extraAreasPausedByFullScreen`; #1385).
                if choice != .off, model.settings.extraAreasPausedByFullScreen {
                    Text("Doesn't work while the reading area is Full Screen; pick Bottom above to turn it on.")
                        .font(Mobile.TypeScale.caption).foregroundStyle(Mobile.Palette.accentText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // Otomatik telefon okumasına ve "Ekranı çevir"e uygulanır; varsayılan Yanda Panel (dört platformda aynı).
        Tile(spacing: Mobile.Space.gap) {
            SectionTitle("GTA 6 Phone")
            ChoiceOptions(selection: $model.settings.gamePhoneChoice, options: [
                (.off, "Off", "Phone messages are not translated."),
                (.panel, "Side Panel", "The chat is shown next to the phone: the other person on the left, you on the right."),
                (.bubbles, "On the Bubbles", "Each message is translated over its own bubble."),
            ])
        }
        Tile(spacing: 0) {
            NavigationLink(value: Route.settingsPage(.extraAreas)) {
                SettingsLinkRow(title: "Extra Areas", hint: "Other parts of the screen you want translated.",
                                detail: model.settings.extraAreas.isEmpty ? nil : "\(model.settings.extraAreas.count)")
            }
            RowDivider()
            NavigationLink(value: Route.settingsPage(.gameProfiles)) {
                SettingsLinkRow(title: "Game Profiles", hint: "Areas saved separately for each game.")
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Cihazlar

private struct DevicesPage: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel
    @State private var confirmPSNSignOut = false

    var body: some View {
        Tile(spacing: 0) {
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                SectionTitle("Console")
                Text("The PS5, PS4 or Xbox the picture comes from.").dsMuted()
            }
            .padding(.vertical, Mobile.Space.gap)
            RowDivider()
            NavigationLink(value: Route.platform) {
                ListRow(symbol: "gamecontroller.fill", title: "Console", detail: model.isXbox ? "Xbox (Beta)" : "PlayStation 5")
            }
            RowDivider()
            NavigationLink(value: Route.ps5) {
                if model.isXbox {
                    ListRow(symbol: "gamecontroller", title: "Xbox and connection", detail: model.xboxConsole?.name)
                } else {
                    ListRow(symbol: "gamecontroller", title: "PS5 and connection", detail: model.console?.name)
                }
            }
            if !model.isXbox {
                RowDivider()
                NavigationLink(value: Route.psn) {
                    ListRow(symbol: "person.2.fill", title: "PSN account",
                            detail: model.accountId == nil ? String(localized: "Not set up") : String(localized: "Signed in"))
                }
            }
            if model.isXbox && model.xboxSignedIn {
                RowDivider()
                Button { model.signOutXbox() } label: { ListRow(symbol: "person.crop.circle.badge.xmark", title: "Sign out of Microsoft") }
            }
            if !model.isXbox && (model.accountId != nil || model.console != nil) {
                RowDivider()
                Button { confirmPSNSignOut = true } label: {
                    ListRow(symbol: "person.crop.circle.badge.xmark", title: "Sign out of PSN and reset the account")
                }
            }
        }
        .buttonStyle(.plain)
        if !model.isXbox && model.console != nil { ConsoleAddressTile() }
        if !model.isXbox { LoginPasscodeTile() }
        // Yalnız Xbox: uzaktan oynatmada Xbox sesi istemciye verip TV'yi susturabilir (PS5'te ses TV'de kalır).
        if model.isXbox {
            Tile {
                SettingSwitch(title: "Play Xbox sound on this device",
                              subtitle: "While remote play is running, the Xbox mutes the TV and sends game sound only to this device (an Xbox limitation). If you turn this off, the game has no sound. To hear it from the TV or speakers, connect this phone to a Bluetooth speaker or headphones.",
                              isOn: $model.settings.xboxAudioOnDevice)
            }
        }
        TVTile(path: $path)
        if model.asksTVInput {
            // Kurulumda seçilen TV girişi; değişince TV uygulaması o girişi açar (style.hdmiInput).
            Tile {
                SettingUnit(title: "TV input (HDMI)", hint: "The TV input the console is plugged into; the TV app opens it.") {
                    DSTabs(selection: Binding(get: { model.settings.style.hdmiInput }, set: { value in
                        model.settings.style.hdmiInput = value
                        model.sendTestSubtitle()
                    }), items: (1...4).map { (Int?.some($0), LocalizedStringKey("HDMI \($0)")) })
                }
            }
        }
        OBSTile()
        SecondScreenTile()
            .confirmationDialog("Sign out of PSN?", isPresented: $confirmPSNSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { model.signOutPSN() }
            } message: {
                Text("The second PSN account and the PS5 pairing are removed from this phone. To translate again, sign in with Sony and pair the PS5 again.")
            }
    }
}

// MARK: - Uygulama

private struct AppPage: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel
    @EnvironmentObject private var app: AppModel
    @AppStorage(PackNotice.settingKey) private var notifyPackUpdates = true
    @AppStorage(PhoneModel.notifyDisconnectKey) private var notifyDisconnect = true
    @AppStorage(UsageData.key) private var usageData = true
    @State private var confirmSetUpAgain = false

    var body: some View {
        Tile {
            SettingUnit(title: "Theme", hint: "The colors of the app's screens.") {
                DSTabs(selection: $model.settings.appearance, items: [(AppAppearance.dark, "Dark"), (.light, "Light"), (.system, "System")])
            }
        }
        // "Ekranı Karart" (#1584): görüntü ilk geldiğinde ekran kendiliğinden kararır (Mac, Windows, Android ile aynı).
        Tile(spacing: 0) {
            SectionTitle("Screen").padding(.top, Mobile.Space.gap)
            toggleRow("Dim the Screen When Translation Starts",
                      "Translation keeps running on a black screen: it saves battery and doesn't light up a dark room. Touch the screen, click or press a key to bring it back.",
                      isOn: $model.settings.dimScreenOnStart)
        }
        // Bildirimler ve arka planda sürdürme telefona özgü (masaüstü uygulaması arka planda zaten sürer).
        Tile(spacing: 0) {
            toggleRow("Notifications", "New packs and updates", isOn: $notifyPackUpdates)
            RowDivider()
            toggleRow(model.isXbox ? "Xbox connection" : "PS5 connection", "Notify me when the connection drops", isOn: $notifyDisconnect)
            RowDivider()
            // Android'de aynı ad ve açıklama (ön plan hizmetiyle zaten süren çeviriye küçük pencere).
            toggleRow("Keep translating in the background (Picture in Picture)",
                      "When you leave CouchSubs while translating, the game picture and the live subtitle stay in a small window; reading and sending to the TV continue.",
                      isOn: $model.backgroundPiP)
        }
        // Gizlilik: ortak havuz ve kullanım verisi (eski Paketler sayfası ve Profil'deydi).
        Tile(spacing: 0) {
            SectionTitle("Privacy").padding(.top, Mobile.Space.gap)
            toggleRow("Send the English Subtitles Read to the Shared Pool",
                      "Only the game's English text is sent, anonymously. It helps make better Turkish translations for everyone.",
                      isOn: $model.settings.sharePool)
            RowDivider()
            toggleRow("Usage Data", "Error and usage statistics", isOn: $usageData)
            RowDivider()
            Link(destination: AppConfig.privacyURL) { SettingsLinkRow(title: "Data and Privacy", hint: "How CouchSubs uses your data.") }
        }
        .buttonStyle(.plain)
        DemoModeTile(path: $path)
        Tile(spacing: 0) {
            Link(destination: AppConfig.helpURL) { SettingsLinkRow(title: "Help", hint: "Answers to common questions on the CouchSubs site.") }
            RowDivider()
            NavigationLink(value: Route.about) { SettingsLinkRow(title: "About", hint: "About CouchSubs", detail: AppIdentity.version) }
        }
        .buttonStyle(.plain)
        // remoteplay.log, altyazi.log ve varsa tvinstall.log tek dosyada, kişisel veri maskelenmiş (Android'de de aynı).
        Tile(spacing: Mobile.Space.gap) {
            LogShareButton(fullWidth: true, title: "Share logs")
            Text("Attach this file to your GitHub issue when reporting a problem, or send it to us.").dsMuted()
            LogSendButton()
            Text("Sends this session's log so a problem can be looked into; you get a code to share.").dsMuted()
        }
        Tile(spacing: 0) {
            Button { confirmSetUpAgain = true } label: {
                SettingsLinkRow(title: "Set Up Again", hint: "Go through the setup steps again; your settings are kept.")
            }
            RowDivider()
            NavigationLink(value: Route.settingsPage(.advanced)) {
                SettingsLinkRow(title: "Advanced", hint: "Wait times, reading and technical settings.")
            }
        }
        .buttonStyle(.plain)
        // Mac ile aynı onay (ad, düğme ve açıklama).
        .confirmationDialog("Set up again?", isPresented: $confirmSetUpAgain, titleVisibility: .visible) {
            Button("Set up again", role: .destructive) {
                path.removeAll()
                model.resetSetup()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The saved PS5, account and TV connection will be removed.")
        }
        .onChange(of: usageData) { value in app.analytics.setCollection(value) }
        // Bağlantı bildirimi açılınca izin hemen istenir (yoksa ilk çeviride).
        .onChange(of: notifyDisconnect) { value in if value { model.requestNotificationPermission() } }
        .onChange(of: notifyPackUpdates) { value in if value { model.requestNotificationPermission() } }
    }

    private func toggleRow(_ title: LocalizedStringKey, _ caption: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(title).font(Mobile.TypeScale.headline).fixedSize(horizontal: false, vertical: true)
                Text(caption).dsMuted()
            }
        }
        .padding(.vertical, Mobile.Space.gap)
    }
}

// MARK: - Gelişmiş

/// Uygulama › Gelişmiş: teknik ayarlar başlıklarıyla; en altta tek "Gelişmiş Ayarları Varsayılana Döndür"
/// (`restoringAdvancedDefaults()`, dört platformda aynı alanlar).
private struct AdvancedPage: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        Tile(spacing: Mobile.Space.unit) {
            SectionTitle("Subtitle reading")
            WaitSlider(title: "Wait for a Misread Line",
                       hint: "If the text is misread, a better reading is awaited for at most this long. Recommended: 0.8 s.",
                       ms: $model.settings.misreadWaitMs)
            WaitSlider(title: "Wait for a Half-Read Line",
                       hint: "If a line shows only in part, the whole line is awaited for at most this long. Recommended: 0.3 s.",
                       ms: $model.settings.partialWaitMs)
            SettingSwitch(title: "Check Unchanged Subtitle Areas More Often",
                          subtitle: "When the subtitle area looks unchanged, read it again after 2 frames instead of 20. Uses more CPU.",
                          isOn: $model.settings.fastSubtitleDetection)
        }
        Tile(spacing: Mobile.Space.unit) {
            SectionTitle("On-Screen Text")
            SettingSwitch(title: "Write the translation beside menu text", subtitle: "Menu text stays where it is and the Turkish is written next to it.",
                          isOn: $model.settings.screenTextBeside)
            SettingSwitch(title: "Set On-Screen Text Apart from Subtitles", subtitle: "On-screen text keeps its own colours and place, and never looks like the subtitle box.",
                          isOn: $model.settings.setTextApart)
        }
        let engine = model.settings.translationEngine
        if engine.aiProvider != nil {
            Tile(spacing: Mobile.Space.unit) {
                SectionTitle("Translation")
                // Ek talimat (#306) yalnız yapay zekâ motorlarında; DeepL'de yoktur (Android ile aynı).
                AIInstructionField()
                // Ücretli Gemini anahtarında dakikalık istek sınırı modelin ücretli sınırına çıkar (Mac ve Windows ile aynı).
                if engine == .gemini {
                    SettingSwitch(title: "I use a paid Gemini API key", subtitle: "Paid API keys may incur charges. Google still enforces quotas.",
                                  isOn: $model.settings.geminiPaidTier)
                }
            }
        }
        Tile(spacing: Mobile.Space.unit) {
            SectionTitle("Subtitles")
            if model.settings.output.usesPlacement {
                SettingUnit(title: "Background area",
                            hint: "A full-width band also covers the sides of the English subtitle.") {
                    SegmentedTabs(options: [SubtitleBackgroundShape.fit: "Fit the text", .band: "Full-width band"],
                                  selection: $model.settings.style.backgroundShape)
                }
            }
            SettingSwitch(title: "Keep previous lines above in fast dialogue",
                          subtitle: "When off, each new line replaces the previous one.",
                          isOn: $model.settings.style.stackPrevious)
            // Yalnız Android TV uygulaması kullanır: bazı TV'lerde (ör. TCL) uygulama içindeki PS5 görüntüsü siyah kalıyor.
            // Seçim yalnız eşli TV Android TV iken görünür (öteki markalarda etkisi yok).
            if model.tv?.brand == .androidTV {
                SettingUnit(title: "Picture mode (Android TV)",
                            hint: "Automatic uses Overlay whenever the TV app allows it: the TV shows the PS5 on its own HDMI input and the subtitles appear on top. On some TVs the picture stays black inside the CouchSubs TV app. To show the PS5 inside the CouchSubs TV app instead, choose Inside the app; the TV app then never switches to Overlay by itself: if no picture arrives, it reopens the HDMI input and lists the inputs, and you can choose Overlay there. With Overlay the TV also keeps its picture mode, Game mode and HDR. The TV app from Google Play has no Overlay mode: there Automatic stays inside the app, and the TV says so on screen if Overlay is chosen.") {
                    SegmentedTabs(options: [TVDisplayMode.auto: "Automatic", .inApp: "Inside the app", .overlay: "Overlay"],
                                  selection: $model.settings.style.displayMode)
                }
                // Katmanda TV resmi büyütüyor mu (Mac Ayarlar ve Android ile aynı): bilinince örtü İngilizce satır boyunda kalır.
                if model.settings.style.displayMode != .inApp {
                    SettingUnit(title: "Does the TV zoom the picture?",
                                hint: "Overlay only. Some TVs slightly enlarge the PS5 picture on their own HDMI input, which moves the English subtitle. Test on TV makes the cover see-through for a minute and frames the subtitle: if the English fits the red frame, choose No; if it fits the green one, choose Yes. With Not sure the cover hides both places and is taller.") {
                        VStack(alignment: .leading, spacing: Mobile.Space.gap) {
                            SegmentedTabs(options: [TVOverlayZoom.auto: "Not sure", .none: "No, it doesn't zoom", .zoomed: "Yes, it zooms"],
                                          selection: $model.settings.style.overlayZoom)
                            Button("Test on TV") { model.sendZoomTest() }
                                .buttonStyle(DSButtonStyle(kind: .secondary))
                        }
                    }
                }
            }
        }
        Tile(spacing: Mobile.Space.unit) {
            SectionTitle("App")
            SettingSwitch(title: "Transition Animations", subtitle: "When off, only a short fade is used.", isOn: $model.settings.transitionAnimations)
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Button { model.rotateSubtitleKey() } label: { Text("Renew access key").fixedSize() }
                    .buttonStyle(DSButtonStyle(kind: .secondary))
                Text("The old OBS and other-device addresses stop working; add the new address again.").dsMuted()
            }
        }
        VStack(alignment: .leading, spacing: Mobile.Space.hair) {
            Button("Restore Advanced Defaults") { model.settings = model.settings.restoringAdvancedDefaults() }
                .buttonStyle(DSButtonStyle(kind: .secondary, fullWidth: true))
            Text("The wait times and reading settings go back to their defaults; everything else stays as it is.").dsMuted()
        }
    }
}

// MARK: - Altyazı görünümü

/// TV önizlemesi: oyun sahnesi üstünde altyazı kutuları, ayarların renk, zemin ve boyuyla (Mac'teki SubtitlePreviewBox).
struct PhoneSubtitlePreview: View {
    @EnvironmentObject private var model: PhoneModel
    let lines: [(who: String, text: String)]

    var body: some View {
        let style = model.settings.style
        let display = SubtitlePalette.display(style.fontSize)
        let shape = RoundedRectangle(cornerRadius: DS.radius("tile"), style: .continuous)
        ZStack(alignment: .bottom) {
            PreviewScene()
            VStack(spacing: Mobile.Space.hair) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    (Text(verbatim: model.settings.showSpeakerNames ? line.who + ": " : "").foregroundColor(nameColor(line.who, index: index, style: style))
                     + Text(verbatim: line.text).foregroundColor(model.settings.speakerColors && style.nameColorMode == .line
                                                                    ? nameColor(line.who, index: index, style: style)
                                                                    : SubtitlePalette.color(SubtitlePalette.textHex(style)) ?? .white))
                        .font(.system(size: CGFloat(display) * 0.4, weight: style.bold ? .bold : .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Mobile.Space.inline)
                        .padding(.vertical, Mobile.Space.micro)
                        // Zemin TV'deki gibi (OverlayCover.boxOpacity; Mac SubtitlePreviewBox, Android aynı): "Örtsün"de en
                        // alttaki (en yeni) satır her koyulukta tam opak, önceki satırlar koyuluğun %83'ü.
                        .background((SubtitlePalette.color(style.backgroundColor) ?? .black)
                                        .opacity(OverlayCover.boxOpacity(background: style.background, covering: style.placement == .cover,
                                                                         current: index == lines.count - 1)),
                                    in: RoundedRectangle(cornerRadius: style.corner(DS.radius("small"))))
                        .shadow(color: style.background == 0 ? .black.opacity(0.85) : .clear, radius: 1.5, y: 1)
                }
            }
            .padding(Mobile.Space.gap)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.dsScreenFrame, lineWidth: 5))
        .animation(DS.animation(.medium, reduced: !model.settings.transitionAnimations), value: style)
        .accessibilityHidden(true)
    }

    private func nameColor(_ who: String, index: Int, style: SubtitleStyle) -> Color {
        switch model.settings.speakerColors ? style.nameColorMode : .text {
        case .text: return SubtitlePalette.color(SubtitlePalette.textHex(style)) ?? .white
        case .single: return SubtitlePalette.color(style.nameHex ?? SubtitlePalette.names[0].hex) ?? .dsAmber
        case .speaker, .line:
            let hex = style.characterColors[who.lowercased()] ?? SubtitlePalette.names[(index + 1) % SubtitlePalette.names.count].hex
            return SubtitlePalette.color(hex) ?? .dsAmber
        }
    }

    /// Görüntü gelmeden önce çerçevede duran yumuşak sahne (Mac'teki DSSceneBackground).
    private struct PreviewScene: View {
        var body: some View {
            GeometryReader { geometry in
                let size = max(geometry.size.width, geometry.size.height)
                ZStack {
                    Color(red: 0.427, green: 0.416, blue: 0.365)
                    RadialGradient(colors: [Color(red: 0.478, green: 0.541, blue: 0.416), .clear],
                                   center: UnitPoint(x: 0.3, y: 0.35), startRadius: 0, endRadius: size * 0.5)
                    RadialGradient(colors: [Color(red: 0.78, green: 0.604, blue: 0.384), .clear],
                                   center: UnitPoint(x: 0.75, y: 0.3), startRadius: 0, endRadius: size * 0.42)
                }
            }
        }
    }
}

/// Altyazı › Görünüm ve Karakter Adı (eski Altyazı Görünümü sayfası; kalın yazı eski Çıkış Ekranları'ndaydı).
private struct SubtitleLookTiles: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var size: Double = 30

    var body: some View {
        let style = model.settings.style
        Tile(spacing: Mobile.Space.unit) {
            VStack(alignment: .leading, spacing: Mobile.Space.gap) {
                SectionTitle("Look")
                PhoneSubtitlePreview(lines: SubtitleSample.lines)
                if SubtitlePalette.lowContrast(style) {
                    Text("The text color is too close to the background; it may be hard to read on the TV.")
                        .font(Mobile.TypeScale.caption).foregroundStyle(Color.dsLiveText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            DSSliderRow(title: "Text Size", valueText: String(format: String(localized: "%lld px"), Int(size.rounded())),
                        value: $size, range: 16...50, step: 1, hint: "Applies the same on the TV, phone and computer screen.") { editing in
                if !editing { model.sendTestSubtitle() }
            }
            .onChange(of: size) { value in update { $0.fontSize = SubtitlePalette.fontSize(Int(value.rounded())) } }
            backgroundSection
            darknessSection
            cornersSection
            textSection
            SettingSwitch(title: "Bold Text", subtitle: "Thicker letters are easier to read from afar.", isOn: $model.settings.style.bold)
        }
        Tile(spacing: Mobile.Space.unit) {
            SectionTitle("Character Name")
            SettingSwitch(title: "Show the Name", subtitle: "The speaking character's name is written before the line.",
                          isOn: $model.settings.showSpeakerNames)
            nameSection
        }
        .onAppear { size = Double(SubtitlePalette.display(style.fontSize)) }
    }

    /// Yeni arayüzde konuşan rengi yalnız adı boyar (Mac ile aynı).
    private func update(_ change: (inout SubtitleStyle) -> Void) {
        change(&model.settings.style)
        model.settings.style.nameOnly = true
    }

    private func selectedHint(_ swatch: SubtitlePalette.Swatch?) -> LocalizedStringKey? {
        swatch.map { LocalizedStringKey(String(format: String(localized: "Selected: %@."), String(localized: String.LocalizationValue($0.name)))) }
    }

    private var backgroundSection: some View {
        let style = model.settings.style
        let selected = style.background == 0 ? nil : style.backgroundColor
        return SettingUnit(title: "Background Color", hint: selectedHint(SubtitlePalette.backgrounds.first { $0.hex == selected }) ?? "The color of the box behind the text.") {
            SwatchGrid(swatches: SubtitlePalette.backgrounds, selected: selected) { swatch in
                update { style in
                    if let hex = swatch.hex {
                        style.backgroundColor = hex
                        if style.background == 0 { style.background = SubtitlePalette.darkness[1] }
                    } else {
                        style.background = 0
                    }
                }
                model.sendTestSubtitle()
            }
        }
    }

    private var darknessSection: some View {
        let style = model.settings.style
        let level = Binding<Int?>(get: {
            guard style.background > 0 else { return nil }
            return SubtitlePalette.darkness.min { abs($0 - style.background) < abs($1 - style.background) }
        }, set: { value in
            guard let value else { return }
            update { $0.background = value }
            model.sendTestSubtitle()
        })
        // "Örtsün"de en yeni satır her koyulukta tam opak; ayar bunu söylemeyince "koyuluk ayarlanamıyor" sanılıyordu
        // (X ve Google Play, beta.107). Mac ve Android aynı not.
        let note: LocalizedStringKey? = OverlayCover.darknessFixedByCover(placement: style.placement, background: style.background)
            ? "With Cover, the newest line's box always stays fully dark so the English subtitle can't show through. Darkness applies to earlier lines and to the other placements." : nil
        return SettingUnit(title: "Background Darkness", hint: note ?? "How much of the game shows through the box.") {
            DSTabs(selection: level, items: [(Int?.some(45), "Low"), (Int?.some(75), "Medium"), (Int?.some(100), "Full")])
                .disabled(style.background == 0)
                .opacity(style.background == 0 ? 0.5 : 1)
        }
    }

    /// Köşe (#1613): Yuvarlak (varsayılan) ya da Köşeli; TV, telefon, bilgisayar penceresi ve OBS aynı kutuyu çizer (Mac ile aynı).
    private var cornersSection: some View {
        let corners = Binding<SubtitleCorners>(get: { model.settings.style.corners }, set: { value in
            update { $0.corners = value }
            model.sendTestSubtitle()
        })
        return SettingUnit(title: "Corners", hint: "Square: sharp corners, like the game's own subtitle background.") {
            DSTabs(selection: corners, items: [(SubtitleCorners.round, "Rounded"), (.square, "Square")])
        }
    }

    private var textSection: some View {
        let style = model.settings.style
        let selected = SubtitlePalette.textHex(style)
        return SettingUnit(title: "Text Color", hint: selectedHint(SubtitlePalette.texts.first { $0.hex == selected }) ?? "The color of the translated text.") {
            SwatchGrid(swatches: SubtitlePalette.texts, selected: selected) { swatch in
                update { style in
                    style.textHex = swatch.hex
                    style.textColor = swatch.hex == "#FFE066" ? .yellow : .white
                }
                model.sendTestSubtitle()
            }
        }
    }

    private var nameSection: some View {
        let style = model.settings.style
        let mode = Binding<NameColorMode>(get: { model.settings.speakerColors ? style.nameColorMode == .text ? .speaker : style.nameColorMode : .text },
                                          set: { value in
            update { $0.nameColorMode = value }
            model.settings.speakerColors = value != .text
            model.sendTestSubtitle()
        })
        return SettingUnit(title: "Name Color",
                           hint: mode.wrappedValue == .text ? "The character name is shown in the same color as the text." : nil) {
            VStack(alignment: .leading, spacing: Mobile.Space.gap) {
                DSTabs(selection: mode, items: [(NameColorMode.text, "Same as Text"), (.single, "Single Color"), (.speaker, "By Character"), (.line, "Whole Line")])
                switch mode.wrappedValue {
                case .text:
                    EmptyView()
                case .single:
                    SwatchGrid(swatches: SubtitlePalette.names, selected: style.nameHex ?? SubtitlePalette.names[0].hex) { swatch in
                        update { $0.nameHex = swatch.hex }
                        model.sendTestSubtitle()
                    }
                case .speaker, .line:
                    CharacterColors()
                }
            }
        }
    }
}

/// Renk yuvarlakları; sığmazsa alt satıra iner (dar telefonlarda 8 renk tek satıra sığmaz).
private struct SwatchGrid: View {
    let swatches: [SubtitlePalette.Swatch]
    let selected: String?
    var size: CGFloat = 32
    let pick: (SubtitlePalette.Swatch) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 10, maximum: size + 14), spacing: Mobile.Space.hair, alignment: .leading)],
                  alignment: .leading, spacing: Mobile.Space.inline) {
            ForEach(swatches, id: \.self) { swatch in
                Button { pick(swatch) } label: {
                    ColorDot(color: SubtitlePalette.color(swatch.hex), selected: swatch.hex == selected, size: size)
                        .frame(width: size + 10, height: size + 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(swatch.name)))
                .accessibilityAddTraits(swatch.hex == selected ? [.isSelected] : [])
            }
        }
        .animation(DS.animation(.short, reduced: false), value: selected)
    }
}

/// Renk yuvarlağı: seçiliyken amber halka; "Zeminsiz" için dama deseni (Mac'teki DSColorDot).
private struct ColorDot: View {
    let color: Color?
    let selected: Bool
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            if let color {
                Circle().fill(color)
            } else {
                Canvas { context, area in
                    let cell: CGFloat = 5
                    for row in 0..<Int(ceil(area.height / cell)) {
                        for column in 0..<Int(ceil(area.width / cell)) {
                            let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                            context.fill(Path(rect), with: .color((row + column).isMultiple(of: 2) ? Color.dsBorder : Color.dsSurface))
                        }
                    }
                }
                .clipShape(Circle())
            }
            Circle().strokeBorder(Color.black.opacity(0.12))
        }
        .frame(width: size, height: size)
        .padding(selected ? 4 : 0)
        .overlay(Circle().strokeBorder(selected ? Color.dsAmber : Color.dsSwitchOff, lineWidth: selected ? 2 : 1))
        .padding(selected ? -4 : 0)
        .scaleEffect(selected ? 1.06 : 1)
    }
}

/// "Karaktere Göre": bu oturumda görülen (ve rengi seçilmiş) karakterler; her birinin rengi seçilebilir (Mac ile aynı).
private struct CharacterColors: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        let style = model.settings.style
        let names = characters
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names, id: \.self) { name in
                let key = name.lowercased()
                let current = style.characterColors[key] ?? model.speakerBook.known.first { $0.key == key }?.color
                VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                    Text(verbatim: name).font(Mobile.TypeScale.headline)
                        .foregroundStyle(SubtitlePalette.color(current) ?? Mobile.Palette.text)
                        .lineLimit(1)
                    SwatchGrid(swatches: SubtitlePalette.names, selected: current?.uppercased(), size: 24) { swatch in
                        model.settings.style.characterColors[key] = swatch.hex
                        model.settings.style.nameOnly = true
                        model.sendTestSubtitle()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Mobile.Space.inline)
                .overlay(alignment: .bottom) { RowDivider() }
            }
            Text(names.isEmpty ? "Characters you meet while playing appear here." : "New characters get colors in turn.")
                .dsMuted()
                .padding(.top, Mobile.Space.inline)
        }
    }

    private var characters: [String] {
        var seen: [String] = []
        for key in model.speakerBook.known.map(\.key) + model.settings.style.characterColors.keys.sorted() where !seen.contains(where: { $0.lowercased() == key }) {
            seen.append(key.prefix(1).uppercased() + key.dropFirst())
        }
        return Array(seen.prefix(12))
    }
}

/// Bekleme süresi: başlık, 0–1 sn kaydırıcı (0,1 sn adım) ve açıklama; değer milisaniye olarak saklanır.
private struct WaitSlider: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    @Binding var ms: Int

    var body: some View {
        let seconds = Double(min(max(ms, 0), UserSettings.waitSliderMaxMs)) / 1000
        let unit = String(localized: "sec")
        DSSliderRow(title: title, valueText: "\(seconds.formatted(.number.precision(.fractionLength(1)))) \(unit)",
                    value: Binding(get: { seconds }, set: { ms = Int(($0 * 10).rounded()) * 100 }),
                    range: 0...Double(UserSettings.waitSliderMaxMs) / 1000, step: 0.1, hint: hint)
    }
}

// MARK: - TV

private struct TVTile: View {
    @Binding var path: [Route]
    @EnvironmentObject private var model: PhoneModel
    @State private var sent = false
    /// "Eşleşmeyi Kaldır" onayı.
    @State private var confirmRemove = false
    /// "IP Adresi Gir": eşli TV'nin yeni adresi elle yazılıyor.
    @State private var enteringAddress = false
    @State private var typedAddress = ""
    @State private var addressRejected = false
    @State private var applyingAddress = false
    /// "TV'de CouchSubs'ı Aç" sürüyor (düğme yükleniyor görünür, tekrar basılamaz).
    @State private var openingApp = false
    /// Biten işin kısa süre görünen sonucu ("Bağlandı") ya da açık hata metni.
    @State private var outcome: (text: String, failed: Bool)?
    @State private var lastClients = 0

    var body: some View {
        // Eşli TV kartı (eski Çıkış Ekranları'ndaki TV satırı) ve TV uygulamasının kurulumu; altyazının nerede gösterileceği
        // Altyazı › Altyazıyı Göster'de.
        Tile(spacing: Mobile.Space.gap) {
            SectionTitle("TV")
            tvSection
            RowDivider()
            NavigationLink(value: Route.tvInstall) {
                ListRow(symbol: "arrow.down.app", title: "Install the TV app from this phone", detail: model.installedTVApp?.version)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var tvSection: some View {
        HStack(spacing: Mobile.Space.gap) {
            Image(systemName: "tv").font(.system(size: 18)).foregroundStyle(Mobile.Palette.secondary).frame(width: 40, height: 40)
                .background(Mobile.Palette.surface2, in: RoundedRectangle(cornerRadius: DS.radius("control")))
            VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                Text(verbatim: model.tv?.name ?? "TV").font(Mobile.TypeScale.headline)
                // Kartta TV'nin adresi de görünür: TV ağda yeni adreste bulununca yeni adres burada görünür (Mac ile aynı).
                if let tv = model.tv, !tv.host.isEmpty {
                    Text(verbatim: "\(brandName(tv.brand)) · \(tv.host)").font(Font.dsMonoValue).foregroundStyle(Mobile.Palette.tertiary)
                }
                Text(tvState).dsMuted()
            }
            Spacer(minLength: Mobile.Space.inline)
            if model.hasTV { MobilePill(text: String(localized: "Linked"), dot: model.tvClients > 0) }
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Mobile.Space.inline) { tvButtons }
            ButtonStack { tvButtons }
        }
        .task(id: sent) {
            guard sent else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            sent = false
        }
        .onAppear { lastClients = model.tvClients }
        .onChange(of: model.tvClients) { count in
            if lastClients == 0, count > 0 { outcome = (String(localized: "Connected"), false) }
            lastClients = count
        }
        .task(id: outcome?.text) {
            guard let shown = outcome, !shown.failed else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if outcome?.text == shown.text { outcome = nil }
        }
        // Eşli TV yanıt vermiyorsa kart kendiliğinden yeniden arar (~10 sn'de bir yoklama, ağ araması en çok 30 sn'de bir).
        .task(id: model.tv?.host) {
            while !Task.isCancelled {
                await model.checkTVReachable()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        if model.tvPairingRequest != nil {
            HStack(spacing: Mobile.Space.inline) {
                ProgressView().controlSize(.small)
                Text("Pairing… Approve the request in the window that opens.").dsMuted()
            }
        } else if openingApp {
            HStack(spacing: Mobile.Space.inline) {
                ProgressView().controlSize(.small)
                Text("Opening on the TV…").dsMuted()
            }
        }
        if let outcome {
            if outcome.failed { MobileNote(text: outcome.text) } else { DSSuccessBadge(text: LocalizedStringKey(outcome.text)) }
        }
        if let host = model.tvUnreachableHost, model.tvClients == 0 { unreachableBox(host) }
        if model.hasTV {
            // Eşli TV her zaman değiştirilebilir ya da kaldırılabilir (önceden eşli TV kaldırılamıyordu).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Mobile.Space.inline) { pairingButtons }
                ButtonStack { pairingButtons }
            }
            .confirmationDialog("Remove Pairing?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove Pairing", role: .destructive) { model.removeTVPairing() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The paired TV will be removed. You can choose a TV again with Change the TV.")
            }
        }
        if model.tvPairingOpened, model.tvPairingRequest == nil, model.tvClients == 0 {
            InfoBox(text: String(localized: "Pairing is open for 2 minutes. Open CouchSubs on the TV; if the TV says pairing did not finish, press OK on its remote. When the TV shows a code, approve it in the window that opens on this phone."),
                    tone: Mobile.Palette.secondary)
        }
    }

    @ViewBuilder private var pairingButtons: some View {
        Button("Change the TV") { path.append(.target) }.buttonStyle(DSButtonStyle(kind: .secondary))
        Button("Remove Pairing") { confirmRemove = true }.buttonStyle(DSButtonStyle(kind: .danger))
    }

    /// "TV'yi Eşleştir" / "Deneme Altyazısı Gönder" eşli TV'ye ulaşamadı ve TV ağda bulunamadı: açık hata, yeniden arama ve
    /// elle adres girişi (önceden düğmeler hiçbir şey göstermiyordu).
    @ViewBuilder private func unreachableBox(_ host: String) -> some View {
        MobileNote(text: String(format: String(localized: "The TV isn't responding at %@. Its address may have changed."), host))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Mobile.Space.inline) { unreachableButtons }
            ButtonStack { unreachableButtons }
        }
        if enteringAddress {
            TVAddressField(label: TVText.address, text: $typedAddress)
                .onChange(of: typedAddress) { _ in addressRejected = false }
            if addressRejected { MobileNote(text: String(localized: "No TV was recognised at this address.")) }
            Button("Add") {
                applyingAddress = true
                Task {
                    let used = await model.useTVAddress(typedAddress)
                    applyingAddress = false
                    addressRejected = !used
                    if used {
                        enteringAddress = false
                        typedAddress = ""
                    }
                }
            }
            .buttonStyle(DSButtonStyle(kind: .primary, busy: applyingAddress))
            .disabled(applyingAddress || typedAddress.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var unreachableButtons: some View {
        Button("Search for the TV Again") { Task { await model.searchTVAgain() } }
            .buttonStyle(DSButtonStyle(kind: .secondary, busy: model.tvSearching))
            .disabled(model.tvSearching)
        Button("Enter IP Address") { enteringAddress = true }.buttonStyle(DSButtonStyle(kind: .secondary))
    }

    /// Marka adı çevrilmez (katalog anahtarı değil; Android'deki pairedTvDetail ile aynı).
    private func brandName(_ brand: TVBrand) -> String {
        switch brand {
        case .lg: "LG"
        case .samsung: "Samsung"
        case .androidTV: "Android TV"
        }
    }

    @ViewBuilder private var tvButtons: some View {
        if sent {
            DSSuccessBadge(text: "Sent")
        } else {
            Button("Send Test Subtitle") {
                model.sendTestSubtitle()
                sent = true
            }
            .buttonStyle(DSButtonStyle(kind: .secondary))
        }
        // TV yoksa "TV'yi Bağla", eşli ama TV uygulaması bağlı değilse "TV'de CouchSubs'ı Aç", bağlıyken eşleştirme düğmesi
        // yok (önceden eşli ve bağlı TV'de de "TV'yi Eşleştir" duruyordu; Mac ve Windows ile aynı).
        if !model.hasTV {
            Button("Pair the TV") { path.append(.target) }
                .buttonStyle(DSButtonStyle(kind: .secondary))
        } else if model.tvClients == 0 {
            Button(openingApp ? "Opening on the TV…" : "Open CouchSubs on the TV") {
                openingApp = true
                outcome = nil
                Task {
                    let connected = await model.openTVAppOnTV()
                    openingApp = false
                    // TV'ye ulaşılamadıysa kartta zaten açık hata ve çözümler var.
                    if !connected, model.tvUnreachableHost == nil {
                        outcome = (String(localized: "The TV app did not connect. Make sure the TV is on and on the same network, then try again."), true)
                    }
                }
            }
            .buttonStyle(DSButtonStyle(kind: .secondary, busy: openingApp))
            .disabled(openingApp)
        }
    }

    private var tvState: LocalizedStringKey {
        guard model.hasTV else { return "Not Set Up" }
        if model.tvClients > 0, let version = model.installedTVApp?.version {
            return LocalizedStringKey(String(format: String(localized: "TV app %@ · Connected."), version))
        }
        return model.tvClients > 0 ? "Connected" : LocalizedStringKey(model.tvStatusText)
    }
}

// MARK: - Konsol

/// Cihazlar › "IP Adresi Gir": PS5'in yeni adresi elle yazılır (adres değişip PS5 ağda bulunamazsa; Mac
/// ConsoleSettingsCard ve Android ile aynı). Kayıt korunur, bağlıysa yeni adresle yeniden bağlanılır.
private struct ConsoleAddressTile: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var entering = false
    @State private var typed = ""
    @State private var rejected = false

    var body: some View {
        Tile {
            ListRow(symbol: "network", title: "PS5 and connection", detail: model.console?.host)
            Button("Enter IP Address") { entering.toggle() }.buttonStyle(DSButtonStyle(kind: .secondary))
            if entering {
                DSFieldChrome {
                    TextField("IP address, e.g. 192.168.1.20", text: $typed)
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: typed) { _ in rejected = false }
                } trailing: {
                    Button("Save") {
                        rejected = !model.enterConsoleAddress(typed)
                        if !rejected {
                            entering = false
                            typed = ""
                        }
                    }
                    .font(Mobile.TypeScale.headline)
                    .foregroundStyle(Mobile.Palette.accentText)
                    .padding(.horizontal, Mobile.Space.gap)
                    .frame(minHeight: Mobile.Control.icon)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if rejected { MobileNote(text: String(localized: "This is not a valid IP address. Type it like 192.168.1.20, without http:// or a port number.")) }
            }
        }
    }
}

// MARK: - TV girişi (HDMI)

/// Kurulum › TV Girişi (Mac'teki 06 · TV Girişi): dört giriş; seçim TV uygulamasına gider (style.hdmiInput, TV o girişi
/// açar). "Bilmiyorum, Sırayla Dene" girişleri sırayla açar, görüntü görülünce onaylanır. Yalnız TV eşli, altyazı TV'de ve
/// TV Android TV değilken sorulur (`PhoneModel.asksTVInput`).
struct HDMIScreen: View {
    @EnvironmentObject private var model: PhoneModel
    var onBack: (() -> Void)?
    var onDone: () -> Void
    @State private var trying = false
    @State private var confirmed = false

    var body: some View {
        let selected = model.settings.style.hdmiInput
        MobileScreen {
            SetupHeader(step: 3, onBack: onBack)
        } content: {
            ScreenTitle(caption: LocalizedStringKey(String(localized: "Setup · Step 3/3") + " · " + String(localized: "TV input")),
                        title: "Which TV Input Is the PS5 Plugged Into?",
                        message: "CouchSubs opens this input on the TV to show subtitles over the game. If the wrong input is chosen, the screen stays black.")
            HStack(spacing: Mobile.Space.inline) {
                ForEach(1...4, id: \.self) { port in
                    Button { choose(port, auto: false) } label: {
                        VStack(spacing: Mobile.Space.hair) {
                            Text(verbatim: "HDMI").font(.dsMono).foregroundStyle(Mobile.Palette.secondary)
                            Text(verbatim: "\(port)").font(.system(size: 26, weight: .bold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 84)
                    }
                    .buttonStyle(DSOptionStyle(selected: selected == port && !trying, radio: false))
                    .accessibilityLabel(Text(verbatim: "HDMI \(port)"))
                }
            }
            Button { choose(selected.map { $0 % 4 + 1 } ?? 1, auto: true) } label: {
                VStack(alignment: .leading, spacing: Mobile.Space.hair) {
                    Text("I Don't Know, Try Them in Turn").font(Mobile.TypeScale.headline)
                    Text("We open the inputs one by one; you confirm when you see the picture.").dsMuted()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(DSOptionStyle(selected: trying))
            Tile {
                if let selected {
                    MobilePill(text: trying ? String(format: String(localized: "HDMI %lld · Trying"), selected) : "HDMI \(selected)")
                }
                Text("Do You See the Game Picture on the TV?").font(Mobile.TypeScale.cardTitle)
                if confirmed {
                    DSSuccessBadge(text: "Confirmed", fullWidth: true)
                } else {
                    ButtonStack {
                        Button("Yes") { confirmed = true; trying = false }
                            .buttonStyle(.mobilePrimary)
                            .disabled(selected == nil)
                        Button("No, Next Input") { choose((selected ?? 0) % 4 + 1, auto: trying) }
                            .buttonStyle(.mobileSecondary)
                    }
                }
                Text("The choice is remembered. You can change it later in Settings › Devices.").dsMuted()
            }
            Tile {
                Text("How Do I Tell?").font(Mobile.TypeScale.headline)
                Text("The number is printed on the back of the TV next to the port the PS5 cable is plugged into. If the PS5 is plugged into a sound system (soundbar, amplifier), choose the input the sound system is connected to.")
                    .dsMuted()
            }
        } bottom: {
            if let selected {
                Text(LocalizedStringKey(String(format: String(localized: "HDMI %lld saved."), selected))).dsMuted()
            }
            Button("Continue", action: onDone).buttonStyle(.mobilePrimary)
        }
    }

    private func choose(_ port: Int, auto: Bool) {
        trying = auto
        confirmed = false
        model.settings.style.hdmiInput = port
        model.sendTestSubtitle()
    }
}
