// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import kotlin.math.max
import kotlin.math.min

/**
 * Ekranda beliren yazı kutularını (görev, yardım, mesaj) oyundan bağımsız bulur ve geçici ek alan ([ExtraArea.auto])
 * olarak [RegionWatcher]'a verir; okuma, paket/canlı çeviri, önbellek ve yerinde gösterme orada. Sabit bölge yoktur.
 *
 * Kare 32×18 karoya bölünür; her karoda 12×12 nokta örneklenir (parlaklık). Koyu/yarı saydam zeminde açık renk yazı
 * gibi görünen ve 300 ms kıpırdamayan karolar birleşip alan olur. Okunup yazı bulunamayan (ya da gürültü: sayaç, harita,
 * kısa etiket) alanın karoları [rejected] ile işaretlenir; görüntüsü değişmedikçe yeniden okunmaz.
 * Windows (ScreenTextDetector.cs) ve Mac/iPhone (ScreenTextDetector.swift) aynı kuralları ve eşikleri uygular.
 */
class ScreenTextDetector(private val clock: () -> Long = monotonicClock) {
    companion object {
        /** Açık telefonun çevresinde bırakılan pay (karenin oranı). */
        const val PHONE_MARGIN = 0.02

        /**
         * Oyun telefonu görünürken ekran yazısı telefonun dışında aranır: telefona değen alan (pay dahil) atılır, telefonun
         * dışındakiler (tuş çubuğu "SCROLL / SEND / EXIT", "DRINK / PUT DOWN") kalır. Kullanıcı bildirimi (X, beta.104, üç
         * kullanıcı): telefon açıkken tuş ipuçları hiç çevrilmiyordu; telefon tanınmadığında çevriliyordu. Eskiden telefon
         * görünür görünmez dedektör bütünüyle bırakılıyordu (#1332: telefonun yazısı ekran yazısı kutusuna gitmesin); o kural
         * telefonun kendisi için korunur. Mac/iPhone ve Windows (ScreenTextDetector.OutsidePhone) aynı.
         */
        fun outsidePhone(areas: List<ExtraArea>, phone: CropRegion?): List<ExtraArea> {
            if (phone == null) return areas
            val padded = paddedPhone(phone)
            return areas.filter {
                it.region.right <= padded.left || it.region.left >= padded.right ||
                    it.region.bottom <= padded.top || it.region.top >= padded.bottom
            }
        }

        /** Telefonun payla genişletilmiş yeri (örnekte dışlanan yer olarak da verilir). */
        fun paddedPhone(phone: CropRegion) = CropRegion(
            top = max(0.0, phone.top - PHONE_MARGIN), bottom = min(1.0, phone.bottom + PHONE_MARGIN),
            left = max(0.0, phone.left - PHONE_MARGIN), right = min(1.0, phone.right + PHONE_MARGIN),
        )

        const val COLUMNS = 32
        const val ROWS = 18
        /** Karo başına 24×24 nokta: ince yazı (dar başlık, menü etiketi) 12×12'de karodan kaçıyordu (gerçek GTA 6 kareleri). */
        const val POINTS = 24
        const val BRIGHT = 160
        const val DARK = 100
        const val MIN_BRIGHT = 24
        const val MAX_BRIGHT = 288
        const val MIN_DARK = 144

        /**
         * Kontur yazı karosu (576 noktada): açık harf noktaları ve koyu kontur noktaları ikisi de 24..288; geri kalanı orta
         * ton (açık harita, yarı saydam kartın haritaya binen yanı). Yalnız menüde (açık sahne yazı sanılmasın).
         */
        fun outlined(bright: Int, dark: Int): Boolean = bright in MIN_BRIGHT..MAX_BRIGHT && dark in MIN_BRIGHT..MAX_BRIGHT

        /**
         * Soluk ince yazı (#1774): [DIM_LIGHT] ve üstü en az [DIM_MIN] nokta, noktaların en az dörtte üçü koyu ve koyu
         * noktaların ortalaması en çok [DIM_GROUND] (siyah düz panel). Lies of P'nin gri serif yazısı (silah özellikleri,
         * eşya açıklaması, tuş çubuğu) 1080p'de 14 px boyunda, noktaları 110-200: 160 eşiğiyle karoda 5-20 nokta kalıyor,
         * aday olmuyordu. Mac/iPhone ve Windows ile aynı.
         */
        const val DIM_LIGHT = 110
        const val DIM_MIN = 8
        const val DIM_DARK = 432
        const val DIM_GROUND = 45
        fun dimText(lit: Int, dark: Int, darkSum: Long): Boolean =
            lit in DIM_MIN..MAX_BRIGHT && dark >= DIM_DARK && darkSum <= DIM_GROUND.toLong() * dark

        /**
         * Kâğıt zeminde koyu yazı (#1774, yalnız menüde; kart menüyü açabilir, [paperCards]): noktaların en az yarısı orta
         * tonlu ([PAPER_LOW]..[PAPER_HIGH]) ve düz (sapma en çok [PAPER_FLAT]), [INK_DARK] ve altı [INK_MIN]..288 nokta. Lies
         * of P eğitim kartı (kâğıt ~125, yazı ~40). Mac/iPhone ve Windows ile aynı.
         */
        const val PAPER_LOW = 100
        const val PAPER_HIGH = 200
        const val PAPER_FLAT = 12.0
        const val INK_DARK = 70
        const val INK_MIN = 12
        fun paperSurface(paper: Int, paperDeviation: Float): Boolean = paper >= POINTS * POINTS / 2 && paperDeviation <= PAPER_FLAT
        fun paperText(paper: Int, paperDeviation: Float, ink: Int): Boolean =
            paperSurface(paper, paperDeviation) && ink in INK_MIN..MAX_BRIGHT

        /** Kâğıt kartında en az bu kadar yazılı kâğıt karosu. */
        const val PAPER_CARD_TILES = 8
        /** Kartın en küçük boyu (karo) ve kâğıt karolarının kart dikdörtgenindeki en az payı (resim yeri boş kalabilir). */
        const val PAPER_CARD_COLUMNS = 6
        const val PAPER_CARD_ROWS = 4
        const val PAPER_CARD_FILL = 0.5
        /** Kartın çevresindeki karoların en az bu kadarı kâğıttan en az [PAPER_CARD_CONTRAST] koyu (kararmış arka plan). */
        const val PAPER_CARD_RING = 0.7
        const val PAPER_CARD_CONTRAST = 30.0
        /** Karo değişti sayılan en küçük fark (576 noktanın; 12×12'deki 6'nın dört katı). */
        const val HAMMING = 24
        const val STABLE_MS = 300L
        const val GONE_MS = 700L
        const val SAMPLE_GAP_MS = 100L
        /** Çözücü kareleri reddederken örnek aralığı bu kadar uzar ([pace]). */
        const val STRAINED_PACE = 3

        /** Bulucu seyrekleşti / normale döndü günlük satırı (Mac/iPhone ve Windows'ta aynı). */
        fun paceLine(strained: Boolean) =
            if (strained) "otomatik ekran yazısı seyrekleşti: çözücü kareleri reddediyor (örnek aralığı ${SAMPLE_GAP_MS * STRAINED_PACE} ms)"
            else "otomatik ekran yazısı normale döndü (örnek aralığı $SAMPLE_GAP_MS ms)"
        const val MAX_AREAS = 4
        const val MAX_COVER = 0.35
        /** Aynı karo satırındaki bileşenler arasında en çok bu kadar sütun (iki uç arası) olunca birleşir. */
        const val ROW_REACH = 3
        /** İki bileşen de en az iki karo genişse aynı satırda en çok bu kadar sütun arayla birleşir. */
        const val WIDE_ROW_REACH = 4
        /** Menü sütununun bileşenleri sol kenarları en çok bu kadar karo farklıysa birleşir ([menuColumns], #1339). */
        const val COLUMN_SLACK = 1
        const val NAME = "Screen text"
        /** Menü durumu: en az bu kadar bileşen aynı 300 ms içinde belirip duruyor. */
        const val MENU_COMPONENTS = 3
        /** Menüde hiçbir yazı değişmeden bu kadar süre geçince menü durumu biter (altyazı okunur). */
        const val MENU_LIFE_MS = 5000L
        /** Menü listesi okunduktan sonra bu kadar süre konuşan adlı satır menüyü bitirmez, menü de süresi dolmuş sayılmaz. */
        const val LIST_MS = 1500L
        /** Konuşma satırı okunduktan sonra bu kadar süre menü durumu açılmaz ([noteDialogue]). */
        const val DIALOGUE_MS = 1500L
        /** Menü durumu: bileşenlerin dışındaki karoların en az bu kadarı bulanık/karartılmış (düşük sapmalı). */
        const val MENU_CALM_SHARE = 0.60
        /** Bulanık karo: noktalarının parlaklık sapması bundan küçük. */
        const val CALM_DEVIATION = 18.0
        /** Menüde en çok bu kadar alan (tekerlek menüde 8 etiket, başlık ve alt başlık). */
        const val MAX_MENU_AREAS = 12
        /** Dünya yazısı: kamera hareketi bu süre içinde değişen karolarla ölçülür; arayüz yazısı bu kadar sabit kalmalı. */
        const val WORLD_STABLE_MS = 600L
        /** Bileşenin dışındaki karoların en az bu kadarı değiştiyse kamera hareket ediyor. */
        const val CAMERA_MOVING_SHARE = 0.30
        /** Panel zemini: zemin noktalarının parlaklık sapması en çok bu kadar (çerçeve çizgisi varsa [PANEL_EDGE_DEVIATION]). */
        const val PANEL_DEVIATION = 22.0
        const val PANEL_EDGE_DEVIATION = 30.0
        /** Panel zemini: karoların en az bu kadarının zemin tonu ortak tondan en çok [PANEL_TONE] uzakta. */
        const val PANEL_SAME_TONE = 0.70
        const val PANEL_TONE = 20.0

        /**
         * Harita düzeni (#1365, GTA 6 Harita › STORY): ekranın bir yanında tam boy koyu panel (görev listesi), yanında geniş,
         * açık ve keskin harita. Harita ayrıntılı olduğu için bileşen dışı karoların yalnız ~%55'i sakin ([MENU_CALM_SHARE]
         * %60'ın altında); tuş çubuğu menü dışında aday olmadığından çoğu karede yalnız iki bileşen (liste, görev kartı) var.
         * Ekran menü sayılmıyor, liste, kart ve tuş çubuğu ayrı alanlara (hazır Help/Messages alanları dahil) bölünüyordu.
         * Düzen tanınınca menü için [MAP_COMPONENTS] bileşen ve [MAP_QUIET_SHARE] sakin zemin yeter. Oyun sahnesi düzeni
         * karşılamaz: panel ekranın tam boyunda ve koyu, kenarı keskin; yanındaki alanın büyük bölümü ondan belirgin açık ve
         * yerinde sabit; panelde en az üç karo satırlık liste var. Mac/iPhone ve Windows aynı.
         */
        const val MAP_QUIET_SHARE = 0.4
        const val MAP_COMPONENTS = 2
        /** Panelin genişliği (karo): ekranın ~%15'i ile ~%45'i arası. */
        val MAP_PANEL_COLUMNS = 5..14
        /** Panel zemini: karo ortalaması bundan koyu. */
        const val MAP_PANEL_DARK = 90.0
        /** Harita karoları panelin ortanca tonundan en az bu kadar açık. */
        const val MAP_CONTRAST = 35.0
        /** Panel dışındaki yazısız karoların en az bu kadarı harita tonunda ve yerinde sabit. */
        const val MAP_SHARE = 0.7
        /** Panelin karo satırlarının en az bu kadarı panel (koyu ya da yazı): panel tam boy. */
        const val MAP_ROWS = 0.9

        /**
         * Harita düzeninin paneli; yoksa null. [inside]: yazı karosu (aday ya da bileşen). Menüde aday kuralı genişleyince
         * (kontur yazı) haritanın yazıları da aday olur, liste bileşeni onlarla birleşip büyüyebilir; düzen bileşenlere
         * değil karolara bakar, menü gidip gelmez. [tile]: karonun ortalama parlaklığı ve yerinde sabit olup olmadığı
         * (testler sentetik karolarla çağırır).
         */
        fun mapPanel(inside: (Int) -> Boolean, tile: (Int) -> Pair<Double, Boolean>): MapPanel? {
            for (left in listOf(true, false)) {
                // k: panelin dış kenarından içeri doğru sütun sırası.
                fun column(k: Int) = if (left) k else COLUMNS - 1 - k
                for (width in MAP_PANEL_COLUMNS) {
                    val ground = mutableListOf<Double>()
                    var panelRows = 0
                    for (row in 0 until ROWS) {
                        var own = 0
                        for (k in 0 until width) {
                            val index = row * COLUMNS + column(k)
                            if (inside(index)) { own++; continue }
                            val mean = tile(index).first
                            if (mean < MAP_PANEL_DARK) own++
                            ground.add(mean)
                        }
                        if (own >= 0.6 * width) panelRows++
                    }
                    if (panelRows < MAP_ROWS * ROWS || ground.isEmpty() ||
                        ground.count { it < MAP_PANEL_DARK } < 0.85 * ground.size) continue
                    val tone = ground.sorted()[ground.size / 2]
                    val light = tone + MAP_CONTRAST
                    // Panelin kenarı: içteki son sütun panel, dıştaki ilk sütun harita.
                    var edgeIn = 0
                    var edgeOut = 0
                    for (row in 0 until ROWS) {
                        val a = row * COLUMNS + column(width - 1)
                        val b = row * COLUMNS + column(width)
                        if (inside(a) || tile(a).first < MAP_PANEL_DARK) edgeIn++
                        if (inside(b) || tile(b).first >= light) edgeOut++
                    }
                    if (edgeIn < 0.75 * ROWS || edgeOut < 0.75 * ROWS) continue
                    // Harita: panel dışındaki yazısız karoların çoğu açık ve yerinde sabit (oyun sahnesinde kamera oynar).
                    var mapTiles = 0
                    var lit = 0
                    var steady = 0
                    for (row in 0 until ROWS) for (k in width until COLUMNS) {
                        val index = row * COLUMNS + column(k)
                        if (inside(index)) continue
                        mapTiles++
                        val (mean, still) = tile(index)
                        if (mean >= light) lit++
                        if (still) steady++
                    }
                    if (mapTiles == 0 || lit < MAP_SHARE * mapTiles || steady < MAP_SHARE * mapTiles) continue
                    // Panelde liste: en az üç karo satırında panelin dış yarısında yazı.
                    val list = (0 until ROWS).count { row -> (0 until maxOf(1, width / 2)).any { inside(row * COLUMNS + column(it)) } }
                    if (list >= 3) return MapPanel(left, width)
                }
            }
            return null
        }

        /** Tanınmış düzenin paneli art arda bu kadar örnekte (100 ms'de bir) yerinde bulunamazsa düzen biter. */
        const val MAP_MISS_SAMPLES = 5
        /** Karoların en az bu kadarı bir örnekte değiştiyse ve panel yerinde değilse ekran değişmiştir: düzen hemen biter. */
        const val MAP_SCENE_CHANGE = 0.6

        /**
         * Tanınmış panel hâlâ yerinde mi: panelin karo satırlarının en az [MAP_ROWS]'u panel (koyu ya da yazı), zemininin
         * %85'i koyu ve dış yarısında en az üç satır yazı (liste). Haritaya bakılmaz (kayıp kararabilir). [mean]: karonun
         * ortalama parlaklığı.
         */
        fun panelHolds(panel: MapPanel, inside: (Int) -> Boolean, mean: (Int) -> Double): Boolean {
            fun column(k: Int) = if (panel.left) k else COLUMNS - 1 - k
            var ground = 0
            var darkGround = 0
            var panelRows = 0
            var list = 0
            for (row in 0 until ROWS) {
                var own = 0
                for (k in 0 until panel.width) {
                    val index = row * COLUMNS + column(k)
                    if (inside(index)) { own++; continue }
                    ground++
                    if (mean(index) < MAP_PANEL_DARK) { own++; darkGround++ }
                }
                if (own >= 0.6 * panel.width) panelRows++
                if ((0 until maxOf(1, panel.width / 2)).any { inside(row * COLUMNS + column(it)) }) list++
            }
            return panelRows >= MAP_ROWS * ROWS && ground > 0 && darkGround >= 0.85 * ground && list >= 3
        }

        /**
         * Harita düzeninde panelin içindeki (karolarının en az yarısı panelde) alanın bölgesi panelin kenarında biter: bölge
         * yazının karolarından bir karo geniş olduğu için okuma haritaya taşıyor, haritanın yer adları ("Lake Leonida",
         * "Draper Islan") listeye ve karta karışıyordu (#1365). Panelin dışındaki alana (görev kartı, tuş çubuğu) dokunulmaz.
         */
        fun clipped(region: CropRegion, tiles: Collection<Int>, panel: MapPanel): CropRegion {
            val own = tiles.count { tile ->
                val column = tile % COLUMNS
                if (panel.left) column < panel.width else column >= COLUMNS - panel.width
            }
            if (tiles.isEmpty() || own < 0.5 * tiles.size) return region
            val edge = panel.width.toDouble() / COLUMNS
            return if (panel.left) region.copy(right = minOf(region.right, edge)) else region.copy(left = maxOf(region.left, 1 - edge))
        }
        private const val WORDS = POINTS * POINTS / 64 // 576 bit maske: 9 × 64
        private const val TILES = COLUMNS * ROWS

        private fun distance(a: LongArray, aAt: Int, b: LongArray, bAt: Int): Int {
            var bits = 0
            for (i in 0 until WORDS) bits += java.lang.Long.bitCount(a[aAt + i] xor b[bAt + i])
            return bits
        }

        /** İki bölgenin kesişimi, küçük olanın alanına oranla. */
        internal fun overlap(a: CropRegion, b: CropRegion): Double {
            val w = min(a.right, b.right) - max(a.left, b.left)
            val h = min(a.bottom, b.bottom) - max(a.top, b.top)
            if (w <= 0 || h <= 0) return 0.0
            val smaller = min((a.right - a.left) * (a.bottom - a.top), (b.right - b.left) * (b.bottom - b.top))
            return if (smaller <= 0) 0.0 else w * h / smaller
        }
    }

    /** Bir karenin karo izleri: maskeler (karo başına 3 Long), açık ve koyu nokta sayıları. */
    class Sample internal constructor(
        val masks: LongArray, val bright: IntArray, val dark: IntArray, val deviation: FloatArray,
        /** Koyu (<= 100) ve açık (>= 160) noktaların parlaklık toplamları ve kare toplamları (panel zemini kanıtı için). */
        val darkSum: LongArray = LongArray(0), val darkSquares: LongArray = LongArray(0),
        val brightSum: LongArray = LongArray(0), val brightSquares: LongArray = LongArray(0),
        val mean: FloatArray = FloatArray(0),
        /** #1774: [DIM_LIGHT] ve üstü noktalar, kâğıt tonlu noktalar ve sapmaları, koyu (mürekkep) noktalar ve maskeleri. */
        val lit: IntArray = IntArray(0), val paper: IntArray = IntArray(0), val paperDeviation: FloatArray = FloatArray(0),
        val ink: IntArray = IntArray(0), val inkMasks: LongArray = LongArray(0),
        /** Soluk yazı kuralı bu karede uygulanır mı: gerçek siyah var ya da görüntü açılmış ([DimTone.hasBlack]). */
        val dimAllowed: Boolean = false,
    )

    private class Tile {
        val last = LongArray(WORDS)
        var hasLast = false
        var stableSince = 0L
        var rejected: LongArray? = null
        /** Karo okununca tuş ipucu ya da görev/HUD yazısı çıktı ([markHud]): menü için sayılmaz. */
        var hud = false
        /** Koyu nokta maskesi: kâğıt zeminli karonun yazısı değişti mi (açık nokta maskesi orada boş kalır, #1774). */
        val lastInk = LongArray(WORDS)
        var inkSince = 0L
        var rejectedInk: LongArray? = null
    }

    private class Auto(val id: String, var region: CropRegion, var seen: Long, val tiles: MutableSet<Int>, var menu: Boolean = false)

    private val lock = Any()
    private val tiles = Array(TILES) { Tile() }
    private var autos = mutableListOf<Auto>()
    private var counter = 0
    private var lastSample: Long? = null
    private var busy = false

    /**
     * Örnek aralığının çarpanı: 1 olağan, [STRAINED_PACE] çözücü kareleri reddederken (#1803, CS-NYQ2CP: Galaxy S7 Edge'de
     * bulucu kare iş parçacığını tutunca çözücü yetişemiyordu). Mac/iPhone ve Windows'ta aynı.
     */
    @Volatile var pace = 1

    /** Şu an önerilen otomatik alanlar. */
    val areas: List<ExtraArea>
        get() = synchronized(lock) { autos.map { it.area() } }

    /** İzlenen aday alan sayısı (bellek dökümü, CS-ESXRNP). */
    val trackedCount: Int get() = synchronized(lock) { autos.size }

    /** Harita düzeninin paneli: yanı ([left]: sol) ve genişliği (karo). */
    data class MapPanel(val left: Boolean, val width: Int)

    /**
     * Tanınmış harita düzeninin sürmesi (beta.105, #1365 ve #1391): düzen bir kez tanınınca panel yerinde durdukça
     * ([panelHolds]: tam boy koyu panel ve içinde liste) sürer; haritanın kayması, kararması, yakınlaşması düzeni
     * düşürmez. Panel art arda [MAP_MISS_SAMPLES] örnekte bulunamazsa ya da ekran bütünüyle değişirse ([MAP_SCENE_CHANGE])
     * düzen biter. Aynı yanda bir karo oynayan genişlik düzeni değiştirmez (bölge kırpması oynamasın). Mac/iPhone
     * (ScreenTextDetector.MapHold) ve Windows (ScreenTextDetector.MapHold) aynı.
     */
    class MapHold {
        var panel: MapPanel? = null
            private set
        private var misses = 0

        fun next(found: MapPanel?, holds: Boolean, sceneChanged: Boolean): MapPanel? {
            if (found != null) {
                misses = 0
                val kept = panel
                if (kept != null && kept.left == found.left && kotlin.math.abs(kept.width - found.width) <= 1) return kept
                panel = found
                return found
            }
            val kept = panel ?: return null
            if (holds) {
                misses = 0
                return kept
            }
            misses++
            if (sceneChanged || misses >= MAP_MISS_SAMPLES) {
                panel = null
                misses = 0
                return null
            }
            return kept
        }
    }

    /** Tanı satırları (harita düzeni bulundu/bitti); uygulama altyazı günlüğüne yazar. Kilidin dışında çağrılır. */
    @Volatile var onLog: ((String) -> Unit)? = null
    private val notes = mutableListOf<String>()
    private val areaLog = AutoAreaLog()
    private var mapPanelSeen: String? = null
    /** Bu örnekte bulunan harita düzeni ([isMenu]); menü onunla sürer ([MENU_LIFE_MS] dolmaz). */
    private var mapPanelNow: MapPanel? = null
    /** Tanınmış harita düzeni; tek karelik ıskada düşmez ([MapHold]). */
    private var mapHold = MapHold()

    /** Son örnekte harita düzeni (#1365) tanındı ya da tanınmış düzen sürüyor ([MapHold]). */
    val inMapLayout: Boolean
        get() = synchronized(lock) { mapPanelSeen != null }

    /** Son örnekte kâğıt kartı bulundu ([paperCards]; testler). */
    internal var paperCardSeen = false
        private set

    /** Tanı (yalnız testler): her örneğin bileşenleri. */
    internal var debug: ((String) -> Unit)? = null

    /** Son örnekte menü durumu vardı (tekerlek ya da duraklatma menüsü: kısa etiketler de çevrilir). */
    var menu = false
        private set

    /** Menüye girildiği örnekteki bileşenlerin karoları: menü bunlardan biri yerinde durdukça sürer. */
    private var menuAnchors = emptySet<Int>()
    /** Menüye girilen an ve süresi dolan menünün bittiği an (bundan önce belirmiş yazılar yeniden menü sayılmaz). */
    private var menuEnteredAt = 0L
    private var menuFloor: Long? = null

    /** Alanın dışa verilen hâli; harita düzeninde menü alanının bölgesi panelin kenarında biter ([clipped]). */
    private fun Auto.area(): ExtraArea {
        val panel = mapHold.panel
        val clipped = if (menu && panel != null) clipped(region, tiles, panel) else region
        return ExtraArea(id, NAME, clipped, auto = true, menu = menu, map = menu && panel != null)
    }

    /**
     * Örnek alma zamanı geldiyse (son örnekten 100 ms geçti ve önceki örnek bitti) true; çağıran örneği alıp
     * [update]'e verir, sonunda [finished]'ı çağırır. Tek uçuş: süren örnek varken gelen kare atlanır.
     */
    fun begin(now: Long = clock()): Boolean = synchronized(lock) {
        if (busy) return false
        lastSample?.let { if (now - it < SAMPLE_GAP_MS * pace) return false }
        lastSample = now
        busy = true
        true
    }

    fun finished(): Unit = synchronized(lock) { busy = false }

    /** Soluk görüntünün açılması ([DimTone], #1385); yalnız [sample]'da ([sampleLock] altında) kullanılır. */
    private val tone = DimTone.limited()
    private val sampleLock = Any()
    /** Örnek noktaları (her karede yeniden kullanılır): önce histogram çıkarılır, sonra karolar ölçülür. */
    private val points = ByteArray(COLUMNS * POINTS * ROWS * POINTS)
    private val histogram = IntArray(256)

    /** Görüntü soluk, ekran yazısı aranırken parlaklık açılıyor ([DimTone]; durum satırı için). */
    @Volatile var dim = false
        private set

    /**
     * Karenin karo izleri. [luma] (x, y) noktasının parlaklığını (0–255) verir; kare iş parçacığında çağrılır ve yalnız
     * 32×18×576 nokta okur (çözücünün arabelleği bundan sonra saklanmaz). Görüntü soluksa ([DimTone]) noktalar açılarak
     * ölçülür.
     */
    fun sample(width: Int, height: Int, luma: (Int, Int) -> Int): Sample = synchronized(sampleLock) {
        val masks = LongArray(TILES * WORDS)
        val bright = IntArray(TILES)
        val dark = IntArray(TILES)
        val deviation = FloatArray(TILES)
        val darkSum = LongArray(TILES)
        val darkSquares = LongArray(TILES)
        val brightSum = LongArray(TILES)
        val brightSquares = LongArray(TILES)
        val means = FloatArray(TILES)
        val lit = IntArray(TILES)
        val paper = IntArray(TILES)
        val paperDeviation = FloatArray(TILES)
        val ink = IntArray(TILES)
        val inkMasks = LongArray(TILES * WORDS)
        if (width <= 0 || height <= 0) {
            return Sample(masks, bright, dark, deviation, darkSum, darkSquares, brightSum, brightSquares, means, lit, paper, paperDeviation, ink, inkMasks)
        }
        val xs = IntArray(COLUMNS * POINTS) { ((it + 0.5) * width / (COLUMNS * POINTS)).toInt().coerceIn(0, width - 1) }
        val ys = IntArray(ROWS * POINTS) { ((it + 0.5) * height / (ROWS * POINTS)).toInt().coerceIn(0, height - 1) }
        val across = COLUMNS * POINTS
        histogram.fill(0)
        for (py in 0 until ROWS * POINTS) {
            val y = ys[py]
            val at = py * across
            for (px in 0 until across) {
                val value = luma(xs[px], y).coerceIn(0, 255)
                points[at + px] = value.toByte()
                histogram[value]++
            }
        }
        tone.observe(histogram, points.size)?.let { line -> synchronized(lock) { notes.add(line) } }
        val table = tone.table
        dim = table != null
        val dimAllowed = table != null || tone.hasBlack(histogram, points.size)
        for (row in 0 until ROWS) for (column in 0 until COLUMNS) {
            val tile = row * COLUMNS + column
            var bit = 0
            var sum = 0L
            var squares = 0L
            var paperSum = 0L
            var paperSquares = 0L
            for (py in 0 until POINTS) {
                val at = (row * POINTS + py) * across + column * POINTS
                for (px in 0 until POINTS) {
                    val raw = points[at + px].toInt() and 0xff
                    val value = if (table != null) table[raw] else raw
                    sum += value
                    squares += value.toLong() * value
                    if (value >= BRIGHT) {
                        masks[tile * WORDS + (bit shr 6)] = masks[tile * WORDS + (bit shr 6)] or (1L shl (bit and 63))
                        bright[tile]++
                        brightSum[tile] += value
                        brightSquares[tile] += value.toLong() * value
                    } else if (value <= DARK) {
                        dark[tile]++
                        darkSum[tile] += value
                        darkSquares[tile] += value.toLong() * value
                    }
                    if (value >= DIM_LIGHT) lit[tile]++
                    if (value <= INK_DARK) {
                        ink[tile]++
                        inkMasks[tile * WORDS + (bit shr 6)] = inkMasks[tile * WORDS + (bit shr 6)] or (1L shl (bit and 63))
                    }
                    if (value in PAPER_LOW..PAPER_HIGH) {
                        paper[tile]++
                        paperSum += value
                        paperSquares += value.toLong() * value
                    }
                    bit++
                }
            }
            val count = (POINTS * POINTS).toDouble()
            val mean = sum / count
            deviation[tile] = kotlin.math.sqrt(maxOf(0.0, squares / count - mean * mean)).toFloat()
            means[tile] = mean.toFloat()
            if (paper[tile] > 0) {
                val paperMean = paperSum.toDouble() / paper[tile]
                paperDeviation[tile] = kotlin.math.sqrt(maxOf(0.0, paperSquares.toDouble() / paper[tile] - paperMean * paperMean)).toFloat()
            }
        }
        return Sample(masks, bright, dark, deviation, darkSum, darkSquares, brightSum, brightSquares, means, lit, paper, paperDeviation, ink, inkMasks,
            dimAllowed)
    }

    /**
     * Örnek işlenir; önerilen otomatik alanlar döner. [excluded]: altyazı alanı ve kullanıcının ek alanları (oradaki
     * karolar aday olmaz).
     */
    fun update(sample: Sample, excluded: List<CropRegion>, now: Long = clock(), subtitle: CropRegion? = null): List<ExtraArea> {
        val result = synchronized(lock) {
            updateLocked(sample, excluded, now, subtitle).also { areas ->
                // Önerilen alan sayısı ([AutoAreaLog], #1654 tanısı): değişince, en çok 5 sn'de bir.
                areaLog.line(areas.size, menu, mapPanelSeen != null, now)?.let { notes.add(it) }
            }
        }
        // Tanı satırları kilidin dışında yazılır.
        val pending = synchronized(lock) { notes.toList().also { notes.clear() } }
        for (line in pending) onLog?.invoke(line)
        return result
    }

    private fun updateLocked(sample: Sample, excluded: List<CropRegion>, now: Long, subtitle: CropRegion?): List<ExtraArea> {
        val candidate = BooleanArray(TILES)
        val inSubtitle = BooleanArray(TILES)
        val inverse = BooleanArray(TILES)
        val measured = sample.lit.size == TILES
        val dimOnly = BooleanArray(TILES)
        val paper = BooleanArray(TILES)
        val paperInSubtitle = BooleanArray(TILES)
        val surface = BooleanArray(TILES)
        for (index in 0 until TILES) {
            val tile = tiles[index]
            val at = index * WORDS
            if (!tile.hasLast || distance(sample.masks, at, tile.last, 0) > HAMMING) {
                tile.stableSince = now
                tile.hud = false
            }
            val paperLike = measured && paperText(sample.paper[index], sample.paperDeviation[index], sample.ink[index])
            if (measured && (!tile.hasLast || distance(sample.inkMasks, at, tile.lastInk, 0) > HAMMING)) tile.inkSince = now
            tile.rejected?.let { rejected ->
                val inkChanged = paperLike && tile.rejectedInk?.let { distance(sample.inkMasks, at, it, 0) > HAMMING } == true
                if (distance(sample.masks, at, rejected, 0) > HAMMING || inkChanged) {
                    tile.rejected = null
                    tile.rejectedInk = null
                }
            }
            System.arraycopy(sample.masks, at, tile.last, 0, WORDS)
            if (measured) System.arraycopy(sample.inkMasks, at, tile.lastInk, 0, WORDS)
            tile.hasLast = true
            val bright = sample.bright[index]
            // Koyu zeminde açık yazı ya da tersi: açık zeminde koyu yazı (menüde seçili satır).
            val dark = sample.dark[index]
            val normal = bright in MIN_BRIGHT..MAX_BRIGHT && dark >= MIN_DARK
            // Menüde kontur yazı da (#1268): GTA 6 haritasının tuş listesi ("2D VIEW", "ADD MARKER") ve görev satırı doğrudan
            // açık, desenli haritanın üstünde beyaz harf + koyu kontur; yarı saydam kartın haritaya binen yarısı da yalnız orta
            // tonda (Mac/iPhone, Windows ile aynı).
            // Siyah düz panelde soluk, ince yazı da (#1774, Lies of P; [dimText]). Menüde orta tonlu düz kâğıt zeminde koyu
            // yazı da ([paperText], aşağıda: eğitim kartı "Use Belt"). Mac/iPhone ve Windows ile aynı.
            val dim = measured && sample.dimAllowed && dimText(sample.lit[index], dark, sample.darkSum[index])
            val textLike = normal || (dark in MIN_BRIGHT..MAX_BRIGHT && bright >= MIN_DARK) || dim || (menu && outlined(bright, dark))
            inverse[index] = !normal && !dim
            if (measured) surface[index] = paperSurface(sample.paper[index], sample.paperDeviation[index])
            if (now - tile.stableSince < STABLE_MS || tile.rejected != null) continue
            val x = (index % COLUMNS + 0.5) / COLUMNS
            val y = (index / COLUMNS + 0.5) / ROWS
            if (excluded.any { x >= it.left && x <= it.right && y >= it.top && y <= it.bottom }) continue
            val atSubtitle = subtitle != null && x >= subtitle.left && x <= subtitle.right && y >= subtitle.top && y <= subtitle.bottom
            if (!textLike) {
                if (paperLike && now - tile.inkSince >= STABLE_MS) {
                    paper[index] = true
                    paperInSubtitle[index] = atSubtitle
                }
                continue
            }
            if (atSubtitle) inSubtitle[index] = true
            candidate[index] = true
            dimOnly[index] = dim && !normal
        }
        // Açık zeminli karolar (seçili satır) büyük açık nesneleri (kumanda resmi) etiketlerle birleştirip bileşeni
        // %35'i aşırırsa o bileşen yalnız koyu zeminli karolarıyla yeniden kurulur: etiketler kaybolmaz.
        // Ayrılan parçalardan bölgeleri kesişenler yeniden birleşir (bir etiketin karoları tek alan olsun).
        // Hâlâ büyükse (durgun dokulu sahne arayüz kutusuna değiyor) yalnız zemini düz karolarla kurulur.
        fun flat(index: Int): Boolean {
            val n = if (inverse[index]) sample.bright[index] else sample.dark[index]
            if (n <= 0 || sample.darkSum.isEmpty()) return false
            val sum = (if (inverse[index]) sample.brightSum[index] else sample.darkSum[index]).toDouble()
            val squares = (if (inverse[index]) sample.brightSquares[index] else sample.darkSquares[index]).toDouble()
            val mean = sum / n
            // Ara tonlar (ne koyu ne açık) azsa karo yazılı düz zemindir; dokulu sahnede ara ton çoktur.
            val middle = POINTS * POINTS - sample.bright[index] - sample.dark[index]
            return middle <= 0.2 * POINTS * POINTS && kotlin.math.sqrt(maxOf(0.0, squares / n - mean * mean)) <= PANEL_DEVIATION
        }
        fun only(members: List<Int>, keep: (Int) -> Boolean) =
            components(BooleanArray(TILES).also { mask -> members.forEach { if (keep(it)) mask[it] = true } })
        fun split(list: List<List<Int>>): List<List<Int>> = joined(list.flatMap { members ->
            if (regionOf(members) != null) return@flatMap listOf(members)
            val normal = if (members.any { inverse[it] }) only(members) { !inverse[it] } else listOf(members)
            normal.flatMap { part -> if (regionOf(part) != null) listOf(part) else only(part, ::flat) }
        })
        // Soluk yazı karoları ([dimText]) menü kanıtı sayılmaz: menü kararı eskisi gibi yalnız açık yazı karolarından
        // (karanlık oyun sahnesinin HUD'u, görev yazısı menü sanılıp altyazı bekletilmesin); alan olurlar.
        val classic = BooleanArray(TILES) { candidate[it] && !dimOnly[it] }
        val evidenceAll = split(components(classic))
        // Kâğıt zeminli kart (#1774, Lies of P eğitim kartı): kart ([paperCards]) tek başına menü kanıtıdır.
        // Kart yalnız gerçek siyahı olan karede aranır (kararmış arka plan; sıkışık aralıklı yayında gökyüzü kart sanılabiliyordu).
        val cards = if (sample.dimAllowed) paperCards(surface, BooleanArray(TILES) { paper[it] && !paperInSubtitle[it] }, sample) else emptyList()
        paperCardSeen = cards.isNotEmpty()
        var all = split(components(candidate))
        debug?.invoke("bileşenler: " + all.map { m -> val c = m.map { it % COLUMNS }; val r = m.map { it / COLUMNS }
            "${m.size}k c${c.min()}-${c.max()} r${r.min()}-${r.max()}${if (regionOf(m) == null) " BÜYÜK" else ""}" })
        val wasMenu = menu
        // Menü kanıtı altyazı alanının dışındaki bileşenlerden: iki satırlık altyazı (sakin zeminde) menü sanılıp
        // altyazıyı duraklatmasın.
        // Tuş ipucu ve görev/HUD yazısı ([markHud]) menü bileşeni sayılmaz (#1240).
        val all0 = evidenceAll.filter { members -> members.any { !inSubtitle[it] } }
        val evidence = all0.filter { members -> !members.all { tiles[it].hud } } + cards
        val hudDropped = evidence.size < all0.size && evidence.size < MENU_COMPONENTS
        // Konuşma satırı az önce okundu ([noteDialogue]): menü yok (#1240).
        val spoken = dialogueAt?.let { now - it <= DIALOGUE_MS } == true
        // Süresi dolan menünün yazıları yeniden menü sayılmaz; menü ancak sonradan beliren yazılarla açılır.
        val floor = menuFloor
        // Önceki örnekte menü harita düzeniyle sürüyordu ([MapHold]): düzen bitince menü de biter, menüye girildiğindeki
        // yazılar (görev kartı) menüyü sürdürmez (Mac/iPhone ve Windows gibi; kart haritasız oyun sahnesinde de görünür).
        val heldByMap = mapPanelNow != null
        mapPanelNow = null
        if (spoken) {
            mapHold = MapHold()
            notePanel(null, 0.0)
        }
        menu = !spoken && isMenu(if (floor == null) evidence else evidence.filter { members -> members.maxOf { tiles[it].stableSince } > floor },
            sample, classic, now, cards.isNotEmpty())
        if (menu && !wasMenu) {
            menuAnchors = evidence.flatten().toSet()
            menuEnteredAt = now
        }
        // Menüde gezinirken seçim çerçevesi kayınca birkaç karo bir an aday olmaktan çıkar: menüye girildiğindeki
        // yazılardan biri hâlâ görünüyorsa menü sürer (kutular yanıp sönmez, kısa etiketler gürültü sayılmaz). Menüdeyken
        // sonradan beliren yazı (karanlık sahnenin görev yazısı, PS5 bildirimi) menüyü sürdürmez: GTA 6 "Gone Fishing"te
        // menü durumu bitmiyor, altyazı bütün oturum okunmuyordu (Mac/iPhone, Windows ile aynı kural).
        if (!menu && wasMenu && !spoken && !hudDropped && !heldByMap &&
            autos.any { auto -> auto.menu && auto.tiles.any { candidate[it] && it in menuAnchors && !tiles[it].hud } }) menu = true
        // Menüde bir şey değişmeden (gezinme, seçim) MENU_LIFE_MS geçti: menü sayılmaz, altyazı yeniden okunur
        // (Mac/iPhone, Windows ile aynı). Karanlık sahnede birlikte beliren sabit HUD yazıları da menü sanılabiliyor.
        var expired = false
        // Harita düzeni yerinde: oyuncu haritaya hareketsiz baksa da menü sürer ([MENU_LIFE_MS] dolmaz); süresi dolunca
        // liste, görev kartı ve tuş çubuğu menü dışı alanlara bölünüyordu (#1365).
        // Kâğıt kartı yerinde (#1774 g1035, Lies of P "Use Belt"): oyuncu kartı okurken hiçbir şey değişmiyor, menü
        // MENU_LIFE_MS (5 sn) dolunca bitiyor, kartın yazısı çevrilmiyordu. Kart göründükçe menü sürer (Mac/iPhone,
        // Windows ile aynı).
        if (menu && wasMenu && mapPanelNow == null && cards.isEmpty()) {
            // Menünün geçmiş listesi altyazı alanında okunuyor ([noteList]): menü yerinde, süresi dolmaz.
            val listed = listAt?.takeIf { now - it <= LIST_MS } ?: 0L
            val activity = maxOf(menuEnteredAt, menuAnchors.maxOfOrNull { tiles[it].stableSince } ?: menuEnteredAt, listed)
            if (now - activity > MENU_LIFE_MS) {
                menu = false
                menuFloor = now
                expired = true
            }
        }
        // Altyazı alanındaki yazı bulucuya girmez; menü durumunda ise (altyazı duraklar) menünün oradaki etiketleri de alan olur.
        if (!menu && inSubtitle.any { it }) {
            for (index in 0 until TILES) if (inSubtitle[index]) candidate[index] = false
            all = split(components(candidate))
        }
        // Menüde kâğıt zeminli yazı karoları da aday (#1774, eğitim kartı).
        if (menu && paper.any { it }) {
            for (index in 0 until TILES) if (paper[index]) candidate[index] = true
            all = split(components(candidate))
        }
        // Mevcut alanlar: karolarından biri hâlâ adaysa görülmüş sayılır; 700 ms görülmeyen çıkar. Menü kapanınca menü
        // alanı, karoları aday olmaktan çıktığı ilk örnekte hemen kalkar.
        for (auto in autos) if (auto.tiles.any { candidate[it] }) auto.seen = now
        // Menüde gezinirken (seçim çerçevesi kayınca) alanlar 700 ms kuralıyla korunur, kutular yanıp sönmez.
        // Menü durumu süresi dolduğu için bittiyse karoları yerinde dursa da bütün menü alanları kalkar (RegionWatcher
        // çevirilerini TV'den kaldırır). Eskiden alan aday karolarıyla yaşamaya devam ediyor, menü yazısı oyundan kalksa da
        // çevirisi ekranda kalıyordu (#1198; Mac/iPhone, Windows ile aynı).
        autos.removeAll { now - it.seen >= GONE_MS || (it.menu && !menu && (expired || it.seen != now)) }
        // Menüde tek karoluk kısa etiketler ("OFF", "ON") de alan olur.
        var components = (if (menu) menuColumns(all) else all)
            .filter { it.size >= if (menu) 1 else 2 }
            .mapNotNull { tilesOf -> regionOf(tilesOf)?.let { tilesOf to it } }
            .sortedByDescending { it.first.size }
        val limit = if (menu) MAX_MENU_AREAS else MAX_AREAS
        // Dünya yazısı elemesi (poster, plaka, tabela): menü dışında bileşen ancak arayüz kanıtıyla alan olur.
        if (!menu) {
            val inside = BooleanArray(TILES)
            components.forEach { (members, _) -> members.forEach { inside[it] = true } }
            var outside = 0
            var moving = 0
            for (index in 0 until TILES) if (!inside[index]) {
                outside++
                if (now - tiles[index].stableSince < WORLD_STABLE_MS) moving++
            }
            val cameraMoving = outside > 0 && moving >= CAMERA_MOVING_SHARE * outside
            components = components.filter { (members, _) ->
                // Kamera hareket ederken yerinde kalan yazı arayüzdür; yeni beliren yazı 600 ms sabit kalmalı.
                (!cameraMoving || members.all { now - tiles[it].stableSince >= WORLD_STABLE_MS }) &&
                    panel(members, inverse, sample)
            }
        }
        // Her alan bir örnekte en çok bir bileşenle eşleşir: en çok ortak karosu olanla (bölge kesişimi yedek). Büyük bir
        // bileşen yanındaki küçük alanı ele geçirip kendi alanı açılamıyordu (kontrol şemasının orta sütunu).
        // Önce ortak karoyla, kalanlar bölge kesişimiyle eşleşir.
        val matched = mutableSetOf<Auto>()
        val owner = HashMap<List<Int>, Auto>()
        for ((members, _) in components) {
            val shared = { auto: Auto -> members.count { it in auto.tiles } }
            autos.filter { it !in matched && shared(it) >= 0.30 * minOf(members.size, it.tiles.size.coerceAtLeast(1)) }
                .maxByOrNull { shared(it) }?.let { matched.add(it); owner[members] = it }
        }
        for ((members, region) in components) {
            if (members in owner) continue
            autos.filter { it !in matched && overlap(it.region, region) >= 0.30 }
                .maxByOrNull { overlap(it.region, region) }?.let { matched.add(it); owner[members] = it }
        }
        // Bileşenlerden birinin içinde kalan eşleşmemiş alan (birleşen menü sütununun eski parçası) ikinci kez okunmaz.
        autos.removeAll { auto -> auto !in matched && components.any { (_, region) -> overlap(region, auto.region) >= 1 - 1e-9 } }
        for ((members, region) in components) {
            val match = owner[members]
            if (match != null) {
                if (moved(match.region, region)) match.region = region
                match.tiles.clear()
                match.tiles.addAll(members)
                match.seen = now
                match.menu = menu
            } else if (autos.size < limit) {
                autos.add(Auto("auto-${++counter}", region, now, members.toMutableSet(), menu))
            }
        }
        return autos.map { it.area() }
    }

    /**
     * [RegionWatcher] alanı okudu ama yazı bulamadı ya da yazı gürültüydü: karoları bu görüntüyle reddedilir (görüntü
     * değişmedikçe aday olmaz), alan çıkar.
     */
    fun rejected(id: String): Unit = synchronized(lock) {
        val auto = autos.firstOrNull { it.id == id } ?: return
        val region = auto.region
        for (index in 0 until TILES) {
            val x = (index % COLUMNS + 0.5) / COLUMNS
            val y = (index / COLUMNS + 0.5) / ROWS
            if (index in auto.tiles || (x >= region.left && x <= region.right && y >= region.top && y <= region.bottom)) {
                tiles[index].rejected = tiles[index].last.copyOf()
                tiles[index].rejectedInk = tiles[index].lastInk.copyOf()
            }
        }
        autos.remove(auto)
    }

    /**
     * Alan okundu ve yazısı tuş ipucu ya da görev/HUD yazısı ([RegionWatcher.onAutoHud]): karoları menü için gereken
     * [MENU_COMPONENTS] bileşene sayılmaz (görüntü değişene dek). GTA 6 balık tutma sahnesinde (#1240) ipucu ve görev yazısı
     * birlikte belirip menü sanılıyordu; alan çevrilmeye devam eder (Mac/iPhone ve Windows ile aynı).
     */
    fun markHud(id: String): Unit = synchronized(lock) {
        val auto = autos.firstOrNull { it.id == id } ?: return
        for (index in auto.tiles) tiles[index].hud = true
    }

    private var dialogueAt: Long? = null

    /**
     * Altyazı alanında konuşma satırı (konuşan adıyla) okundu: ekranda menü yoktur. Menü durumu hemen biter (menü alanları
     * kalkar) ve [DIALOGUE_MS] boyunca yeniden açılmaz (#1240). Gerçek menüde (duraklatma, ayarlar, harita) altyazı
     * alanında konuşma satırı olmaz.
     */
    fun noteDialogue(now: Long = clock()): Unit = synchronized(lock) {
        // Menünün geçmiş listesi az önce okundu: konuşan adlı satır listenin satırıdır (kaydırılırken tek satır okunabilir).
        if (listAt?.let { now - it <= LIST_MS } == true) return
        dialogueAt = now
        mapHold = MapHold()
        if (!menu) return
        menu = false
        menuFloor = now
        menuAnchors = emptySet()
        autos.removeAll { it.menu }
    }

    private var listAt: Long? = null

    /**
     * Altyazı alanında menünün geçmiş listesi okundu ([Reading.isHistoryList], Sinan Bey beta.100 3380-3383): ekranda
     * menü vardır. Menü durumu liste durdukça sürer ([MENU_LIFE_MS] dolmaz; listeye bakarken menü bitip satırlar dünya
     * yazısı sayılıyor, kimi satır çevrilmiyordu) ve [LIST_MS] boyunca konuşan adlı satır ([noteDialogue]) menüyü
     * bitirmez (Mac/iPhone, Windows ile aynı).
     */
    fun noteList(now: Long = clock()): Unit = synchronized(lock) { listAt = now }

    /** Çeviri durdu ya da oturum yenilendi: alanlar ve karo durumu sıfırlanır. */
    fun reset() {
        // Kilit sırası [sample] ile aynı: önce örnek kilidi (iç içe değil).
        synchronized(sampleLock) {
            tone.reset()
            dim = false
        }
        resetLocked()
    }

    private fun resetLocked(): Unit = synchronized(lock) {
        listAt = null
        for (index in 0 until TILES) tiles[index] = Tile()
        autos.clear()
        menu = false
        menuAnchors = emptySet()
        menuFloor = null
        dialogueAt = null
        lastSample = null
        busy = false
        mapPanelSeen = null
        mapPanelNow = null
        mapHold = MapHold()
        notes.clear()
        areaLog.reset()
    }

    /**
     * Menü durumu: en az [MENU_COMPONENTS] aday bileşen aynı 300 ms içinde belirip duruyor ve bileşenlerin dışındaki
     * karoların en az %60'ı bulanık/karartılmış (menü arkasındaki oyun sahnesi). Net, hareketli sahnede kısa etiketler
     * gürültü sayılmaya devam eder. Harita düzeni (#1365, [mapPanel]) [MAP_COMPONENTS] bileşen ve [MAP_QUIET_SHARE] sakin
     * zeminle aranır; tanınan düzen panel yerinde durdukça sürer ([MapHold]) ve sürdükçe menü vardır. Düzen yoksa eşikler
     * eskisi gibi. [candidate]: bu örneğin aday karoları.
     */
    private fun isMenu(components: List<List<Int>>, sample: Sample, candidate: BooleanArray, now: Long, card: Boolean = false): Boolean {
        val inside = BooleanArray(TILES)
        components.forEach { members -> members.forEach { inside[it] = true } }
        var outside = 0
        var calm = 0
        for (index in 0 until TILES) if (!inside[index]) {
            outside++
            if (sample.deviation[index] < CALM_DEVIATION) calm++
        }
        val calmShare = if (outside == 0) 0.0 else calm.toDouble() / outside
        // Harita düzeni: keskin harita sakin zemin ve üç bileşen şartını karşılamıyor; düzen tanınınca eşikler gevşer.
        val text = { index: Int -> candidate[index] || inside[index] }
        val measured = sample.mean.size == TILES
        val found = if (components.size >= MAP_COMPONENTS && calmShare >= MAP_QUIET_SHARE && measured)
            mapPanel(text) { index ->
                sample.mean[index].toDouble() to (now - tiles[index].stableSince >= WORLD_STABLE_MS)
            } else null
        // Tanınmış düzen (beta.105, #1365): seçim değişince oyun haritayı kaydırıp karartıyor, harita karoları yerinde
        // durmadığı için tanıma 0,15-5 sn'de bir düşüyordu; düşünce liste menü dışı alanlara bölünüp hazır alanlar aynı
        // ekranı yeniden okuyordu (haritada yüzen ikiz kutular). Panel yerinde durdukça düzen sürer ([MapHold]).
        val held = mapHold.panel?.let { measured && panelHolds(it, text) { index -> sample.mean[index].toDouble() } } ?: false
        val changed = tiles.count { it.stableSince == now } >= MAP_SCENE_CHANGE * TILES
        val panel = mapHold.next(found, held, changed)
        notePanel(panel, calmShare)
        // Harita düzeni yerinde: menü sürer ([MENU_LIFE_MS] dolmaz, bileşen ve sakin zemin şartı aranmaz); oyuncu haritaya
        // hareketsiz baksa da, harita kayıp kararsa da liste, görev kartı ve tuş çubuğu menü alanı kalır (#1365).
        if (panel != null) {
            if (!menu) menuEnteredAt = now
            if (components.isNotEmpty()) menuAnchors = components.flatten().toSet()
            mapPanelNow = panel
            return true
        }
        // Kâğıt kartı (#1774) tek başına menü kanıtıdır (eğitim kartı: arka plan kararır, kart ortada).
        if (components.size < MENU_COMPONENTS && !card) return false
        if (components.isEmpty()) return false
        val settled = components.map { members -> members.maxOf { tiles[it].stableSince } }.sorted()
        val together = if (components.size < MENU_COMPONENTS) settled.last() - settled.first() <= STABLE_MS
            else (0..settled.size - MENU_COMPONENTS).any { settled[it + MENU_COMPONENTS - 1] - settled[it] <= STABLE_MS }
        if (!together) return false
        if (outside == 0 || calm < MENU_CALM_SHARE * outside) return false
        return true
    }

    /** Harita düzeninin bulunuşu ve bitişi günlüğe bir kez yazılır ([onLog]; #1365 tanısı). */
    private fun notePanel(panel: MapPanel?, calmShare: Double) {
        val seen = panel?.let { "${if (it.left) "sol" else "sağ"} ${it.width}" }
        if (seen == mapPanelSeen) return
        val ended = mapPanelSeen != null
        mapPanelSeen = seen
        if (panel != null) {
            notes.add("ekran menüsü: harita düzeni bulundu (${if (panel.left) "sol" else "sağ"} panel ${panel.width} karo, " +
                "sakin zemin %${Math.round(calmShare * 100)})")
        } else if (ended) {
            notes.add("ekran menüsü: harita düzeni bitti")
        }
    }

    /**
     * Arayüz kanıtı (panel zemini): bileşenin zemin noktaları (koyu zeminde koyu, açık zeminde açık noktalar) düz ya da
     * yarı saydam düzdür: sapması <= 22 ve karoların %70'inin zemin tonu ortak tonun ±20'sinde. Bileşenin çevresi
     * zeminden belirgin farklıysa (kutunun dikdörtgen kenarı) sapma eşiği 30'a gevşer. Doku, harita ya da sahne zemini
     * üstündeki yazı (poster, tabela) kanıt değildir.
     */
    private fun panel(members: List<Int>, inverse: BooleanArray, sample: Sample): Boolean {
        if (sample.mean.isEmpty()) return true
        // Karo başına zemin noktaları: koyu zeminli karoda koyu, açık zeminlide açık noktalar.
        class Ground(val n: Double, val sum: Double, val squares: Double) { val tone get() = sum / n }
        val grounds = members.mapNotNull { index ->
            val n = (if (inverse[index]) sample.bright[index] else sample.dark[index]).toDouble()
            if (n <= 0) null else Ground(n,
                (if (inverse[index]) sample.brightSum[index] else sample.darkSum[index]).toDouble(),
                (if (inverse[index]) sample.brightSquares[index] else sample.darkSquares[index]).toDouble())
        }
        if (grounds.isEmpty()) return false
        // Ortak ton: karoların ortanca tonu. Zemin kümesi bu tondaki karolardır (kutunun kenarına taşan harita ya da
        // yer adı karoları kümeye girmez); sapma bu kümeden ölçülür.
        val median = grounds.map { it.tone }.sorted()[grounds.size / 2]
        val same = grounds.filter { kotlin.math.abs(it.tone - median) <= PANEL_TONE }
        val sameTone = same.size >= PANEL_SAME_TONE * grounds.size
        val count = same.sumOf { it.n }
        val ground = same.sumOf { it.sum } / count
        val deviation = kotlin.math.sqrt(maxOf(0.0, same.sumOf { it.squares } / count - ground * ground))
        val set = members.toHashSet()
        val ring = members.flatMap { index ->
            val column = index % COLUMNS
            listOfNotNull(
                if (column > 0) index - 1 else null, if (column < COLUMNS - 1) index + 1 else null,
                (index - COLUMNS).takeIf { it >= 0 }, (index + COLUMNS).takeIf { it < TILES },
            )
        }.filter { it !in set }.distinct()
        val edge = ring.isNotEmpty() && ring.count { kotlin.math.abs(sample.mean[it] - ground) > 25 } >= 0.6 * ring.size
        debug?.invoke("panel ${members.size}k zemin %.0f sapma %.1f aynıTon %d/%d kenar $edge".format(ground, deviation, same.size, grounds.size))
        return sameTone && deviation <= if (edge) PANEL_EDGE_DEVIATION else PANEL_DEVIATION
    }

    /**
     * Menüde aynı sütunda (sol kenarları en çok [COLUMN_SLACK] karo farklı; iki tek satırlık bileşende aynı karo) alt alta
     * duran bileşenler arada bir boş karo satırı olsa da birleşir: dikey menünün satırları tek alanda okunur, Türkçeleri tek
     * grupta aynı yana yazılır. Satır aralığı karo boyuna denk gelince bir satır ("Settings") ayrı alana düşüp kendi başına
     * yerleşiyordu (#1339). Mac/iPhone ve Windows aynı.
     */
    internal fun menuColumns(list: List<List<Int>>): List<List<Int>> {
        val groups = list.map { it.toMutableList() }.toMutableList()
        var changed = true
        while (changed) {
            changed = false
            loop@ for (i in groups.indices) for (j in i + 1 until groups.size) {
                val aRows = groups[i].map { it / COLUMNS }
                val bRows = groups[j].map { it / COLUMNS }
                val aLeft = groups[i].minOf { it % COLUMNS }
                val bLeft = groups[j].minOf { it % COLUMNS }
                // Tek satırlık iki bileşende (ortalı başlık ve alt başlığı) sol kenar aynı karoda olmalı.
                val slack = if (aRows.max() > aRows.min() || bRows.max() > bRows.min()) COLUMN_SLACK else 0
                if (kotlin.math.abs(aLeft - bLeft) > slack || aRows.min() > bRows.max() + 2 || bRows.min() > aRows.max() + 2) continue
                val union = groups[i] + groups[j]
                if (regionOf(union) == null) continue
                groups[i] = union.toMutableList()
                groups.removeAt(j)
                changed = true
                break@loop
            }
        }
        return groups
    }

    /** Genişletilmiş bölgeleri kesişen bileşenler birleşir; birleşimi çok büyük olan ayrı kalır. */
    internal fun joined(list: List<List<Int>>): List<List<Int>> {
        val groups = list.map { it.toMutableList() }.toMutableList()
        var changed = true
        while (changed) {
            changed = false
            loop@ for (i in groups.indices) for (j in i + 1 until groups.size) {
                val a = regionOf(groups[i]) ?: continue
                val b = regionOf(groups[j]) ?: continue
                if ((a.right <= b.left || b.right <= a.left || a.bottom <= b.top || b.bottom <= a.top) &&
                    !sameRow(groups[i], groups[j])) continue
                val union = groups[i] + groups[j]
                if (regionOf(union) == null) continue
                groups[i] = union.toMutableList()
                groups.removeAt(j)
                changed = true
                break@loop
            }
        }
        return groups
    }

    /**
     * Aynı karo satırındaki bileşenler (menü şeridinin sekmeleri) iki boş karoya kadar birleşir: seçili sekme renkli olduğu
     * için aday olmuyor, iki yanındaki alanlar onu ortadan kesiyordu ("MAP" → "M", #859). İki bileşen de en az iki karo
     * genişse (sekme adları; seçili sekme üç karo olabilir) üç boş karoya kadar ([WIDE_ROW_REACH]); tek karoluk tekerlek
     * etiketleri ayrı kalır.
     */
    internal fun sameRow(a: List<Int>, b: List<Int>): Boolean {
        val aRows = a.map { it / COLUMNS }
        val bRows = b.map { it / COLUMNS }
        if (aRows.min() > bRows.max() || bRows.min() > aRows.max()) return false
        val aColumns = a.map { it % COLUMNS }
        val bColumns = b.map { it % COLUMNS }
        val wide = aColumns.max() - aColumns.min() >= 1 && bColumns.max() - bColumns.min() >= 1
        val reach = if (wide) WIDE_ROW_REACH else ROW_REACH
        return aColumns.min() <= bColumns.max() + reach && bColumns.min() <= aColumns.max() + reach
    }

    private fun moved(old: CropRegion, new: CropRegion): Boolean {
        val dx = 1.0 / COLUMNS - 1e-9
        val dy = 1.0 / ROWS - 1e-9
        return kotlin.math.abs(old.left - new.left) >= dx || kotlin.math.abs(old.right - new.right) >= dx ||
            kotlin.math.abs(old.top - new.top) >= dy || kotlin.math.abs(old.bottom - new.bottom) >= dy
    }

    /** Sınır kutusu yarım karo genişletilmiş bölge; ekranın %35'inden büyük bileşen (sahne dokusu) için null. */
    private fun regionOf(members: List<Int>): CropRegion? {
        val columns = members.map { it % COLUMNS }
        val rows = members.map { it / COLUMNS }
        val width = columns.max() - columns.min() + 1
        val height = rows.max() - rows.min() + 1
        if (width.toDouble() * height / TILES > MAX_COVER) return null
        return CropRegion(
            top = ((rows.min() - 0.5) / ROWS).coerceIn(0.0, 1.0),
            bottom = ((rows.max() + 1.5) / ROWS).coerceIn(0.0, 1.0),
            // Yatayda bir karo: satırın ucu (son harf, tuş simgesi) karonun dışına taşabiliyor.
            left = ((columns.min() - 1.0) / COLUMNS).coerceIn(0.0, 1.0),
            right = ((columns.max() + 2.0) / COLUMNS).coerceIn(0.0, 1.0),
        )
    }

    /**
     * Kâğıt kartları (#1774): düz kâğıt karolarının bileşeni ekranın kenarına değmez, en az [PAPER_CARD_COLUMNS] x
     * [PAPER_CARD_ROWS] karo, dikdörtgeninin en az [PAPER_CARD_FILL]'i kâğıt, içinde en az [PAPER_CARD_TILES] yazılı kâğıt
     * karosu var ve çevresi kâğıttan belirgin koyu. Gökyüzü ve duvar ilanı bu şartları karşılamaz (kenara değer ya da çevresi
     * açık). Dönen bileşen kartın yazılı karolarıdır. Mac/iPhone ve Windows ile aynı.
     */
    private fun paperCards(surface: BooleanArray, text: BooleanArray, sample: Sample): List<List<Int>> {
        if (sample.mean.size != TILES) return emptyList()
        return components(surface).mapNotNull { members ->
            val columns = members.map { it % COLUMNS }
            val rows = members.map { it / COLUMNS }
            val left = columns.min(); val right = columns.max(); val top = rows.min(); val bottom = rows.max()
            val area = (right - left + 1) * (bottom - top + 1)
            if (area > MAX_COVER * TILES) return@mapNotNull null
            if (left < 1 || top < 1 || right > COLUMNS - 2 || bottom > ROWS - 2 || right - left + 1 < PAPER_CARD_COLUMNS ||
                bottom - top + 1 < PAPER_CARD_ROWS || members.size < PAPER_CARD_FILL * area) return@mapNotNull null
            val written = mutableListOf<Int>()
            for (row in top..bottom) for (column in left..right) if (text[row * COLUMNS + column]) written.add(row * COLUMNS + column)
            if (written.size < PAPER_CARD_TILES) return@mapNotNull null
            val tone = members.sumOf { sample.mean[it].toDouble() } / members.size
            var ring = 0
            var darker = 0
            for (row in top - 1..bottom + 1) for (column in left - 1..right + 1) {
                if (row != top - 1 && row != bottom + 1 && column != left - 1 && column != right + 1) continue
                ring++
                if (sample.mean[row * COLUMNS + column] <= tone - PAPER_CARD_CONTRAST) darker++
            }
            if (darker < PAPER_CARD_RING * ring) null else written
        }
    }

    /** Aday karoların bileşenleri: 4-komşuluk, ayrıca aynı satırda arada en çok bir boş karo. */
    private fun components(candidate: BooleanArray): List<List<Int>> {
        val seen = BooleanArray(TILES)
        val result = mutableListOf<List<Int>>()
        val stack = ArrayDeque<Int>()
        for (start in 0 until TILES) {
            if (!candidate[start] || seen[start]) continue
            val members = mutableListOf<Int>()
            seen[start] = true
            stack.addLast(start)
            while (stack.isNotEmpty()) {
                val index = stack.removeLast()
                members.add(index)
                val column = index % COLUMNS
                val row = index / COLUMNS
                val next = intArrayOf(
                    if (column > 0) index - 1 else -1, if (column < COLUMNS - 1) index + 1 else -1,
                    if (column > 1) index - 2 else -1, if (column < COLUMNS - 2) index + 2 else -1,
                    if (row > 0) index - COLUMNS else -1, if (row < ROWS - 1) index + COLUMNS else -1,
                )
                for (n in next) if (n >= 0 && candidate[n] && !seen[n]) {
                    seen[n] = true
                    stack.addLast(n)
                }
            }
            result.add(members)
        }
        return result
    }
}

/** Otomatik alanda okunan yazı gürültü mü (sayaç, saat, para, tek sözcüklük etiket). Windows ve Mac ile aynı kurallar. */
object ScreenTextNoise {
    /**
     * Menüde güveni düşük okuma (#1365): yazı tanıma satırdan en çok [UNSURE_CONFIDENCE] kadar emin ve satır arayüz
     * sözlüğünde yok. Bozuk okumalar ("scarch rol the onuin Ape", "AUD MARNER SET DESTINATION") paketle eşleşmeyip çeviri
     * motoruna gidiyor, saçma çeviriler çıkıyordu ("Onur ape'de arama yap"). Kayıtlı okumalarda 0,5 güvenli satırların
     * çoğu bozuk ("Earpc", "NAOE", "Stetahus"); sözlükteki etiket ("EXIT") güvensiz de olsa çevrilir. Mac/iPhone ve
     * Windows aynı.
     */
    const val UNSURE_CONFIDENCE = 0.5

    /**
     * Bozuk okuma: güveni 0,5'ten düşük ya da harflerinin %30'undan fazlası tuhaf sözcüklerde (ilk harften sonra büyük ve
     * küçük harf karışık: "onUrn"; harfle simge karışık: "Ap#e"). Ekran yazısında (otomatik alan, hazır yardım/mesaj
     * alanı; #1365 beta.105) menü durumundan bağımsız atılır. Mac/iPhone (ScreenTextNoise.isGarbled) aynı.
     */
    fun isGarbled(line: TextLine): Boolean {
        line.confidence?.let { if (it < 0.5f) return true }
        val words = IconText.plain(line.text).split(' ').filter { it.isNotEmpty() }
        val letters = words.sumOf { word -> word.count { it.isLetter() } }
        if (letters <= 0) return false
        val odd = words.filter { word ->
            val body = word.trim { it in ".,:;!?()[]'’\"/" }
            val mixedCase = body.split('-').any { isMixedCase(it) }
            val mixedSymbols = body.any { it.isLetter() } && body.any { !it.isLetter() && !it.isDigit() && it !in "-'’&" }
            mixedCase || mixedSymbols
        }.sumOf { word -> word.count { it.isLetter() } }
        return odd > 0.3 * letters
    }

    /**
     * İlk harften sonra büyük ve küçük harf karışık ("MelFaming"): yazı tanımanın uydurduğu sözcük. Tireli sözcüğün her
     * parçasına ayrı bakılır ("In-World"), "Mc"/"Mac" ile başlayan ad olağandır ("McKittrick", "MacDonald"). Mac
     * (ScreenTextNoise.isMixedCase) ve Windows (ScreenTextNoise.IsMixedCase) ile aynı.
     */
    internal fun isMixedCase(part: String): Boolean {
        val tail = part.drop(1).filter { it.isLetter() }
        if (tail.none { it.isUpperCase() } || tail.none { it.isLowerCase() }) return false
        return !mcName.matches(part)
    }

    private val mcName = Regex("^Ma?c\\p{Lu}\\p{Ll}+(['’]s)?$")

    /**
     * Ayar değerinin sonundaki sayaç ("On 3 / 3", "Off 1 / 4": seçeneğin sırası) atılmış hali; sayacın önünde en az iki harf
     * yoksa ("1 / 4") metin olduğu gibi. Sayaç yüzünden "On" ve "Off" saat sayılıyor, ayar değerleri çevrilmiyordu.
     */
    internal fun withoutCounter(text: String): String {
        val match = counter.find(text) ?: return text
        val head = text.substring(0, match.range.first)
        return if (head.count { it.isLetter() } >= 2) head else text
    }

    private val counter = Regex("\\s+\\d+\\s*/\\s*\\d+\\s*$")

    fun isUnsure(line: TextLine): Boolean {
        val confidence = line.confidence ?: return false
        if (confidence > UNSURE_CONFIDENCE) return false
        return UiCommands.translateLabelLoosely(IconText.plain(line.text).trim(' ')) == null
    }

    /**
     * [menu]: menü durumunda kısa etiketler ("OFF", "Map") de çevrilir; yalnız sayı/simge/noktalama olan etiketler
     * ("40", "0", "x3", "100%") her durumda gürültüdür.
     */
    fun isNoise(text: String, menu: Boolean = false): Boolean {
        val plain = withoutCounter(text.filter { it != ButtonIcons.MARKER })
        val letters = plain.count { it.isLetter() }
        if (menu) return letters == 0 || (letters <= 1 && plain.any { it.isDigit() })
        if (letters < 8) return true
        if (plain.count { it.isDigit() } > letters / 2) return true
        val words = plain.split(Regex("\\s+")).count { token -> token.count { it.isLetter() } >= 2 }
        if (words < 2) return true
        if (plain.none { it.isLowerCase() } && words < 3) return true
        return false
    }
}

/**
 * Otomatik ekran yazısının satır temizliği (gerçek GTA 6 karelerinden; Windows ve Mac ile aynı kurallar):
 * - Kiril/Yunan benzer harfler Latin'e döner ("Мар" → "Map"; yazı tanıma menüde böyle okuyor).
 * - Güveni 0,5'ten düşük ya da harflerinin %30'undan fazlası tuhaf (Latin dışı) satır çevrilmez.
 * - Satır başındaki menü simgesi okuması ("• Store", "? Help", "pi Settings") ve kısa etiketin sonundaki simge çöpü
 *   ("ADD MARKER O", "RADIO CONTROLS •") çeviriye taşınmaz; tuş adları (L3, R1) kalır.
 * - Menü dışında: yalnız büyük harfli, kısa ve gövdesiz satırlar (yer adı "KELI", yayıncı logosu "GAMING",
 *   "REPUBLIC OF") atılır; küçük harfli gövdesi olan kutunun başlığı ("ROB VICKI'S BOSS") kalır. Haritanın kartında
 *   ([MissionCard]) tanınan satırlar kalır: kartın kısa ayrıntı etiketleri ("BUY IN", "RATING") atılıyor, başlıkla açıklama
 *   arasındaki satırlar düşünce kart bölünüyordu (#1717; Mac ve Windows bu süzgeci uygulamıyor).
 */
object AutoText {
    private val keyNames = Regex("^(?:[LR][123]?|[LR]B|[LR]T|△|□|○|✕)$")
    private val dimension = Regex("^[0-9][A-Za-z]$")
    private val shortWords = setOf("OF", "TO", "ON", "UP", "IN", "IT", "AT", "BY", "OR", "GO", "NO", "MY", "ME", "US", "WE",
        "BE", "DO", "SO", "AN", "AS", "IS", "A", "I")

    /** [place]: alanın karedeki yeri (satır kutuları alana oranlı); kart ölçütleri kareye oranla çalışır. */
    fun clean(reading: Reading, menu: Boolean, place: TextBox? = null, tally: ReadTally? = null): Reading {
        val lines = reading.lines.mapNotNull { line(it, menu, tally) }
        val card = if (menu || lines.any { it.box == null }) emptySet() else MissionCard.find(lines, place).flatMap { it.all }.toSet()
        val body = lines.any { l -> l.text.any { it.isLowerCase() } && l.text.count { it.isLetter() } >= 8 }
        // Alandaki satırların yarısından alçak, büyük harfli satır logo ya da marka yazısıdır ("REPUBLIC OF GAMERS").
        val heights = lines.mapNotNull { l -> l.box?.let { it.bottom - it.top } }.sorted()
        val median = if (heights.size >= 3) heights[heights.size / 2] else null
        return Reading(lines.filterIndexed { i, l ->
            val small = median != null && l.box != null && l.box.bottom - l.box.top < 0.5 * median && l.text.none { it.isLowerCase() }
            (i in card || isPrompt(l.text) || (!small && keep(l.text, menu, body))).also { kept -> if (!kept) tally?.drop("logo", l.text) }
        })
    }

    private fun isLatin(c: Char) = c in 'A'..'Z' || c in 'a'..'z' || c in "ÀÁÂÃÄÅÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝàáâãäåçèéêëìíîïñòóôõöùúûüýÿĞğİıŞş"

    /** [tally]: atılan satır hangi süzgeçte atıldı (#1774 tanısı; davranış değişmez). */
    private fun line(line: TextLine, menu: Boolean, tally: ReadTally? = null): TextLine? {
        // Eğik ya da perspektifli satır (sözcüklerin dikey ortaları tek yöne kayıyor) oyun dünyasındadır (poster, tabela).
        // Menüde aranmaz: menü arayüzdür, yazı tanıma uzun satırın sözcük kutularını biraz oynatır (GTA 6 haritasındaki görev
        // açıklamasının orta satırı eğik sayılıp atılıyordu). Ölçüt Mac/iPhone'daki ambalaj yazısının eğiklik ölçütü
        // ([PackageText.isTilted], kayma sözcük boyunun 0,35'i): önceki 0,15 sınırı düz kartın satırlarını da atıyordu
        // (#1717, GTA 6 portreli harita kartı: başlık ve açıklamanın ikinci satırı sözcük kutuları %17-21 kaydığı için
        // çevrilmiyordu; Mac'te çevriliyordu).
        if (!menu && PackageText.isTilted(line.words)) return null.also { tally?.drop("eğik", line.text) }
        var text = LatinLookalikes.latin(line.text)
        val letters = text.filter { it.isLetter() }
        if (letters.isNotEmpty() && letters.count { !isLatin(it) } > 0.3 * letters.length) return null.also { tally?.drop("tuhaf harf", line.text) }
        val tokens = text.split(' ').filter { it.isNotEmpty() }.toMutableList()
        var before = 0
        var after = 0
        // Baştaki simge okuması: en çok iki karakter, ardından büyük harfle başlayan sözcük; kısa etikette. Rakamla başlayan
        // harfli parça ("2D VIEW", "3D") sözcüktür.
        if (tokens.size in 2..6 && tokens[0].length <= 2 && ButtonIcons.MARKER !in tokens[0] && !keyNames.matches(tokens[0]) &&
            !dimension.matches(tokens[0]) &&
            tokens[0].uppercase() !in shortWords && tokens[1].first().isUpperCase()) {
            before = text.indexOf(tokens[1])
            tokens.removeAt(0)
        }
        // Sondaki simge çöpü: en çok iki karakter, tuş adı ya da kısa sözcük değil, önünde büyük harfli etiket.
        if (tokens.size >= 2) {
            val last = tokens.last()
            val label = tokens.dropLast(1).joinToString(" ")
            if (last.length <= 2 && ButtonIcons.MARKER !in last && !keyNames.matches(last) && last.uppercase() !in shortWords &&
                label.filter { it.isLetter() }.let { it.isNotEmpty() && it.all { c -> c.isUpperCase() } }) {
                after = text.length - text.lastIndexOf(last)
                tokens.removeAt(tokens.size - 1)
            }
        }
        val cleaned = tokens.joinToString(" ")
        // Güveni düşük okuma çevrilmez; arayüz sözlüğünde birebir olan kısa etiket ("1 Мар" → "Map") yine de kalır.
        if ((line.confidence ?: 1f) < 0.5f && UiCommands.translateLabelLoosely(cleaned) == null) return null.also { tally?.drop("düşük güven", line.text) }
        if (before == 0 && after == 0) return line.copy(text = text)
        // Kutunun atılan kısmı daraltılır (stil örneklemesi simgeyi yazı saymasın): sözcük kutuları biliniyorsa kalan ilk ve
        // son sözcüğün kenarına, yoksa karakter oranıyla. Karakter oranı geniş simgede kutuyu simgenin içinde bırakıyordu
        // (#1717: portreli kartın başlığı "* HIT CASA DE EMPEÑO" okununca örtü kişi resmine biniyordu).
        val words = line.words?.sortedBy { it.box.left }
        val count = text.split(' ').count { it.isNotEmpty() }
        val box = line.box?.let { b ->
            if (words != null && words.size == count && count >= 2) {
                TextBox(if (before > 0) words[1].box.left else b.left, b.top,
                    if (after > 0) words[words.size - 2].box.right else b.right, b.bottom)
            } else {
                val total = text.length.coerceAtLeast(1)
                val w = b.right - b.left
                TextBox(b.left + w * before / total, b.top, b.right - w * after / total, b.bottom)
            }
        }
        text = cleaned
        return line.copy(text = text, box = box, words = null, icons = null)
    }

    /**
     * Tuş ipucu ("THROW (R2)", "RECENTER L3", "DROP", "PUT DOWN", simgeli "DIVE ￼"): kısa ve büyük harfli olsa da logo ya da
     * yer adı değildir, atılmaz. #1897 (CS-6C2Y28, Android beta.131, GTA 6, "Tuş ipuçlarını da çevir" açık): sağ alttaki
     * tuş ipuçları menü dışında bu süzgeçte atılıyor, hiç çevrilmiyordu; Mac ve Windows otomatik alanda tuşlu etiketleri
     * zaten tutuyor. Ölçüt: simge işareti, tuş adıyla ipucu kalıbı ([ButtonPrompts.isPrompt], [ButtonPrompts.isBarPiece]) ya da
     * arayüz sözlüğündeki bir komut ([UiCommands.translateCommand]).
     */
    internal fun isPrompt(text: String): Boolean {
        val trimmed = text.trim()
        if (trimmed.isEmpty() || trimmed.none { it.isLetter() }) return false
        return ButtonIcons.MARKER in trimmed || ButtonPrompts.isPrompt(trimmed) || ButtonPrompts.isBarPiece(trimmed) ||
            UiCommands.translateCommand(trimmed) != null
    }

    private fun keep(text: String, menu: Boolean, body: Boolean): Boolean {
        val plain = text.filter { it != ButtonIcons.MARKER }
        // Menüde kısa etiketler çevrilir; ama zaten Türkçe olan tek sözcük (yayın arayüzündeki "Canli") çevrilmez.
        if (menu) return !ScreenTextNoise.isNoise(plain, menu = true) && !TurkishText.isKnownWord(plain.trim('•', ' ', '·'))
        if (plain.any { it.isLowerCase() }) return true
        val letters = plain.count { it.isLetter() }
        val words = plain.split(Regex("\\s+")).count { token -> token.count { it.isLetter() } >= 2 }
        return letters >= 8 && words >= 2 && (words >= 3 || body)
    }
}

/**
 * Otomatik ekran yazısının önerdiği alan sayısı, günlüğe (#1654 tanısı: olay geçtikten sonra gönderilen günlükte ekran
 * yazısının o an kaç alan bulduğu görünmüyordu). Sayı ya da menü/harita durumu değişince, en çok [INTERVAL_MS]'de bir;
 * açılıştaki "0 alan" yazılmaz. Mac/iPhone (AutoAreaLog, ScreenTextDetector.swift) ve Windows (AutoAreaLog,
 * ScreenTextDetector.cs) aynı metin.
 */
class AutoAreaLog {
    private var last: String? = null
    private var at: Long? = null

    fun line(count: Int, menu: Boolean, map: Boolean, now: Long): String? {
        val line = text(count, menu, map)
        if (line == last) return null
        if (last == null && count == 0) {
            last = line
            return null
        }
        val previous = at
        if (previous != null && now >= previous && now - previous < INTERVAL_MS) return null
        last = line
        at = now
        return line
    }

    /** Oturum sıfırlandı: sonraki açılıştaki "0 alan" yine yazılmaz. */
    fun reset() {
        last = null
        at = null
    }

    companion object {
        const val INTERVAL_MS = 5_000L

        fun text(count: Int, menu: Boolean, map: Boolean): String =
            "otomatik ekran yazısı: $count alan" + (if (menu) ", menü" else "") + (if (map) ", harita düzeni" else "")
    }
}
