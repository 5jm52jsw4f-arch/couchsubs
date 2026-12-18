// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import CouchSubsCore
import SwiftUI

// Sadeleştirilmiş Ayarlar (30 Kas 2026): beş bölüm, dört platformda aynı ad ve sıra (Çeviri · Altyazı · Okuma · Cihazlar ·
// Uygulama) ve Uygulama içinden Gelişmiş; bölüm tipi ortak çekirdeğin `SettingsGroup`'u. Uzun listeler (Paketler, Türkçe
// Seslendirme, Ek Alanlar, Oyun Profilleri, Klavye Kısayolları) bölümün içinden "›" satırıyla açılan alt sayfalardır. Eski
// bölüm kimliklerine giden bağlantılar `SettingsDestination.of(legacySection:)` ile yeni yere gider.

extension SettingsGroup {
    var title: LocalizedStringKey {
        switch self {
        case .translation: "Translation"
        case .subtitles: "Subtitles"
        case .reading: "Reading"
        case .devices: "Devices"
        case .app: "App"
        case .advanced: "Advanced"
        }
    }

    /// Her bölümün kısa alt yazısı (gezinmede ve başlıkta).
    var hint: LocalizedStringKey {
        switch self {
        case .translation: "Engine, Speed, Packs"
        case .subtitles: "Where, Look"
        case .reading: "Area, On-Screen Text"
        case .devices: "Console, TV, OBS"
        case .app: "Theme, Privacy, Help"
        case .advanced: "Technical Settings"
        }
    }

    /// Gezinme simgesi (SF Symbol).
    var icon: String {
        switch self {
        case .translation: "character.bubble"
        case .subtitles: "textformat.size"
        case .reading: "viewfinder"
        case .devices: "tv"
        case .app: "slider.horizontal.3"
        case .advanced: "gearshape.2"
        }
    }

    /// Perde simge karesinin tonu (ana ayar amber, geliştirici gri).
    var tone: DSIconSquare.Tone {
        switch self {
        case .translation: .amber
        case .subtitles: .peach
        case .reading: .olive
        case .devices: .teal
        case .app: .sky
        case .advanced: .gray
        }
    }

    /// Gezinmede seçili görünen ana bölüm (Gelişmiş, Uygulama'nın içindedir).
    var navGroup: SettingsGroup { self == .advanced ? .app : self }
}

/// Bölümün içinden "›" ile açılan alt sayfa (geri düğmesiyle bölüme döner).
enum SettingsSubpage: String, CaseIterable, Hashable {
    case packs, dubbing, extraAreas, gameProfiles, shortcuts

    /// Alt sayfanın bulunduğu bölüm.
    var group: SettingsGroup {
        switch self {
        case .packs, .dubbing: .translation
        case .extraAreas, .gameProfiles, .shortcuts: .reading
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .packs: "Packs"
        case .dubbing: "Turkish Dubbing"
        case .extraAreas: "Extra Areas"
        case .gameProfiles: "Game Profiles"
        case .shortcuts: "Keyboard Shortcuts"
        }
    }

    var hint: LocalizedStringKey {
        switch self {
        case .packs: "Downloaded games and their translations."
        case .dubbing: "Voices and characters."
        case .extraAreas: "Other parts of the screen you want translated."
        case .gameProfiles: "Areas saved separately for each game."
        case .shortcuts: "Keys for translating the screen or a free area."
        }
    }
}

/// Eski bölüm kimliğinden (Temel, Altyazı Görünümü, Gelişmiş, Altyazı Alanı, Oyun Paketleri, Türkçe Dublaj, Çıkış
/// Ekranları, Klavye Kısayolları, Konsol ve Kaynak) yeni yer: bölüm `SettingsGroup.of(legacySection:)`, eski sayfa artık
/// alt sayfaysa o da açılır.
enum SettingsDestination {
    static func of(legacySection id: String) -> (group: SettingsGroup, page: SettingsSubpage?)? {
        guard let group = SettingsGroup.of(legacySection: id) else { return nil }
        let page: SettingsSubpage? = switch id.lowercased() {
        case "packs": .packs
        case "dubbing": .dubbing
        case "shortcuts": .shortcuts
        default: nil
        }
        return (group, page)
    }
}

/// Ayarlar sekmesi: 240 genişlikte gezinme kartı ve seçili bölüm (ya da alt sayfa).
struct SettingsPage: View {
    @Binding var section: SettingsGroup
    @Binding var page: SettingsSubpage?
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dsChromeInsets) private var chrome

    var body: some View {
        // Yan menü ve bölüm içeriği pencere boyu iki ayrı kaydırma; ikisi de üst ve alt cam çubuğun arkasından kayar.
        // Çubuklara yaklaşan içerik ince bir şeritte solar: kart çubuğun kenarında kesilmiş değil, altına kayıyor
        // görünür (#1617; cam çubuklar neredeyse opak).
        HStack(alignment: .top, spacing: DS.space("l")) {
            ScrollView(.vertical) {
                SettingsNav(section: $section, page: $page)
                    .padding(.top, chrome.top + DS.space("l"))
                    .padding(.bottom, chrome.bottom + DS.space("l"))
            }
            .scrollIndicators(.never)
            .mask(SettingsScrollFade(chrome: chrome))
            .frame(width: DS.size("settingsNav"))
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.space("m")) {
                    if !model.settings.settingsLayoutNoticeSeen { LayoutNotice() }
                    if let page {
                        SubpageHeading(page: page) { self.page = nil }
                        Group {
                            switch page {
                            case .packs: SettingsScroll { GamePacksPage() }
                            case .dubbing: SettingsScroll { DubbingCard() }
                            case .extraAreas: SettingsScroll { ExtraAreasCard() }
                            case .gameProfiles: SettingsScroll {
                                AreaProfileCard(areas: model.gameAreas)
                                GameProfilesCard(areas: model.gameAreas)
                            }
                            case .shortcuts: ShortcutSettings()
                            }
                        }
                    } else {
                        if section == .advanced {
                            BackRow(title: SettingsGroup.app.title) { section = .app }
                        }
                        SectionHeading(section: section)
                        Group {
                            switch section {
                            case .translation: TranslationSettings(page: $page)
                            case .subtitles: SubtitleSettings()
                            case .reading: ReadingSettings(page: $page)
                            case .devices: DeviceSettings()
                            case .app: AppSettingsPage(section: $section)
                            case .advanced: AdvancedSettings()
                            }
                        }
                    }
                }
                // Tek sütun, genişliği sınırlı (macOS Sistem Ayarları gibi): ilgili ayarlar alt alta, okuma sırası
                // yukarıdan aşağı; iki bağımsız sütunun bıraktığı boşluk ve zikzak yok (#1617).
                .frame(maxWidth: DS.size("settingsColumn"), alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.top, chrome.top + DS.space("l"))
                .padding(.bottom, chrome.bottom + DS.space("l"))
            }
            .scrollIndicators(.automatic)
            .mask(SettingsScrollFade(chrome: chrome))
            .id("\(section)-\(page?.rawValue ?? "")")
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
        .padding(.horizontal, DS.space("l"))
        .animation(DS.animation(.page, reduced: reduceMotion || !model.settings.transitionAnimations), value: section)
        .animation(DS.animation(.page, reduced: reduceMotion || !model.settings.transitionAnimations), value: page)
        // "Ayarlar yenilendi" yalnız bir kez: Anladım'a basılmasa da sayfadan çıkınca görülmüş sayılır.
        .onDisappear { if !model.settings.settingsLayoutNoticeSeen { model.settings.settingsLayoutNoticeSeen = true } }
    }
}

/// İlk açılışta bir kez: ayarların yeni düzeni (beş bölüm, teknik ayarlar Uygulama › Gelişmiş'te).
private struct LayoutNotice: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        DSNoticeBox(tone: .info, title: "Settings have a new layout",
                    text: "Everything is now in five sections: Translation, Subtitles, Reading, Devices and App. Technical settings are under App › Advanced.") {
            Button("Got It") { model.settings.settingsLayoutNoticeSeen = true }
                .buttonStyle(DSButtonStyle(kind: .compact))
        }
    }
}

/// Ayarlar'ın sol menüsü: beş bölüm, her birinde renkli simge karesi + ad + kısa alt yazı; seçili bölümün amber yumuşak
/// hapı bölümler arasında kayar. Kartın arkasında sıcak renk lekeleri (SettingsNavGlow).
private struct SettingsNav: View {
    @Binding var section: SettingsGroup
    @Binding var page: SettingsSubpage?
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        DSCard(padding: DS.space("s"), spacing: 0, scrolls: false, backdrop: AnyView(SettingsNavGlow())) {
            VStack(alignment: .leading, spacing: DS.space("xxs")) {
                ForEach(SettingsGroup.main, id: \.self) { item in row(item) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: SettingsGroup) -> some View {
        let selected = item == (page?.group ?? section.navGroup)
        return NavRow(item: item, selected: selected, namespace: namespace) {
            withAnimation(DS.animation(.medium, reduced: reduceMotion || !model.settings.transitionAnimations)) {
                section = item
                page = nil
            }
        }
    }

    private struct NavRow: View {
        let item: SettingsGroup
        let selected: Bool
        let namespace: Namespace.ID
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DS.radius("tile"), style: .continuous)
            Button(action: action) {
                HStack(spacing: DS.space("s")) {
                    DSIconSquare(symbol: item.icon, tone: item.tone, size: 30)
                        .opacity(selected || hovering ? 1 : 0.85)
                    VStack(alignment: .leading, spacing: DS.space("line")) {
                        Text(item.title).font(.dsBodyStrong).foregroundStyle(Color.dsText).lineLimit(1).minimumScaleFactor(0.8)
                        Text(item.hint).font(.dsCaption).foregroundStyle(Color.dsMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.space("s"))
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background {
                    if selected {
                        shape.fill(Color.dsAmberSoft)
                            .overlay(shape.strokeBorder(Color.dsAmberRing))
                            .shadow(color: Color.dsAmberGlow.opacity(0.5), radius: 10)
                            .matchedGeometryEffect(id: "navSelection", in: namespace)
                    } else if hovering {
                        shape.fill(Color.dsField.opacity(0.8))
                    }
                }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
    }
}


/// Menü kartının arkasındaki sıcak renk lekeleri (amber, şeftali, gök mavisi; radyal, bulanıklık süzgeci yok). Durağan:
/// hareket arkadaki pencere ortam ışığında.
struct SettingsNavGlow: View {
    @Environment(\.dsMotionGate) private var gate

    static let period: Double = 24
    static let fps: Double = 15
    /// Yalnız işlemci ölçümü testi için: oynatmayı zorla aç/kapat.
    @MainActor static var forced: Bool?

    /// Tek hareket kapısı (Perde): çeviri, hareketi azalt, Geçiş Animasyonları, pencere önde değil.
    var animates: Bool { Self.forced ?? gate.ambient }

    /// Durağan lekeler: renk adı (tasarim.json), merkez, opaklık.
    static let blobs: [(String, CGFloat, CGFloat, Double)] = [("amber", 0.2, 0.12, 0.22), ("peach", 0.85, 0.5, 0.14), ("sky", 0.3, 0.92, 0.1)]

    var body: some View {
        // Perde ortam ışığının lekeleri. Arkadaki pencere ortam ışığı zaten süzüldüğü için menüdeki kopya durağan
        // (ikisi birden boşta %2'yi aşıyordu); yalnız ölçüm testi `forced` ile oynatır.
        Group {
            if Self.forced == true {
                DSAmbientGlow(intensity: 1.4)
            } else {
                GeometryReader { geometry in
                    let span = max(geometry.size.width, geometry.size.height)
                    ZStack {
                        ForEach(Self.blobs, id: \.0) { name, x, y, alpha in
                            RadialGradient(colors: [DS.color(name).opacity(alpha), DS.color(name).opacity(0)],
                                           center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: span * 0.55)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Seçili bölümün başlığı: renkli simge karesi + başlık (24) + kısa alt yazı.
private struct SectionHeading: View {
    let section: SettingsGroup

    var body: some View {
        HStack(spacing: DS.space("s")) {
            DSIconSquare(symbol: section.icon, tone: section.tone, size: 40)
            VStack(alignment: .leading, spacing: DS.space("line")) {
                Text(section.title).font(.dsH2).foregroundStyle(Color.dsText).accessibilityAddTraits(.isHeader)
                Text(section.hint).dsMutedSmall()
            }
            Spacer(minLength: 0)
        }
    }
}

/// Alt sayfanın başlığı: üstte bulunduğu bölüme dönüş, altında ad ve tek satır açıklama.
private struct SubpageHeading: View {
    let page: SettingsSubpage
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.space("s")) {
            BackRow(title: page.group.title, action: back)
            VStack(alignment: .leading, spacing: DS.space("line")) {
                Text(page.title).font(.dsH2).foregroundStyle(Color.dsText).accessibilityAddTraits(.isHeader)
                Text(page.hint).dsMutedSmall()
            }
        }
    }
}

/// "‹ Bölüm" geri düğmesi.
private struct BackRow: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.space("xxs")) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                Text(title).font(.dsBodyStrong)
            }
            .foregroundStyle(Color.dsAmberText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Alt sayfayı açan "›" satırı: ad, altında tek satır açıklama.
private struct SubpageRow: View {
    let title: LocalizedStringKey
    var hint: LocalizedStringKey?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.space("s")) {
                DSTitleBlock(title: title, subtitle: hint, titleFont: .dsBodyStrong)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.dsMuted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(DSOptionStyle(selected: false, minHeight: 60, radio: false))
    }
}

private extension SubpageRow {
    init(_ page: SettingsSubpage, open: Binding<SettingsSubpage?>) {
        self.init(title: page.title, hint: page.hint) { open.wrappedValue = page }
    }
}

/// Ayar sayfalarının tek sütunu: kartlar okuma sırasıyla alt alta, aralarında 24 (sayfanın kaydırmasıyla kayar). Eskiden
/// iki bağımsız sütun vardı; kısa sütunun altı boş kalıyor, ilgili ayarlar iki yana dağılıyordu (#1617).
struct SettingsScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.space("l")) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Kaydırma alanının maskesi: cam çubukların arkasında içerik görünmez (çubuklar %93 opak, arkadaki yarım kart kesik
/// sanılıyordu, #1617); çubuğun kenarından itibaren `l` (24) boyunca içerik saydamdan tama solar.
struct SettingsScrollFade: View {
    let chrome: EdgeInsets

    var body: some View {
        let fade = DS.space("l")
        VStack(spacing: 0) {
            Color.clear.frame(height: chrome.top)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: chrome.bottom > 0 ? fade : 0)
            Color.clear.frame(height: chrome.bottom)
        }
        .ignoresSafeArea()
    }
}

// MARK: Çeviri

/// Çeviri motoru gruplaması: Ücretsiz · Gemini · DeepL · Diğer (OpenAI, Claude, DeepSeek, Yerel model).
private enum EngineFamily: Hashable {
    case free, gemini, deepL, other

    init(_ engine: TranslationEngine) {
        switch engine {
        case .free: self = .free
        case .gemini: self = .gemini
        case .deepL: self = .deepL
        case .openAI, .claude, .deepSeek, .local: self = .other
        }
    }
}

private struct TranslationSettings: View {
    @Binding var page: SettingsSubpage?
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingsScroll {
            DSCard(scrolls: false) {
                DSCardHeader("Translation Engine")
                let engine = model.settings.translationEngine
                DSUnit(hint: subtitle(engine)) {
                    DSTabs(selection: Binding(get: { EngineFamily(engine) }, set: { family in
                        switch family {
                        case .free: model.settings.translationEngine = .free
                        case .gemini: model.settings.translationEngine = .gemini
                        case .deepL: model.settings.translationEngine = .deepL
                        case .other: if EngineFamily(engine) != .other { model.settings.translationEngine = .openAI }
                        }
                    }), items: [(EngineFamily.free, LocalizedStringKey("Free")), (.gemini, "Gemini"), (.deepL, "DeepL"), (.other, "Other")])
                }
                if EngineFamily(engine) == .other {
                    DSUnit(title: "Other Engine", hint: "OpenAI, Claude, DeepSeek or a model running on this computer.") {
                        DSTabs(selection: $model.settings.translationEngine,
                               items: [(TranslationEngine.openAI, "OpenAI"), (.claude, "Claude"), (.deepSeek, "DeepSeek"), (.local, "Local Model")])
                    }
                }
                engineDetails
            }
            DSCard(scrolls: false) {
                let pace = Binding<TranslationPace?>(get: { model.settings.translationPace }, set: { model.settings.translationPace = $0 })
                DSUnit(title: "Speed", hint: pace.wrappedValue?.explanation ?? "The wait times were changed by hand in Advanced. Pick one above to use a ready setting.") {
                    DSTabs(selection: pace, items: [(TranslationPace?.some(.fast), "Fast"), (TranslationPace?.some(.balanced), "Balanced"), (TranslationPace?.some(.accurate), "Accurate")])
                }
                if pace.wrappedValue == nil {
                    Text("Custom (Your Earlier Setting)").font(.dsBodyStrong).foregroundStyle(Color.dsText)
                }
                // Oyun dili İngilizce değilken paketler hiç kullanılmaz (CS-23K2TN); iPhone, Windows ve Android'de aynı not.
                VStack(alignment: .leading, spacing: DS.unitHintGap) {
                    DSSelectRow(title: "Game Language", selection: $model.settings.sourceLanguage,
                                options: [("en", String(localized: "English")), ("ja", String(localized: "Japanese")), ("de", String(localized: "German")), ("fr", String(localized: "French")), ("es", String(localized: "Spanish"))],
                                hint: "Translated into Turkish.")
                    if model.settings.sourceLanguage != "en" {
                        Text("Game packs are only used for English games.").dsMuted()
                    }
                }
            }
            DSCard(scrolls: false) {
                DSCardHeader("Game Packs")
                DSUnit(hint: packsHint) {
                    DSTabs(selection: $model.settings.gamePacksChoice,
                           items: [(GamePacksChoice.off, "Off"), (.on, "On"), (.packOnly, "Pack Only")])
                }
                DSSwitchRow(title: "Ask Which Game I'm Playing",
                            subtitle: "If no pack recognises the game, asked once two minutes after translation starts.",
                            isOn: $model.settings.askGame)
                VStack(spacing: DS.space("xs")) {
                    SubpageRow(.packs, open: $page)
                    SubpageRow(.dubbing, open: $page)
                }
            }
        }
    }

    private var packsHint: LocalizedStringKey {
        switch model.settings.gamePacksChoice {
        case .off: "Every line is translated live."
        case .on: "Known games use their ready translation; other lines are translated live."
        case .packOnly: "Show only subtitles matched in a game pack. Skip lines without a match."
        }
    }

    private func subtitle(_ engine: TranslationEngine) -> LocalizedStringKey {
        switch engine {
        case .free: "Apple's translation runs on this Mac; subtitle text never leaves it."
        case .gemini: "Better translation with a free Google key."
        case .deepL: "With your own DeepL key."
        case .openAI, .claude, .deepSeek: "With your own key."
        case .local: "Ollama or LM Studio; no quota."
        }
    }

    @ViewBuilder private var engineDetails: some View {
        let engine = model.settings.translationEngine
        if engine != .free, model.settings.sourceLanguage != "en" {
            HintText(text: "Online engines only translate English games. Other game languages use the free translation.")
        }
        switch engine {
        case .free:
            HStack(spacing: DS.space("s")) {
                Text("For better translation, get a free Gemini key.").font(.dsSmall).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Get a Free Key") {
                    model.chooseFreeGemini()
                    openURL(AIProvider.gemini.keyPage)
                }
                .buttonStyle(.dsSecondary)
            }
        case .deepL: DeepLKeySection()
        case .gemini, .openAI, .claude, .deepSeek:
            if let provider = engine.aiProvider { AIKeySection(provider: provider).id(provider) }
        case .local: LocalAISection()
        }
        if engine == .gemini {
            HintText(text: FreeGemini.privacy)
            if !model.settings.geminiPaidTier { HintText(text: FreeGemini.limit) }
        }
    }
}

// MARK: Altyazı

private struct SubtitleSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.space("l")) {
            // Kısa etiketler beş sekmeye sığmaz diye tam genişlikte; anlamı altındaki cümle verir.
            DSCard(scrolls: false) {
                DSCardHeader("Show Subtitles On")
                DSUnit(hint: outputHint) {
                    DSTabs(selection: $model.settings.output, items: [(SubtitleOutput.tv, "TV"), (.computer, "This Computer"),
                                                                      (.both, "Both"), (.obs, "Stream Only (OBS)")])
                }
                if model.settings.output == .obs {
                    HintText(text: "Subtitles go only to the OBS overlay. The TV is not searched for or opened, and no subtitle window opens on this computer. In OBS add a Browser source with this address (width 1920, height 1080).")
                    DSCopyField(text: "http://localhost:\(model.serverPort)/obs?k=\(model.subtitleAccessKey)")
                }
            }
            SettingsScroll {
                // Görünümün hemen altında Türkçenin yeri ve karakter adı: renk, koyuluk ve yer birlikte okunur (#1617).
                LookCard()
                if model.settings.output.usesPlacement { PlacementCard() }
                NameCard()
                if model.settings.output.showsOnComputer {
                    DSCard(scrolls: false) {
                        DSCardHeader("Subtitle Window")
                        DSUnit(hint: "Drag the subtitles to where you want them on the screen.") {
                            Button("Move the Window") { model.overlayAdjusting = true }
                                .buttonStyle(.dsSecondary)
                                .disabled(model.overlayAdjusting)
                        }
                        DSSwitchRow(title: "Clicks Pass Through",
                                    subtitle: LocalizedStringKey(HotkeyText.sentence(model.settings, .clickThrough,
                                        String(localized: "When on, clicks go to the window below. To turn it off press %@."))),
                                    isOn: $model.settings.overlayClickThrough)
                        // Görüntü bir pencereden okunurken (#1479): telefon, harita kartı, ek alanlar o pencerenin üstünde.
                        if model.readsWindowSource {
                            DSSwitchRow(title: "Show In-Place Translations Over the Game Window",
                                        subtitle: "When the picture is read from a window, phone messages, map cards and extra areas are drawn over that window in their own place. Subtitles stay in the subtitle window.",
                                        isOn: $model.settings.inPlaceOverGameWindow)
                        }
                    }
                }
            }
        }
    }

    private var outputHint: LocalizedStringKey {
        switch model.settings.output {
        case .tv: "Subtitles are shown on the TV."
        case .computer: "Subtitles are shown in a window on this computer's screen."
        case .both: "Subtitles are shown on the TV and on this computer's screen."
        case .obs: "Only for streaming: subtitles go to the OBS overlay."
        }
    }
}

/// Karakter adı: adı göster ve ad rengi.
private struct NameCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let style = model.settings.style
        let mode = Binding<NameColorMode>(get: { model.settings.nameColorChoice }, set: { value in
            model.settings.nameColorChoice = value
            model.settings.style.nameOnly = true
            model.sendTestSubtitle()
        })
        DSCard(scrolls: false) {
            DSCardHeader("Character Name")
            DSSwitchRow(title: "Show the Name", subtitle: "The speaking character's name is written before the line.",
                        isOn: $model.settings.showSpeakerNames)
            DSUnit(title: "Name Color",
                   hint: mode.wrappedValue == .text ? "The character name is shown in the same color as the text." : nil) {
                VStack(alignment: .leading, spacing: DS.space("s")) {
                    DSTabs(selection: mode, items: [(NameColorMode.text, "Same as Text"), (.single, "Single Color"), (.speaker, "By Character"), (.line, "Whole Line")], wraps: true)
                    switch mode.wrappedValue {
                    case .text:
                        EmptyView()
                    case .single:
                        SwatchRow(swatches: SubtitlePalette.names, selected: style.nameHex ?? SubtitlePalette.names[0].hex) { swatch in
                            model.settings.style.nameHex = swatch.hex
                            model.settings.style.nameOnly = true
                            model.sendTestSubtitle()
                        }
                        .padding(.leading, -DS.space("xxs"))
                    case .speaker, .line:
                        CharacterColors()
                    }
                }
            }
        }
    }
}

/// Türkçenin yeri (TV ve OBS): Örtsün · Üstünde · Altında · Sabit (Sabit'te yükseklik).
private struct PlacementCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let style = model.settings.style
        DSCard(scrolls: false) {
            DSCardHeader("Turkish Placement")
            DSUnit(hint: "On the TV and in OBS: where the Turkish line sits next to the English subtitle.") {
                DSTabs(selection: Binding(get: { style.placement }, set: { value in
                    model.settings.style.placement = value
                    model.sendTestSubtitle()
                }), items: [(SubtitlePlacement.cover, LocalizedStringKey("Cover")), (.above, "Above"), (.below, "Below"), (.fixed, "Fixed")])
            }
            // "Sıkı örtü" yalnız Örtsün'de (OverlayCover.tightCoverShown; iPhone, Windows, Android ile aynı).
            if OverlayCover.tightCoverShown(placement: style.placement) {
                DSSwitchRow(title: "Tight cover (no padding)",
                            subtitle: "The box fits the English line exactly; the text sits close to the edge.",
                            isOn: Binding(get: { model.settings.style.tightCover }, set: { value in
                                model.settings.style.tightCover = value
                                model.sendTestSubtitle()
                            }))
            }
            if style.placement == .fixed {
                DSSliderRow(title: "Height", valueText: percentText(Double(style.bottomPercent)),
                            value: Binding(get: { Double(model.settings.style.bottomPercent) },
                                           set: { model.settings.style.bottomPercent = Int($0.rounded()) }),
                            range: 0...85, step: 1,
                            hint: "The left end is the bottom of the screen. You can also move subtitles with the ▲ and ▼ buttons on the TV remote.") { editing in
                    if editing { model.sendTestSubtitle() }
                }
            } else {
                Text(placementHint(style.placement)).dsMuted()
            }
        }
    }
}

/// Seçili yerin tek satır açıklaması (Windows ile aynı metinler).
private func placementHint(_ placement: SubtitlePlacement) -> LocalizedStringKey {
    switch placement {
    case .cover: "The Turkish line covers the English subtitle."
    case .above: "The Turkish line sits just above the English subtitle."
    case .below: "The Turkish line sits just below the English subtitle."
    case .fixed: "The Turkish line always stays at the height you choose."
    }
}

// MARK: Okuma

private struct ReadingSettings: View {
    @Binding var page: SettingsSubpage?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsScroll {
            DSCard(scrolls: false) {
                DSCardHeader("Reading Area") {
                    Button("Refresh Picture") { model.requestSnapshot() }
                        .buttonStyle(.dsSecondary)
                        .help(Text(HotkeyText.title(model.settings, .snapshot, String(localized: "Refresh picture (%@)"))))
                }
                DSUnit(hint: "The part of the picture where the game shows its subtitles.") {
                    DSTabs(selection: Binding(get: { model.settings.areaPreset }, set: { model.settings.selectAreaPreset($0) }),
                           items: AreaPreset.allCases.map { ($0, $0.newTitle) })
                }
                // Tek sütunda tam genişlikte değil: oyun karesi oranında, en çok settingsPreview genişliğinde (#1617).
                LiveRegionPreview(settings: $model.settings, preview: model.framePreview)
                    .frame(maxWidth: DS.size("settingsPreview"))
                if model.settings.areaPreset == .custom { CustomAreaSliders(settings: $model.settings) }
                Text("Drag the frame to move it, or grab an edge or corner to resize it. The subtitle frame should cover where the game shows its subtitles.").dsMuted()
                if model.settings.areaPreset == .full {
                    Text("While Full Screen is selected the whole screen is read, so extra areas aren't read; choosing another area reads them again.").dsMuted()
                }
            }
            ScreenTextCard()
            GamePhoneCard()
            DSCard(spacing: DS.space("xs"), scrolls: false) {
                SubpageRow(.extraAreas, open: $page)
                SubpageRow(.gameProfiles, open: $page)
                SubpageRow(.shortcuts, open: $page)
            }
        }
    }
}

/// Ekran yazıları: Kapalı · Görev ve İpuçları · Tümü. Eski türler bunlara uymuyorsa "Özel (Eski Ayarınız)" görünür,
/// hiçbir sekme seçili olmaz ve değerlere dokunulmaz.
private struct ScreenTextCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let choice = model.settings.screenTextChoice
        DSCard(scrolls: false) {
            DSCardHeader("On-Screen Text")
            DSUnit(hint: hint(choice)) {
                DSTabs(selection: $model.settings.screenTextChoice,
                       items: [(ScreenTextChoice.off, "Off"), (.missionAndHelp, "Objectives and Tips"), (.all, "All")])
            }
            if choice == .custom {
                Text("Custom (Your Earlier Setting)").font(.dsBodyStrong).foregroundStyle(Color.dsText)
            }
            // Görev ve İpuçları'nın alt anahtarı (#1662; `screenTextHelp`): kapalıyken tuş çubukları, sekme adları ve yardım
            // kutuları çevrilmez, görev kartı çevrilir. Windows, iPhone ve Android'de aynı yerde.
            if choice == .missionAndHelp {
                DSSwitchRow(title: "Translate button prompts too",
                            subtitle: "When off, button bars like Add Marker and Set Destination, tab names and help boxes are not translated; objective cards still are.",
                            isOn: $model.settings.translatesButtonPrompts)
            }
            // Okuma alanı Tam Ekran'ken otomatik ekran yazısı çalışmaz (`extraAreasPausedByFullScreen`, #1385).
            if model.settings.extraAreasPausedByFullScreen {
                DSNoticeBox(tone: .warning, text: "Doesn't work while the reading area is Full Screen; pick Bottom above to turn it on.") { EmptyView() }
            }
        }
    }

    private func hint(_ choice: ScreenTextChoice) -> LocalizedStringKey {
        switch choice {
        case .off: "Only the subtitles are translated."
        case .missionAndHelp: "Objective and help boxes on the screen are translated too."
        case .all: "Menus and every other text on the screen are translated too."
        case .custom: "Your earlier choice of text types is kept. Pick one above to change it."
        }
    }
}

/// GTA 6 telefonu: her seçenek kendi açıklamasıyla (Kapalı · Yanda Panel · Balonların Üstünde · Yerinde Çiz).
private struct GamePhoneCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        DSCard(spacing: DS.space("xs"), scrolls: false) {
            DSCardHeader("GTA 6 Phone")
            ForEach(GamePhoneChoice.selectable(), id: \.self) { option in
                Button { model.settings.gamePhoneChoice = option } label: {
                    DSTitleBlock(title: title(option), subtitle: hint(option), titleFont: .dsBodyStrong)
                }
                .buttonStyle(DSOptionStyle(selected: model.settings.gamePhoneChoice == option, minHeight: 60))
            }
        }
    }

    private func title(_ option: GamePhoneChoice) -> LocalizedStringKey {
        switch option {
        case .off: "Off"
        case .panel: "Side Panel"
        case .bubbles: "On the Bubbles"
        case .inPlace: "Draw in Place"
        }
    }

    private func hint(_ option: GamePhoneChoice) -> LocalizedStringKey {
        switch option {
        case .off: "Phone messages are not translated."
        case .panel: "The chat is shown next to the phone: the other person on the left, you on the right."
        case .bubbles: "Each message is translated over its own bubble."
        case .inPlace: "The original text is erased and the Turkish is drawn on the phone in the game window. Works when the picture is read from a window on this Mac."
        }
    }
}

/// Klavye kısayolları alt sayfası: kısayolların ne yaptığı ve tuşlar.
private struct ShortcutSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsScroll {
            ShortcutsCard()
            DSCard(scrolls: false) {
                DSCardHeader("Translate the screen")
                HintText(text: LocalizedStringKey(HotkeyText.sentence(model.settings, .screen,
                    String(localized: "Press %@ while playing: every text on the screen is translated once and shown on the TV in its own place. Press again to remove the translations."))))
            }
            DSCard(scrolls: false) {
                DSCardHeader("Free area")
                HintText(text: LocalizedStringKey(HotkeyText.sentence(model.settings, .freeArea,
                    String(localized: "Press %@ while playing: the picture freezes on the PC, drag over any part of it to translate that part once. Esc closes."))))
                HintText(text: LocalizedStringKey(HotkeyText.sentence(model.settings, .pauseSubtitles,
                    String(localized: "%@ pauses or resumes the live subtitle translation, which helps when you translate areas."))))
            }
        }
    }
}

// MARK: Cihazlar

private struct DeviceSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsScroll {
            ConsoleSettingsCard()
            if model.isXbox, !model.readsXboxWindow {
                DSCard(scrolls: false) { XboxSoundCard() }
            }
            DSCard(scrolls: false) {
                DSCardHeader("Picture Source")
                Text("Where this computer reads the game picture from.").dsMuted()
                if model.isXbox {
                    XboxFrameSourceCard()
                } else {
                    FrameSourceCard()
                }
            }
            if !model.isXbox {
                DSCard(scrolls: false) {
                    DSCardHeader("PS5 login passcode")
                    LoginPasscodeCard()
                }
            }
            TVSettingsCard()
            if model.asksTVInput {
                // Kurulumda seçilen TV girişi; değişince TV uygulaması o girişi açar (style.hdmiInput).
                DSCard(scrolls: false) {
                    DSCardHeader("TV input (HDMI)")
                    DSTabs(selection: Binding(get: { model.settings.style.hdmiInput }, set: { value in
                        model.settings.style.hdmiInput = value
                        model.sendTestSubtitle()
                    }), items: (1...4).map { (Int?.some($0), LocalizedStringKey("HDMI \($0)")) })
                }
            }
            if model.settings.output.showsOnTV { TVAppCard() }
            OBSCard()
            SecondScreenCard()
        }
    }
}

// MARK: Uygulama

private struct AppSettingsPage: View {
    @Binding var section: SettingsGroup
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var confirmReset = false

    var body: some View {
        SettingsScroll {
            DSCard(scrolls: false) {
                DSCardHeader("Theme")
                DSUnit(hint: "The colors of the app's screens.") {
                    DSTabs(selection: $model.settings.appearance,
                           items: [(AppAppearance.dark, "Dark"), (.light, "Light"), (.system, "System")])
                }
            }
            // "Ekranı Karart" (#1584): görüntü ilk geldiğinde bu ekran kendiliğinden kararır (iPhone, Windows, Android ile aynı).
            DSCard(scrolls: false) {
                DSCardHeader("Screen")
                DSSwitchRow(title: "Dim the Screen When Translation Starts",
                            subtitle: "Translation keeps running on a black screen: it saves battery and doesn't light up a dark room. Touch the screen, click or press a key to bring it back.",
                            isOn: $model.settings.dimScreenOnStart)
            }
            DSCard(scrolls: false) {
                DSCardHeader("Privacy")
                DSSwitchRow(title: "Send the English Subtitles Read to the Shared Pool",
                            subtitle: "Only the game's English text is sent, anonymously. It helps make better Turkish translations for everyone.",
                            isOn: $model.settings.sharePool)
                // Ölçüm bu derlemede yoksa (Mac App Store) gizli.
                if model.usage.isConfigured {
                    DSSwitchRow(title: "Usage Data", subtitle: "Error and usage statistics", isOn: $model.settings.usageData)
                }
                SubpageRow(title: "Data and Privacy", hint: "How CouchSubs uses your data.") { openURL(Self.privacyPage) }
            }
            DemoModeCard()
            DSCard(spacing: DS.space("xs"), scrolls: false) {
                SubpageRow(title: "Help", hint: "Answers to common questions on the CouchSubs site.") { openURL(Self.helpPage) }
                SubpageRow(title: "About CouchSubs") { model.showAbout = true }
                SubpageRow(title: "Set Up Again", hint: "Go through the setup steps again; your settings are kept.") { confirmReset = true }
                SubpageRow(title: "Advanced", hint: "Wait times, reading and technical settings.") { section = .advanced }
            }
            DSCard(scrolls: false) {
                DSCardHeader("Send Log")
                Text("Sends this session's log so a problem can be looked into; you get a code to share.").dsMuted()
                HStack { LogSendButton(); Spacer(minLength: 0) }
            }
        }
        .confirmationDialog("Set up again?", isPresented: $confirmReset) {
            Button("Set up again", role: .destructive) { model.resetSetup() }
        } message: {
            Text("The saved PS5, account and TV connection will be removed.")
        }
    }

    static let privacyPage = URL(string: "https://couchsubs.enmeraapps.com/gizlilik.html")!
    static let helpPage = URL(string: "https://couchsubs.enmeraapps.com/sss.html")!
}

// MARK: Gelişmiş

/// Uygulama › Gelişmiş: teknik ayarlar; en altta tek "Gelişmiş Ayarları Varsayılana Döndür" (`restoringAdvancedDefaults`).
private struct AdvancedSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.space("l")) {
            SettingsScroll {
                DSCard(scrolls: false) {
                    DSCardHeader("Subtitle reading")
                    VStack(alignment: .leading, spacing: DS.unitGap) {
                        WaitSlider(title: "Wait for a Misread Line",
                                   hint: "If the text is misread, a better reading is awaited for at most this long. Recommended: 0.8 s.",
                                   ms: $model.settings.misreadWaitMs)
                        WaitSlider(title: "Wait for a Half-Read Line",
                                   hint: "If a line shows only in part, the whole line is awaited for at most this long. Recommended: 0.3 s.",
                                   ms: $model.settings.partialWaitMs)
                    }
                    DSSwitchRow(title: "Check Unchanged Subtitle Areas More Often",
                                subtitle: "When the subtitle area looks unchanged, read it again after 2 frames instead of 20. Uses more CPU.",
                                isOn: $model.settings.fastSubtitleDetection)
                    DSSwitchRow(title: "Keep Centered", subtitle: "Resizing the reading area moves both edges, so it stays centered.",
                                isOn: $model.settings.keepAreaCentered)
                }
                DSCard(scrolls: false) {
                    DSCardHeader("On-Screen Text")
                    DSSwitchRow(title: "Write the translation beside menu text",
                                subtitle: "Menu text stays where it is and the Turkish is written next to it.",
                                isOn: $model.settings.screenTextBeside)
                    DSSwitchRow(title: "Set On-Screen Text Apart from Subtitles", subtitle: "On-screen text keeps its own colours and place, and never looks like the subtitle box.",
                                isOn: $model.settings.setTextApart)
                    ResultTargetPicker(target: $model.settings.freeAreaTarget, hint: "Where the translation of a free area you select is shown.")
                }
                if model.settings.translationEngine.aiProvider != nil || model.settings.translationEngine == .gemini {
                    DSCard(scrolls: false) {
                        DSCardHeader("Translation")
                        if model.settings.translationEngine.aiProvider != nil { AIInstructionSection() }
                        if model.settings.translationEngine == .gemini {
                            DSSwitchRow(title: "I use a paid Gemini API key",
                                        subtitle: "Paid API keys may incur charges. Google still enforces quotas.",
                                        isOn: $model.settings.geminiPaidTier)
                        }
                    }
                }
                DSCard(scrolls: false) {
                    DSCardHeader("Subtitles")
                    if model.settings.output.usesPlacement {
                        DSSelectRow(title: "Background area", selection: $model.settings.style.backgroundShape,
                                    options: [(SubtitleBackgroundShape.fit, String(localized: "Fit the text")), (SubtitleBackgroundShape.band, String(localized: "Full-width band"))],
                                    hint: "A full-width band also covers the sides of the English subtitle.")
                    }
                    DSSwitchRow(title: "Keep previous lines above in fast dialogue", subtitle: "When off, each new line replaces the previous one.",
                                isOn: $model.settings.style.stackPrevious)
                    // Görüntü modu yalnız Android TV'de anlamlı.
                    if model.settings.output.showsOnTV, model.tv?.brand == .androidTV {
                        AndroidDisplayModePicker(mode: $model.settings.style.displayMode)
                        if model.settings.style.displayMode != .inApp {
                            OverlayZoomPicker(zoom: $model.settings.style.overlayZoom) { model.sendZoomTest() }
                        }
                    }
                }
                DSCard(scrolls: false) {
                    DSCardHeader("App")
                    DSSwitchRow(title: "Transition Animations", subtitle: "When off, only a short fade is used.",
                                isOn: $model.settings.transitionAnimations)
                    DSUnit(hint: "The old OBS and other-device addresses stop working; add the new address again.") {
                        Button("Renew access key") { model.rotateSubtitleKey() }.buttonStyle(.dsSecondary)
                    }
                }
            }
            DSCard(scrolls: false) {
                DSUnit(hint: "The wait times and reading settings go back to their defaults; everything else stays as it is.") {
                    Button("Restore Advanced Defaults") { model.settings = model.settings.restoringAdvancedDefaults() }
                        .buttonStyle(DSButtonStyle(kind: .secondary, fullWidth: true))
                }
            }
        }
    }
}

// MARK: Altyazı görünümü

/// TV önizlemesi: oyun sahnesi üstünde altyazı kutuları, ayarların renk ve boyuyla.
struct SubtitlePreviewBox: View {
    @EnvironmentObject private var model: AppModel
    let lines: [(who: String, text: String)]

    var body: some View {
        let style = model.settings.style
        let display = SubtitlePalette.display(style.fontSize)
        let shape = RoundedRectangle(cornerRadius: DS.radius("preview"), style: .continuous)
        // Perde: sıcak sahne + projeksiyon ışığı; altyazı ayarların renk, zemin ve boyuyla (TV'de nasılsa öyle).
        DSPerdeScene()
            .overlay { DSProjectorLight() }
            .overlay {
                VStack(spacing: DS.space("unitHint")) {
                    Spacer(minLength: 0)
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        sample(line, index: index, current: index == lines.count - 1, style: style, size: CGFloat(display) * 0.5)
                    }
                }
                .padding(DS.space("m"))
            }
            .overlay(alignment: .topLeading) {
                DSStatusChip("Live Preview", tone: .glass, dot: false)
                    .environment(\.colorScheme, .dark)
                    .padding(DS.space("s"))
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.06)))
            // Basık sahne (settingsPreview × settingsPreviewHeight): tek sütunda tam genişlik 16:9 önizleme ekranın
            // büyük kısmını kaplıyor, ayarlar görünmüyordu (#1617). Oran hiçbir zaman nil olmamalı: nil oran Perde
            // sahnesinin ideal boyutundan (≈ birkaç pt genişlik) hesaplanıyor ve kutu ince dikey bir şeride dönüşüyordu.
            .aspectRatio(DS.size("settingsPreview") / DS.size("settingsPreviewHeight"), contentMode: .fit)
            .frame(maxWidth: DS.size("settingsPreview"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .animation(DS.animation(.medium, reduced: !model.settings.transitionAnimations), value: style)
    }

    /// Tek örnek satır: ad (ayarın renginde) + metin, zemin rengi ve koyuluğu; zeminsizken okunurluk gölgesi.
    /// Zemin TV'deki gibi (OverlayCover.boxOpacity): "Örtsün"de en alttaki (en yeni) satır her koyulukta tam opak, üstteki
    /// önceki satırlar koyuluğun %83'ü; öbür yerleşimlerde en yeni satır koyuluğun kendisi. Eskiden hepsi koyulukla
    /// çiziliyordu, önizleme TV'de görünmeyen bir saydamlık gösteriyordu.
    private func sample(_ line: (who: String, text: String), index: Int, current: Bool, style: SubtitleStyle, size: CGFloat) -> some View {
        let name = Text(verbatim: model.settings.showSpeakerNames ? line.who + ": " : "").foregroundColor(nameColor(line.who, index: index, style: style))
        let textColor: Color = model.settings.speakerColors && style.nameColorMode == .line
            ? nameColor(line.who, index: index, style: style)
            : SubtitlePalette.color(SubtitlePalette.textHex(style)) ?? .white
        let body = Text(verbatim: line.text).foregroundColor(textColor)
        let plate: Color = (SubtitlePalette.color(style.backgroundColor) ?? .black)
            .opacity(OverlayCover.boxOpacity(background: style.background, covering: style.placement == .cover, current: current))
        let bare = style.background == 0
        return (name + body)
            .font(.system(size: size, weight: .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, DS.space("s"))
            .padding(.vertical, DS.space("unitHint"))
            .background(plate, in: RoundedRectangle(cornerRadius: style.corner(DS.radius("small")), style: .continuous))
            .shadow(color: .black.opacity(bare ? 0.85 : 0.3), radius: bare ? 1.5 : 8, y: bare ? 1 : 5)
    }

    private func nameColor(_ who: String, index: Int, style: SubtitleStyle) -> Color {
        switch style.nameColorMode {
        case .text: return SubtitlePalette.color(SubtitlePalette.textHex(style)) ?? .white
        case .single: return SubtitlePalette.color(style.nameHex ?? SubtitlePalette.names[0].hex) ?? .dsAmber
        case .speaker, .line:
            let hex = style.characterColors[who.lowercased()] ?? SubtitlePalette.names[(index + 1) % SubtitlePalette.names.count].hex
            return SubtitlePalette.color(hex) ?? .dsAmber
        }
    }
}

/// Görünüm: önizleme, yazı boyutu, zemin rengi ve koyuluğu, yazı rengi, kalın yazı; deneme altyazısı.
private struct LookCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var size: Double = 30

    var body: some View {
        let style = model.settings.style
        DSCard(scrolls: false) {
            DSCardHeader("Look")
            SubtitlePreviewBox(lines: SubtitleSample.lines)
            if SubtitlePalette.lowContrast(style) {
                DSNoticeBox(tone: .warning, text: "The text color is too close to the background; it may be hard to read on the TV.") { EmptyView() }
                    .transition(.opacity)
            }
            sizeSection
            backgroundSection
            darknessSection
            cornersSection
            textSection
            DSSwitchRow(title: "Bold Text", subtitle: "Thicker letters are easier to read from afar.", isOn: $model.settings.style.bold)
            DSUnit(hint: "Shows a sample line wherever the subtitles go.") {
                Button("Send Test Subtitle") { model.sendTestSubtitle() }.buttonStyle(.dsSecondary)
            }
        }
        .onAppear { size = Double(SubtitlePalette.display(style.fontSize)) }
    }

    private func update(_ change: (inout SubtitleStyle) -> Void) {
        change(&model.settings.style)
        model.settings.style.nameOnly = true
    }

    private var sizeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Text Size").font(.dsBodyStrong)
                Spacer()
                Text(String(format: String(localized: "%lld px"), Int(size.rounded()))).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(Color.dsAmberText)
            }
            DSSlider(value: $size, range: 16...50, step: 1) { editing in
                if editing { model.sendTestSubtitle() }
            }
            .onChange(of: size) { value in update { $0.fontSize = SubtitlePalette.fontSize(Int(value.rounded())) } }
            .accessibilityLabel(Text("Text Size"))
            .padding(.top, DS.unitTitleGap)
            DSSliderRange(low: "16", high: "50")
                .padding(.top, DS.unitHintGap)
            Text("Applies the same on the TV, phone and computer screen.").dsMuted().padding(.top, DS.unitHintGap)
        }
    }

    private var backgroundSection: some View {
        let style = model.settings.style
        let selected = style.background == 0 ? nil : style.backgroundColor
        return DSUnit(title: "Background Color", hint: "The color of the box behind the text.") {
            SwatchRow(swatches: SubtitlePalette.backgrounds, selected: selected) { swatch in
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
            .padding(.leading, -DS.space("xxs"))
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
        // "Örtsün"de en yeni satır her koyulukta tam opak (OverlayCover.boxOpacity); ayar bunu söylemeyince "koyuluk
        // ayarlanamıyor" sanılıyordu (X ve Google Play, beta.107). Yerleşim seçimi yalnız TV/OBS'de görünse de altyazı
        // penceresi de "Örtsün"ü uygular, not yerleşime göre çıkar.
        let note: LocalizedStringKey? = OverlayCover.darknessFixedByCover(placement: style.placement, background: style.background)
            ? "With Cover, the newest line's box always stays fully dark so the English subtitle can't show through. Darkness applies to earlier lines and to the other placements." : nil
        return DSUnit(title: "Background Darkness", hint: note ?? "How much of the game shows through the box.") {
            DSTabs(selection: level, items: [(Int?.some(45), "Low"), (Int?.some(75), "Medium"), (Int?.some(100), "Full")])
                .disabled(style.background == 0)
        }
    }

    /// Köşe (#1613): Yuvarlak (varsayılan) ya da Köşeli; TV, telefon, bilgisayar penceresi ve OBS aynı kutuyu çizer.
    private var cornersSection: some View {
        let corners = Binding<SubtitleCorners>(get: { model.settings.style.corners }, set: { value in
            update { $0.corners = value }
            model.sendTestSubtitle()
        })
        return DSUnit(title: "Corners", hint: "Square: sharp corners, like the game's own subtitle background.") {
            DSTabs(selection: corners, items: [(SubtitleCorners.round, "Rounded"), (.square, "Square")])
        }
    }

    private var textSection: some View {
        let style = model.settings.style
        let selected = SubtitlePalette.textHex(style)
        return DSUnit(title: "Text Color", hint: "The color of the translated text.") {
            SwatchRow(swatches: SubtitlePalette.texts, selected: selected) { swatch in
                update { style in
                    style.textHex = swatch.hex
                    style.textColor = swatch.hex == "#FFE066" ? .yellow : .white
                }
                model.sendTestSubtitle()
            }
            .padding(.leading, -DS.space("xxs"))
        }
    }

}

private struct SwatchRow: View {
    let swatches: [SubtitlePalette.Swatch]
    let selected: String?
    var size: CGFloat = 32
    let pick: (SubtitlePalette.Swatch) -> Void

    var body: some View {
        HStack(spacing: size < 32 ? DS.space("xs") : DS.space("s")) {
            ForEach(swatches, id: \.self) { swatch in
                Button { pick(swatch) } label: {
                    DSColorDot(color: SubtitlePalette.color(swatch.hex), selected: swatch.hex == selected, size: size)
                }
                .buttonStyle(.plain)
                .help(Text(LocalizedStringKey(swatch.name)))
                .accessibilityLabel(Text(LocalizedStringKey(swatch.name)))
                .accessibilityAddTraits(swatch.hex == selected ? [.isSelected] : [])
            }
        }
        .padding(DS.space("xxs"))
        .animation(DS.animation(.short, reduced: false), value: selected)
    }
}

/// "Karaktere Göre": bu oturumda görülen (ve rengi seçilmiş) karakterler; her birinin rengi seçilebilir.
private struct CharacterColors: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let style = model.settings.style
        let names = characters
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names, id: \.self) { name in
                let key = name.lowercased()
                let current = style.characterColors[key] ?? model.speakerBook.known.first { $0.key == key }?.color
                VStack(alignment: .leading, spacing: DS.space("xs")) {
                    Text(verbatim: name).font(.dsBodyStrong)
                        .foregroundStyle(SubtitlePalette.color(current) ?? Color.dsText)
                        .lineLimit(1)
                    SwatchRow(swatches: SubtitlePalette.names, selected: current?.uppercased(), size: 24) { swatch in
                        model.settings.style.characterColors[key] = swatch.hex
                        model.settings.style.nameOnly = true
                        model.sendTestSubtitle()
                    }
                    .padding(.leading, -DS.space("xxs"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, DS.space("s"))
                .overlay(alignment: .bottom) { Rectangle().fill(Color.dsTileBorder).frame(height: 1) }
            }
            Text(names.isEmpty ? "Characters you meet while playing appear here." : "New characters get colors in turn.")
                .dsMuted()
                .padding(.top, DS.space("s"))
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

extension AreaPreset {
    /// Yeni arayüzdeki sekme adı (Alt, Üst, Tam Ekran, Özel).
    var newTitle: LocalizedStringKey {
        switch self {
        case .bottom: "Bottom"
        case .top: "Top"
        case .full: "Full Screen"
        case .custom: "Custom"
        }
    }
}

// MARK: TV

/// TV kartı (Cihazlar): eşli TV, TV uygulamasının durumu, deneme altyazısı, TV'yi değiştir ve eşleşmeyi kaldır.
private struct TVSettingsCard: View {
    @EnvironmentObject private var model: AppModel

    @State private var sent = false
    @State private var enteringAddress = false
    @State private var address = ""
    @State private var confirmRemove = false
    @State private var checking = false
    /// Kartta basılıp süren eylem (düğme bitene kadar yükleniyor görünür, tekrar basılamaz).
    @State private var busy: TVCardAction?
    /// Biten işin kısa süre görünen sonucu ("Bağlandı", "Güncellendi: 0.9.98") ya da açık hata metni.
    @State private var outcome: TVCardOutcome?
    /// Önceki durumlar: sonuç ancak bir geçişte (bağlandı, kurulum bitti) gösterilir.
    @State private var lastClients = 0
    @State private var wasInstalling = false

    private enum TVCardAction { case test, open }
    private struct TVCardOutcome: Equatable {
        let text: String
        let failed: Bool
    }

    var body: some View {
        DSCard(scrolls: false) {
            DSCardHeader("TV")
            tvSection
        }
    }

    /// TV satırı: ad, TV uygulamasının sürümü ve bağlantısı, "Eşli" rozeti; Deneme Altyazısı Gönder ve TV'yi Eşleştir.
    @ViewBuilder private var tvSection: some View {
        // Perde TV kartı: ad + mono marka · adres, sağda durum hapı (bağlıyken yeşil "Eşli").
        DSTVCard(name: model.tv?.name ?? "TV",
                 detail: model.tv.map { "\(TVBrandMark.name($0.brand)) · \($0.host)" } ?? "",
                 status: model.hasTV ? "Linked" : nil, statusTone: model.tvClients > 0 ? .ok : .muted,
                 selected: model.tvClients > 0)
        Text(tvState).dsMuted()
        // Süren iş (kendiliğinden başlayan TV uygulaması güncellemesi dahil): hangi adımda olunduğu.
        if let phase = tvPhase {
            HStack(spacing: DS.space("xs")) {
                ProgressView().controlSize(.small)
                Text(phase.title).font(.dsSmall).foregroundStyle(Color.dsMuted)
            }
            if let step = phase.step {
                Text(tvStepLine(current: step)).font(.dsSmall).foregroundStyle(Color.dsMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let outcome {
            if outcome.failed {
                DSNoticeBox(tone: .error, text: LocalizedStringKey(outcome.text)) { EmptyView() }
            } else {
                DSSuccessBadge(text: LocalizedStringKey(outcome.text))
            }
        }
        // "TV'yi Eşleştir" ve "Deneme Altyazısı Gönder" önce TV'ye ulaşılıyor mu bakar (adresi değiştiyse TV yeni adreste
        // bulunur); ulaşılamazsa açık hata, "TV'yi Yeniden Ara" ve "IP Adresi Gir". Önceden düğmeye basınca hiçbir şey olmuyordu.
        if let host = model.tvUnreachableHost {
            DSNoticeBox(tone: .warning, text: LocalizedStringKey(String(format: String(localized: "The TV isn't responding at %@. Its address may have changed."), host)))
            HStack(spacing: DS.space("xs")) {
                Button("Search for the TV Again") { run { _ = await model.searchTVAgain() } }
                    .buttonStyle(.dsSecondary)
                Button("Enter IP Address") { enteringAddress = true }
                    .buttonStyle(.dsSecondary)
            }
            .disabled(checking)
        }
        if enteringAddress {
            DSFieldChrome(mono: true) {
                TextField("IP address, e.g. 192.168.1.20", text: $address)
                    .textFieldStyle(.plain)
                    .onSubmit(useAddress)
            } trailing: {
                Button("Add", action: useAddress)
                    .buttonStyle(DSButtonStyle(kind: .compact))
                    .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if model.tvAddressRejected {
                Text("No TV was recognised at this address.")
                    .font(.dsSmall).foregroundStyle(Color.dsLiveText).fixedSize(horizontal: false, vertical: true)
            }
        }
        // Düğmeler TV'nin durumuna göre: TV yoksa "TV'yi Bağla", seçili ama eşli değilse "TV'yi Eşleştir", eşli ama TV
        // uygulaması bağlı değilse "TV'de CouchSubs'ı Aç", bağlıyken eşleştirme düğmesi yok (önceden eşli ve bağlı TV'de de
        // "TV'yi Eşleştir" duruyordu).
        HStack(spacing: DS.space("xs")) {
            if sent {
                DSSuccessBadge(text: "Sent")
            } else {
                Button(busy == .test ? "Sending…" : "Send Test Subtitle") {
                    act(.test) {
                        guard await model.ensureTVReachable() else { return }
                        model.sendTestSubtitle()
                        sent = true
                    }
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, busy: busy == .test))
            }
            if !model.hasTV {
                Button("Pair the TV") { model.step = .tv }.buttonStyle(.dsSecondary)
            } else if model.tvClients == 0 {
                Button(busy == .open ? "Opening on the TV…" : "Open CouchSubs on the TV") {
                    act(.open) {
                        let connected = await model.openTVAppOnTV()
                        // TV'ye ulaşılamadıysa kartta zaten açık hata ve çözümler var.
                        if !connected, model.tvUnreachableHost == nil {
                            show(TVCardOutcome(text: String(localized: "The TV app did not connect. Make sure the TV is on and on the same network, then try again."), failed: true))
                        }
                    }
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, busy: busy == .open))
            }
        }
        .disabled(checking || model.tvApp == .working)
        .task(id: sent) {
            guard sent else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            sent = false
        }
        // Kart görünürken TV uygulaması bağlı değilse adres yoklanır; TV yeni adreste bulunursa kartta yeni adres görünür.
        .task(id: model.tv?.host) {
            while !Task.isCancelled {
                await model.checkTVReachable()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
        // Biten işin sonucu kısa süre görünür.
        .onAppear {
            lastClients = model.tvClients
            wasInstalling = model.tvApp == .working
        }
        .onChange(of: model.tvClients) { count in
            if lastClients == 0, count > 0 { show(TVCardOutcome(text: String(localized: "Connected"), failed: false)) }
            lastClients = count
        }
        .onChange(of: model.tvApp) { state in
            defer { wasInstalling = state == .working }
            guard wasInstalling else { return }
            switch state {
            case .upToDate(let version):
                show(TVCardOutcome(text: String(format: String(localized: "Updated: %@"), version), failed: false))
            case .failed:
                show(TVCardOutcome(text: String(localized: "The TV app could not be installed. The details are in the TV app card below."), failed: true))
            default: break
            }
        }
        .task(id: outcome) {
            guard let shown = outcome, !shown.failed else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if outcome == shown { outcome = nil }
        }
        // Eşli TV her zaman değiştirilebilir; eşleşme yalnız eşliyken kaldırılabilir.
        if model.tv != nil {
            HStack(spacing: DS.space("xs")) {
                Button("Change the TV") { model.step = .tv }.buttonStyle(.dsSecondary)
                if model.hasTV {
                    Button("Remove Pairing") { confirmRemove = true }.buttonStyle(.dsSecondary)
                }
            }
            .disabled(busy != nil)
            .confirmationDialog("Remove Pairing?", isPresented: $confirmRemove) {
                Button("Remove Pairing", role: .destructive) { model.removeTVPairing() }
            } message: {
                Text("The paired TV will be removed. You can choose a TV again with Change the TV.")
            }
        }
        if model.settings.style.placement == .fixed {
            Text("In fixed position you can also move subtitles with the ▲ and ▼ buttons on the TV remote.").dsMuted()
        }
    }

    /// Kart eylemi: düğme iş bitene kadar yükleniyor durumunda kalır, öteki düğmelere basılamaz.
    private func act(_ action: TVCardAction, _ work: @escaping @MainActor () async -> Void) {
        guard busy == nil else { return }
        busy = action
        outcome = nil
        run {
            await work()
            busy = nil
        }
    }

    private func show(_ result: TVCardOutcome) {
        withAnimation(DS.animation(.medium, reduced: !model.settings.transitionAnimations)) { outcome = result }
    }

    /// TV kartında süren iş: başlık ve (kurulum/açma akışındaysa) üç adımdan hangisinde olunduğu.
    private var tvPhase: (title: LocalizedStringKey, step: Int?)? {
        if model.tvApp == .working {
            return (model.tvAppOutdated != nil ? "Updating the TV app…" : "Installing the TV app…", 1)
        }
        if model.openingTVAppForTest { return ("Opening on the TV…", 2) }
        if model.tvPairingRequest != nil { return ("Pairing… Approve the request in the window that opens.", nil) }
        if checking, busy != nil { return ("Connecting to the TV…", 0) }
        return nil
    }

    /// "TV'ye bağlanılıyor → Uygulama kuruluyor → Açılıyor"; şu anki adım vurgulu.
    private func tvStepLine(current: Int) -> AttributedString {
        let steps = [String(localized: "Connecting to the TV"), String(localized: "Installing the app"), String(localized: "Opening")]
        var line = AttributedString()
        for (index, step) in steps.enumerated() {
            if index > 0 { line += AttributedString(" → ") }
            var part = AttributedString(step)
            if index == current { part.swiftUI.foregroundColor = Color.dsAmber }
            line += part
        }
        return line
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        checking = true
        Task {
            await action()
            checking = false
        }
    }

    private func useAddress() {
        run {
            if await model.useTVAddress(address) {
                enteringAddress = false
                address = ""
            }
        }
    }

    private var tvState: LocalizedStringKey {
        guard model.hasTV else { return "Not Set Up" }
        if model.tvClients > 0, case .upToDate(let version) = model.tvApp {
            return LocalizedStringKey(String(format: String(localized: "TV app %@ · Connected."), version))
        }
        return model.tvClients > 0 ? "Connected" : LocalizedStringKey(model.tvStatusText)
    }
}
