// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.core

import kotlin.math.abs

/** Telefon açıkken alınan kare ve o karedeki telefonun pozu. Kare kopyadır; çağrıdan sonra da geçerlidir. */
class PhoneCapture(val image: PhoneImage, val pose: GamePhoneGeometry.Pose) {
    val region: CropRegion get() = pose.bounds
}

/**
 * Tek telefon açılışının son karesi, okunmuş balonları ve birebir çevirileri. Ana altyazı ve elle seçilen bölgeler kendi
 * saatlerinde kalır. Telefon kapanınca bu oturum tekrar kullanılmaz (Mac/iPhone PhoneRegionSession.swift, Windows
 * RegionWatcher.Phone.cs ile aynı kurallar).
 *
 * Android'de kare yalnız izleyicinin telefonu bulduğu örneklerde kopyalanır ([GamePhoneTracker.INTERVAL_MS]); her
 * [PhoneCapture] telefonun o karede görüldüğü anlamına gelir, ayrıca yeniden aranmaz. [observe] ve [close] kare iş
 * parçacığından, [visit] ek alanların iş parçacığından çağrılır.
 */
internal class PhoneRegionSession(
    private val reader: (GamePhoneReader.Flat) -> Reading,
    private val translator: TextTranslator,
    private val sender: RegionSender,
    /** "GTA 6 Telefon Mesajları: Yanda Panel / Balonların Üstünde" ve panelin yazı boyu; her gönderide okunur. */
    private val panel: () -> PhonePanelOptions = { PhonePanelOptions() },
    /** Telefonun açılışları arasında kalan çeviriler ve panelin yazı boyu ([PhoneMemory]); izleyici verir. */
    private val memory: PhoneMemory = PhoneMemory(),
) {
    companion object {
        const val ID = SubtitleServer.GAME_PHONE_ID
        const val INTERVAL_MS = 450L

        /**
         * İzleyici telefonu kapattıktan sonra TV'deki telefon kutusu bu kadar süre (ms) kalır: telefon aynı yerde yeniden
         * açılırsa kutu kaldırılıp yeniden gönderilmez, aynı düzen yinelenmez (#1385 CS-3XU7G3, CS-J2BUG2: telefon 1,0–1,1 sn'de
         * kapanıp 0,7 sn sonra yeniden açılıyor, kutu her seferinde silinip geri geliyordu). Telefonun yerindeki sahne
         * değiştiyse ([GamePhoneTracker.gone], telefon indirildi) beklenmez. Mac/iPhone ve Windows ile aynı.
         */
        const val CLOSE_HOLD_MS = 1500L

        /**
         * Gönderilecek düzen: Yanda Panel'de telefonun mesajları yanındaki sohbet panelinde ([ScreenPhoneCard.layout]; ana
         * ekran yazıları yerinde kalır), Balonların Üstünde'de her çeviri kendi balonunun yerinde (çevirisi aslıyla aynı
         * olanlar atılır). Telefonun yeri bilinmiyorsa balonlar yerinde kalır (Mac: PhoneRegionSession.arranged).
         */
        /**
         * Sohbet karşılaştırmasının bir satırı: grubun yazısı, düz ekrandaki yeri (yoksa karedeki kutusu), rolü ve aynı
         * birimde satır yüksekliği; [xScale] yatay farkı dikey birime çevirir.
         */
        data class ChatRow(val text: String, val spot: TextBox, val role: ScreenPhoneCard.Role?, val lineHeight: Double,
                           val xScale: Double)

        /**
         * Aynı sohbetin eksik okuması: kalan gruplar aynı sırada ve yerinde, fakat biri düşmüş, kesilmiş ya da komşusuyla
         * birleşmiş (X, 28 Kas, beta.107; Windows: RegionWatcher.WorsePhoneChatRead). Yeni mesaj veya kaydırma geçer.
         */
        fun worseChatRead(current: List<ChatRow>, previous: List<ChatRow>): Boolean {
            // Sohbet listesinin satırları da (kişi + önizleme) aynı kuralla korunur: satır düşüyor, iki satır birleşiyordu.
            fun isBubble(row: ChatRow): Boolean {
                val role = row.role ?: return true
                return role.isBubble || role == ScreenPhoneCard.Role.CONTACT || role == ScreenPhoneCard.Role.PREVIEW
            }
            fun isChat(row: ChatRow) = isBubble(row) || row.role == ScreenPhoneCard.Role.HEADER ||
                row.role == ScreenPhoneCard.Role.NOTE || row.role == ScreenPhoneCard.Role.HEADING
            if (current.isEmpty() || previous.none(::isBubble) || !previous.all(::isChat) || !current.all(::isChat)) return false
            // Gösterilen balonun içinde kalan eksik parça: başı, sonu ya da ortası okunmamış; ortadaki satır düşünce balon iki
            // parçaya bölünür (X, 28 Kas, beta.107: uzun ilk mesaj her okumada başka satırdan başlıyordu, "in the Keys…").
            fun fragment(row: ChatRow, index: Int): Boolean {
                val prior = previous[index]
                if (!isBubble(row) || !isBubble(prior)) return false
                val limit = PhoneSteady.POSITION_SHARE * prior.lineHeight
                return row.spot.top >= prior.spot.top - limit && row.spot.bottom <= prior.spot.bottom + limit &&
                    row.spot.left < prior.spot.right && row.spot.right > prior.spot.left &&
                    PhoneSteady.truncatedReading(row.text, prior.text)
            }
            var next = 0
            var fragmentOf = -1
            var worse = current.size < previous.size
            for (row in current) {
                if (fragmentOf >= 0 && fragment(row, fragmentOf)) continue
                fragmentOf = -1
                var matched = false
                while (next < previous.size && !matched) {
                    val prior = previous[next]
                    val limit = PhoneSteady.POSITION_SHARE * prior.lineHeight
                    val xLimit = limit / maxOf(0.1, prior.xScale)
                    val sameTop = abs(row.spot.top - prior.spot.top) <= limit
                    val samePlace = abs(row.spot.left - prior.spot.left) <= xLimit || abs(row.spot.right - prior.spot.right) <= xLimit
                    if (sameTop && samePlace && PhoneSteady.sameReading(row.text, prior.text)) {
                        matched = true
                    } else if (fragment(row, next)) {
                        matched = true
                        worse = true
                        fragmentOf = next
                    } else if (isBubble(row) && isBubble(prior) && sameTop && next + 1 < previous.size && isBubble(previous[next + 1]) &&
                        PhoneSteady.mergedReading(row.text, prior.text, previous[next + 1].text)) {
                        matched = true
                        worse = true
                        next++
                    }
                    next++
                }
                if (!matched) return false
            }
            return worse
        }

        /** Gösterilen ve okunan sayfa kartlı, okuma aynı yazının başka bölünüşü ([PhoneSteady.resplitCards]). */
        fun resplitCards(current: List<ChatRow>, previous: List<ChatRow>): Boolean =
            PhoneSteady.pageKind(previous.map { it.role }) == PhoneSteady.PageKind.CARDS &&
                PhoneSteady.pageKind(current.map { it.role }) == PhoneSteady.PageKind.CARDS &&
                PhoneSteady.resplitCards(previous.map { it.text }, current.map { it.text })

        fun arranged(items: List<ScreenTranslation.Item>, pose: GamePhoneGeometry.Pose?, aspect: Double,
                     options: PhonePanelOptions, line: Double? = null): List<ScreenTranslation.Item> {
            if (!options.enabled || pose == null || items.isEmpty()) return items.filter { !it.unchanged }
            val handset = ScreenPhoneCard.Handset(pose, aspect)
            // Hizalı panelde balonlar da panelin sabit telefon eksenini izler (Windows ile aynı).
            val anchored = items.map { item ->
                val placement = item.phone
                if (placement != null && placement.role.isBubble) item.copy(box = handset.frameBox(placement.spot)) else item
            }
            return ScreenPhoneCard.layout(anchored, handset, options.textScale, line).filter { !it.unchanged }
        }

        /**
         * Aynı balon ekranda yerini izler, ama küçük OCR kutu farkları yazı boyunu ve satır kırılımını, renk örneği de
         * zemini sürekli değiştirmesin: genişlik %5'ten, yükseklik %10'dan, satır yüksekliği %15'ten az oynadıysa ve
         * renkler 16 basamaktan yakınsa son gönderilen değer kalır. Aynı yerde iki eş mesaj varsa ayırt edilemez,
         * dokunulmaz (Windows RegionWatcher.StablePhoneBlocks ile aynı).
         */
        fun steady(items: List<ScreenTranslation.Item>, previous: List<ScreenTranslation.Item>): List<ScreenTranslation.Item> =
            items.map { item ->
                // Aynı balon ([PhoneSteady.match]: aynı çeviri, OCR'la biraz farklı okunsa da aynı mesaj) ilk okunuşunu ve
                // tarafını (gelen/giden/not) korur: bir harf ya da hiza oynadı diye gönderi yenilenmez (Mac ile aynı).
                val before = PhoneSteady.match(item, previous) ?: return@map item
                var box = item.box
                val width = box.right - box.left
                val height = box.bottom - box.top
                val oldWidth = before.box.right - before.box.left
                val oldHeight = before.box.bottom - before.box.top
                if (oldWidth > 0 && abs(width - oldWidth) <= oldWidth * 0.05) box = box.copy(right = minOf(1.0, box.left + oldWidth))
                if (oldHeight > 0 && abs(height - oldHeight) <= oldHeight * 0.10) box = box.copy(bottom = minOf(1.0, box.top + oldHeight))
                val line = if (abs(item.lineHeight - before.lineHeight) <= before.lineHeight * 0.15) before.lineHeight else item.lineHeight
                var surface = item.surface
                val old = before.surface
                // Örnek alınamayan turda balonun son ölçülen rengi korunur: önceden yedek renge (turuncu) düşüyordu (X, 28 Kas,
                // beta.107).
                if (old != null && old != GamePhonePalette.neutral && (surface == null || surface == GamePhonePalette.neutral)) {
                    surface = old
                } else if (surface != null && old != null && old != GamePhonePalette.neutral) {
                    // Ön ve arka renk ayrı ayrı: seçimin gerçek yazı/zemin rengi değişimi korunur.
                    // Yazı rengi zeminin aynı yanında kaldıysa eskisi kalır (örnek bir siyah bir koyu gri okunuyordu); seçimde
                    // (siyahtan beyaza) değişim izlenir.
                    val ink = nearColor(surface.foreground, old.foreground, 16) ||
                        PhoneSteady.sameInk(surface.foreground, old.foreground, surface.background)
                    surface = surface.copy(
                        foreground = if (ink) old.foreground else surface.foreground,
                        background = if (nearColor(surface.background, old.background, 16)) old.background else surface.background,
                    )
                    // İki ayrı okunur paletin karışımı kontrastı düşürebilir: o zaman güncel çift kullanılır.
                    if (surface != old && surface != item.surface && contrast(surface.background, surface.foreground) < 4.5) surface = item.surface
                }
                var phone = item.phone
                val kept = before.phone
                if (phone != null && kept != null) {
                    // Yanıt seçeneği gönderilmiş mesaja dönüşünce yeni rol geçer (Windows ile aynı).
                    if (phone.role.isBubble && kept.role.isBubble && phone.role != ScreenPhoneCard.Role.OPTION &&
                        kept.role != ScreenPhoneCard.Role.OPTION) phone = phone.copy(role = kept.role)
                    val slack = PhoneSteady.POSITION_SHARE * before.lineHeight
                    if (abs(phone.spot.top - kept.spot.top) <= slack &&
                        abs(phone.spot.left - kept.spot.left) * ScreenPhoneCard.Handset.SCREEN_SHAPE <= slack) phone = phone.copy(spot = kept.spot)
                }
                item.copy(source = before.source, box = box, lineHeight = line, surface = surface, phone = phone)
            }

        /** Kanallar en çok [tolerance] farklı (palet sekizli basamaklara yuvarlar; bir basamak sıkıştırma titreşimidir). */
        fun nearColor(a: String, b: String, tolerance: Int): Boolean {
            if (a == b) return true
            if (a.length != 7 || b.length != 7) return false
            for (i in 1 until 7 step 2) {
                val x = a.substring(i, i + 2).toIntOrNull(16) ?: return false
                val y = b.substring(i, i + 2).toIntOrNull(16) ?: return false
                if (abs(x - y) > tolerance) return false
            }
            return true
        }

        /** WCAG 2 kontrast oranı (1–21). */
        fun contrast(a: String, b: String): Double {
            fun luminance(hex: String): Double {
                val value = hex.removePrefix("#").toIntOrNull(16) ?: 0
                fun linear(n: Int): Double {
                    val c = n / 255.0
                    return if (c <= 0.03928) c / 12.92 else Math.pow((c + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear((value shr 16) and 0xff) + 0.7152 * linear((value shr 8) and 0xff) + 0.0722 * linear(value and 0xff)
            }
            val x = luminance(a)
            val y = luminance(b)
            return (maxOf(x, y) + 0.05) / (minOf(x, y) + 0.05)
        }
    }

    private class Bubble(val group: ScreenTranslation.Group, val style: TextSurface)

    /** [lines]: okumanın satırları (düz ekrandaki yerleriyle); yalnız günlük için ([PhoneRowsLog.bottomRead]). */
    private class Page(
        val region: CropRegion, val signature: ByteArray, val pixels: GamePhonePage, val bubbles: List<Bubble>,
        val lines: List<TextLine> = emptyList(),
    )

    private class Anchor(val prefix: String, val x: Double, val y: Double)

    @Volatile private var latest: PhoneCapture? = null
    @Volatile private var closed = false
    private var lastPass: Long? = null
    private var page: Page? = null
    private var rendered: List<ScreenTranslation.Item> = emptyList()
    private var nextBubble = 0
    private var anchors: List<Anchor> = emptyList()
    private var needsWork = false
    private var emptyOnce = false
    private val rescue = TailRescue()
    /** Çevirisi tam gösterilen son sayfa: tek okumalık OCR sapmasını gerçek değişiklikten ayırmak için. */
    private var shownPage: Page? = null
    /** Son okuma kaç turdur bekletiliyor (en çok [PhoneSteady.HOLD_TURNS]); sonra okuma her durumda ilerler. */
    private var holds = 0
    /** Gösterilen sohbetin eksik okuması ve art arda kaç turdur aynı geldiği ([PhoneSteady.DEGRADED_TURNS]). */
    private var degradedRead: Page? = null
    private var degradedTurns = 0
    /**
     * Ekrandaki sayfanın türü ([PhoneSteady.PageKind]), metni ve öbür türü veren ardışık okuma sayısı
     * ([PhoneSteady.kindTurns]).
     */
    private var shownList: PhoneSteady.PageKind? = null
    private var shownKindText = ""
    private var kindVotes = 0
    /** Bir önceki taze okuma (bekletilse de): kaydırmayı ([PhoneSteady.scrolled]) ölçmek için. */
    private var lastRead: Page? = null
    /** Son taze okuma bir öncekine göre kaydırma: bekletme, konum sabitleme ve turda tek balon çevirisi atlanır. */
    private var scrolling = false
    /** Altyazı günlüğü: mesaj çevrilmediğinde ya da bekletildiğinde nedeni ([DropLog]; Mac/iPhone ve Windows ile aynı). */
    @Volatile var onLog: ((String) -> Unit)? = null
    private val drops = DropLog()
    /** Okunan telefon satırlarının özeti ([PhoneRowsLog]). */
    private val rowsLog = PhoneRowsLog()
    /** TV'ye giden düzenin özeti ve liste kartı bölünmeleri ([PhoneCardLog], #1654). */
    private val cardLog = PhoneCardLog()
    /** Telefonun sessiz yolları ([PhoneTrace]); izleyici verir ki telefon her açılışta sınır baştan başlamasın. */
    @Volatile var trace = DropLog()

    /** Mesajın düşürülme ya da bekletilme nedeni ([DropLog]: aynı neden + metin yinelenmez, dakikada sınırlı). */
    private fun note(component: String, reason: String, text: String) {
        drops.note(component, reason, IconText.plain(text), onLog)
    }
    /** Okumanın art arda doğrulanamadığı tur sayısı ([missed]). */
    private var absences = 0
    private var recheck = false
    /** Son gönderilen bloklar ve o anki telefon boyu ([steady]). */
    private var sent: List<ScreenTranslation.Item> = emptyList()
    private var sentScale = 0.0
    /** Son gönderinin ayarı: ayar değişince aynı mesajlar yeni düzende yeniden gönderilir. */
    private var sentOptions: PhonePanelOptions? = null
    /** Son gönderilen düzen ve Yanda Panel'in dayandığı telefon yeri ([PhoneSteady.steadyPose], [PhoneSteady.samePicture]). */
    private var sentShown: List<ScreenTranslation.Item> = emptyList()
    /** Yanda Panel'in kilitli telefon yeri ve yazı boyu (#1152): el titremesiyle değişmez; hafızada kalır. */
    private val panelSteady get() = memory.steady
    /** Boş okumanın art arda kaç turdur sürdüğü: [PhoneSteady.MISS_TURNS] tur (~1,35 sn) sürmeden ekran silinmez. */
    private var empties = 0

    fun observe(capture: PhoneCapture) {
        if (!closed) latest = capture
    }

    fun beginIfDue(time: Long): Boolean {
        if (latest == null) return false
        lastPass?.let { if (time - it < INTERVAL_MS) return false }
        lastPass = time
        return true
    }

    /**
     * Telefon kapandı, kutusu [CLOSE_HOLD_MS] tutuluyor: okuma durur, gönderilen düzen ekranda kalır. Telefon aynı yerde
     * yeniden açılınca [observe] okumayı sürdürür; süre dolunca izleyici [close] çağırır.
     */
    fun park() {
        latest = null
    }

    fun close(): Unit = synchronized(this) {
        closed = true
        latest = null
        shownList = null
        kindVotes = 0
        publish(emptyList())
    }

    fun visit(packLookup: ((String) -> PackMatch?)?, skipsTurkish: Boolean, english: Boolean) {
        if (latest == null) return
        update(packLookup, skipsTurkish, english)
    }

    private fun read(capture: PhoneCapture, signature: ByteArray): Page {
        val region = capture.region
        val raw = GamePhoneReader.read(capture.image, region, capture.pose, rescue, reader)
        // Eğik ekranın düzeltilmiş okuması hiç satır vermedi: önceden sessizdi (#1251).
        if (raw.lines.isEmpty()) trace.note(PhoneTrace.COMPONENT, PhoneTrace.EMPTY_FLAT, "Phone", onLog)
        val reading = GamePhoneText.forTranslation(raw)
        val place = region.box
        val groups = GamePhoneText.groups(reading)
        // Okunan satırların türü ve ilk sözcükleri ([PhoneRowsLog]: özet değişince, en çok 5 sn'de bir; iPhone ve Windows ile aynı).
        rowsLog.line(groups, monotonicClock(), reading.lines)?.let { line -> (onLog ?: DropLog.sink)?.invoke(line) }
        val icons = if (groups.any { it.icons != null }) capture.image.gray(region) else null
        val bubbles = ScreenTranslation.withImages(groups, icons).map { group ->
            val box = group.box.placedIn(place)
            Bubble(group.copy(box = box, lineHeight = group.lineHeight * (region.bottom - region.top)), GamePhonePalette.sample(capture.image, box))
        }
        return Page(region, signature, GamePhonePage(capture.image, region, reading), bubbles, reading.lines)
    }

    private fun update(packLookup: ((String) -> PackMatch?)?, skipsTurkish: Boolean, english: Boolean) {
        // Kaydırma yalnız bu turun taze okumasında ölçülür; görüntü değişmeyen turda önceki turdan kalmaz.
        scrolling = false
        val start = latest ?: run { clearMissing(); return }
        val signature = start.image.signature(start.region)
        val changed = page?.let {
            !it.region.isClose(start.region, 0.01) || RegionSignature.changed(it.signature, signature) ||
                it.pixels.changed(start.image, start.region)
        } ?: true
        var fresh = false
        if (changed || emptyOnce || recheck) {
            recheck = false
            fresh = true
            val next = try {
                read(start, signature)
            } catch (error: Exception) {
                page = null
                note("PhoneSession", "okunamadı (${error.message})", "")
                return
            }
            // Sohbet kaydırıldıysa (eşleşen balonların hepsi aynı yöne kaydı) bekletilmez, yeni balonlar hemen çevrilir.
            val before = lastRead
            lastRead = next
            scrolling = before != null && scrolled(before, next)
            if (scrolling) note("PhoneSteady", "kaydırma algılandı, bekletme ve konum sabitleme atlandı", text(next))
            // Aynı sohbetin eksik okuması (düşen, kesilen ya da komşusuyla birleşen balon) gösterilen balonların yerine
            // geçmez; aynı eksik düzen [PhoneSteady.DEGRADED_TURNS] okuma sürerse geçer (X, 28 Kas, beta.107; Windows ile aynı).
            val previous = shownPage
            if (!scrolling && previous != null && rendered.isNotEmpty() &&
                worseChatRead(chatRows(next), chatRows(previous)) && holdDegraded(next)) {
                note("PhoneSteady", "sohbette eksik okuma, gösterilen balonlar korundu", text(next))
                recheck = true
                return
            }
            // Kartlı sayfanın (haber makalesi) aynı yazısı başka bölünüşle ya da kenarı kesik okundu: gösterilen kartlar ve
            // çevirileri kalır; aynı yeni bölünüş [PhoneSteady.DEGRADED_TURNS] okuma sürerse geçer (#1894, CS-A4SNN5; Windows
            // ve Mac ile aynı).
            if (!scrolling && previous != null && rendered.isNotEmpty() &&
                resplitCards(chatRows(next), chatRows(previous)) && holdDegraded(next)) {
                note("PhoneSteady", "kartlı sayfa başka bölünüşle okundu, gösterilen kartlar korundu", text(next))
                recheck = true
                return
            }
            degradedRead = null
            degradedTurns = 0
            // Uzun mesajdaki birkaç bozuk harf tek okumada ekrandan silinmez, çeviri yenilenmez: sonraki tur mutlaka yeniden
            // okur; aynı görünen gerçek değişiklik o turda ilerler.
            if (!scrolling && holds < PhoneSteady.HOLD_TURNS && previous != null && previous.region.isClose(next.region, 0.01) &&
                sameLayout(previous, next, start.image) && GamePhoneText.hasAdjacentOcrEdits(text(previous), text(next))) {
                if (holds == 0) note("PhoneSteady", "okuma ${PhoneSteady.HOLD_TURNS} tura dek bekletildi (harf oynaması)", text(next))
                holds++
                recheck = true
                return
            }
            holds = 0
            page = next
        } else if (!needsWork) {
            // "GTA 6 Telefon Mesajları" ayarı değişti: aynı sayfa yeni düzende hemen gösterilir.
            val shown = page
            if (shown != null && rendered.isNotEmpty() && sentOptions != panel())
                publish(items(shown, availableTranslations(shown.bubbles.map { it.group }, packLookup, skipsTurkish)))
            return
        }
        if (closed) return
        var current = page ?: return
        var verified = latest ?: return
        // Okuma sürerken farklı bir sayfa gelmişse eski sayfadan yeni çeviri isteği çıkarma.
        if (start.image !== verified.image && !matches(current, verified)) {
            current = reread(verified) ?: run { missed(); return }
        }
        absences = 0
        if (closed) return
        // Sayfanın türü (liste/sohbet) tek okumayla değişmez: telefon sallanırken bölüm başlığı bir okumada kaçınca panel
        // liste ile sohbet balonları arasında gidip geliyordu (LG, beta.93). Öbür tür art arda [PhoneSteady.KIND_TURNS]
        // okumada gelirse geçilir; arada aynı tür gelirse sayaç sıfırlanır. iPhone ile aynı.
        val list = PhoneSteady.pageKind(current.bubbles.map { it.group.phone?.role })
        val shownKind = shownList
        // Gösterilen tam düzenin yerine tek ana ekran bileşeni okundu (telefon sallanırken ya da indirilirken yarım okuma;
        // CS-J2BUG2): gösterilen düzen hemen silinmez, [PhoneSteady.LONE_WIDGET_TURNS] okuma sürerse geçilir.
        val lone = fresh && rendered.isNotEmpty() &&
            PhoneSteady.loneWidget(current.bubbles.map { it.group.phone?.role }, rendered.map { it.phone?.role })
        if (lone) {
            kindVotes++
            if (kindVotes < PhoneSteady.LONE_WIDGET_TURNS) {
                note("PhoneSteady", "yalnız ana ekran bileşeni okundu, gösterilen düzen korunuyor", text(current))
                page = null
                return
            }
        } else if (fresh && current.bubbles.isNotEmpty() && shownKind != null && shownKind != list && rendered.isNotEmpty()) {
            kindVotes++
            // Sohbet listesinin yalnız kart okunuşu ve kartlı sayfanın (haber makalesi) tek balon okunuşu OCR sapmasıdır:
            // daha uzun doğrulanır ([PhoneSteady.kindTurns]; X, 28 Kas, beta.107; #1385; Windows ve Mac ile aynı).
            if (kindVotes < PhoneSteady.kindTurns(shownKind, list, shownKindText, text(current))) {
                note("PhoneSteady", "sayfa türü değişti (${kindName(list)}), bir okuma daha bekleniyor", text(current))
                page = null
                return
            }
        }
        if (current.bubbles.isNotEmpty()) kindVotes = 0
        if (current.bubbles.isEmpty()) {
            // Ekranda çeviri varsa [PhoneSteady.MISS_TURNS] tur boş kalmadan silinmez: telefonun ekranı kısa süre
            // okunamayınca panel kaybolup geri geliyordu (X, 22 Kas; Mac ile aynı).
            empties++
            if (rendered.isEmpty() || empties >= PhoneSteady.MISS_TURNS) {
                if (rendered.isNotEmpty()) {
                    note("PhoneSteady", "${PhoneSteady.MISS_TURNS} tur boş okundu, çeviri silindi", rendered.joinToString(" ") { it.source })
                }
                publish(emptyList())
                shownList = null
                emptyOnce = false
                empties = 0
            } else {
                emptyOnce = true
            }
            needsWork = false
            return
        }
        emptyOnce = false
        empties = 0
        shownList = list
        shownKindText = text(current)
        val groups = current.bubbles.map { it.group }
        val paragraphs = groups.flatMap { it.paragraphs }
        var available = availableTranslations(groups, packLookup, skipsTurkish)
        // Önce yalnız güncel sayfayla eşleşen balonlar kalır. Örneğin yeni WhatUp yanıtı ağdayken önceki yanıtın üstü
        // kendi özgün yazısıyla görünür, bitmiş komşu balonlar okunabilir.
        publish(items(current, available), pending(current, available))
        var missing = paragraphs.filter { available[it] == null }
        if (missing.isEmpty()) {
            val shown = shownPage
            if (shown != null && text(shown) != text(current)) {
                note("PhoneSession", "mesajlar değişti, hepsinin çevirisi hazır sayıldı, motora gitmedi", text(current))
            }
            needsWork = false
            return
        }
        // Ücretsiz motorda turda tek balon çevrilir; kaydırmada görünen yeni balonların hepsi tek istekte gider.
        if (!translator.translatesTogether && !scrolling) {
            followPage(current)
            for (offset in groups.indices) {
                val index = (nextBubble + offset) % groups.size
                val lead = groups[index].paragraphs.filter { available[it] == null }
                if (lead.any(GamePhoneText::isMessagePreview)) {
                    missing = lead
                    nextBubble = (index + 1) % groups.size
                    break
                }
            }
        }
        missing = missing.distinct()
        // Listede "…" ile kesilmiş önizleme kesik çevrilir, yarım sözcük uydurulmaz ([GamePhoneText.cutInput]).
        // "…" koymadan satır sonunda kesilmiş önizleme de kesik çevrilir ([GamePhoneText.clippedInput]); motora "..." ile
        // gider, sonu tamamlanmaz (Sinan Bey, beta.100 3399).
        // Sohbet dışı ekranın kartlarında da (gönderinin "…" ile kesilmiş açıklaması, haber başlığı) sonu tamamlanmaz
        // (Sinan Bey, beta.100 3416: "Pour some goddamn sugar o…" tamamlanarak çevriliyordu).
        val previews = groups.filter { it.phone?.role == ScreenPhoneCard.Role.PREVIEW || it.phone?.role == ScreenPhoneCard.Role.CARD }
            .flatMap { it.paragraphs }.toSet()
        val clipped = groups.filter { it.phone?.role == ScreenPhoneCard.Role.PREVIEW && (it.phone?.spot?.right ?: 0.0) >= GamePhoneText.CLIP_EDGE }
            .flatMap { it.paragraphs }.toSet()
        val cuts = missing.map { source ->
            if (source !in previews) null
            else GamePhoneText.cutInput(source) ?: if (source in clipped) GamePhoneText.clippedInput(source) else null
        }
        val inputs = missing.zip(cuts).map { (source, cut) ->
            val text = IconText.protect(cut?.let(GamePhoneText::cutHint) ?: source).text
            if (english) GamePhoneText.englishModelInput(text) else text
        }
        try {
            // Aynı çevirmen örneğinin bağlamına iki iş parçacığı birden yazmasın (ek alanların ön çevirisi).
            val result = synchronized(translator) { translator.translateAll(inputs) }
            if (closed) return
            if (result.size != inputs.size) {
                needsWork = true
                note("PhoneSession", "çevrilemedi (motor ${result.size}/${inputs.size} yanıt)", missing.joinToString(" "))
                return
            }
            for ((index, pair) in missing.zip(result).withIndex()) {
                val (source, translated) = pair
                if (translated.isBlank()) {
                    note("PhoneSession", "motor boş çeviri döndü, gösterilmedi", source)
                    continue
                }
                val shown = if (cuts[index] == null) translated
                    else GamePhoneText.cutTranslation(GamePhoneText.keepingLeadingSymbol(source, translated))
                // Aynı mesajın önceki okunuşu çevrildiyse onun Türkçesi kalır ([PhoneMemory.remember]).
                available[source] = remember(source, shown)
            }
        } catch (error: Exception) {
            needsWork = true
            note("PhoneSession", "çevrilemedi (${error.message})", missing.joinToString(" "))
            return
        }
        val last = latest ?: return
        if (last.image !== verified.image && !matches(current, last)) {
            verified = last
            val fresh = reread(verified) ?: run { missed(); return }
            // Motor çalışırken balon düşmüş, kesilmiş ya da birleşmiş okunduysa çevrilen tam sayfa gösterilir; sonraki tur
            // aynı eksik düzeni olağan doğrulama yolunda yeniden okur (Windows ile aynı).
            if (!worseChatRead(chatRows(fresh), chatRows(current))) {
                current = fresh
                available = availableTranslations(current.bubbles.map { it.group }, packLookup, skipsTurkish)
            }
        }
        if (closed) return
        publish(items(current, available), pending(current, available))
        needsWork = current.bubbles.any { bubble -> bubble.group.paragraphs.any { available[it] == null } }
        if (!needsWork) shownPage = current
    }

    /** İki okuma arasında sohbet kaydı mı ([PhoneSteady.scrolled]; üstler ve satır yüksekliği telefon bölgesine oranlı). */
    private fun scrolled(before: Page, after: Page): Boolean {
        fun placed(page: Page): List<PhoneSteady.Placed> {
            val height = page.region.bottom - page.region.top
            if (height <= 0) return emptyList()
            return page.bubbles.map { PhoneSteady.Placed(it.group.paragraphs.joinToString("\n"), (it.group.box.top - page.region.top) / height) }
        }
        val height = after.region.bottom - after.region.top
        val lines = after.bubbles.map { it.group.lineHeight }.sorted()
        if (height <= 0 || lines.isEmpty()) return false
        return PhoneSteady.scrolled(placed(before), placed(after), lines[lines.size / 2] / height)
    }

    private fun kindName(kind: PhoneSteady.PageKind): String = when (kind) {
        PhoneSteady.PageKind.LIST -> "liste"
        PhoneSteady.PageKind.CARDS -> "kartlar"
        PhoneSteady.PageKind.OTHER -> "sohbet"
    }

    private fun text(page: Page): String = page.bubbles.flatMap { it.group.paragraphs }.joinToString(" ")

    /**
     * Eksik okuma sayacı: kararı OCR yazımına değil sıradaki mesajlara bağlar; aynı eksik düzen art arda
     * [PhoneSteady.DEGRADED_TURNS] okumada gelirse bekletme biter (ekran eski sayfada takılı kalmaz).
     */
    private fun holdDegraded(read: Page): Boolean {
        val prior = degradedRead
        val same = prior != null &&
            prior.bubbles.map { it.group.paragraphs.size to it.group.phone?.role } ==
                read.bubbles.map { it.group.paragraphs.size to it.group.phone?.role } &&
            prior.bubbles.flatMap { it.group.paragraphs }.zip(read.bubbles.flatMap { it.group.paragraphs })
                .all { (a, b) -> PhoneSteady.sameReading(a, b) }
        if (!same) {
            degradedRead = read
            degradedTurns = 0
        }
        return ++degradedTurns < PhoneSteady.DEGRADED_TURNS
    }

    private fun chatRows(page: Page): List<ChatRow> {
        val height = maxOf(1e-6, page.region.bottom - page.region.top)
        return page.bubbles.map { bubble ->
            val group = bubble.group
            val text = group.paragraphs.joinToString(" ") { IconText.plain(it) }
            val phone = group.phone
            if (phone != null) ChatRow(text, phone.spot, phone.role, group.lineHeight / height, ScreenPhoneCard.Handset.SCREEN_SHAPE)
            else ChatRow(text, group.box, null, group.lineHeight, 16.0 / 9)
        }
    }

    /** Aynı yerleşim: balon sayısı ve sınırları aynı, kutular iki pikselden az oynamış, zemin/yazı rengi yakın. */
    private fun sameLayout(previous: Page, current: Page, frame: PhoneImage): Boolean {
        val dx = 2.0 / frame.width
        val dy = 2.0 / frame.height
        if (previous.bubbles.size != current.bubbles.size) return false
        return previous.bubbles.zip(current.bubbles).all { (a, b) ->
            a.group.paragraphs.size == b.group.paragraphs.size &&
                abs(a.group.box.left - b.group.box.left) <= dx && abs(a.group.box.right - b.group.box.right) <= dx &&
                abs(a.group.box.top - b.group.box.top) <= dy && abs(a.group.box.bottom - b.group.box.bottom) <= dy &&
                abs(a.group.lineHeight - b.group.lineHeight) <= dy &&
                nearColor(a.style.background, b.style.background, 8) && nearColor(a.style.foreground, b.style.foreground, 8)
        }
    }

    private fun matches(page: Page, capture: PhoneCapture): Boolean =
        page.region.isClose(capture.region, 0.01) && !page.pixels.changed(capture.image, capture.region)

    /**
     * Okuma sürerken gelen son kareyi yeniden okur ve kabul eder. Bu okuma sürerken bir kare daha gelmesi okumayı geçersiz
     * kılmaz: GTA 6'nın telefonu elde durur, her karede birkaç piksel sallanır, yazı pikselleri ([GamePhonePage]) ardışık
     * iki karede hiç aynı kalmıyordu (gerçek kayıtta 100 ms arayla %2, 300 ms arayla hiç). Önceden yeniden okuma da
     * "doğrulanamadı" sayılıyor, üç turda çeviri siliniyor, mesajlar yalnız telefonun tam durduğu nadir anlarda çevriliyordu
     * (#1202, #1197, #1193, #1170). Sayfa gerçekten değiştiyse sonraki tur zaten yeniden okur (Mac/iPhone ve Windows ile aynı).
     */
    private fun reread(capture: PhoneCapture): Page? {
        if (closed) return null
        val fresh = try {
            read(capture, capture.image.signature(capture.region))
        } catch (error: Exception) {
            return null
        }
        if (closed || latest == null) return null
        page = fresh
        return fresh
    }

    /**
     * Okuma bu turda doğrulanamadı (telefon kaydı, kare değişti). Çeviriler hemen silinmez: tek turluk ıska çevirileri
     * kaldırıp geri getiriyor, ekranda gidip geliyordu. Art arda [PhoneSteady.MISS_TURNS] turdan sonra silinir (telefon
     * gerçekten kapanınca izleyici oturumu zaten kapatır).
     */
    private fun missed() {
        absences++
        // Ekran kalsa da sonraki tur mutlaka yeniden okur. Eskiden okunan sayfa kalıyordu: çeviri bu turda geldiyse ve
        // telefon aynı görünüşe döndüyse sayfa "değişmedi" sayılıyor, hazır çeviri hiç gösterilmiyordu (GitHub #822, X:
        // "çeviri ya hiç gelmiyor ya da geç geliyor"; Mac/iPhone ile aynı, Windows zaten yeniden okuyordu).
        if (absences >= PhoneSteady.MISS_TURNS) clearMissing() else recheck = true
    }

    private fun clearMissing() {
        absences = 0
        page = null
        shownPage = null
        shownList = null
        kindVotes = 0
        lastRead = null
        scrolling = false
        holds = 0
        recheck = false
        emptyOnce = false
        empties = 0
        needsWork = false
        publish(emptyList())
    }

    private fun remember(source: String, translation: String) = memory.remember(source, translation)

    /**
     * Paketten, hafızadan ya da zaten Türkçe olduğu için hazır çeviriler. Kişinin adı (sohbet başlığı) çevrilmez: "Rose"
     * "Gül" olmasın; panelin başlığında aslıyla görünür (Mac ile aynı).
     */
    private fun availableTranslations(
        groups: List<ScreenTranslation.Group>, packLookup: ((String) -> PackMatch?)?, skipsTurkish: Boolean,
    ): MutableMap<String, String> {
        val result = HashMap<String, String>()
        for (group in groups) for (text in group.paragraphs) {
            if (group.phone?.role?.keepsText == true) {
                result[text] = text
                continue
            }
            // Ekranda aynı yerde duran balonun daha bozuk okunuşu da yeniden çevrilmez ([PhoneSteady.shownTranslation]).
            // Listedeki kesik önizlemenin tam mesajı sohbette çevrildiyse o çevirinin başı + "..." ([GamePhoneText.knownPreview]).
            val known = packLookup?.invoke(IconText.plain(text))?.text ?: memory.translation(text)
                ?: (if (group.paragraphs.size == 1) PhoneSteady.shownTranslation(IconText.plain(text), group.phone?.spot, rendered) else null)
                ?: (if (group.phone?.role == ScreenPhoneCard.Role.PREVIEW) GamePhoneText.knownPreview(IconText.plain(text), memory.known) else null)
                ?: if (skipsTurkish && TurkishText.isSure(text)) text else null
            if (known != null) result[text] = known else result.remove(text)
        }
        return result
    }

    /**
     * Çevirisi hazır balonlar. Panelde çevirisi aslıyla aynı mesajlar ("ok", ad) da görünür (sohbet eksik kalmasın);
     * balonların üstünde ise atılır, özgün yazı görünür kalır.
     */
    private fun items(page: Page, translations: Map<String, String>): List<ScreenTranslation.Item> {
        val keepUnchanged = panel().enabled
        return page.bubbles.mapNotNull { bubble ->
            val group = bubble.group
            // Motorun aynı cümleyi art arda iki kez yazdığı çeviri tek kez gösterilir ([GamePhoneText.withoutRepeat]).
            val result = group.paragraphs.mapNotNull {
                GamePhoneText.keepIdentifiers(it, translations[it]?.let(GamePhoneText::withoutRepeat))
            }
            if (result.size != group.paragraphs.size) return@mapNotNull null
            ScreenTranslation.item(group, group.paragraphs.map(IconText::protect), result, keepUnchanged)?.copy(surface = bubble.style)
        }
    }

    /** Çevirisi henüz gelmediği için gönderide olmayan balon sayısı ([PhoneCardLog.layout]'un kısmi gönderisi). */
    private fun pending(page: Page, available: Map<String, String>): Int =
        page.bubbles.count { bubble -> bubble.group.paragraphs.any { available[it] == null } }

    private fun publish(fresh: List<ScreenTranslation.Item>, pending: Int = 0): Unit = synchronized(this) {
        // Kapanan telefonun bekleyen çevirisi oyunun üstüne çizilmez.
        if (closed && fresh.isNotEmpty()) return
        // Telefon gerçekten yakınlaşıp uzaklaşınca (%3) balonların yerindeki görünüşü hemen yenilenir (Balonların Üstünde).
        page?.region?.let { region ->
            val scale = region.bottom - region.top
            if (abs(scale - sentScale) > sentScale * 0.03) {
                sentScale = scale
                sent = emptyList()
            }
        }
        // Yanda Panel'in dayandığı telefon yeri ve yazı boyu ise el titremesiyle değişmez ([PhonePanelSteady]): yalnız
        // belirgin ve kalıcı yakınlaşma/kaymada yenilenir. Ekran silinince sonraki gönderi baştan ölçer.
        val now = lastPass ?: 0L
        val capture = latest
        if (fresh.isEmpty()) panelSteady.reset()
        val placed = if (fresh.isEmpty()) null else capture?.pose?.let { panelSteady.steadyPose(it, now) }
        val aspect = capture?.let { it.image.width.toDouble() / maxOf(1, it.image.height) } ?: (16.0 / 9)
        // Aynı mesaj bir kez ([PhoneSteady.withoutRepeats]); ekrandaki mesajın Türkçesi okuma okuma değişmez
        // ([PhoneSteady.keptTranslations]; Mac ile aynı).
        val unique = PhoneSteady.withoutRepeats(fresh).let { if (rendered.isEmpty()) it else PhoneSteady.keptTranslations(it, rendered) }
        // Kaydırmada balonlar yeni yerlerine hemen geçer (konum sabitleme atlanır); boy, satır yüksekliği ve renk
        // kararlılığı ([steady]) sürer.
        var items = when {
            sent.isEmpty() -> unique
            scrolling -> steady(unique, sent)
            else -> PhoneSteady.steadyPositions(steady(unique, sent), sent, aspect)
        }
        val options = panel()
        // Yazı boyu grup için bir kez ölçülür, kilitlidir ([PhonePanelSteady.steadyLine]); Balonların Üstünde'de de bütün
        // mesaj balonları bu tek boyda ([PhoneSteady.uniformLine]).
        val line = if (fresh.isEmpty()) null else panelSteady.steadyLine(ScreenPhoneCard.measuredLine(items), now)
        if (!options.enabled) items = PhoneSteady.uniformLine(items, line)
        sent = items
        if (rendered == items && (sentOptions == options || items.isEmpty())) return
        val sameOptions = sentOptions == options
        rendered = items
        sentOptions = options
        // Kişi adının ardından önizleme gelmeyen liste satırı ayrı kart olur: araya giren satır günlüğe ([PhoneCardLog], #1654).
        if (options.enabled && placed != null) {
            for (split in cardLog.splits(ScreenPhoneCard.contactSplits(items), monotonicClock())) (onLog ?: DropLog.sink)?.invoke(split)
        }
        // Panel telefonun el titremesiyle kaymaz, yazı boyu değişmez ([PhonePanelSteady]); aynı görünen gönderi yinelenmez.
        var shown = arranged(items, placed?.pose, aspect, options, line)
        // Liste kartlarının avatarı, rozeti ve seçim çerçevesi kareden (satır başına bir kez kesilip saklanır;
        // [PhoneListLook]). Android'de yapışık çeviri yok: kutular her zaman karenin koordinatında.
        capture?.let { shown = memory.rows.apply(shown, it.image) }
        if (sameOptions) shown = PhoneSteady.steadyCard(shown, sentShown)
        if (sameOptions && PhoneSteady.samePicture(shown, sentShown)) {
            // Çeviriler aynı ama özgün mesajlar değişti: yeni mesaj TV'ye gitmedi (yalnız bu durum günlüğe; Mac ile aynı).
            val sources = shown.map { it.source }
            if (sources != sentShown.map { it.source }) {
                note("PhoneSteady", "samePicture: görüntü aynı sayıldı, gönderilmedi", sources.joinToString(" "))
            }
            return
        }
        sentShown = shown
        // TV'ye giden düzen: roller, liste kartları, avatar gönderildi/atlandı ([PhoneCardLog]; özet değişince, en çok 5 sn'de bir).
        cardLog.layout(shown, options.enabled, monotonicClock(), pending)?.let { line -> (onLog ?: DropLog.sink)?.invoke(line) }
        val box = shown.map { it.box }.reduceOrNull { a, b -> a.union(b) }
        val heights = shown.map { it.lineHeight }.sorted()
        sender.sendRegion(ID, shown.filter { !ScreenPhoneCard.isBackdrop(it) }.joinToString("\n") { it.translation }, box,
            if (heights.isEmpty()) null else heights[heights.size / 2], null, shown.takeIf { it.isNotEmpty() })
    }

    /** Mesaj listesi kaydıysa (önizlemeler başka yerde) sıradaki balon baştan seçilir. */
    private fun followPage(page: Page) {
        val w = page.region.right - page.region.left
        val h = page.region.bottom - page.region.top
        val current = page.bubbles.mapNotNull { bubble ->
            val first = bubble.group.paragraphs.firstOrNull()?.takeIf(GamePhoneText::isMessagePreview) ?: return@mapNotNull null
            Anchor(TextMatch.normalize(first).split(' ').filter { it.isNotEmpty() }.take(3).joinToString(" "),
                (bubble.group.box.left - page.region.left) / w, (bubble.group.box.top - page.region.top) / h)
        }
        if (current.isNotEmpty()) {
            if (current.none { b -> anchors.any { a -> a.prefix == b.prefix && abs(a.x - b.x) <= 0.10 && abs(a.y - b.y) <= 0.08 } }) nextBubble = 0
            anchors = current
        }
    }
}
