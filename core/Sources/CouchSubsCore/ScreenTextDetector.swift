// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation

/// Ekran yazılarını kendiliğinden bulur (görev, yardım kutusu, mesaj; oyundan bağımsız, sabit bölge yok). Kare 32x18
/// karoya bölünür, her karodan 24x24 nokta örneği alınır: koyu ya da yarı saydam zeminde açık renk yazı taşıyan ve en az
/// 300 ms durgun kalan karolar birleşip geçici ek alan olur (`ExtraArea.auto`). OCR, paket ve canlı çeviri, yerinde
/// gösterme ve boşalınca kaldırma `RegionWatcher`'dadır. Okunup yazı bulunmayan ya da gürültü çıkan alan (harita, para,
/// saat) `reject` ile bildirilir; karoları görüntü değişmedikçe yeniden önerilmez. Windows (ScreenTextDetector.cs) ve
/// Android (ScreenTextDetector.kt) aynı kuralları ve eşikleri uygular. İş parçacığı güvenlidir: örnek arka planda alınır.
public final class ScreenTextDetector: @unchecked Sendable {
    public static let columns = 32
    public static let rows = 18
    /// Karo başına bir kenardaki örnek sayısı (24x24 = 576 nokta; ince açık yazılı sol sütunlar 12x12'de kaçıyordu).
    public static let samples = 24
    /// İki örnek arasında en az bu kadar süre geçer (en çok 10 Hz).
    public static let sampleIntervalMs = 100
    /// Çözücü kareleri reddederken örnek aralığı bu kadar katlanır (#1803): bulucu kare iş parçacığını daha az yorar.
    public static let strainedPace = 3

    /// Seyrekleşme/normale dönüş günlük satırı.
    public static func paceLine(_ strained: Bool) -> String {
        strained
            ? "otomatik ekran yazısı seyrekleşti: çözücü kareleri reddediyor (örnek aralığı \(sampleIntervalMs * strainedPace) ms)"
            : "otomatik ekran yazısı normale döndü (örnek aralığı \(sampleIntervalMs) ms)"
    }
    /// Karo bu kadar süre durgun kalınca aday olur.
    public static let stableMs = 300
    /// Alanın hiçbir karosu bu kadar süre aday olmazsa alan çıkar.
    public static let expireMs = 700
    /// En çok bu kadar otomatik alan.
    public static let maxAreas = 4
    /// Menü durumunda en çok bu kadar otomatik alan (tekerlek menünün etiketleri, başlık, alt başlık).
    public static let menuMaxAreas = 12
    /// Menü durumu için en az bu kadar ayrı bileşen birlikte belirmeli.
    public static let menuComponents = 3
    /// Menünün bileşenleri en çok bu kadar arayla belirmiş olmalı.
    public static let menuTogetherMs = 300
    /// Bileşen dışındaki karoların en az bu kadarı düşük kenar enerjili (bulanık/karartılmış zemin) olmalı.
    public static let menuQuietShare = 0.6
    /// Karo içi parlaklık sapması bundan küçükse karo düşük kenar enerjilidir.
    public static let quietDeviation = 18.0
    public static let areaName = "Screen text"

    private static let bright = 160
    private static let dark = 100
    /// Maskenin değişmiş sayılması için en az bu kadar nokta farklı olmalı (576 noktada; 144 noktadaki 6'nın orantılısı).
    private static let maskChange = 24
    private static let maxShare = 0.35
    private static let keepOverlap = 0.30

    /// 144 bitlik karo maskesi (parlaklığı `bright` ve üstü olan noktalar).
    struct Mask: Equatable {
        var words = [UInt64](repeating: 0, count: (ScreenTextDetector.samples * ScreenTextDetector.samples + 63) / 64)
        func distance(_ other: Mask) -> Int {
            zip(words, other.words).reduce(0) { $0 + ($1.0 ^ $1.1).nonzeroBitCount }
        }
    }

    private struct Tile {
        var last = Mask()
        var hasLast = false
        var stableSince = 0
        var rejected = Mask()
        var isRejected = false
        /// Koyu nokta maskesi (`inkDark` ve altı): kâğıt zeminli karonun yazısı değişti mi (açık nokta maskesi boş kalır).
        var lastInk = Mask()
        var inkSince = 0
        var rejectedInk = Mask()
        /// Karo okununca tuş ipucu ya da görev/HUD yazısı çıktı (`markHud`): menü için sayılmaz.
        var isHud = false
        var quiet = false
        /// Karonun ortalama parlaklığı (harita düzeni: koyu panel ↔ açık harita).
        var mean = 0.0
        // Zemin (koyu) örneklerinin toplamları: panel zemini kanıtı için.
        var darkSum = 0, darkSquares = 0, darkCount = 0
    }

    /// Karo dikdörtgeni (sütun/satır, iki uç dahil).
    struct Cells: Equatable {
        var left: Int, top: Int, right: Int, bottom: Int
        var area: Int { (right - left + 1) * (bottom - top + 1) }
        func overlap(_ other: Cells) -> Double {
            let w = min(right, other.right) - max(left, other.left) + 1
            let h = min(bottom, other.bottom) - max(top, other.top) + 1
            return w <= 0 || h <= 0 ? 0 : Double(w * h) / Double(min(area, other.area))
        }
    }

    private final class Tracked {
        let id: String
        var cells: Cells
        var tiles: [Int]
        var seen: Int
        var menu = false
        init(id: String, cells: Cells, tiles: [Int], seen: Int) {
            self.id = id
            self.cells = cells
            self.tiles = tiles
            self.seen = seen
        }
    }

    private let lock = NSLock()
    private var tiles = [Tile](repeating: Tile(), count: columns * rows)
    private var tracked: [Tracked] = []
    private var lastSample: Int?
    /// Son örnekte okunan nokta sayısı (yalnız testler için): kare boyundan bağımsız olarak columns×rows×samples² kalmalı
    /// (tam çözünürlükte okumaya dönüş testte süreye bakmadan yakalanır).
    private(set) var lastPointsRead = 0
    private var pacing = 1

    /// Örnek aralığı çarpanı (1 = normal, `strainedPace` = çözücü zorlanıyor).
    public var pace: Int {
        get { lock.withLock { pacing } }
        set { lock.withLock { pacing = max(1, newValue) } }
    }
    private var counter = 0
    private var menu = false
    /// Menüye girildiği örnekteki bileşenlerin karoları: menü bunlar yerinde durdukça sürer (`isMenu`).
    private var menuAnchors = Set<Int>()
    /// Menüye girilen an ve süresi dolan menünün bittiği an (bundan önce belirmiş yazılar yeniden menü sayılmaz).
    private var menuEnteredAt = 0
    private var menuFloor: Int?
    /// Menü durumu bu örnekte `menuLifeMs` dolduğu için bitti: menüde bulunan bütün alanlar kalkar (#1198).
    private var menuExpired = false

    /// Tanı satırları (harita düzeni bulundu/bitti); uygulama altyazı günlüğüne yazar. Kilidin dışında çağrılır.
    public var onLog: ((String) -> Void)?
    private var notes: [String] = []
    private var areaLog = AutoAreaLog()
    /// Soluk görüntünün açılması (`DimTone`, #1385).
    private var tone = DimTone.full()
    /// Görüntü soluk, ekran yazısı aranırken parlaklık açılıyor (`DimTone`; tanı).
    public var dim: Bool { lock.withLock { tone.table != nil } }
    private var mapPanelSeen: String?
    /// Tanınmış harita düzeni; tek karelik ıskada düşmez (`MapHold`).
    private var mapHold = MapHold()

    /// Son örnekte kâğıt kartı bulundu (`paperCards`; testler).
    private(set) var paperCardSeen = false

    public init() {}

    /// Son örnekte harita düzeni (#1365) tanındı ya da tanınmış düzen sürüyor (`MapHold`).
    public var inMapLayout: Bool { lock.withLock { mapPanelSeen != nil } }

    /// Son örnekte ekranda menü vardı (bulanık zeminde birlikte beliren en az üç yazı).
    public var inMenu: Bool { lock.withLock { menu } }

    /// Menü durumu değişince altyazı günlüğüne yazılan satır (`MenuHeldSender` yazar; menüdeyken altyazı okunur ama
    /// bekletilir). Günlükte görünmeyince "altyazı hattı hiç satır üretmiyor" nedensiz kalıyordu. Android ve Windows
    /// (MenuPausedSender) aynı metni yazar.
    public static func menuLog(_ inMenu: Bool) -> String {
        inMenu ? "ekran menüsü açık: altyazı bekletiliyor" : "ekran menüsü kapandı: altyazı gösteriliyor"
    }

    /// Şu an önerilen otomatik alanlar.
    public var areas: [ExtraArea] { lock.withLock { current() } }

    /// İzlenen aday alan sayısı (bellek dökümü, CS-ESXRNP).
    public var trackedCount: Int { lock.withLock { tracked.count } }

    /// Örnek zamanı geldi mi (son örnekten en az `sampleIntervalMs` geçti).
    public func due(_ now: Int) -> Bool {
        lock.withLock { lastSample.map { now - $0 >= Self.sampleIntervalMs * pacing } ?? true }
    }

    /// Kareyi örnekler ve alanları günceller. `excluded`: altyazı alanı ve kullanıcının etkin ek alanları (merkezi
    /// bunların içinde kalan karo aday olmaz). `blocked`: menüde de dışlanan yerler (açık oyun telefonu, bkz.
    /// `outsidePhone`). Alan listesi değiştiyse true.
    @discardableResult
    public func sample(_ frame: CGImage, now: Int, excluded: [CropRegion], blocked: [CropRegion] = []) -> Bool {
        guard due(now) else { return false }
        // Nokta örnekleri: kare, her karoya 24x24 piksel düşecek boya (768x432) ara değerlemesiz küçültülür.
        guard let pixels = GamePhonePixels(frame, width: Self.columns * Self.samples, height: Self.rows * Self.samples)
        else { return false }
        defer {
            let pending: [String] = lock.withLock {
                // Önerilen alan sayısı (`AutoAreaLog`, #1654 tanısı): değişince, en çok 5 sn'de bir.
                if let line = areaLog.line(count: current().count, menu: menu, map: mapPanelSeen != nil, now: now) {
                    notes.append(line)
                }
                let list = notes
                notes = []
                return list
            }
            for line in pending { onLog?(line) }
        }
        // Soluk görüntü (#1385, `DimTone`): karenin parlaklık dağılımına bakılır; soluksa noktalar açılarak ölçülür.
        let (lumas, histogram) = Self.lumas(pixels)
        let (table, black): ([Int]?, Bool) = lock.withLock {
            lastPointsRead = lumas.count
            if let line = tone.observe(histogram, total: lumas.count) { notes.append(line) }
            return (tone.table, tone.hasBlack(histogram, total: lumas.count))
        }
        // Soluk yazı kuralı yalnız gerçek siyahı olan (ya da açılmış) karede (`DimTone.hasBlack`).
        let dimAllowed = black || table != nil
        let measured = Self.measure(lumas, width: pixels.width, table: table)
        return lock.withLock {
            if let last = lastSample, now - last < Self.sampleIntervalMs * pacing { return false }
            lastSample = now
            let before = current()
            var candidate = [Bool](repeating: false, count: tiles.count)
            var paper = [Bool](repeating: false, count: tiles.count)
            var dimOnly = [Bool](repeating: false, count: tiles.count)
            var surface = [Bool](repeating: false, count: tiles.count)
            var tone = [Double](repeating: 0, count: tiles.count)
            for row in 0..<Self.rows {
                for column in 0..<Self.columns {
                    let index = row * Self.columns + column
                    let m = measured[index]
                    let (mask, bright, dark) = (m.mask, m.bright, m.dark)
                    var tile = tiles[index]
                    tile.quiet = m.deviation < Self.quietDeviation
                    tile.mean = m.mean
                    (tile.darkSum, tile.darkSquares, tile.darkCount) = (m.darkSum, m.darkSquares, dark)
                    if !tile.hasLast || tile.last.distance(mask) > Self.maskChange { tile.stableSince = now; tile.isHud = false }
                    if !tile.hasLast || tile.lastInk.distance(m.inkMask) > Self.maskChange { tile.inkSince = now }
                    let paperLike = Self.paperText(m)
                    if tile.isRejected && (tile.rejected.distance(mask) > Self.maskChange
                        || (paperLike && tile.rejectedInk.distance(m.inkMask) > Self.maskChange)) { tile.isRejected = false }
                    tile.last = mask
                    tile.lastInk = m.inkMask
                    tile.hasLast = true
                    tiles[index] = tile
                    // Koyu/yarı saydam zeminde açık yazı (576 noktada: 24..288 parlak, en az 144 koyu).
                    // Menüde açık zeminde koyu yazı da (seçili menü satırı: açık degrade şerit, koyu "Map"; #1267). Seçili
                    // satır aday olmuyor, alan onu dışarıda bırakıyordu: "Map" seçim kayana dek çevrilmiyordu. Menü dışında
                    // açık sahne (gökyüzü, kar) yazı sanılmasın diye yalnız menüde.
                    // Menüde kontur yazı da (#1268): GTA 6 haritasının tuş listesi ("2D VIEW", "ADD MARKER") ve görev satırı
                    // doğrudan açık, desenli haritanın üstünde beyaz harf + koyu kontur; yarı saydam kartın haritaya binen
                    // yarısı da yalnız orta tonda. Karoda ne yeterince koyu zemin ne açık zemin var; tuş listesinden yalnız
                    // hazır alana düşen "RECENTER" çevriliyor, kartın yazısı kartın ortasında kesiliyordu (kesik okuma).
                    // Siyah düz panelde soluk, ince yazı da (#1774, Lies of P: gri serif yazının noktaları 110-200, çoğu
                    // `bright`ın altında; silah özellikleri, eşya açıklaması ve tuş çubuğu hiç aday olmuyordu). Menüde orta
                    // tonlu düz kâğıt zeminde koyu yazı da (`paperText`, aşağıda: eğitim kartı "Use Belt").
                    let lightOnDark = (24...288).contains(bright) && dark >= 144
                    let dim = dimAllowed && Self.dimText(m)
                    let textLike = lightOnDark
                        || dim
                        || (menu && (24...288).contains(dark) && bright >= 144)
                        || (menu && Self.outlined(bright: bright, dark: dark))
                    let allowed = now - tile.stableSince >= Self.stableMs && !tile.isRejected
                        // Menü durumunda altyazı alanı dışlanmaz (menü satırları orada da olabilir).
                        && (menu || !Self.excluded(column, row, excluded))
                        && !Self.excluded(column, row, blocked)
                    candidate[index] = textLike && allowed
                    dimOnly[index] = !lightOnDark && dim
                    paper[index] = !textLike && paperLike && allowed && now - tile.inkSince >= Self.stableMs
                    surface[index] = Self.paperSurface(m)
                    tone[index] = m.mean
                }
            }
            var all = Self.components(candidate)
            // Kâğıt zeminli kart (#1774, Lies of P eğitim kartı: kâğıt ~125, koyu serif yazı ~40, arka plan kararır): yazısı
            // ne açık ne koyu zemin şartını karşılar. Kart (`paperCards`) tek başına menü kanıtıdır; menüde kâğıt
            // karoları aday olur. Menü dışında kâğıt yazı aday olmaz (gökyüzü, duvar ilanı). Kart yalnız gerçek siyahı olan
            // karede aranır (kararmış arka plan; sıkışık aralıklı yayında gökyüzü kart sanılabiliyordu).
            let cards = dimAllowed ? Self.paperCards(surface: surface, text: paper, tone: tone) : []
            paperCardSeen = !cards.isEmpty
            // Soluk yazı karoları (`dimText`) menü kanıtı sayılmaz: menü kararı eskisi gibi yalnız açık yazı karolarından
            // (karanlık oyun sahnesinin HUD'u, görev yazısı menü sanılıp altyazı bekletilmesin); menüde ve menü dışında
            // alan olurlar.
            let classic = zip(candidate, dimOnly).map { $0 && !$1 }
            let inMenu = isMenu(Self.components(classic) + cards, candidate: classic, now: now, card: !cards.isEmpty)
            if inMenu, paper.contains(true) {
                candidate = zip(candidate, paper).map { $0 || $1 }
                all = Self.components(candidate)
            }
            // Menü dışında tek karoluk bileşen (kısa etiket, simge) alan olmaz.
            // Menü dışında yalnız arayüz kanıtı olan bileşen alan olur: düz panel zemini ve yerinde sabitlik. Oyun dünyasındaki
            // yazı (poster, plaka, tabela) dokulu zeminde ya da kamerayla kayarak durur, çevrilmez (Windows ile aynı).
            let components = inMenu ? Self.menuColumns(all) : all.filter { $0.tiles.count >= 2 && isInterface($0.cells, $0.tiles, now: now) }
            let ranked = components.enumerated()
                .sorted { ($0.element.tiles.count, -$0.offset) > ($1.element.tiles.count, -$1.offset) }
                .map(\.element).prefix(inMenu ? Self.menuMaxAreas : Self.maxAreas)
            update(Array(ranked), candidate: candidate, now: now, inMenu: inMenu)
            return before != current()
        }
    }

    /// Alan okundu ama yazı bulunmadı ya da gürültüydü: karoları bu görüntüde reddedilir (görüntü belirgin değişene dek
    /// yeniden önerilmez) ve alan çıkar.
    public func reject(_ id: String) {
        lock.withLock {
            guard let index = tracked.firstIndex(where: { $0.id == id }) else { return }
            for tile in tracked[index].tiles {
                tiles[tile].rejected = tiles[tile].last
                tiles[tile].rejectedInk = tiles[tile].lastInk
                tiles[tile].isRejected = true
            }
            tracked.remove(at: index)
        }
    }

    /// Alan okundu ve yazısı tuş ipucu ya da görev/HUD yazısı (`RegionWatcher.onAutoHud`): karoları menü için gereken
    /// `menuComponents` bileşene sayılmaz (görüntü değişene dek). GTA 6 balık tutma sahnesinde (#1240) ipucu ve görev yazısı
    /// birlikte belirip menü sanılıyordu; alan çevrilmeye devam eder (Windows ve Android ile aynı).
    public func markHud(_ id: String) {
        lock.withLock {
            guard let area = tracked.first(where: { $0.id == id }) else { return }
            for tile in area.tiles { tiles[tile].isHud = true }
        }
    }

    /// Konuşma satırı okunduktan sonra bu kadar süre menü durumu açılmaz.
    public static let dialogueMs = 1500
    private var dialogueAt: Int?

    /// Altyazı alanında konuşma satırı (konuşan adıyla) okundu: ekranda menü yoktur. Menü durumu hemen biter (menü alanları
    /// kalkar) ve `dialogueMs` boyunca yeniden açılmaz (#1240). Gerçek menüde (duraklatma, ayarlar, harita) altyazı alanında
    /// konuşma satırı olmaz.
    public func noteDialogue(now: Int) {
        lock.withLock {
            // Menünün geçmiş listesi az önce okundu: konuşan adlı satır listenin satırıdır (kaydırılırken tek satır okunabilir).
            if let listed = listAt, now - listed <= Self.listMs { return }
            dialogueAt = now
            mapHold = MapHold()
            guard menu else { return }
            menu = false
            menuFloor = now
            menuAnchors = []
            tracked.removeAll { $0.menu }
        }
    }

    /// Menü listesi okunduktan sonra bu kadar süre konuşan adlı satır menüyü bitirmez, menü de süresi dolmuş sayılmaz.
    public static let listMs = 1500
    private var listAt: Int?

    /// Altyazı alanında menünün geçmiş listesi okundu (`Reading.isHistoryList`, Sinan Bey beta.100 3380-3383): ekranda menü
    /// vardır. Menü durumu liste durdukça sürer (`menuLifeMs` dolmaz; listeye bakarken menü bitip satırlar dünya yazısı
    /// sayılıyor, kimi satır çevrilmiyordu) ve `listMs` boyunca konuşan adlı satır (`noteDialogue`) menüyü bitirmez.
    public func noteList(now: Int) {
        lock.withLock { listAt = now }
    }

    /// Çeviri durdu ya da oturum sıfırlandı: alanlar ve karo durumu silinir.
    public func reset() {
        lock.withLock {
            listAt = nil
            tiles = [Tile](repeating: Tile(), count: tiles.count)
            tracked.removeAll()
            lastSample = nil
            menu = false
            menuAnchors = []
            menuFloor = nil
            menuExpired = false
            dialogueAt = nil
            mapPanelSeen = nil
            mapHold = MapHold()
            notes = []
            areaLog = AutoAreaLog()
            tone.reset()
        }
    }

    /// Örnek noktalarının parlaklığı (RGB'den, tam aralık) ve histogramı.
    static func lumas(_ pixels: GamePhonePixels) -> ([UInt8], [Int]) {
        let count = pixels.width * pixels.height
        var lumas = [UInt8](repeating: 0, count: count)
        var histogram = [Int](repeating: 0, count: 256)
        pixels.bytes.withUnsafeBufferPointer { bytes in
            for i in 0..<count {
                let p = i * 4
                let luma = min(255, (299 * Int(bytes[p]) + 587 * Int(bytes[p + 1]) + 114 * Int(bytes[p + 2])) / 1000)
                lumas[i] = UInt8(luma)
                histogram[luma] += 1
            }
        }
        return (lumas, histogram)
    }

    /// Bir karonun ölçümü (`measure`).
    struct Measure {
        var mask = Mask()
        var inkMask = Mask()
        var bright = 0, dark = 0
        var deviation = 0.0
        var darkSum = 0, darkSquares = 0
        var mean = 0.0
        /// `dimLight` ve üstü noktalar (soluk ince yazı, #1774).
        var lit = 0
        /// `paperLow`..`paperHigh` arası noktalar ve parlaklık sapmaları (orta tonlu düz kâğıt zemin, #1774).
        var paper = 0
        var paperDeviation = 0.0
        /// `inkDark` ve altı noktalar (kâğıt üstündeki koyu yazı).
        var ink = 0
    }

    private static func measure(_ lumas: [UInt8], width: Int, table: [Int]?) -> [Measure] {
        var result = [Measure](repeating: Measure(), count: columns * rows)
        lumas.withUnsafeBufferPointer { points in
            for row in 0..<rows {
                for column in 0..<columns {
                    var m = Measure()
                    var bit = 0, sum = 0, squares = 0, paperSum = 0, paperSquares = 0
                    for sy in 0..<samples {
                        let line = (row * samples + sy) * width
                        for sx in 0..<samples {
                            let raw = Int(points[line + column * samples + sx])
                            let luma = table?[raw] ?? raw
                            sum += luma
                            squares += luma * luma
                            if luma >= Self.bright {
                                m.bright += 1
                                m.mask.words[bit / 64] |= 1 << UInt64(bit % 64)
                            } else if luma <= Self.dark {
                                m.dark += 1
                                m.darkSum += luma
                                m.darkSquares += luma * luma
                            }
                            if luma >= Self.dimLight { m.lit += 1 }
                            if luma <= Self.inkDark {
                                m.ink += 1
                                m.inkMask.words[bit / 64] |= 1 << UInt64(bit % 64)
                            }
                            if luma >= Self.paperLow && luma <= Self.paperHigh {
                                m.paper += 1
                                paperSum += luma
                                paperSquares += luma * luma
                            }
                            bit += 1
                        }
                    }
                    let count = Double(samples * samples)
                    m.mean = Double(sum) / count
                    m.deviation = max(0, Double(squares) / count - m.mean * m.mean).squareRoot()
                    if m.paper > 0 {
                        let paperMean = Double(paperSum) / Double(m.paper)
                        m.paperDeviation = max(0, Double(paperSquares) / Double(m.paper) - paperMean * paperMean).squareRoot()
                    }
                    result[row * columns + column] = m
                }
            }
        }
        return result
    }

    /// Soluk ince yazı (#1774): `dimLight` ve üstü en az `dimMin` nokta, noktaların en az dörtte üçü koyu ve koyu
    /// noktaların ortalaması en çok `dimGround` (siyah düz panel). Lies of P'nin gri serif yazısı (silah özellikleri,
    /// eşya açıklaması, tuş çubuğu) 1080p'de 14 px boyunda, noktaları 110-200: 160 eşiğiyle karoda 5-20 nokta kalıyor,
    /// aday olmuyordu.
    static let dimLight = 110
    static let dimMin = 8
    static let dimDark = 432
    static let dimGround = 45
    static func dimText(_ m: Measure) -> Bool {
        (dimMin...288).contains(m.lit) && m.dark >= dimDark && m.darkSum <= dimGround * m.dark
    }

    /// Kâğıt zeminde koyu yazı (#1774, yalnız menüde; kart menüyü açabilir, bkz. `paperCards`): noktaların en az yarısı
    /// orta tonlu (`paperLow`..`paperHigh`) ve düz (sapma en çok `paperFlat`), `inkDark` ve altı `inkMin`..288 nokta. Lies
    /// of P eğitim kartı (kâğıt ~125, yazı ~40): ne açık zemin (`bright`) ne koyu zemin (`dark`) şartını karşılıyordu.
    static let paperLow = 100
    static let paperHigh = 200
    static let paperFlat = 12.0
    static let inkDark = 70
    static let inkMin = 12
    /// Kâğıt kartında en az bu kadar yazılı kâğıt karosu.
    static let paperCardTiles = 8
    /// Kartın en küçük boyu (karo) ve kâğıt karolarının kart dikdörtgenindeki en az payı (resim yeri boş kalabilir).
    static let paperCardColumns = 6
    static let paperCardRows = 4
    static let paperCardFill = 0.5
    /// Kartın çevresindeki karoların en az `paperCardRing`'i kâğıttan en az `paperCardContrast` koyu (kararmış arka plan).
    static let paperCardRing = 0.7
    static let paperCardContrast = 30.0

    /// Düz kâğıt zemin karosu (yazılı ya da yazısız).
    static func paperSurface(_ m: Measure) -> Bool { m.paper >= 288 && m.paperDeviation <= paperFlat }

    /// Kâğıt kartları (#1774): düz kâğıt karolarının bileşeni ekranın kenarına değmez, en az `paperCardColumns` x
    /// `paperCardRows` karo, dikdörtgeninin en az `paperCardFill`'i kâğıt, içinde en az `paperCardTiles` yazılı kâğıt karosu
    /// var ve çevresi kâğıttan belirgin koyu. Gökyüzü ve duvar ilanı bu şartları karşılamaz (kenara değer ya da çevresi
    /// açık). Dönen bileşenin karoları kartın yazılı karolarıdır. `tone`: karonun ortalama parlaklığı.
    static func paperCards(surface: [Bool], text: [Bool], tone: [Double]) -> [(cells: Cells, tiles: [Int])] {
        components(surface).compactMap { component in
            let c = component.cells
            guard c.left >= 1, c.top >= 1, c.right <= columns - 2, c.bottom <= rows - 2,
                  c.right - c.left + 1 >= paperCardColumns, c.bottom - c.top + 1 >= paperCardRows,
                  Double(component.tiles.count) >= paperCardFill * Double(c.area) else { return nil }
            var written: [Int] = []
            for row in c.top...c.bottom {
                for column in c.left...c.right where text[row * columns + column] { written.append(row * columns + column) }
            }
            guard written.count >= paperCardTiles else { return nil }
            let paper = component.tiles.map { tone[$0] }.reduce(0, +) / Double(component.tiles.count)
            var ring = 0, darker = 0
            for row in (c.top - 1)...(c.bottom + 1) {
                for column in (c.left - 1)...(c.right + 1) where row == c.top - 1 || row == c.bottom + 1
                    || column == c.left - 1 || column == c.right + 1 {
                    ring += 1
                    if tone[row * columns + column] <= paper - paperCardContrast { darker += 1 }
                }
            }
            guard Double(darker) >= paperCardRing * Double(ring) else { return nil }
            return (c, written)
        }
    }
    static func paperText(_ m: Measure) -> Bool {
        m.paper >= 288 && m.paperDeviation <= paperFlat && (inkMin...288).contains(m.ink)
    }

    /// Kontur yazı karosu (576 noktada): açık harf noktaları ve koyu kontur noktaları ikisi de `outlineMin`..288; geri
    /// kalanı orta ton (açık harita, yarı saydam kartın haritaya binen yanı). Yalnız menüde (açık sahne yazı sanılmasın).
    static let outlineMin = 24
    static func outlined(bright: Int, dark: Int) -> Bool {
        (outlineMin...288).contains(bright) && (outlineMin...288).contains(dark)
    }

    /// Açık telefonun çevresinde bırakılan pay (karenin oranı).
    public static let phoneMargin = 0.02

    /// Oyun telefonu görünürken ekran yazısı telefonun dışında aranır: telefona değen alan (pay dahil) atılır, telefonun
    /// dışındakiler (tuş çubuğu "SCROLL / SEND / EXIT", "DRINK / PUT DOWN") kalır. Kullanıcı bildirimi (X, beta.104, üç
    /// kullanıcı): telefon açıkken tuş ipuçları hiç çevrilmiyordu; telefon tanınmadığında çevriliyordu. Eskiden telefon
    /// görünür görünmez dedektör bütünüyle kapanıyordu (#1332: telefonun yazısı ekran yazısı kutusuna gitmesin); o kural
    /// telefonun kendisi için korunur. Windows (ScreenTextDetector.OutsidePhone) ve Android (ScreenTextDetector.outsidePhone)
    /// aynı kuralı uygular.
    public static func outsidePhone(_ areas: [ExtraArea], phone: CropRegion?) -> [ExtraArea] {
        guard let phone else { return areas }
        let padded = paddedPhone(phone)
        return areas.filter {
            $0.region.right <= padded.left || $0.region.left >= padded.right
                || $0.region.bottom <= padded.top || $0.region.top >= padded.bottom
        }
    }

    /// Telefonun payla genişletilmiş yeri (dedektöre `blocked` olarak da verilir).
    public static func paddedPhone(_ phone: CropRegion) -> CropRegion {
        CropRegion(top: max(0, phone.top - phoneMargin), bottom: min(1, phone.bottom + phoneMargin),
                   left: max(0, phone.left - phoneMargin), right: min(1, phone.right + phoneMargin))
    }

    private static func excluded(_ column: Int, _ row: Int, _ regions: [CropRegion]) -> Bool {
        let x = (Double(column) + 0.5) / Double(columns)
        let y = (Double(row) + 0.5) / Double(rows)
        return regions.contains { x >= $0.left && x <= $0.right && y >= $0.top && y <= $0.bottom }
    }

    /// Aday karoların bileşenleri: 4-komşuluk ve aynı satırda en çok bir boş karo aralık.
    static func components(_ candidate: [Bool]) -> [(cells: Cells, tiles: [Int])] {
        var parent = Array(candidate.indices)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        func join(_ i: Int, _ j: Int) { parent[find(i)] = find(j) }
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                guard candidate[index] else { continue }
                if column + 1 < columns && candidate[index + 1] { join(index, index + 1) }
                else if column + 2 < columns && candidate[index + 2] { join(index, index + 2) }
                if row + 1 < rows && candidate[index + columns] { join(index, index + columns) }
            }
        }
        var groups: [Int: [Int]] = [:]
        var order: [Int] = []
        for i in candidate.indices where candidate[i] {
            let root = find(i)
            if groups[root] == nil { order.append(root) }
            groups[root, default: []].append(i)
        }
        var result: [(cells: Cells, tiles: [Int])] = []
        for root in order {
            let list = groups[root]!
            let cells = Cells(left: list.map { $0 % columns }.min()!, top: list.map { $0 / columns }.min()!,
                              right: list.map { $0 % columns }.max()!, bottom: list.map { $0 / columns }.max()!)
            // Ekranın büyük bölümünü kaplayan bileşen yazı kutusu değil, sahne dokusudur.
            if Double(cells.area) > maxShare * Double(columns * rows) { continue }
            result.append((cells, list))
        }
        return merged(result)
    }

    /// Bölgeleri kesişen bileşenler birleşir: aynı yazı iki alanda yarım yarım okunmasın (gerçek karede tuş çubuğu iki
    /// alana bölünüp ikisi de kesik okunuyor, kutular sırayla gidip geliyordu). Bölge yatayda bir, dikeyde yarım karo
    /// genişlediği için yatayda iki, dikeyde bir boş karoya kadar aralıklı bileşenler kesişir. Birleşen sahne dokusu
    /// kadar büyürse birleşmez.
    /// Aynı karo satırındaki bileşenler arasında en çok bu kadar sütun (iki uç arası) olunca birleşir; ikisi de en az iki
    /// karo genişse (sekme öbekleri) `wideRowReach`. Tek karoluk etiketler (tekerlek menü) arası dar kalır.
    static let rowReach = 3
    static let wideRowReach = 4

    static func merged(_ components: [(cells: Cells, tiles: [Int])]) -> [(cells: Cells, tiles: [Int])] {
        var result = components
        var changed = true
        while changed {
            changed = false
            outer: for i in result.indices {
                for j in result.indices where j > i {
                    let a = result[i].cells, b = result[j].cells
                    // Aynı satırdaki bileşenler (menü şeridinin sekmeleri) iki (sekme öbekleri arasında üç) boş karoya kadar birleşir: seçili sekme renkli
                    // olduğu için aday olmuyor, iki yanındaki alanlar onu ortadan kesiyordu ("MAP" → "M", #859).
                    let sameRow = a.top <= b.bottom && b.top <= a.bottom
                    let wide = a.right - a.left >= 1 && b.right - b.left >= 1
                    let reach = sameRow ? (wide ? Self.wideRowReach : Self.rowReach) : 2
                    guard a.left <= b.right + reach, b.left <= a.right + reach, a.top <= b.bottom + 1, b.top <= a.bottom + 1
                    else { continue }
                    let union = Cells(left: min(a.left, b.left), top: min(a.top, b.top),
                                      right: max(a.right, b.right), bottom: max(a.bottom, b.bottom))
                    guard Double(union.area) <= maxShare * Double(columns * rows) else { continue }
                    result[i] = (union, result[i].tiles + result[j].tiles)
                    result.remove(at: j)
                    changed = true
                    break outer
                }
            }
        }
        return result
    }

    /// Menüde aynı sütunda (sol kenarları en çok `columnSlack` karo farklı; iki tek satırlık bileşende aynı karo) alt alta duran bileşenler arada bir boş karo
    /// satırı olsa da birleşir: dikey menünün satırları tek alanda okunur, Türkçeleri tek grupta aynı yana yazılır. Satır
    /// aralığı karo boyuna denk gelince bir satır ("Settings") ayrı alana düşüp kendi başına yerleşiyordu (#1339).
    static let columnSlack = 1

    static func menuColumns(_ components: [(cells: Cells, tiles: [Int])]) -> [(cells: Cells, tiles: [Int])] {
        var result = components
        var changed = true
        while changed {
            changed = false
            outer: for i in result.indices {
                for j in result.indices where j > i {
                    let a = result[i].cells, b = result[j].cells
                    // Tek satırlık iki bileşende (ortalı başlık ve alt başlığı) sol kenar aynı karoda olmalı.
                    let slack = a.bottom > a.top || b.bottom > b.top ? columnSlack : 0
                    guard abs(a.left - b.left) <= slack, a.top <= b.bottom + 2, b.top <= a.bottom + 2 else { continue }
                    let union = Cells(left: min(a.left, b.left), top: min(a.top, b.top),
                                      right: max(a.right, b.right), bottom: max(a.bottom, b.bottom))
                    guard Double(union.area) <= maxShare * Double(columns * rows) else { continue }
                    result[i] = (union, result[i].tiles + result[j].tiles)
                    result.remove(at: j)
                    changed = true
                    break outer
                }
            }
        }
        return result
    }

    /// Menü durumu: en az üç ayrı bileşen var ve bileşenlerin dışındaki karoların çoğu düşük kenar enerjili (bulanık ya
    /// da karartılmış zemin). Menüye ilk girişte bileşenlerin en çok 300 ms arayla birlikte belirmiş olması da gerekir;
    /// menüde gezinirken (seçim çerçevesi değişince) durum, menüye girildiğindeki bileşenlerden biri (karolarının en az
    /// `keepOverlap` kadarı) yerinde durdukça korunur (Android ile aynı: menünün kendi yazılarından biri görünmeli).
    ///
    /// Eskiden menü girişten sonra yalnız "en az üç bileşen ve sakin zemin" ile sürüyordu. GTA 6 "Chapter 1: Gone Fishing"
    /// (gece, karanlık kamp) duraklatma menüsü kapandıktan sonra sahnenin görev yazısı, PS5 bildirimi ve HUD üç bileşen,
    /// karanlık zemin de sakin sayıldı; menü durumu hiç bitmedi. Menüdeyken altyazı okunmadığı için bütün oturumda tek
    /// altyazı çevrilmedi (Mac 04:01–04:05 ve iPhone 1.0.6 04:10–04:14 günlükleri: "ilk yazı" yok, diyalog satırı
    /// altyazı alanı dışlanmadığı için yalnız ekran yazısı olarak okundu).
    /// Arayüz kanıtı: zemin örneklerinin parlaklık sapması en çok bu kadar (düz ya da yarı saydam düz panel).
    public static let groundDeviation = 22.0
    /// Zemin karolarının en az bu kadarı aynı tonda (±`groundTone`).
    public static let groundShare = 0.7
    public static let groundTone = 20.0
    /// Arayüz kanıtı: bileşen en az bu kadar yerinde sabit kalmış olmalı.
    public static let uiStableMs = 600

    /// Bileşen bir arayüz kutusu mu: kutusundaki zemin (koyu) örneklerinin parlaklık sapması en çok `groundDeviation` ve
    /// zemin karolarının en az %70'i aynı tonda (düz ya da yarı saydam düz panel); karoları en az `uiStableMs` yerinde sabit.
    private func isInterface(_ cells: Cells, _ component: [Int], now: Int) -> Bool {
        if component.contains(where: { now - tiles[$0].stableSince < Self.uiStableMs }) { return false }
        var sum = 0, squares = 0, count = 0
        var means: [Double] = []
        let points = Self.samples * Self.samples
        for row in cells.top...cells.bottom {
            for column in cells.left...cells.right {
                let tile = tiles[row * Self.columns + column]
                guard tile.darkCount > 0 else { continue }
                sum += tile.darkSum
                squares += tile.darkSquares
                count += tile.darkCount
                if tile.darkCount >= points / 10 { means.append(Double(tile.darkSum) / Double(tile.darkCount)) }
            }
        }
        guard count > 0, !means.isEmpty else { return false }
        let mean = Double(sum) / Double(count)
        let deviation = max(0, Double(squares) / Double(count) - mean * mean).squareRoot()
        guard deviation <= Self.groundDeviation else { return false }
        let median = means.sorted()[means.count / 2]
        return Double(means.filter { abs($0 - median) <= Self.groundTone }.count) >= Self.groundShare * Double(means.count)
    }

    private func isMenu(_ all: [(cells: Cells, tiles: [Int])], candidate: [Bool], now: Int, card: Bool = false) -> Bool {
        // Konuşma satırı az önce okundu: menü yok (#1240).
        if let spoken = dialogueAt, now - spoken <= Self.dialogueMs {
            mapHold = MapHold()
            notePanel(nil, quietShare: 0)
            return false
        }
        // Tuş ipucu ve görev/HUD yazısı (`markHud`) menü bileşeni sayılmaz; zeminin sakinliğinde yazı karosu olarak kalır.
        let components = all.filter { !$0.tiles.allSatisfy { tiles[$0].isHud } }
        let inside = Set(all.flatMap(\.tiles))
        let outside = tiles.indices.filter { !inside.contains($0) }
        let quietShare = outside.isEmpty ? 0 : Double(outside.filter { tiles[$0].quiet }.count) / Double(outside.count)
        // Harita düzeni (#1365): keskin harita sakin zemin ve üç bileşen şartını karşılamıyor; düzen tanınınca eşikler
        // gevşer. Düzen yoksa eşikler eskisi gibi.
        let text: (Int) -> Bool = { candidate[$0] || inside.contains($0) }
        let found = components.count >= Self.mapComponents && quietShare >= Self.mapQuietShare
            ? mapPanel(text: text, now: now) : nil
        // Tanınmış düzen (beta.105, #1365): seçim değişince oyun haritayı kaydırıp karartıyor, harita karoları yerinde
        // durmadığı için tanıma 0,15-5 sn'de bir düşüyordu; düşünce liste menü dışı alanlara bölünüp hazır alanlar aynı
        // ekranı yeniden okuyordu (haritada yüzen ikiz kutular). Panel yerinde durdukça düzen sürer (`MapHold`).
        let held = mapHold.panel.map { Self.panelHolds($0, text: text) { self.tiles[$0].mean } } ?? false
        let changed = Double(tiles.filter { $0.stableSince == now }.count) >= Self.mapSceneChange * Double(tiles.count)
        let panel = mapHold.next(found: found, holds: held, sceneChanged: changed)
        notePanel(panel, quietShare: quietShare)
        // Harita düzeni yerinde: menü sürer (`menuLifeMs` dolmaz, bileşen ve sakin zemin şartı aranmaz); oyuncu haritaya
        // hareketsiz baksa da, harita kayıp kararsa da liste, görev kartı ve tuş çubuğu menü alanı kalır (#1365).
        if panel != nil {
            if !menu { menuEnteredAt = now }
            if !components.isEmpty { menuAnchors = Set(components.flatMap(\.tiles)) }
            return true
        }
        guard components.count >= Self.menuComponents || card, quietShare >= Self.menuQuietShare else { return false }
        // Kâğıt kartı yerinde (#1774 g1035, Lies of P "Use Belt"): oyuncu kartı okurken hiçbir şey değişmiyor, menü
        // `menuLifeMs` (5 sn) dolunca bitiyor, kâğıt karoları aday olmaktan çıkıp kartın yazısı çevrilmiyordu (yalnız
        // resmi alan kalıyordu, "yazı okunmadı"). Kart göründükçe menü sürer (harita düzeni gibi). Windows ve Android aynı.
        if menu, card { return true }
        if menu, components.contains(where: { component in
            Double(component.tiles.filter(menuAnchors.contains).count) >= Self.keepOverlap * Double(component.tiles.count)
        }) {
            // Menüde bir şey değişmeden (gezinme, seçim) `menuLifeMs` geçti: menü sayılmaz, altyazı yeniden okunur. Aynı
            // yazılar yeniden menü sayılmaz; menü ancak sonradan beliren yazılarla yeniden açılır (`menuFloor`).
            var activity = menuAnchors.map { tiles[$0].stableSince }.max() ?? menuEnteredAt
            // Menünün geçmiş listesi altyazı alanında okunuyor (`noteList`): menü yerinde, süresi dolmaz.
            if let listed = listAt, now - listed <= Self.listMs { activity = max(activity, listed) }
            if now - max(activity, menuEnteredAt) <= Self.menuLifeMs { return true }
            menuFloor = now
            menuExpired = true
            return false
        }
        let appeared = components.map { $0.tiles.map { tiles[$0].stableSince }.max()! }
        guard appeared.max()! - appeared.min()! <= Self.menuTogetherMs,
              menuFloor.map({ floor in appeared.allSatisfy { $0 > floor } }) ?? true else { return false }
        if !menu { menuEnteredAt = now }
        menuAnchors = Set(components.flatMap(\.tiles))
        return true
    }

    /// Harita düzeni (#1365, GTA 6 Harita › STORY): ekranın bir yanında tam boy koyu panel (görev listesi), yanında geniş,
    /// açık ve keskin harita. Harita ayrıntılı olduğu için bileşen dışı karoların yalnız ~%55'i sakin (`menuQuietShare`
    /// %60'ın altında); tuş çubuğu menü dışında aday olmadığından çoğu karede yalnız iki bileşen (liste, görev kartı) var.
    /// Ekran menü sayılmıyor, liste, kart ve tuş çubuğu ayrı alanlara (hazır Help/Messages alanları dahil) bölünüyordu.
    /// Düzen tanınınca menü için `mapComponents` bileşen ve `mapQuietShare` sakin zemin yeter. Oyun sahnesi düzeni
    /// karşılamaz: panel ekranın tam boyunda ve koyu, kenarı keskin; yanındaki alanın büyük bölümü ondan belirgin açık ve
    /// yerinde sabit; panelde en az üç karo satırlık liste var. Windows ve Android aynı.
    public static let mapQuietShare = 0.4
    public static let mapComponents = 2
    /// Panelin genişliği (karo): ekranın ~%15'i ile ~%45'i arası.
    static let mapPanelColumns = 5...14
    /// Panel zemini: karo ortalaması bundan koyu.
    static let mapPanelDark = 90.0
    /// Harita karoları panelin ortanca tonundan en az bu kadar açık.
    static let mapContrast = 35.0
    /// Panel dışındaki yazısız karoların en az bu kadarı harita tonunda ve yerinde sabit.
    static let mapShare = 0.7
    /// Panelin karo satırlarının en az bu kadarı panel (koyu ya da yazı): panel tam boy.
    static let mapRows = 0.9

    /// Harita düzeninin paneli: yanı (sol: true) ve genişliği (karo). Yoksa nil.
    /// `text`: yazı karosu (aday ya da bileşen). Menüde aday kuralı genişleyince (kontur yazı) haritanın yazıları da aday
    /// olur, liste bileşeni onlarla birleşip büyüyebilir; düzen bileşenlere değil karolara bakar, menü gidip gelmez.
    private func mapPanel(text: @escaping (Int) -> Bool, now: Int) -> (left: Bool, width: Int)? {
        Self.mapPanel(text: text) { index in
            (tiles[index].mean, now - tiles[index].stableSince >= Self.uiStableMs)
        }
    }

    /// `tile`: karonun ortalama parlaklığı ve yerinde sabit olup olmadığı (testler sentetik karolarla çağırır).
    static func mapPanel(text inside: (Int) -> Bool,
                         tile: (Int) -> (mean: Double, steady: Bool)) -> (left: Bool, width: Int)? {
        for left in [true, false] {
            // `k`: panelin dış kenarından içeri doğru sütun sırası.
            func column(_ k: Int) -> Int { left ? k : columns - 1 - k }
            for width in mapPanelColumns {
                var ground: [Double] = []
                var panelRows = 0
                for row in 0..<rows {
                    var own = 0
                    for k in 0..<width {
                        let index = row * columns + column(k)
                        if inside(index) { own += 1; continue }
                        let mean = tile(index).mean
                        if mean < mapPanelDark { own += 1 }
                        ground.append(mean)
                    }
                    if Double(own) >= 0.6 * Double(width) { panelRows += 1 }
                }
                guard Double(panelRows) >= mapRows * Double(rows), !ground.isEmpty,
                      Double(ground.filter { $0 < mapPanelDark }.count) >= 0.85 * Double(ground.count) else { continue }
                let tone = ground.sorted()[ground.count / 2]
                let light = tone + mapContrast
                // Panelin kenarı: içteki son sütun panel, dıştaki ilk sütun harita.
                var edgeIn = 0, edgeOut = 0
                for row in 0..<rows {
                    let a = row * columns + column(width - 1), b = row * columns + column(width)
                    if inside(a) || tile(a).mean < mapPanelDark { edgeIn += 1 }
                    if inside(b) || tile(b).mean >= light { edgeOut += 1 }
                }
                guard Double(edgeIn) >= 0.75 * Double(rows), Double(edgeOut) >= 0.75 * Double(rows) else { continue }
                // Harita: panel dışındaki yazısız karoların çoğu açık ve yerinde sabit (oyun sahnesinde kamera oynar).
                var mapTiles = 0, lit = 0, steady = 0
                for row in 0..<rows {
                    for k in width..<columns {
                        let index = row * columns + column(k)
                        guard !inside(index) else { continue }
                        mapTiles += 1
                        let t = tile(index)
                        if t.mean >= light { lit += 1 }
                        if t.steady { steady += 1 }
                    }
                }
                guard mapTiles > 0, Double(lit) >= mapShare * Double(mapTiles), Double(steady) >= mapShare * Double(mapTiles)
                else { continue }
                // Panelde liste: en az üç karo satırında panelin dış yarısında yazı.
                let list = (0..<rows).filter { row in (0..<max(1, width / 2)).contains { inside(row * columns + column($0)) } }.count
                if list >= 3 { return (left, width) }
            }
        }
        return nil
    }

    /// Tanınmış düzenin paneli art arda bu kadar örnekte (100 ms'de bir) yerinde bulunamazsa düzen biter.
    public static let mapMissSamples = 5
    /// Karoların en az bu kadarı bir örnekte değiştiyse ve panel yerinde değilse ekran değişmiştir: düzen hemen biter.
    public static let mapSceneChange = 0.6

    /// Tanınmış harita düzeninin sürmesi (beta.105, #1365 ve #1391): düzen bir kez tanınınca panel yerinde durdukça
    /// (`panelHolds`: tam boy koyu panel ve içinde liste) sürer; haritanın kayması, kararması, yakınlaşması düzeni
    /// düşürmez. Panel art arda `mapMissSamples` örnekte bulunamazsa ya da ekran bütünüyle değişirse (`mapSceneChange`)
    /// düzen biter. Aynı yanda bir karo oynayan genişlik düzeni değiştirmez (bölge kırpması oynamasın). Windows
    /// (ScreenTextDetector.MapHold) ve Android (ScreenTextDetector.MapHold) aynı.
    struct MapHold {
        var panel: (left: Bool, width: Int)?
        var misses = 0

        mutating func next(found: (left: Bool, width: Int)?, holds: Bool, sceneChanged: Bool) -> (left: Bool, width: Int)? {
            if let found {
                misses = 0
                if let kept = panel, kept.left == found.left, abs(kept.width - found.width) <= 1 { return kept }
                panel = found
                return found
            }
            guard let kept = panel else { return nil }
            if holds {
                misses = 0
                return kept
            }
            misses += 1
            if sceneChanged || misses >= ScreenTextDetector.mapMissSamples {
                panel = nil
                misses = 0
                return nil
            }
            return kept
        }
    }

    /// Tanınmış panel hâlâ yerinde mi: panelin karo satırlarının en az `mapRows`'u panel (koyu ya da yazı), zemininin
    /// %85'i koyu ve dış yarısında en az üç satır yazı (liste). Haritaya bakılmaz (kayıp kararabilir).
    static func panelHolds(_ panel: (left: Bool, width: Int), text inside: (Int) -> Bool, mean: (Int) -> Double) -> Bool {
        func column(_ k: Int) -> Int { panel.left ? k : columns - 1 - k }
        var ground = 0, darkGround = 0, panelRows = 0, list = 0
        for row in 0..<rows {
            var own = 0
            for k in 0..<panel.width {
                let index = row * columns + column(k)
                if inside(index) { own += 1; continue }
                ground += 1
                if mean(index) < mapPanelDark { own += 1; darkGround += 1 }
            }
            if Double(own) >= 0.6 * Double(panel.width) { panelRows += 1 }
            if (0..<max(1, panel.width / 2)).contains(where: { inside(row * columns + column($0)) }) { list += 1 }
        }
        return Double(panelRows) >= mapRows * Double(rows) && ground > 0
            && Double(darkGround) >= 0.85 * Double(ground) && list >= 3
    }

    /// Harita düzeninde panelin içindeki (karolarının en az yarısı panelde) alanın bölgesi panelin kenarında biter: bölge
    /// yazının karolarından bir karo geniş olduğu için okuma haritaya taşıyor, haritanın yer adları ("Lake Leonida",
    /// "Draper Islan") listeye ve karta karışıyordu (#1365). Panelin dışındaki alana (görev kartı, tuş çubuğu) dokunulmaz.
    static func clipped(_ region: CropRegion, tiles: [Int], panel: (left: Bool, width: Int)) -> CropRegion {
        let own = tiles.filter { tile in
            let column = tile % columns
            return panel.left ? column < panel.width : column >= columns - panel.width
        }.count
        guard !tiles.isEmpty, Double(own) >= 0.5 * Double(tiles.count) else { return region }
        var region = region
        let edge = Double(panel.width) / Double(columns)
        if panel.left { region.right = min(region.right, edge) } else { region.left = max(region.left, 1 - edge) }
        return region
    }

    /// Harita düzeninin bulunuşu ve bitişi günlüğe bir kez yazılır (`onLog`; #1365 tanısı).
    private func notePanel(_ panel: (left: Bool, width: Int)?, quietShare: Double) {
        let seen = panel.map { "\($0.left ? "sol" : "sağ") \($0.width)" }
        guard seen != mapPanelSeen else { return }
        let ended = mapPanelSeen != nil
        mapPanelSeen = seen
        if let panel {
            notes.append("ekran menüsü: harita düzeni bulundu (\(panel.left ? "sol" : "sağ") panel \(panel.width) karo, "
                         + "sakin zemin %\(Int((quietShare * 100).rounded())))")
        } else if ended {
            notes.append("ekran menüsü: harita düzeni bitti")
        }
    }

    /// Menüde hiçbir yazı değişmeden bu kadar süre geçince menü durumu biter (altyazı okunur). Karanlık sahnede birlikte
    /// beliren sabit HUD yazıları da menü sanılabiliyor; menü durumu altyazıyı en çok bu kadar susturur.
    public static let menuLifeMs = 5000

    private func update(_ components: [(cells: Cells, tiles: [Int])], candidate: [Bool], now: Int, inMenu: Bool) {
        let closed = menu && !inMenu
        menu = inMenu
        // Menü kapandı: menüde bulunan bütün alanlar hemen kalkar (700 ms beklemez).
        // Karoları hâlâ yerinde duran alan (seçim gezinirken menü durumu bir örnek düşse de) kalır; yanıp sönmez.
        // Menü durumu süresi dolduğu için bittiyse karoları yerinde dursa da bütün menü alanları kalkar (RegionWatcher
        // çevirilerini TV'den kaldırır). Eskiden alan tek aday karoyla yaşamaya devam ediyor, menü yazısı oyundan kalksa da
        // çevirisi ekranda kalıyordu (#1198).
        if closed { tracked.removeAll { $0.menu && (menuExpired || !$0.tiles.contains { candidate[$0] }) } }
        menuExpired = false
        var matched = Set<ObjectIdentifier>()
        for (cells, list) in components {
            var existing = tracked.first { !matched.contains(ObjectIdentifier($0)) && $0.cells.overlap(cells) >= Self.keepOverlap }
            if existing == nil {
                guard tracked.count < (inMenu ? Self.menuMaxAreas : Self.maxAreas) else { continue }
                counter += 1
                let made = Tracked(id: "auto-\(counter)", cells: cells, tiles: list, seen: now)
                tracked.append(made)
                existing = made
            }
            guard let area = existing else { continue }
            // Bölge en az bir karo kayınca güncellenir (karo biriminde olduğundan her fark bir karodur).
            area.cells = cells
            area.tiles = list
            area.seen = now
            area.menu = inMenu
            matched.insert(ObjectIdentifier(area))
        }
        // Bileşenlerden birinin içinde kalan eşleşmemiş alan (birleşen menü sütununun eski parçası) ikinci kez okunmaz.
        tracked.removeAll { area in
            !matched.contains(ObjectIdentifier(area)) && components.contains { $0.cells.overlap(area.cells) >= 1 }
        }
        for area in tracked where !matched.contains(ObjectIdentifier(area)) && area.tiles.contains(where: { candidate[$0] }) {
            area.seen = now
        }
        tracked.removeAll { now - $0.seen >= Self.expireMs }
    }

    private func current() -> [ExtraArea] {
        let panel = mapHold.panel
        return tracked.map {
            var region = Self.region($0.cells)
            if $0.menu, let panel { region = Self.clipped(region, tiles: $0.tiles, panel: panel) }
            var area = ExtraArea(id: $0.id, name: Self.areaName, region: region, auto: true)
            area.menu = $0.menu
            area.map = $0.menu && panel != nil
            return area
        }
    }

    /// Karo dikdörtgeni yatayda her yandan bir karo, dikeyde yarım karo genişletilmiş, 0..1'e kırpılmış bölge.
    static func region(_ cells: Cells) -> CropRegion {
        CropRegion(top: max(0, (Double(cells.top) - 0.5) / Double(rows)),
                   bottom: min(1, (Double(cells.bottom) + 1.5) / Double(rows)),
                   left: max(0, (Double(cells.left) - 1) / Double(columns)),
                   right: min(1, (Double(cells.right) + 2) / Double(columns)))
    }
}

/// Otomatik bulunan alanda okunan yazı çevrilmeye değer mi: sayaç, saat, para, tek sözcüklük etiket ya da büyük harfli
/// kısa tabela gürültüdür (Windows/Android: ScreenTextNoise ile aynı kurallar). Yalnız otomatik alanlarda uygulanır.
public enum ScreenTextNoise {
    /// Yayıncı katmanının sık yazıları (logo, canlı yayın işareti); oyun yazısı değildir.
    private static let overlay: Set<String> = [
        "GAMING", "GAMERS", "REPUBLIC OF", "REPUBLIC OF GAMERS", "ROG", "LIVE", "CANLI", "CANLİ",
    ]
    private static let domain = try! NSRegularExpression(pattern: #"\b[\w-]+\. ?(?:com|net|org|tv|tr|gg|io|live|tk)\b"#,
                                                         options: .caseInsensitive)

    /// Satır yayın katmanının yazısı mı (alan adı "GEN.TR", logo "REPUBLIC OF GAMERS", "• Canlı").
    public static func isOverlay(_ line: String) -> Bool {
        let text = IconText.plain(line).trimmingCharacters(in: CharacterSet(charactersIn: "•·● "))
        let range = NSRange(text.startIndex..., in: text)
        return domain.firstMatch(in: text, range: range) != nil
            || overlay.contains(text.uppercased(with: Locale(identifier: "en_US_POSIX")))
            || overlay.contains(text.uppercased(with: Locale(identifier: "tr_TR")))
    }

    /// Bozuk okuma (otomatik alanda çevrilmez): güveni 0,5'ten düşük ya da harflerinin %30'undan fazlası tuhaf
    /// sözcüklerde (ilk harften sonra karışık büyük/küçük: "MelFaming"; harfle simge karışık: "SBACK)Q,").
    public static func isGarbled(_ line: TextLine) -> Bool {
        if let confidence = line.confidence, confidence < 0.5 { return true }
        let words = IconText.plain(line.text).split(separator: " ")
        let letters = words.reduce(0) { $0 + $1.filter(\.isLetter).count }
        guard letters > 0 else { return false }
        let odd = words.filter { word in
            let body = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?()[]'\u{2019}\"/"))
            let mixedCase = body.split(separator: "-").contains { isMixedCase(String($0)) }
            let mixedSymbols = body.contains(where: \.isLetter)
                && body.contains(where: { !$0.isLetter && !$0.isNumber && !"-'\u{2019}&".contains($0) })
            return mixedCase || mixedSymbols
        }.reduce(0) { $0 + $1.filter(\.isLetter).count }
        return Double(odd) > 0.3 * Double(letters)
    }

    /// İlk harften sonra büyük ve küçük harf karışık ("MelFaming"): yazı tanımanın uydurduğu sözcük. Tireli sözcüğün her
    /// parçasına ayrı bakılır ("In-World"), "Mc"/"Mac" ile başlayan ad olağandır ("McKittrick", "MacDonald"). Kayıt (GTA 6
    /// Ayarlar ve harita): "In-World Marker Size" ve "Check Out McKittrick Farm" bozuk sayılıp hiç çevrilmiyordu.
    static func isMixedCase(_ part: String) -> Bool {
        let tail = part.dropFirst().filter(\.isLetter)
        guard tail.contains(where: \.isUppercase), tail.contains(where: \.isLowercase) else { return false }
        return part.range(of: #"^Ma?c\p{Lu}\p{Ll}+(['’]s)?$"#, options: .regularExpression) == nil
    }

    /// Menüde güveni düşük okuma (#1365): yazı tanıma satırdan en çok `unsureConfidence` kadar emin ve satır arayüz
    /// sözlüğünde yok. Bozuk okumalar ("scarch rol the onuin Ape", "AUD MARNER SET DESTINATION") paketle eşleşmeyip çeviri
    /// motoruna gidiyor, saçma çeviriler çıkıyordu ("Onur ape'de arama yap"). Kayıtlı Vision okumalarında 0,5 güvenli
    /// satırların çoğu bozuk ("Earpc", "NAOE", "Stetahus"); sözlükteki etiket ("EXIT") güvensiz de olsa çevrilir.
    public static let unsureConfidence = 0.5
    public static func isUnsure(_ line: TextLine) -> Bool {
        guard let confidence = line.confidence, confidence <= unsureConfidence else { return false }
        return UiCommands.translateLabelLoosely(IconText.plain(line.text).trimmingCharacters(in: .whitespaces)) == nil
    }

    /// Ayar değerinin sonundaki sayaç ("On 3 / 3", "Off 1 / 4": seçeneğin sırası) atılmış hali; sayacın önünde en az iki
    /// harf yoksa ("1 / 4") metin olduğu gibi. Kayıt (GTA 6 Ayarlar): sayaç yüzünden "On" ve "Off" saat sayılıyor, ayar
    /// değerleri hiç çevrilmiyordu (Windows: WithoutCounter, Android: ScreenTextNoise.withoutCounter).
    static func withoutCounter(_ text: String) -> String {
        guard let range = text.range(of: #"\s+\d+\s*/\s*\d+\s*$"#, options: .regularExpression),
              text[..<range.lowerBound].filter(\.isLetter).count >= 2 else { return text }
        return String(text[..<range.lowerBound])
    }

    /// `menu`: menü durumunda (`ExtraArea.menu`) kısa etiketler de çevrilir ("OFF", "ON", "OUTFITS"): yalnız harfsiz
    /// (sayı, simge, noktalama: "40", "100%") ve sayısı ağır basan ("x3") etiketler gürültüdür.
    public static func isNoise(_ text: String, menu: Bool = false) -> Bool {
        let plain = withoutCounter(IconText.plain(text))
        let letters = plain.filter(\.isLetter).count
        let digits = plain.filter(\.isNumber).count
        if letters == 0 || digits * 2 > letters { return true }
        if menu { return false }
        if letters < 8 { return true }
        let words = plain.split(whereSeparator: \.isWhitespace).filter { $0.filter(\.isLetter).count >= 2 }.count
        if words < 2 { return true }
        return !plain.contains(where: \.isLowercase) && words < 3
    }
}

/// Otomatik ekran yazısının önerdiği alan sayısı, günlüğe (#1654 tanısı: olay geçtikten sonra gönderilen günlükte ekran
/// yazısının o an kaç alan bulduğu görünmüyordu). Sayı ya da menü/harita durumu değişince, en çok `intervalMs`'de bir;
/// açılıştaki "0 alan" yazılmaz. Windows (AutoAreaLog, ScreenTextDetector.cs) ve Android (AutoAreaLog,
/// ScreenTextDetector.kt) aynı metin.
struct AutoAreaLog {
    static let intervalMs = 5_000
    private var last: String?
    private var at: Int?

    mutating func line(count: Int, menu: Bool, map: Bool, now: Int) -> String? {
        let line = Self.text(count: count, menu: menu, map: map)
        guard line != last else { return nil }
        if last == nil, count == 0 {
            last = line
            return nil
        }
        if let at, now >= at, now - at < Self.intervalMs { return nil }
        last = line
        at = now
        return line
    }

    static func text(count: Int, menu: Bool, map: Bool) -> String {
        "otomatik ekran yazısı: \(count) alan" + (menu ? ", menü" : "") + (map ? ", harita düzeni" : "")
    }
}
