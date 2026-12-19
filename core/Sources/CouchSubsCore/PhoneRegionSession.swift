// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation

/// Tek telefon açılışının son karesi, okunmuş balonları ve birebir çevirileri. Ana altyazı ve
/// elle seçilen bölgeler kendi saatlerinde kalır. Telefon kapanınca bu oturum tekrar kullanılmaz.
@MainActor
final class PhoneRegionSession {
    private struct Capture: Sendable {
        let frame: CGImage
        let pose: GamePhoneGeometry.Pose
        /// Karenin geldiği an (ms): çapanın o karedeki yeri bununla bulunur.
        var time = 0
        /// Telefonun oturum başındaki izi (`PhonePrint`): arama ıskalarsa son yerinde iz karşılaştırılır.
        var print: [Int]?
        /// Telefonun oturum başındaki ekran ışığı (`PhoneGlow`; karanlık sahnede ışıklı ekran, yoksa nil).
        var glow: PhoneGlow.Glow?
        var region: CropRegion { pose.bounds }

        func isPresent() -> Bool { absence() == nil }

        /// Telefon bu karede yoksa ya da izlenen yerden çok uzaktaysa nedeni (`PhoneTrace`); yerindeyse nil. İzleyici gibi
        /// açık telefonun yerinde gevşek doğrulama da denenir: önceden yalnız sıkı arama vardı, izleyicinin açık tuttuğu
        /// telefonun turları "PhoneMissing" ile atlanıyordu (#1251; Windows ile aynı).
        /// Arama da gevşek doğrulama da ıskalarsa telefonun izi son yerinde karşılaştırılır (`PhonePrint`): karanlık sahnede
        /// izleyici telefonu iziyle açık tutuyor, okuma turları ise "PhoneMissing" ile atlanıyor, çeviri bir kez gelip
        /// `PhoneSteady.missTurns` tur sonra siliniyordu (X, beta-107: "bir kez çevrildi, sonra kayboldu"; Windows ile aynı).
        func absence() -> String? {
            let held = { print.flatMap { GamePhoneGeometry.hold(frame, pose, print: $0).pose } }
            // Karanlık sahnede iz de tutmazsa ekranın ışığı (`PhoneGlow`, #1443): izleyici telefonu ışığıyla açık tutarken
            // okuma turları atlanıp çeviri siliniyordu.
            let lit = { glow.flatMap { recorded in
                GamePhoneGeometry.glow(frame, pose).flatMap { PhoneGlow.holds(recorded, $0) ? pose : nil }
            } }
            guard let found = GamePhoneGeometry.locate(frame, near: pose) ?? held() ?? lit() else { return PhoneTrace.missing }
            return region.isClose(to: found.bounds, tolerance: 0.035) ? nil
                : PhoneTrace.displaced(PhoneTrace.shift(found.bounds, region))
        }
    }

    private struct Bubble: Sendable {
        var group: ScreenTranslation.Group
        let style: PhoneTextStyle
    }

    private struct Page: Sendable {
        let region: CropRegion
        let signature: [UInt8]
        let pixels: GamePhonePage
        let bubbles: [Bubble]
        /// Telefona yapışık çeviride okuma karesindeki çapa (kuşak ve yer); balon kutuları bu kuşağın başvuru
        /// koordinatındadır. Çapasızsa nil.
        var anchor: AnchorPose? = nil
        /// Balonların koordinatında telefonun bölgesi (çapasızsa `region`).
        var layout: CropRegion? = nil
        /// Eğik ekranın düzeltilmiş okuması hiç satır vermedi (`PhoneTrace.emptyFlat`).
        var flatEmpty = false
        /// Okumanın satırları (düz ekrandaki yerleriyle); yalnız günlük için (`PhoneRowsLog.bottomRead`).
        var lines: [TextLine] = []
        var layoutRegion: CropRegion { layout ?? region }
    }

    private let reader: TextReader
    private let translator: TextTranslator
    private let server: RegionSending
    private var latest: Capture?
    /// Telefonun oturum başındaki izi (`PhonePrint`; `Capture.absence`).
    private var print: [Int]?
    /// Telefonun oturum başındaki ekran ışığı (`PhoneGlow`; `Capture.absence`) ve alınıp alınmadığı.
    private var glow: PhoneGlow.Glow?
    private var glowTaken = false
    private var lastPass: Int?
    private var task: Task<Void, Never>?
    private var page: Page?
    private var rendered: [ScreenTranslation.Item] = []
    /// Telefonun açılışları arasında kalan çeviriler ve panelin yazı boyu (`PhoneMemory`); izleyici verir.
    var memory = PhoneMemory()
    /// Yanda Panel'in kilitli telefon yeri ve yazı boyu (#1152): el titremesiyle değişmez; hafızada kalır.
    private var steady: PhonePanelSteady {
        get { memory.steady }
        set { memory.steady = newValue }
    }
    private var nextBubble = 0
    private var anchors: [(prefix: String, x: Double, y: Double)] = []
    private var needsWork = false
    private var emptyOnce = false
    /// Soluk satır kurtarmasının hafızası (`GamePhoneReader.readMessages`).
    private let retry = GamePhoneRetry()
    /// Son tam yayımlanan okuma: tek turluk OCR atlamasını gerçek değişiklikten ayırmak için.
    private var shownPage: Page?
    /// Bir önceki taze okuma (bekletme ya da ıska `page`'i silse de kalır): kaydırmayı ayırt etmek için.
    private var lastRead: Page?
    /// Bu turdaki okuma bir kaydırma (`PhoneSteady.scrolled`): bekletme ve konum sabitleme atlanır, yeni balonların
    /// hepsi tek istekte çevrilir.
    private var scrolling = false
    /// Bu okuma kaç turdur bekletiliyor (en çok `PhoneSteady.holdTurns`); sonra okuma her durumda ilerler.
    private var holds = 0
    /// Gösterilen sohbetin eksik okuması ve art arda kaç turdur aynı geldiği (`PhoneSteady.degradedTurns`).
    private var degradedRead: Page?
    private var degradedTurns = 0
    /// Ekrandaki sayfanın türü (`PhoneSteady.PageKind`), metni ve öbür türü veren ardışık okuma sayısı (`PhoneSteady.kindTurns`).
    private var shownList: PhoneSteady.PageKind?
    private var shownKindText = ""
    private var kindVotes = 0
    /// Telefonun art arda bulunamadığı tur sayısı (`missed`).
    private var absences = 0
    /// Telefonun boyu (bölgenin yüksekliği): gerçek yakınlaşmada balonların görünüşü hemen yenilenir.
    private var scale = 0.0
    /// Kare boyu (piksel): yarım piksellik kutu oynaması yeniden gönderilmez.
    private var frameSize = (width: 1920, height: 1080)

    /// "GTA 6 Telefon Mesajları" ayarı: Yanda Panel (mesajlar telefonun yanındaki sohbet panelinde, `ScreenPhoneCard.layout`)
    /// ya da Balonların Üstünde; panelin yazı çarpanı altyazı boyutundan. Her gönderide yeniden okunur.
    var panel: () -> PhonePanelOptions = { PhonePanelOptions() }
    /// Son gönderinin ayarı: ayar değişince aynı mesajlar yeni düzende yeniden gönderilir.
    private var sentOptions: PhonePanelOptions?
    /// Son gönderilen düzen ve Yanda Panel'in dayandığı telefon yeri (`PhoneSteady.steadyPose`, `samePicture`).
    private var sentShown: [ScreenTranslation.Item] = []
    /// Boş okumanın art arda kaç turdur sürdüğü: `PhoneSteady.missTurns` tur (~1,35 sn) sürmeden ekran silinmez.
    private var empties = 0
    /// "Telefonu Türkçe çiz" (deneysel, yalnız Mac; `PhoneAnchorSession`, `PhoneTwin`). Verilirse okuma çapayı kurar;
    /// balonlar her zaman kendi yerinde ve çapanın başvuru koordinatında gönderilir, çizim her karede çapanın
    /// dönüşümüyle telefonun üstüne taşınır, OCR yalnız telefonun yazısı değişince çalışır. Çapa kaybolunca sonraki tur
    /// mutlaka okur (çapa yeniden kurulur). nil: eski davranış ("GTA 6 Telefon Mesajları" ayarı).
    var anchor: PhoneAnchorSession?
    /// Gönderilen balonların çapası (kuşak ve başvuru dörtgeni).
    private var sentAnchor: AnchorPose?
    /// Son okumanın çapa kuşağı; değişince ekrandaki düzen baştan kurulur (koordinat değişti).
    private var layoutKey: Int?
    private var bubblesAnchored: Bool { anchor != nil }
    /// Altyazı günlüğü: mesaj çevrilmediğinde ya da bekletildiğinde nedeni (`DropLog`; Windows ve Android ile aynı).
    var onLog: ((String) -> Void)?
    private let drops = DropLog()
    /// Okunan telefon satırlarının özeti (`PhoneRowsLog`).
    private let rowsLog = PhoneRowsLog()
    /// TV'ye giden düzenin özeti ve liste kartı bölünmeleri (`PhoneCardLog`, #1654).
    private let cardLog = PhoneCardLog()
    /// Telefonun sessiz yolları (`PhoneTrace`); izleyici verir ki telefon her açılışta sınır baştan başlamasın.
    var trace = DropLog()

    /// Telefon bu karede yerinde mi; değilse nedeni günlüğe (önceden sessizdi, #1251).
    private func present(_ capture: Capture) -> Bool {
        guard let reason = capture.absence() else { return true }
        trace.note(PhoneTrace.component, reason, "Phone", log: onLog)
        return false
    }

    init(reader: TextReader, translator: TextTranslator, server: RegionSending) {
        self.reader = reader
        self.translator = translator
        self.server = server
    }

    func observe(_ frame: CGImage, pose: GamePhoneGeometry.Pose, at time: Int = SubtitleStabilizer.uptimeMs()) {
        // Telefonun izi oturumun ilk karesinden (izleyici telefonu bu karede açtı).
        if print == nil { print = GamePhoneGeometry.print(frame, pose) }
        if !glowTaken {
            glowTaken = true
            glow = GamePhoneGeometry.glow(frame, pose).flatMap { PhoneGlow.lit($0) ? $0 : nil }
        }
        latest = Capture(frame: frame, pose: pose, time: time, print: print, glow: glow)
    }

    /// Türkçe çizimde balonlar her zaman kendi yerinde (panel yok).
    private var options: PhonePanelOptions {
        var options = panel()
        if anchor != nil { options.enabled = false }
        return options
    }

    /// Sayfanın telefonu bu karede nerede: çapa aynı kuşakta izleniyorsa sayfanın bölgesi çapanın o karedeki yerine
    /// taşınır (telefon kıpırdasa da aynı yazı aynı yerde karşılaştırılır, OCR yalnız yazı değişince çalışır).
    private func followed(_ page: Page, _ capture: Capture) -> CropRegion? {
        guard let anchor, page.layout != nil, let placed = page.anchor, let now = anchor.pose(at: capture.time),
              now.generation == placed.generation else { return nil }
        return now.fromReference(page.layoutRegion)
    }

    /// Çapa varken sayfa eski kuşaktan (ya da çapa kayboldu): yeniden okunmalı ki çapa yeniden kurulsun.
    private func anchorStale(_ page: Page) -> Bool {
        guard let anchor else { return false }
        guard let placed = page.anchor, let now = anchor.pose else { return true }
        return now.generation != placed.generation
    }

    func beginIfDue(_ time: Int) -> Bool {
        guard latest != nil, lastPass.map({ time - $0 >= 450 }) ?? true else { return false }
        lastPass = time
        return true
    }

    /// İzleyici telefonu kapattıktan sonra TV'deki telefon kutusu bu kadar süre (ms) kalır: telefon aynı yerde yeniden açılırsa
    /// kutu kaldırılıp yeniden gönderilmez, aynı düzen yinelenmez (#1385 CS-3XU7G3, CS-J2BUG2: telefon 1,0–1,1 sn'de kapanıp
    /// 0,7 sn sonra yeniden açılıyor, kutu her seferinde silinip geri geliyordu). Telefonun yerindeki sahne değiştiyse
    /// (`GamePhoneTracker.gone`, telefon indirildi) beklenmez. Windows ve Android ile aynı.
    static let closeHoldMs = 1500

    /// Telefon kapandı, kutusu `closeHoldMs` tutuluyor: okuma durur, gönderilen düzen ekranda kalır. Telefon aynı yerde
    /// yeniden açılınca `observe` okumayı sürdürür; süre dolunca izleyici `close` çağırır.
    func park() {
        latest = nil
    }

    func close() {
        latest = nil
        print = nil
        glow = nil
        glowTaken = false
        shownPage = nil
        shownList = nil
        kindVotes = 0
        lastRead = nil
        scrolling = false
        absences = 0
        task?.cancel()
        publish([])
        anchor?.reset()
        sentAnchor = nil
        layoutKey = nil
    }

    func visit(packLookup: ((String) -> PackMatch?)?, skipsTurkish: Bool, english: Bool) async {
        guard latest != nil else { return }
        let work = Task {
            await update(packLookup: packLookup, skipsTurkish: skipsTurkish, english: english)
        }
        task = work
        await work.value
        task = nil
    }

    private func read(_ capture: Capture, signature: [UInt8]) async throws -> Page {
        let reader = self.reader, retry = self.retry, anchor = self.anchor, anchored = bubblesAnchored
        let page = try await ReadQueue.shared.run(priority: .background, detail: ReadQueue.detail("telefon", capture.frame)) {
            let region = capture.region
            let raw = try GamePhoneReader.read(capture.frame, region: region, pose: capture.pose, reader: reader, retry: retry)
            let reading = GamePhoneText.forTranslation(raw)
            let crop = RegionCropper.crop(capture.frame, to: region)
            let place = TextBox(left: region.left, top: region.top, right: region.right, bottom: region.bottom)
            // Yapışık çeviri: çapa yoksa bu kareyle kurulur (telefonun bu karede bulunan yeriyle; izleyicinin yeri 330 ms
            // geriden gelebilir), varsa bu karenin dönüşümü alınır. Balonlar başvuru koordinatına çevrilir.
            let placement: AnchorPose? = anchor.flatMap { anchor in
                let exact = GamePhoneGeometry.locate(capture.frame).map(\.bounds)
                    .flatMap { $0.isClose(to: region, tolerance: 0.035) ? $0 : nil } ?? region
                return anchor.place(capture.frame, region: exact, at: capture.time)
            }
            let bubbles = ScreenTranslation.withImages(GamePhoneText.groups(reading), from: crop).map { group in
                let style = GamePhonePalette.sample(crop, box: group.box)
                var placed = group
                placed.box = group.box.placed(in: place)
                placed.lineHeight *= region.bottom - region.top
                if anchored, let placement {
                    placed.box = placement.toReference(placed.box)
                    placed.lineHeight /= max(0.25, placement.scale)
                }
                return Bubble(group: placed, style: style)
            }
            return Page(region: region, signature: signature,
                        pixels: GamePhonePage(frame: capture.frame, region: region, reading: reading), bubbles: bubbles,
                        anchor: placement, layout: placement?.toReference(region), flatEmpty: raw.lines.isEmpty,
                        lines: reading.lines)
        }
        if page.flatEmpty { trace.note(PhoneTrace.component, PhoneTrace.emptyFlat, "Phone", log: onLog) }
        // Okunan satırların türü ve ilk sözcükleri (`PhoneRowsLog`: özet değişince, en çok 5 sn'de bir).
        if let line = rowsLog.line(page.bubbles.map(\.group), now: SubtitleStabilizer.uptimeMs(), lines: page.lines) {
            (onLog ?? { SubtitleLog.write($0) })(line)
        }
        return page
    }

    private func update(packLookup: ((String) -> PackMatch?)?, skipsTurkish: Bool, english: Bool) async {
        scrolling = false
        guard let start = latest, present(start) else { absent(); return }
        absences = 0
        frameSize = (start.frame.width, start.frame.height)
        let signature = RegionCropper.signature(of: RegionCropper.crop(start.frame, to: start.region))
        let changed = page.map { page in
            // Yapışık çeviride telefonun yeri çapadan gelir: sayfa çapayla taşınıp karşılaştırılır, telefon yalnız
            // kıpırdadı diye yeniden okunmaz.
            if anchorStale(page) { return true }
            if let follow = followed(page, start) {
                let moved = RegionCropper.signature(of: RegionCropper.crop(start.frame, to: follow))
                return ReadScheduler.changed(page.signature, moved, threshold: ReadScheduler.defaultChangeThreshold)
                    || page.pixels.changed(start.frame, region: follow)
            }
            return !page.region.isClose(to: start.region, tolerance: 0.01)
                || ReadScheduler.changed(page.signature, signature, threshold: ReadScheduler.defaultChangeThreshold)
                || page.pixels.changed(start.frame, region: start.region)
        } ?? true
        var fresh = false
        if changed || emptyOnce {
            do { page = try await read(start, signature: signature) }
            catch { page = nil; note("PhoneSession", "okunamadı (\(error.localizedDescription))", ""); return }
            fresh = true
            // Çapa yeniden kuruldu: önceki kuşağın başvuru koordinatındaki düzen ve karşılaştırmalar geçersiz.
            if let read = page, anchor != nil, let generation = read.anchor?.generation, layoutKey != generation {
                layoutKey = generation
                sentAnchor = read.anchor
                rendered = []
                sentShown = []
                shownPage = nil
                lastRead = nil
                steady.reset()
            }
            if let read = page {
                scrolling = lastRead.map { Self.scrolled($0, read) } ?? false
                lastRead = read
                if scrolling { note("PhoneSteady", "kaydırma algılandı, bekletme ve konum sabitleme atlandı", Self.text(read)) }
            }
        } else if !needsWork && !emptyOnce {
            // "GTA 6 Telefon Mesajları" ayarı değişti: aynı sayfa yeni düzende hemen gösterilir.
            if sentOptions != options, let current = page, !rendered.isEmpty {
                publish(items(current, translations: availableTranslations(current.bubbles.map(\.group), packLookup: packLookup,
                                                                          skipsTurkish: skipsTurkish)))
            }
            return
        }
        guard !Task.isCancelled, var current = page, var verified = latest else { return }
        // Okuma sürerken farklı bir sayfa gelmişse eski sayfadan yeni çeviri isteği çıkarma.
        if start.frame !== verified.frame, !matches(current, verified) {
            let again = await reread(verified)
            guard let fresh = again.page else { again.absent ? absent() : missed(); return }
            current = fresh
        }
        guard latest != nil, !Task.isCancelled else { return }
        // Aynı sohbetin eksik okuması (düşen, kesilen ya da komşusuyla birleşen balon) gösterilen balonların yerine
        // geçmez; aynı eksik düzen `PhoneSteady.degradedTurns` okuma sürerse geçer (X, 28 Kas, beta.107; Windows ile aynı).
        if fresh, !scrolling, let shown = shownPage, !rendered.isEmpty,
           Self.worseChatRead(Self.chatRows(current), than: Self.chatRows(shown)), holdDegraded(current) {
            note("PhoneSteady", "sohbette eksik okuma, gösterilen balonlar korundu", Self.text(current))
            page = nil
            empties = 0
            kindVotes = 0
            return
        }
        // Kartlı sayfanın (haber makalesi) aynı yazısı başka bölünüşle ya da kenarı kesik okundu: gösterilen kartlar ve
        // çevirileri kalır; aynı yeni bölünüş `PhoneSteady.degradedTurns` okuma sürerse geçer (#1894, CS-A4SNN5; Windows ve
        // Android ile aynı).
        if fresh, !scrolling, let shown = shownPage, !rendered.isEmpty,
           Self.resplitCards(Self.chatRows(current), than: Self.chatRows(shown)), holdDegraded(current) {
            note("PhoneSteady", "kartlı sayfa başka bölünüşle okundu, gösterilen kartlar korundu", Self.text(current))
            page = nil
            empties = 0
            kindVotes = 0
            return
        }
        if fresh {
            degradedRead = nil
            degradedTurns = 0
        }
        // Uzun mesajdaki yan yana birkaç bozuk harf tek okumada ekrandan silinmesin, yeniden çevrilmesin: okuma bir tur
        // bekletilir, sonraki tur mutlaka yeniden okur. Aynı görünen gerçek değişiklik o turda ilerler (Windows ile aynı).
        if fresh, !scrolling, holds < PhoneSteady.holdTurns, let shown = shownPage, !rendered.isEmpty,
           Self.sameLayout(shown, current, frameSize), GamePhoneText.hasAdjacentOcrEdits(Self.text(shown), Self.text(current)) {
            if holds == 0 {
                note("PhoneSteady", "okuma \(PhoneSteady.holdTurns) tura dek bekletildi (harf oynaması)", Self.text(current))
            }
            holds += 1
            page = nil
            return
        }
        holds = 0
        // Sayfanın türü (liste/sohbet) tek okumayla değişmez: telefon sallanırken bölüm başlığı bir okumada kaçınca panel
        // liste ile sohbet balonları arasında gidip geliyordu (LG, beta.93). Öbür tür art arda `PhoneSteady.kindTurns`
        // okumada gelirse geçilir; arada aynı tür gelirse sayaç sıfırlanır.
        let list = PhoneSteady.pageKind(current.bubbles.map(\.group.phone?.role))
        // Gösterilen tam düzenin yerine tek ana ekran bileşeni okundu (telefon sallanırken ya da indirilirken yarım okuma;
        // CS-J2BUG2): gösterilen düzen hemen silinmez, `PhoneSteady.loneWidgetTurns` okuma sürerse geçilir.
        let lone = fresh && !rendered.isEmpty &&
            PhoneSteady.loneWidget(current.bubbles.map(\.group.phone?.role), shown: rendered.map(\.phone?.role))
        if lone {
            kindVotes += 1
            if kindVotes < PhoneSteady.loneWidgetTurns {
                note("PhoneSteady", "yalnız ana ekran bileşeni okundu, gösterilen düzen korunuyor", Self.text(current))
                page = nil
                return
            }
        } else if fresh, !current.bubbles.isEmpty, let shownList, shownList != list, !rendered.isEmpty {
            kindVotes += 1
            // Sohbet listesinin yalnız kart okunuşu ve kartlı sayfanın (haber makalesi) tek balon okunuşu OCR sapmasıdır:
            // daha uzun doğrulanır (`PhoneSteady.kindTurns`; X, 28 Kas, beta.107; #1385; Windows ve Android ile aynı).
            if kindVotes < PhoneSteady.kindTurns(shownList, list, shownText: shownKindText, currentText: Self.text(current)) {
                note("PhoneSteady", "sayfa türü değişti (\(Self.kindName(list))), bir okuma daha bekleniyor", Self.text(current))
                page = nil
                return
            }
        }
        if !current.bubbles.isEmpty { kindVotes = 0 }
        if current.bubbles.isEmpty {
            // Boş okuma aynı karede bir kez daha okunur: ilk okumada kaçan mesaj gizlenmesin. Ekranda çeviri varsa
            // `PhoneSteady.missTurns` tur boş kalmadan silinmez: telefonun ekranı kısa süre okunamayınca (kare geçişi,
            // bulanıklık) panel kaybolup geri geliyordu (X, 22 Kas).
            empties += 1
            if empties >= (rendered.isEmpty ? 2 : PhoneSteady.missTurns) {
                if !rendered.isEmpty {
                    note("PhoneSteady", "\(PhoneSteady.missTurns) tur boş okundu, çeviri silindi",
                         rendered.map(\.source).joined(separator: " "))
                }
                publish([])
                shownPage = nil
                shownList = nil
                emptyOnce = false
                empties = 0
            } else { emptyOnce = true }
            needsWork = false
            return
        }
        emptyOnce = false
        empties = 0
        shownList = list
        shownKindText = Self.text(current)
        let groups = current.bubbles.map(\.group)
        let paragraphs = groups.flatMap(\.paragraphs)
        var available = availableTranslations(groups, packLookup: packLookup, skipsTurkish: skipsTurkish)
        // Önce yalnız güncel sayfayla eşleşen balonlar kalır. Örneğin yeni WhatUp yanıtı ağdayken
        // önceki yanıtın üstü kendi özgün yazısıyla görünür, bitmiş komşu balonlar okunabilir.
        publish(items(current, translations: available), pending: Self.pending(current, available))
        var missing = paragraphs.filter { available[$0] == nil }
        guard !missing.isEmpty else {
            if fresh, let shown = shownPage, Self.text(shown) != Self.text(current) {
                note("PhoneSession", "mesajlar değişti, hepsinin çevirisi hazır sayıldı, motora gitmedi", Self.text(current))
            }
            needsWork = false
            shownPage = current
            return
        }
        // Kaydırmada görünen yeni balonların hepsi tek istekte çevrilir (ücretsiz motorda da): turda tek balon, kaydırılan
        // sohbetin çevirisini turlarca geciktiriyordu (#1170).
        if !translator.translatesTogether, !scrolling {
            followPage(current)
            for offset in groups.indices {
                let index = (nextBubble + offset) % groups.count
                let lead = groups[index].paragraphs.filter { available[$0] == nil }
                if lead.contains(where: GamePhoneText.isMessagePreview) {
                    missing = lead
                    nextBubble = (index + 1) % groups.count
                    break
                }
            }
        }
        var unique: Set<String> = []
        missing = missing.filter { unique.insert($0).inserted }
        // Listede "…" ile kesilmiş önizleme kesik çevrilir, yarım sözcük uydurulmaz (`GamePhoneText.cutInput`).
        // "…" koymadan satır sonunda kesilmiş önizleme de kesik çevrilir (`GamePhoneText.clippedInput`); motora "..." ile
        // gider, sonu tamamlanmaz (Sinan Bey, beta.100 3399).
        // Sohbet dışı ekranın kartlarında da (gönderinin "…" ile kesilmiş açıklaması, haber başlığı) sonu tamamlanmaz
        // (Sinan Bey, beta.100 3416: "Pour some goddamn sugar o…" tamamlanarak çevriliyordu).
        let previews = Set(groups.filter { $0.phone?.role == .preview || $0.phone?.role == .card }.flatMap(\.paragraphs))
        let clipped = Set(groups.filter { $0.phone?.role == .preview && ($0.phone?.spot.right ?? 0) >= GamePhoneText.clipEdge }
            .flatMap(\.paragraphs))
        let cuts = missing.map { source -> String? in
            guard previews.contains(source) else { return nil }
            return GamePhoneText.cutInput(source) ?? (clipped.contains(source) ? GamePhoneText.clippedInput(source) : nil)
        }
        let inputs = zip(missing, cuts).map { source, cut in
            let text = IconText.protect(cut.map(GamePhoneText.cutHint) ?? source).text
            return english ? GamePhoneText.englishModelInput(text) : text
        }
        do {
            let result = try await translator.translateAll(inputs)
            guard !Task.isCancelled, latest != nil else { return }
            guard result.count == inputs.count else {
                needsWork = true
                note("PhoneSession", "çevrilemedi (motor \(result.count)/\(inputs.count) yanıt)", missing.joined(separator: " "))
                return
            }
            for (index, (source, translated)) in zip(missing, result).enumerated() {
                guard !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    note("PhoneSession", "motor boş çeviri döndü, gösterilmedi", source)
                    continue
                }
                let shown = cuts[index] == nil ? translated
                    : GamePhoneText.cutTranslation(GamePhoneText.keepingLeadingSymbol(source, translated))
                // Aynı mesajın önceki okunuşu çevrildiyse onun Türkçesi kalır (`PhoneMemory.remember`).
                available[source] = remember(source, shown)
            }
        } catch {
            needsWork = true
            note("PhoneSession", "çevrilemedi (\(error.localizedDescription))", missing.joined(separator: " "))
            return
        }

        guard let latest else { return }
        if latest.frame !== verified.frame, !matches(current, latest) {
            verified = latest
            let again = await reread(verified)
            guard let fresh = again.page else { again.absent ? absent() : missed(); return }
            // Motor çalışırken balon düşmüş, kesilmiş ya da birleşmiş okunduysa çevrilen tam sayfa gösterilir; sonraki tur
            // aynı eksik düzeni olağan doğrulama yolunda yeniden okur (Windows ile aynı).
            if !Self.worseChatRead(Self.chatRows(fresh), than: Self.chatRows(current)) {
                current = fresh
                available = availableTranslations(current.bubbles.map(\.group), packLookup: packLookup, skipsTurkish: skipsTurkish)
            }
        }
        guard !Task.isCancelled, self.latest != nil else { return }
        publish(items(current, translations: available), pending: Self.pending(current, available))
        needsWork = current.bubbles.contains { $0.group.paragraphs.contains { available[$0] == nil } }
        shownPage = needsWork ? nil : current
    }

    /// Mesajın düşürülme ya da bekletilme nedeni (`DropLog`: aynı neden + metin yinelenmez, dakikada sınırlı).
    private func note(_ component: String, _ reason: String, _ text: String) {
        drops.note(component, reason, IconText.plain(text), log: onLog)
    }

    /// İki okuma arasında sohbet kaydırıldı mı (`PhoneSteady.scrolled`; üstler telefon bölgesine oranlı).
    private static func scrolled(_ previous: Page, _ current: Page) -> Bool {
        func tops(_ page: Page) -> [(text: String, top: Double)] {
            let height = max(1e-6, page.region.bottom - page.region.top)
            return page.bubbles.map { ($0.group.paragraphs.joined(separator: "\n"), ($0.group.box.top - page.region.top) / height) }
        }
        let heights = current.bubbles.map(\.group.lineHeight).sorted()
        guard !heights.isEmpty else { return false }
        let line = heights[heights.count / 2] / max(1e-6, current.region.bottom - current.region.top)
        return PhoneSteady.scrolled(previous: tops(previous), current: tops(current), lineHeight: line)
    }

    private static func kindName(_ kind: PhoneSteady.PageKind) -> String {
        switch kind {
        case .list: "liste"
        case .cards: "kartlar"
        case .other: "sohbet"
        }
    }

    private static func text(_ page: Page) -> String {
        page.bubbles.flatMap(\.group.paragraphs).joined(separator: "\n")
    }

    /// İki okumanın balonları aynı yerde (iki piksel içinde) ve aynı yüzeyde: telefon kıpırdamadı.
    private static func sameLayout(_ a: Page, _ b: Page, _ size: (width: Int, height: Int)) -> Bool {
        guard a.bubbles.count == b.bubbles.count else { return false }
        let dx = 2.0 / Double(size.width), dy = 2.0 / Double(size.height)
        return zip(a.bubbles, b.bubbles).allSatisfy { x, y in
            x.group.paragraphs.count == y.group.paragraphs.count && near(x.group.box, y.group.box, dx, dy)
                && abs(x.group.lineHeight - y.group.lineHeight) <= dy
                && nearColor(x.style.background, y.style.background) && nearColor(x.style.foreground, y.style.foreground)
        }
    }

    nonisolated static func near(_ a: TextBox, _ b: TextBox, _ dx: Double, _ dy: Double) -> Bool {
        abs(a.left - b.left) <= dx && abs(a.right - b.right) <= dx && abs(a.top - b.top) <= dy && abs(a.bottom - b.bottom) <= dy
    }

    /// İki renk her kanalda en çok `tolerance` farklı (palet kanalları sekizli basamaklara yuvarlar; bir basamak fark
    /// sıkıştırma titreşimidir).
    nonisolated static func nearColor(_ a: String, _ b: String, _ tolerance: Int = 8) -> Bool {
        if a == b { return true }
        func channels(_ hex: String) -> [Int]? {
            guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
            return [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
        }
        guard let x = channels(a), let y = channels(b) else { return false }
        return zip(x, y).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// Aynı balon hareket ederken yeri her gönderide izlenir; küçük OCR kutu farkları yazı boyunu ve satır kırılımını,
    /// renk örneklemesi zemini sürekli değiştirmesin. Esas alınan, son çizilendir (Windows ile aynı). Aynı balon
    /// (`PhoneSteady.match`: aynı çeviri, OCR'la biraz farklı okunsa da aynı mesaj) ilk okunuşunu korur: yazının bir harfi
    /// oynadı diye gönderi yenilenmez.
    nonisolated static func stableBlocks(_ items: [ScreenTranslation.Item], previous: [ScreenTranslation.Item]) -> [ScreenTranslation.Item] {
        items.map { item in
            guard let match = PhoneSteady.match(item, in: previous) else { return item }
            var stable = item
            stable.source = match.source
            // Balonun tarafı (gelen/giden/not) da kimliğiyle kalır: hiza ya da renk okuması bir piksel oynadı diye balon
            // panelde sola sağa atlamaz.
            // Yanıt seçeneği gönderilmiş mesaja dönüşünce yeni rol geçer (Windows ile aynı).
            if let kept = match.phone, let phone = stable.phone {
                if phone.role.isBubble, kept.role.isBubble, phone.role != .option, kept.role != .option {
                    stable.phone?.role = kept.role
                }
                let slack = PhoneSteady.positionShare * match.lineHeight
                if abs(phone.spot.top - kept.spot.top) <= slack,
                   abs(phone.spot.left - kept.spot.left) * ScreenPhoneCard.Handset.screenShape <= slack {
                    stable.phone?.spot = kept.spot
                }
            }
            let width = item.box.right - item.box.left, height = item.box.bottom - item.box.top
            let oldWidth = match.box.right - match.box.left, oldHeight = match.box.bottom - match.box.top
            if oldWidth > 0, abs(width - oldWidth) <= oldWidth * 0.05 { stable.box.right = min(1, item.box.left + oldWidth) }
            if oldHeight > 0, abs(height - oldHeight) <= oldHeight * 0.10 { stable.box.bottom = min(1, item.box.top + oldHeight) }
            if abs(item.lineHeight - match.lineHeight) <= match.lineHeight * 0.15 { stable.lineHeight = match.lineHeight }
            // Örnek alınamayan turda balonun son ölçülen rengi korunur: önceden yedek renge (turuncu) düşüyordu (X, 28 Kas,
            // beta.107).
            if let before = match.style, before != GamePhonePalette.neutral,
               item.style == nil || item.style == GamePhonePalette.neutral {
                stable.style = before
            } else if let style = item.style, let before = match.style, before != GamePhonePalette.neutral {
                // Ön ve arka renk ayrı ayrı: seçimin gerçek yazı/zemin rengi değişimi korunur.
                // Yazı rengi zeminin aynı yanında kaldıysa (ikisi de zeminden koyu ya da ikisi de açık) eskisi kalır: yazı
                // örneği balonun kenar pikselinden bir koyu, bir gri okunuyor, TV'de yazı rengi titriyordu. Seçimde yazı
                // zeminin öbür yanına geçer (siyahtan beyaza): o değişim izlenir.
                let ink = nearColor(style.foreground, before.foreground, 16)
                    || PhoneSteady.sameInk(style.foreground, before.foreground, on: style.background)
                var kept = PhoneTextStyle(background: nearColor(style.background, before.background, 16) ? before.background : style.background,
                                          foreground: ink ? before.foreground : style.foreground)
                // İki okunabilir paletin karışımı kontrastı düşürebilir: o durumda güncel çift kullanılır.
                if kept != before, kept != style, TextStyleSampler.contrast(kept.background, kept.foreground) < 4.5 { kept = style }
                stable.style = kept
            }
            return stable
        }
    }

    private func matches(_ page: Page, _ capture: Capture) -> Bool {
        if anchor != nil, let follow = followed(page, capture) {
            return capture.isPresent() && !page.pixels.changed(capture.frame, region: follow)
        }
        return capture.isPresent() && page.region.isClose(to: capture.region, tolerance: 0.01)
            && !page.pixels.changed(capture.frame, region: capture.region)
    }

    /// Okuma sürerken gelen son kareyi yeniden okur; telefon o karede yerindeyse okuma kabul edilir. Bu okuma sürerken bir
    /// kare daha gelmesi okumayı geçersiz kılmaz: GTA 6'nın telefonu elde durur, her karede birkaç piksel sallanır, yazı
    /// pikselleri (`GamePhonePage`) ardışık iki karede hiç aynı kalmıyordu (gerçek kayıtta 100 ms arayla %2, 300 ms arayla
    /// hiç). Önceden yeniden okuma da "doğrulanamadı" sayılıyor, mesajlar yalnız telefonun tam durduğu nadir anlarda
    /// çevriliyor, ilk çeviriden sonra yeni mesaj gelmiyordu (#1202, #1197, #1193, #1170). Sayfa gerçekten değiştiyse
    /// sonraki tur zaten yeniden okur (Windows ve Android ile aynı).
    /// `absent`: telefon bu karede bulunamadı ya da yerinde değil (`absent()`), okuma denenmedi.
    private func reread(_ capture: Capture) async -> (page: Page?, absent: Bool) {
        guard present(capture) else { return (nil, true) }
        guard !Task.isCancelled else { return (nil, false) }
        let signature = RegionCropper.signature(of: RegionCropper.crop(capture.frame, to: capture.region))
        guard let fresh = try? await read(capture, signature: signature), latest != nil, !Task.isCancelled else { return (nil, false) }
        page = fresh
        return (fresh, false)
    }

    /// Telefon bu karede bulunamadı ya da izlenen yerinde değil (`Capture.absence`): tur atlanır, gösterilen balonlar
    /// silinmez ve yer değiştirmez; okunan sayfa bırakılır ki telefon yerinde görülünce sonraki tur yeniden okusun.
    /// Telefonun kalkıp kalkmadığına izleyici karar verir (`GamePhoneTracker`; telefon gerçekten indirilince ~1 sn'de
    /// kapanır, oturum `close` ile balonları hemen siler). #1443 (beta.111 Mac günlüğü, karanlık sahne: ekran 180/255,
    /// çevresi 22/255): izleyici telefonu iziyle ve ekran ışığıyla açık tutarken oturumun kendi denetimi (oturum başındaki
    /// iz ve ışıkla) art arda `PhoneSteady.missTurns` turda ıskalıyor, balonlar siliniyor, telefon bulununca geri
    /// geliyordu ("telefon yazıları gidip geliyor"). Windows (`PhoneMissing` turu atlar) ve Android (oturumda ayrı
    /// denetim yok) zaten böyleydi.
    private func absent() {
        page = nil
    }

    /// Okuma doğrulanamadı (motor çalışırken gelen karenin okuması başarısız). Çeviriler hemen silinmez: tek karelik ıska çevirileri
    /// kaldırıp geri getiriyor, ekranda gidip geliyordu. Art arda `PhoneSteady.missTurns` turdan sonra silinir
    /// (telefon gerçekten kapanınca izleyici oturumu zaten kapatır).
    ///
    /// Ekran kalsa da okunan sayfa bırakılır: sonraki tur mutlaka yeniden okur. Eskiden sayfa kalıyordu; çeviri bu turda
    /// geldiyse ve telefon aynı görünüşe döndüyse sayfa "değişmedi" sayılıyor, hazır çeviri hiç gösterilmiyordu (GitHub
    /// #822, X: "çeviri ya hiç gelmiyor ya da geç geliyor"; Windows `Signature = null` ile zaten yeniden okuyordu).
    private func missed() {
        absences += 1
        if absences >= PhoneSteady.missTurns { clearMissing() } else { page = nil }
    }

    private func clearMissing() {
        absences = 0
        page = nil
        shownPage = nil
        shownList = nil
        kindVotes = 0
        emptyOnce = false
        empties = 0
        needsWork = false
        publish([])
    }

    private func remember(_ source: String, _ translation: String) -> String {
        memory.remember(source, translation)
    }

    /// Eksik okuma sayacı: kararı OCR yazımına değil sıradaki mesajlara bağlar; aynı eksik düzen art arda
    /// `PhoneSteady.degradedTurns` okumada gelirse bekletme biter (ekran eski sayfada takılı kalmaz).
    private func holdDegraded(_ read: Page) -> Bool {
        var same = false
        if let prior = degradedRead {
            let priorShape: [Int] = prior.bubbles.map { $0.group.paragraphs.count }
            let readShape: [Int] = read.bubbles.map { $0.group.paragraphs.count }
            let priorRoles: [ScreenPhoneCard.Role?] = prior.bubbles.map { $0.group.phone?.role }
            let readRoles: [ScreenPhoneCard.Role?] = read.bubbles.map { $0.group.phone?.role }
            let priorText: [String] = prior.bubbles.flatMap { $0.group.paragraphs }
            let readText: [String] = read.bubbles.flatMap { $0.group.paragraphs }
            same = priorShape == readShape && priorRoles == readRoles
                && zip(priorText, readText).allSatisfy { PhoneSteady.sameReading($0, $1) }
        }
        if !same {
            degradedRead = read
            degradedTurns = 0
        }
        degradedTurns += 1
        return degradedTurns < PhoneSteady.degradedTurns
    }

    /// Sohbet karşılaştırmasının bir satırı: grubun yazısı, düz ekrandaki yeri (yoksa karedeki kutusu), rolü ve aynı
    /// birimde satır yüksekliği; `xScale` yatay farkı dikey birime çevirir.
    struct ChatRow: Equatable, Sendable {
        var text: String
        var spot: TextBox
        var role: ScreenPhoneCard.Role?
        var lineHeight: Double
        var xScale: Double
    }

    private static func chatRows(_ page: Page) -> [ChatRow] {
        let height = max(1e-6, page.layoutRegion.bottom - page.layoutRegion.top)
        return page.bubbles.map { bubble in
            let group = bubble.group
            let text = group.paragraphs.map(IconText.plain).joined(separator: " ")
            if let phone = group.phone {
                return ChatRow(text: text, spot: phone.spot, role: phone.role, lineHeight: group.lineHeight / height,
                               xScale: ScreenPhoneCard.Handset.screenShape)
            }
            return ChatRow(text: text, spot: group.box, role: nil, lineHeight: group.lineHeight, xScale: 16.0 / 9)
        }
    }

    /// Gösterilen ve okunan sayfa kartlı, okuma aynı yazının başka bölünüşü (`PhoneSteady.resplitCards`).
    nonisolated static func resplitCards(_ current: [ChatRow], than previous: [ChatRow]) -> Bool {
        guard PhoneSteady.pageKind(previous.map(\.role)) == .cards, PhoneSteady.pageKind(current.map(\.role)) == .cards
        else { return false }
        return PhoneSteady.resplitCards(previous.map(\.text), current.map(\.text))
    }

    /// Aynı sohbetin eksik okuması: kalan gruplar aynı sırada ve yerinde, fakat biri düşmüş, kesilmiş ya da komşusuyla
    /// birleşmiş (X, 28 Kas, beta.107; Windows: `RegionWatcher.WorsePhoneChatRead`). Yeni mesaj veya kaydırma geçer.
    nonisolated static func worseChatRead(_ current: [ChatRow], than previous: [ChatRow]) -> Bool {
        // Sohbet listesinin satırları da (kişi + önizleme) aynı kuralla korunur: satır düşüyor, iki satır birleşiyordu.
        func isBubble(_ row: ChatRow) -> Bool {
            guard let role = row.role else { return true }
            return role.isBubble || role == .contact || role == .preview
        }
        func isChat(_ row: ChatRow) -> Bool { isBubble(row) || row.role == .header || row.role == .note || row.role == .heading }
        guard !current.isEmpty, previous.contains(where: isBubble), previous.allSatisfy(isChat), current.allSatisfy(isChat)
        else { return false }
        // Gösterilen balonun içinde kalan eksik parça: başı, sonu ya da ortası okunmamış; ortadaki satır düşünce balon iki
        // parçaya bölünür (X, 28 Kas, beta.107: uzun ilk mesaj her okumada başka satırdan başlıyordu, "in the Keys…").
        func fragment(_ row: ChatRow, _ index: Int) -> Bool {
            let prior = previous[index]
            guard isBubble(row), isBubble(prior) else { return false }
            let limit = PhoneSteady.positionShare * prior.lineHeight
            return row.spot.top >= prior.spot.top - limit && row.spot.bottom <= prior.spot.bottom + limit
                && row.spot.left < prior.spot.right && row.spot.right > prior.spot.left
                && PhoneSteady.truncatedReading(row.text, of: prior.text)
        }
        var next = 0, fragmentOf = -1
        var worse = current.count < previous.count
        for row in current {
            if fragmentOf >= 0, fragment(row, fragmentOf) { continue }
            fragmentOf = -1
            var matched = false
            while next < previous.count, !matched {
                let prior = previous[next]
                let limit = PhoneSteady.positionShare * prior.lineHeight
                let xLimit = limit / max(0.1, prior.xScale)
                let sameTop = abs(row.spot.top - prior.spot.top) <= limit
                let samePlace = abs(row.spot.left - prior.spot.left) <= xLimit || abs(row.spot.right - prior.spot.right) <= xLimit
                if sameTop, samePlace, PhoneSteady.sameReading(row.text, prior.text) {
                    matched = true
                } else if fragment(row, next) {
                    (matched, worse, fragmentOf) = (true, true, next)
                } else if isBubble(row), isBubble(prior), sameTop, next + 1 < previous.count, isBubble(previous[next + 1]),
                          PhoneSteady.mergedReading(row.text, prior.text, previous[next + 1].text) {
                    (matched, worse) = (true, true)
                    next += 1
                }
                next += 1
            }
            if !matched { return false }
        }
        return worse
    }

    /// Paketten, hafızadan ya da zaten Türkçe olduğu için hazır çeviriler. Kişinin adı (sohbet başlığı) çevrilmez: "Rose"
    /// "Gül" olmasın; panelin başlığında aslıyla görünür.
    private func availableTranslations(_ groups: [ScreenTranslation.Group], packLookup: ((String) -> PackMatch?)?,
                                       skipsTurkish: Bool) -> [String: String] {
        var result: [String: String] = [:]
        for group in groups {
            for text in group.paragraphs {
                if group.phone?.role.keepsText == true {
                    result[text] = text
                    continue
                }
                // Ekranda aynı yerde duran balonun daha bozuk okunuşu da yeniden çevrilmez (`PhoneSteady.shownTranslation`).
                // Listedeki kesik önizlemenin tam mesajı sohbette çevrildiyse o çevirinin başı + "..." (`knownPreview`).
                let known = packLookup?(IconText.plain(text))?.text ?? memory.translation(of: text)
                    ?? (group.paragraphs.count == 1
                        ? PhoneSteady.shownTranslation(of: IconText.plain(text), at: group.phone?.spot, in: rendered) : nil)
                    ?? (group.phone?.role == .preview ? GamePhoneText.knownPreview(IconText.plain(text), in: memory.known) : nil)
                result[text] = known ?? ((skipsTurkish && TurkishText.isSure(text)) ? text : nil)
            }
        }
        return result
    }

    /// Çevirisi hazır balonlar. Panelde çevirisi aslıyla aynı mesajlar ("ok", ad) da görünür (sohbet eksik kalmasın);
    /// balonların üstünde ise atılır, özgün yazı görünür kalır.
    private func items(_ page: Page, translations: [String: String]) -> [ScreenTranslation.Item] {
        let keepUnchanged = options.enabled
        return page.bubbles.compactMap { bubble in
            let group = bubble.group
            // Motorun aynı cümleyi art arda iki kez yazdığı çeviri tek kez gösterilir (`GamePhoneText.withoutRepeat`).
            let result = group.paragraphs.compactMap {
                GamePhoneText.keepIdentifiers($0, translation: translations[$0].map(GamePhoneText.withoutRepeat))
            }
            guard result.count == group.paragraphs.count,
                  var item = ScreenTranslation.item(group, group.paragraphs.map(IconText.protect), result,
                                                    keepUnchanged: keepUnchanged) else { return nil }
            item.style = bubble.style
            return item
        }
    }

    /// Çevirisi henüz gelmediği için gönderide olmayan balon sayısı (`PhoneCardLog.layout`'un kısmi gönderisi).
    private static func pending(_ page: Page, _ available: [String: String]) -> Int {
        page.bubbles.filter { $0.group.paragraphs.contains { available[$0] == nil } }.count
    }

    private func publish(_ fresh: [ScreenTranslation.Item], pending: Int = 0) {
        // Aynı mesaj bir kez (`PhoneSteady.withoutRepeats`); ekrandaki mesajın Türkçesi okuma okuma değişmez
        // (`PhoneSteady.keptTranslations`).
        var items = PhoneSteady.withoutRepeats(fresh)
        if !rendered.isEmpty { items = PhoneSteady.keptTranslations(items, previous: rendered) }
        let now = lastPass ?? 0
        if let region = latest?.region {
            let height = region.bottom - region.top
            // Telefon gerçekten yakınlaşıp uzaklaşınca balonların yerindeki görünüşü hemen yenilenir (Balonların Üstünde).
            // Yapışık çeviride balonlar başvuru koordinatındadır; yakınlaşmayı çapanın dönüşümü taşır.
            if sentAnchor == nil, abs(height - scale) > scale * 0.03 {
                scale = height
            } else if !rendered.isEmpty, scrolling {
                // Kaydırmada balonlar gerçekten yer değiştirdi: eski yerlerinde tutulmaz (`steadyPositions` atlanır);
                // aynı balonun boyu, satır yüksekliği ve rengi korunur (Windows ve Android ile aynı).
                items = Self.stableBlocks(items, previous: rendered)
            } else if !rendered.isEmpty {
                items = PhoneSteady.steadyPositions(Self.stableBlocks(items, previous: rendered), previous: rendered,
                                                    aspect: Double(frameSize.width) / Double(max(1, frameSize.height)))
            }
        }
        // Yanda Panel'in dayandığı telefon yeri ve yazı boyu ise el titremesiyle değişmez (`PhonePanelSteady`): yalnız
        // belirgin ve kalıcı yakınlaşma/kaymada yenilenir. Ekran silinince (telefon kayboldu) sonraki gönderi baştan ölçer.
        if fresh.isEmpty { steady.reset() }
        let placed = fresh.isEmpty ? nil : latest.map { steady.steadyPose($0.pose, now: now) }
        let options = self.options
        let sameOptions = sentOptions == options
        // Yazı boyu grup için bir kez ölçülür, kilitlidir (`PhonePanelSteady.steadyLine`). Balonların Üstünde'de de bütün
        // mesaj balonları bu tek boyda (`PhoneSteady.uniformLine`); yapışık çizimde boyu çapanın dönüşümü taşır.
        let line = fresh.isEmpty ? nil : steady.steadyLine(ScreenPhoneCard.measuredLine(items), now: now)
        if !options.enabled, anchor == nil { items = PhoneSteady.uniformLine(items, line: line) }
        guard rendered != items || (!sameOptions && !items.isEmpty) else { return }
        // Aynı yazı bir iki piksel oynadıysa (OCR kutusu, yüzey örneği) yeniden gönderilmez; gerçek hareket birikince gider.
        let dx = 2.0 / Double(frameSize.width), dy = 2.0 / Double(frameSize.height)
        if sameOptions, rendered.count == items.count, !items.isEmpty, zip(rendered, items).allSatisfy({ a, b in
            a.source == b.source && a.translation == b.translation && Self.near(a.box, b.box, dx, dy)
                && abs(a.lineHeight - b.lineHeight) <= dy && Self.sameSurface(a.style, b.style)
        }) { return }
        rendered = items
        sentOptions = options
        // Panel telefonun el titremesiyle kaymaz, yazı boyu değişmez (`PhonePanelSteady`); TV'de aynı görünen gönderi
        // yinelenmez.
        // Kişi adının ardından önizleme gelmeyen liste satırı ayrı kart olur: araya giren satır günlüğe (`PhoneCardLog`, #1654).
        if options.enabled, placed != nil {
            for split in cardLog.splits(ScreenPhoneCard.contactSplits(items), now: SubtitleStabilizer.uptimeMs()) {
                (onLog ?? { SubtitleLog.write($0) })(split)
            }
        }
        var shown = Self.arranged(items, pose: placed?.pose, frameSize: frameSize, options: options, line: line)
        // Liste kartlarının avatarı, rozeti ve seçim çerçevesi kareden (satır başına bir kez kesilip saklanır;
        // `PhoneListLook`). Yapışık çeviride kutular başvuru koordinatında olduğundan kesilmez.
        if sentAnchor == nil, let frame = latest?.frame { shown = memory.rows.apply(shown, frame: frame) }
        if sameOptions { shown = PhoneSteady.steadyCard(shown, previous: sentShown) }
        if sameOptions, PhoneSteady.samePicture(shown, sentShown) {
            // Çeviriler aynı ama özgün mesajlar değişti: yeni mesaj TV'ye gitmedi (yalnız bu durum günlüğe).
            let sources = shown.map(\.source)
            if sources != sentShown.map(\.source) {
                note("PhoneSteady", "samePicture: görüntü aynı sayıldı, gönderilmedi", sources.joined(separator: " "))
            }
            return
        }
        sentShown = shown
        // TV'ye giden düzen: roller, liste kartları, avatar gönderildi/atlandı (`PhoneCardLog`; özet değişince, en çok 5 sn'de bir).
        if let layout = cardLog.layout(shown, panel: options.enabled, now: SubtitleStabilizer.uptimeMs(), pending: pending) {
            (onLog ?? { SubtitleLog.write($0) })(layout)
        }
        let boxes = shown.map(\.box)
        let box = boxes.dropFirst().reduce(boxes.first) { $0?.union($1) }
        let heights = shown.map(\.lineHeight).sorted()
        server.sendRegion(id: "game-phone", text: shown.filter { !ScreenPhoneCard.isBackdrop($0) }.map(\.translation)
                            .joined(separator: "\n"), box: box,
                          lineHeight: heights.isEmpty ? nil : heights[heights.count / 2], icons: nil,
                          blocks: shown.isEmpty ? nil : shown, anchor: shown.isEmpty ? nil : sentAnchor)
    }

    /// Gönderilecek düzen: Yanda Panel'de telefonun mesajları yanındaki sohbet panelinde (`ScreenPhoneCard.layout`; ana
    /// ekran yazıları yerinde kalır), Balonların Üstünde'de her çeviri kendi balonunun yerinde (çevirisi aslıyla aynı
    /// olanlar atılır). Telefonun yeri bilinmiyorsa balonlar yerinde kalır.
    nonisolated static func arranged(_ items: [ScreenTranslation.Item], pose: GamePhoneGeometry.Pose?,
                                     frameSize: (width: Int, height: Int), options: PhonePanelOptions,
                                     line: Double? = nil) -> [ScreenTranslation.Item] {
        guard options.enabled, let pose, !items.isEmpty else { return items.filter { !$0.unchanged } }
        let handset = ScreenPhoneCard.Handset(pose: pose, aspect: Double(frameSize.width) / Double(max(1, frameSize.height)))
        // Hizalı panelde balonlar da panelin sabit telefon eksenini izler (Windows ile aynı).
        let anchored = items.map { item -> ScreenTranslation.Item in
            guard let placement = item.phone, placement.role.isBubble else { return item }
            var moved = item
            moved.box = handset.frameBox(placement.spot)
            return moved
        }
        return ScreenPhoneCard.layout(anchored, handset: handset, textScale: options.textScale, line: line).filter { !$0.unchanged }
    }

    private static func sameSurface(_ a: PhoneTextStyle?, _ b: PhoneTextStyle?) -> Bool {
        guard let a, let b else { return a == b }
        return nearColor(a.background, b.background) && nearColor(a.foreground, b.foreground)
    }

    private func followPage(_ page: Page) {
        let w = page.region.right - page.region.left, h = page.region.bottom - page.region.top
        let current: [(prefix: String, x: Double, y: Double)] = page.bubbles.compactMap { bubble in
            guard let first = bubble.group.paragraphs.first, GamePhoneText.isMessagePreview(first) else { return nil }
            return (TextMatch.normalize(first).split(separator: " ").prefix(3).joined(separator: " "),
                    (bubble.group.box.left - page.region.left) / w, (bubble.group.box.top - page.region.top) / h)
        }
        if !current.isEmpty {
            if !current.contains(where: { b in anchors.contains { a in
                a.prefix == b.prefix && abs(a.x - b.x) <= 0.10 && abs(a.y - b.y) <= 0.08
            } }) { nextBubble = 0 }
            anchors = current
        }
    }
}
