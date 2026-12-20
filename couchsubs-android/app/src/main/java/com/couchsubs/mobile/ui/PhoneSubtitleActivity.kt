// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.ui

import com.couchsubs.mobile.core.PhoneSubtitleLayout
import com.couchsubs.mobile.core.SpeakerColors
import com.couchsubs.mobile.core.SubtitleWrap
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import kotlin.math.roundToInt
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.height
import androidx.compose.ui.unit.sp
import com.couchsubs.mobile.service.LiveStatus
import com.couchsubs.mobile.service.TranslationService
import androidx.compose.material3.Text
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import com.couchsubs.mobile.R
import com.couchsubs.mobile.Services
import com.couchsubs.mobile.core.SubtitleTextColor
import com.couchsubs.mobile.service.LiveState

/**
 * Altyazı bu telefonun ekranında (tuval Telefon-Altyazi): yatay, siyah zeminde büyük yazı; üstte durum hapı ve kapat.
 * Ekran açık kalır, parlaklığa dokunulmaz (eskiden 10 saniye sonra kısılıyordu, ekran karanlık kalıyordu: #559).
 * "Ekranı döndür" yatayla dik arasında geçer (iPhone ile aynı).
 */
class PhoneSubtitleActivity : ComponentActivity() {
    companion object {
        /** Bölünmüş [display] metni; [enabled] ise yalnız konuşan adları kendi renginde ([source]: bölünmemiş metin). */
        fun speakerText(display: String, source: String, enabled: Boolean, wholeLine: Boolean = false): AnnotatedString {
            val segments = if (enabled) SpeakerColors.segments(display, source, wholeLine = wholeLine) else emptyList()
            if (segments.none { it.color != null }) return AnnotatedString(display)
            return buildAnnotatedString {
                append(display)
                segments.forEach { segment ->
                    val hex = segment.color ?: return@forEach
                    addStyle(SpanStyle(color = Color(android.graphics.Color.parseColor(hex))), segment.start, segment.end)
                }
            }
        }


        /** "#RRGGBB" → renk; geçersizse beyaz. */
        fun color(hex: String): Color = runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrDefault(Color.White)

        /** "Ekranı döndür": yataysa dike, değilse yataya (sensör yönüne göre iki yan da olur). */
        fun nextOrientation(current: Int): Int =
            if (current == ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            else ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Uygulama hep koyu; sistem açık temadayken de durum çubuğu simgeleri açık renk kalsın.
        enableEdgeToEdge(SystemBarStyle.dark(android.graphics.Color.TRANSPARENT), SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        val settings = Services.settings
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // Altyazı Görünümü › Yazı Rengi ve Kalın yazı (TV'deki gibi; Mac ve iPhone ile aynı).
        val color = PhoneSubtitleActivity.color(com.couchsubs.mobile.core.SubtitlePalette.textHex(settings.style))
        val weight = if (settings.bold) androidx.compose.ui.text.font.FontWeight.Bold else null
        val scale = settings.subtitleScale / 100f
        // "Hızlı konuşmada önceki satırları üstte tut" kapalıysa soluk önceki satır gösterilmez (TV ve Windows ile aynı).
        val stackPrevious = settings.stackPrevious
        // "Konuşan adını renklendir": yalnız ad o konuşanın renginde, cümle "Yazı rengi"nde (TV ile aynı; bkz. SpeakerColors).
        val speakerColors = settings.speakerColors
        val wholeLine = settings.nameColorMode == com.couchsubs.mobile.core.NameColorMode.LINE
        val setApart = settings.setTextApart
        // Altyazı Görünümü › Köşe (#1613): "Ekranı çevir" ve ek alan kutularımız da köşeli çizilir. Oyundan ölçülen köşeyi
        // taklit eden çizimler (ikiz panel, GTA 6 telefon balonları ve paneli) oyunun kendi şeklinde kalır.
        val corners = settings.corners
        setContent {
            // Siyah zeminli ekran: Görünüm Açık seçilse de koyu renkler.
            CouchSubsTheme(forceDark = true) {
                val status by LiveState.status.collectAsState()
                // "Arka planda sürdür": çeviri sürerken bu ekrandan çıkınca küçük pencere (iPhone ile aynı).
                LaunchedEffect(status.running) { BackgroundPip.update(this@PhoneSubtitleActivity, BackgroundPip.wanted(this@PhoneSubtitleActivity, status)) }
                if (inPip) {
                    PipSubtitleView(status)
                    return@CouchSubsTheme
                }
                // Parmakla yukarı-aşağı taşıma ve iki parmakla yazı boyu: kalıcı, TV'ye dokunmaz (iPhone ile aynı sınırlar).
                var phoneScale by remember { mutableFloatStateOf(settings.phoneSubtitleScale) }
                var phoneOffset by remember { mutableFloatStateOf(settings.phoneSubtitleOffset) }
                // Tablet (iPad ile aynı): oyun karesi (16:9) ekranın ortasında; ek alanlar ve ekran yazıları bu çerçevede oyundaki
                // yerlerine çizilir. 4:3 ya da 16:10 tablet ekranında tüm ekrana yayılsalar dikeyde kayarlardı. Telefonda eskisi
                // gibi tüm ekran.
                val tablet = LocalConfiguration.current.smallestScreenWidthDp >= Tokens.Layout.tabletDp
                Box(Modifier.fillMaxSize().background(Color.Black).safeDrawingPadding().padding(Tokens.Space.screen)
                    .pointerInput(Unit) {
                        detectTransformGestures { _, pan, zoom, _ ->
                            phoneOffset = PhoneSubtitleLayout.offset(phoneOffset, pan.y, size.height.toFloat())
                            phoneScale = PhoneSubtitleLayout.scale(phoneScale, zoom)
                            settings.phoneSubtitleOffset = phoneOffset
                            settings.phoneSubtitleScale = phoneScale
                        }
                    }) {
                    Row(Modifier.fillMaxWidth().align(Alignment.TopCenter), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(Tokens.Space.gap)) {
                        val connected = status.running && status.streaming
                        StatusLabel(stringResource(if (connected) ConsoleText.connected(settings.xbox) else R.string.subtitle_waiting), ok = connected, live = connected)
                        status.packInUse?.let { Pill(stringResource(R.string.running_pack, it), pro = true) }
                        // Bağlantı gidince bu ekrandan da yeniden bağlanılır (iPhone altyazı ekranı ve ana ekranla aynı
                        // kural: ReconnectOffer).
                        var now by remember { mutableStateOf(System.currentTimeMillis()) }
                        LaunchedEffect(Unit) {
                            while (true) {
                                kotlinx.coroutines.delay(1000)
                                now = System.currentTimeMillis()
                            }
                        }
                        if (status.running && !status.demo && !status.streaming &&
                            com.couchsubs.mobile.remoteplay.ReconnectOffer.shows(status.notLiveSince, status.gaveUp, now))
                            GhostButton(stringResource(R.string.reconnect)) { TranslationService.reconnect() }
                        Spacer(Modifier.weight(1f))
                        // Tablette yok (iPad ile aynı): Android 16, hedefi 36 olan uygulamanın büyük ekrandaki yön isteğini yok
                        // sayar; tablet elle döndürülür.
                        if (!tablet) IconAction(Icons.Filled.Refresh, stringResource(R.string.screen_rotate)) {
                            requestedOrientation = nextOrientation(requestedOrientation)
                        }
                        if (connected) IconAction(
                            if (status.screenState == LiveStatus.ScreenState.IDLE) Icons.Filled.Search else Icons.Filled.Delete,
                            stringResource(if (status.screenState == LiveStatus.ScreenState.IDLE) R.string.screen_translate else R.string.screen_remove),
                        ) { TranslationService.translateScreen() }
                        IconAction(Icons.Filled.Close, stringResource(R.string.close)) { finish() }
                    }
                    // Altyazı ekranın tamamını kullanır (ipucu satırının yeri dahil); sığmazsa küçülür, taşınınca ekrandan
                    // çıkmaz; altyazı varken ipucu gizlenir (#1903).
                    val currentText = status.current.ifEmpty { if (status.running) "" else "CouchSubs" }
                    PhoneSubtitleStack(
                        previous = status.previous.takeIf { stackPrevious && it.isNotEmpty() && status.current.isNotEmpty() && it != status.current },
                        current = currentText, showHint = status.current.isEmpty(),
                        style = Tokens.Type.subtitleLandscape.let { base -> weight?.let { base.copy(fontWeight = it) } ?: base },
                        scale = scale * phoneScale, offset = phoneOffset, color = color,
                        speakerColors = speakerColors, wholeLine = wholeLine)
                    // "Ekranı çevir" sonuçları: her çeviri kendi yazısının yerinde, aynı boyda ve özgün yazının stilinde
                    // (TV'deki gibi); GTA 6 telefonunun yazıları yanında mesaj kartı olarak gelir.
                    androidx.compose.foundation.layout.BoxWithConstraints(gameFrame(tablet)) {
                        // GTA 6 telefonunun sohbet paneli akışla çizilir (PhonePanel; Mac, iPhone, Windows, TV ile aynı).
                        val screenPanel = com.couchsubs.mobile.core.ScreenPhoneCard.panel(status.screen)
                        FadingPhonePanel(screenPanel, maxWidth, maxHeight)
                        // Ölçüleri gelen öğeler yerinde birebir çizilir (ExactBlocks); kalanlar eski yolla.
                        val screenItems = screenPanel?.outside ?: status.screen
                        ExactBlocks(screenItems.filter { it.surface != null && it.paint != null })
                        screenItems.forEach { item ->
                            if (item.surface != null && item.paint != null) return@forEach
                            if (item.surface != null) {
                                StyledBlock(item, maxWidth, maxHeight, fill = com.couchsubs.mobile.core.ScreenPhoneCard.isBackdrop(item))
                                return@forEach
                            }
                            val box = item.box
                            val width = maxOf(60.dp, maxWidth * (box.right - box.left).toFloat())
                            val size = (maxHeight.value * item.lineHeight * 0.8).coerceIn(10.0, 28.0).toFloat()
                            Text(item.translation, style = Tokens.Type.caption.copy(fontSize = size.sp, lineHeight = (size * 1.2f).sp),
                                color = Tokens.Color.text, textAlign = TextAlign.Start,
                                modifier = Modifier
                                    .offset(x = maxWidth * box.left.toFloat(), y = maxHeight * ((box.top + box.bottom) / 2).toFloat() - (size * 0.8f).dp)
                                    .width(width)
                                    .background(Color.Black.copy(alpha = 0.85f), androidx.compose.foundation.shape.RoundedCornerShape(corners.pick(4.dp, 0.dp)))
                                    .padding(4.dp))
                        }
                    }
                    // Ek alanların (görev, telefon, bildirim) çevirisi oyundaki yerinde küçük kutuda (TV ve iPhone'daki gibi).
                    androidx.compose.foundation.layout.BoxWithConstraints(gameFrame(tablet)) {
                        // Telefon paneli solarak gelir ve gider; "Ekranı çevir"in paneli ekrandayken o çizilir.
                        FadingPhonePanel(status.regions.firstNotNullOfOrNull { region ->
                            region.blocks?.let { com.couchsubs.mobile.core.ScreenPhoneCard.panel(it) }
                        }?.takeIf { status.screen.none { it.panel == com.couchsubs.mobile.core.ScreenPhoneCard.PanelPart.CARD } },
                            maxWidth, maxHeight)
                        status.regions.forEach { region ->
                            // Yanda Panel: GTA 6 telefonunun mesajları telefonun yanındaki sohbet panelinde (Mac, iPhone,
                            // Windows, TV ile aynı); "Ekranı çevir"in paneli ekrandayken o çizilir. Panel dışındaki yazılar yerinde.
                            val regionPanel = region.blocks?.let { com.couchsubs.mobile.core.ScreenPhoneCard.panel(it) }
                            if (regionPanel != null) {
                                com.couchsubs.mobile.core.ScreenTranslation.uncovered(regionPanel.outside.filter { it.surface != null }, status.screen)
                                    .forEach { item -> StyledBlock(item, maxWidth, maxHeight) }
                                return@forEach
                            }
                            // Ekran yazısı blokları özgün yerinde ve stilinde (zemin, yazı rengi, kalınlık, hizalama; TV'deki gibi).
                            // "Ekranı çevir" ekrandayken onun yazılarının yerindeki bloklar çizilmez (#827).
                            val styled = region.blocks?.filter { it.surface != null }
                                ?.let { com.couchsubs.mobile.core.ScreenTranslation.uncovered(it, status.screen) }
                            if (region.blocks?.any { it.surface != null } == true && styled.isNullOrEmpty()) return@forEach
                            if (!styled.isNullOrEmpty()) {
                                ExactBlocks(styled.filter { it.paint != null })
                                styled.filter { it.paint == null }.forEach { item -> StyledBlock(item, maxWidth, maxHeight) }
                                return@forEach
                            }
                            val box = region.box ?: com.couchsubs.mobile.core.TextBox(0.6, 0.05, 0.95, 0.2)
                            // "Ekran yazılarını altyazıdan ayır": stili bilinmeyen kutu altyazı kutusuna benzemesin
                            // (zeminsiz, beyaz, koyu gölgeli; Mac ile aynı). Altyazının yeri hiç değişmez.
                            Text(region.text,
                                style = if (setApart) Tokens.Type.caption.copy(shadow = androidx.compose.ui.graphics.Shadow(Color.Black, blurRadius = 6f))
                                    else Tokens.Type.caption,
                                color = if (setApart) Color.White else Tokens.Color.text,
                                modifier = Modifier
                                    .offset(x = maxWidth * box.left.toFloat(), y = maxHeight * box.top.toFloat())
                                    .widthIn(min = 120.dp, max = maxOf(120.dp, maxWidth * (box.right - box.left).toFloat()))
                                    .then(if (setApart) Modifier else Modifier.background(Color.Black.copy(alpha = 0.8f),
                                        androidx.compose.foundation.shape.RoundedCornerShape(corners.pick(6.dp, 0.dp))))
                                    .padding(6.dp))
                        }
                    }
                }
                // TV'nin eşleştirme isteği tam ekran altyazıdayken de görünür (onay penceresi ve üstte onay satırı).
                TvPairingPrompt(status.pairing)
            }
        }
    }

    /** Oyun karesinin çerçevesi: tablette ortada 16:9, telefonda tüm ekran. */
    private fun androidx.compose.foundation.layout.BoxScope.gameFrame(tablet: Boolean): Modifier =
        if (tablet) Modifier.align(Alignment.Center).aspectRatio(16f / 9f) else Modifier.fillMaxSize()

    /** Küçük pencerede (Resim içinde resim) mi; içerik buna göre çizilir. */
    private var inPip by mutableStateOf(false)

    override fun onResume() {
        super.onResume()
        TranslationService.syncPairing()
    }

    /** Android 11 ve öncesi: ana ekrana dönülürken küçük pencere burada açılır. */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        BackgroundPip.onUserLeave(this, BackgroundPip.wanted(this, LiveState.status.value))
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPip = isInPictureInPictureMode
    }
}

/**
 * "Bu telefonda" ekranının altyazısı ve alttaki ipucu (#1903). Altyazı ipucu satırının yeri dahil tüm alanı kullanır:
 * ekrana sığmazsa (büyük yazı, uzun çeviri) sığana dek küçülür, parmakla taşınınca ekrandan çıkmaz; altyazı ekrandayken
 * ipucu gizlenir. Eskiden altyazı sütunu alan boyunda kesiliyor, yukarı taşınınca altı ipucunun üstünde yarım kalıyordu.
 * iPhone: SubtitleScreen (Home.swift) aynı kurallar.
 */
@androidx.compose.runtime.Composable
internal fun PhoneSubtitleStack(
    previous: String?, current: String, showHint: Boolean, style: androidx.compose.ui.text.TextStyle, scale: Float,
    offset: Float, color: Color, speakerColors: Boolean, wholeLine: Boolean,
) {
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxSize()) {
        val area = constraints.maxHeight.toFloat()
        val width = constraints.maxWidth
        val measurer = androidx.compose.ui.text.rememberTextMeasurer()
        val gap = with(androidx.compose.ui.platform.LocalDensity.current) { Tokens.Space.gap.toPx() }
        val previousWrap = previous?.let { SubtitleWrap.fit(it) }
        val currentWrap = SubtitleWrap.fit(current)
        fun sized(base: Float, fit: Float) = style.copy(fontSize = style.fontSize * base * fit, lineHeight = style.lineHeight * base * fit)
        val previousBase = previousWrap?.let { scale * 0.8f * it.scale }
        val currentBase = scale * currentWrap.scale
        fun heightAt(fit: Float): Float {
            val bounds = androidx.compose.ui.unit.Constraints(maxWidth = width)
            val now = measurer.measure(currentWrap.text, sized(currentBase, fit), constraints = bounds).size.height.toFloat()
            val before = if (previousWrap == null || previousBase == null) 0f
                else measurer.measure(previousWrap.text, sized(previousBase, fit), constraints = bounds).size.height + gap
            return now + before
        }
        val fit = PhoneSubtitleLayout.fitScale(area) { heightAt(it) }
        val height = heightAt(fit)
        val top = (area - height) / 2
        val shift = PhoneSubtitleLayout.shift(offset * area, top, top + height, area)
        Column(Modifier.align(Alignment.TopCenter).fillMaxWidth()
            .wrapContentHeight(align = Alignment.Top, unbounded = true)
            .offset { androidx.compose.ui.unit.IntOffset(0, (top + shift).roundToInt()) },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(Tokens.Space.gap)) {
            // Uzun çeviri en çok 3 satıra dengeli bölünür (bkz. SubtitleWrap); ekrana sığmazsa küçülür.
            if (previousWrap != null && previousBase != null && previous != null)
                Text(PhoneSubtitleActivity.speakerText(previousWrap.text, previous, speakerColors, wholeLine),
                    style = sized(previousBase, fit), color = color.copy(alpha = 0.4f), textAlign = TextAlign.Center)
            Text(PhoneSubtitleActivity.speakerText(currentWrap.text, current, speakerColors, wholeLine),
                style = sized(currentBase, fit), color = color, textAlign = TextAlign.Center)
        }
        if (showHint) Column(Modifier.align(Alignment.BottomCenter), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(androidx.compose.ui.res.stringResource(R.string.subtitle_screen_gesture_hint), style = Tokens.Type.caption,
                color = Tokens.Color.secondary, textAlign = TextAlign.Center)
            Text(androidx.compose.ui.res.stringResource(R.string.subtitle_screen_note), style = Tokens.Type.caption,
                color = Tokens.Color.secondary)
        }
    }
}

/**
 * Yerinde birebir çizim ([com.couchsubs.mobile.core.TextPaint] gelen öğeler; Mac StreamWindow ScreenTextBlocks, TV ve
 * Windows ile aynı yerleşim: [com.couchsubs.mobile.core.ScreenFit.exact]). Kutu örtü sınırında, opak, köşesiz ve
 * gölgesiz; zemin ölçülen renk ya da degrade (yatay/dikey), yazı özgün renk ve kalınlıkta; k. satır
 * `top + k * lineHeight`'ta, `rowHeight` yüksekliğinin dikey ortasında, hizaya göre. Grup aynı boyda çizilir, uzun çeviri
 * boş tarafa uzar; yazı kesilmez. Öğeler birlikte yerleşir (grubun ortak boyu için).
 *
 * Çizim kipi ([com.couchsubs.mobile.core.TextPaint.mode]; TV ve Mac/iPhone, Windows ile aynı): yanına yazmada kutu yok,
 * yazı özgün renkte, okunurluk için yumuşak gölgeyle (açık yazıda koyu, koyu yazıda açık); ikizde her ikiz kutu bir kez,
 * yazılardan önce, ölçülen zeminle, özgünle aynı boyda yuvarlak köşeli çizilir (kuyruk köşesi köşeli + küçük üçgen);
 * genişliği ve yüksekliği içeriğe göre (sol iç boşluk sağda da, alt iç boşluk özgündeki kadar; yazı küçülmez); kenar
 * çizgisi kutunun dışında; kişi resmi daire içinde; yazılar zeminsiz.
 * Özgün yazı dar ise (konuşma satırı değilse) gömülü dar yazı tipi (Barlow Condensed, res/font) ile çizilir ve ölçülür.
 */
@androidx.compose.runtime.Composable
private fun ExactBlocks(items: List<com.couchsubs.mobile.core.ScreenTranslation.Item>) {
    if (items.isEmpty()) return
    val context = androidx.compose.ui.platform.LocalContext.current
    // Gömülü dar yazı tipi (normal, kalın); yüklenemezse sistemin dar ailesi.
    val narrowFaces = remember(context) {
        fun load(id: Int) = runCatching { androidx.core.content.res.ResourcesCompat.getFont(context, id) }.getOrNull()
        load(com.couchsubs.mobile.R.font.barlow_condensed_medium) to load(com.couchsubs.mobile.R.font.barlow_condensed_bold)
    }
    androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
        val w = size.width.toDouble()
        val h = size.height.toDouble()
        val inputs = items.mapNotNull { item -> com.couchsubs.mobile.core.ScreenFit.ExactInput.of(item, w, h)?.let { item to it } }
        fun paintFor(bold: Boolean, condensed: Boolean, fontSize: Double) = android.graphics.Paint().apply {
            isAntiAlias = true
            textSize = fontSize.toFloat()
            val embedded = if (!condensed) null else if (bold) narrowFaces.second else narrowFaces.first
            typeface = embedded ?: android.graphics.Typeface.create(if (condensed) "sans-serif-condensed" else "sans-serif",
                if (bold) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL)
        }
        /** Özgün yazı dar ve konuşma satırı değil (#1297: konuşma satırı hiç dar çizilmez). */
        fun condensed(item: com.couchsubs.mobile.core.ScreenTranslation.Item) =
            item.look?.condensed == true && !com.couchsubs.mobile.core.ScreenFit.isDialogue(item)
        // Ölçü çizilecek yazı tipiyle; öğeler karışıksa geniş olanı (kalın, dar olmayan) alınır: yazı kutudan taşmaz.
        val measureBold = inputs.any { it.first.look?.bold == true }
        val measureCondensed = inputs.isNotEmpty() && inputs.all { condensed(it.first) }
        val placed = com.couchsubs.mobile.core.ScreenFit.exact(inputs.map { it.second }) { text, fontSize ->
            paintFor(measureBold, measureCondensed, fontSize).measureText(text).toDouble()
        }
        fun parse(hex: String?): Int? = hex?.let { runCatching { android.graphics.Color.parseColor(it) }.getOrNull() }
        drawIntoCanvas { canvas ->
            val native = canvas.nativeCanvas
            // İkiz paneller (yazılardan önce, her kutu bir kez).
            val drawnTwins = mutableSetOf<com.couchsubs.mobile.core.TextBox>()
            for ((k, _) in placed.withIndex()) {
                val paint = inputs[k].first.paint ?: continue
                val twin = paint.twin ?: continue
                if (paint.mode != com.couchsubs.mobile.core.TextPaint.MODE_TWIN || !drawnTwins.add(twin)) continue
                val members = placed.indices.filter { inputs[it].first.paint?.twin == twin }
                val tl = (twin.left * w).toFloat()
                val tt = (twin.top * h).toFloat()
                val pad = members.minOf { placed[it].left }.toFloat() - tl
                val face = paint.portraitTwin
                val content = maxOf(members.maxOf { placed[it].left + placed[it].width }.toFloat(),
                    face?.let { (it.right * w).toFloat() } ?: tl)
                // Özgünle aynı boyda; Türkçe uzunsa sağa, satırı kırılırsa aşağı uzar (alt iç boşluk özgündeki kadar).
                val tr = maxOf(content + maxOf(0f, pad), tl + 1f, tl + ((twin.right - twin.left) * w).toFloat())
                val bottom = members.maxOf { placed[it].top + placed[it].height }
                val spotBottom = members.mapNotNull { inputs[it].first.paint?.spot?.bottom }.maxOrNull()?.let { it * h } ?: bottom
                val tb = maxOf((twin.bottom - twin.top) * h, bottom + (twin.bottom * h - spotBottom) - tt).toFloat() + tt
                val r = (paint.radius * h).toFloat()
                // Kenar çizgisi: kutunun dışında, her yanda kendi kalınlığında (köşesiz ince şerit).
                val edge = paint.edge
                val edgeColor = edge?.let { parse(it.color) }
                if (edge != null && edgeColor != null) {
                    fun px(v: Double) = if (v > 0) maxOf(1.0, Math.round(v * h).toDouble()).toFloat() else 0f
                    native.drawRect(tl - px(edge.left), tt - px(edge.top), tr + px(edge.right), tb + px(edge.bottom),
                        android.graphics.Paint().apply { style = android.graphics.Paint.Style.FILL; color = edgeColor })
                }
                val fill = android.graphics.Paint().apply {
                    isAntiAlias = true
                    style = android.graphics.Paint.Style.FILL
                    color = parse(paint.background) ?: android.graphics.Color.BLACK
                }
                native.drawRoundRect(tl, tt, tr, tb, r, r, fill)
                when (paint.tail) {
                    "left" -> {
                        native.drawRect(tl, tb - r, tl + r, tb, fill)
                        native.drawPath(android.graphics.Path().apply {
                            moveTo(tl, tb - 1); lineTo(tl + r, tb - 1); lineTo(tl, tb + 0.6f * r); close()
                        }, fill)
                    }
                    "right" -> {
                        native.drawRect(tr - r, tb - r, tr, tb, fill)
                        native.drawPath(android.graphics.Path().apply {
                            moveTo(tr, tb - 1); lineTo(tr - r, tb - 1); lineTo(tr, tb + 0.6f * r); close()
                        }, fill)
                    }
                }
                val image = paint.portraitImage
                if (face != null && image != null) {
                    val bytes = runCatching { android.util.Base64.decode(image.substringAfter(","), android.util.Base64.DEFAULT) }.getOrNull()
                    val bitmap = bytes?.let { android.graphics.BitmapFactory.decodeByteArray(it, 0, it.size) }
                    if (bitmap != null) {
                        val dst = android.graphics.RectF((face.left * w).toFloat(), (face.top * h).toFloat(),
                            (face.right * w).toFloat(), (face.bottom * h).toFloat())
                        native.save()
                        native.clipPath(android.graphics.Path().apply { addOval(dst, android.graphics.Path.Direction.CW) })
                        native.drawBitmap(bitmap, null, dst, android.graphics.Paint().apply { isFilterBitmap = true })
                        native.restore()
                    }
                }
            }
            for ((k, p) in placed.withIndex()) {
                val item = inputs[k].first
                val paint = item.paint ?: continue
                val left = p.left.toFloat()
                val top = p.top.toFloat()
                val right = (p.left + p.width).toFloat()
                val bottom = (p.top + p.height).toFloat()
                val covering = paint.mode == com.couchsubs.mobile.core.TextPaint.MODE_COVER || paint.spot == null
                val fill = android.graphics.Paint().apply { style = android.graphics.Paint.Style.FILL }
                val first = parse(paint.background) ?: android.graphics.Color.BLACK
                val second = parse(paint.background2)
                if (second != null && paint.direction != null) {
                    fill.shader = if (paint.direction == "v") android.graphics.LinearGradient(left, top, left, bottom, first, second, android.graphics.Shader.TileMode.CLAMP)
                    else android.graphics.LinearGradient(left, top, right, top, first, second, android.graphics.Shader.TileMode.CLAMP)
                } else fill.color = first
                if (covering) native.drawRect(left, top, right, bottom, fill)
                val text = paintFor(item.look?.bold == true, condensed(item), p.fontSize).apply {
                    color = parse(item.surface?.foreground) ?: android.graphics.Color.WHITE
                    if (paint.mode == com.couchsubs.mobile.core.TextPaint.MODE_BESIDE) {
                        // Okunurluk: açık yazıda koyu, koyu yazıda açık yumuşak gölge (oyunun istem yazısı gibi).
                        val light = android.graphics.Color.luminance(color) > 0.5f
                        setShadowLayer(maxOf(1f, p.fontSize.toFloat() * 0.12f), 0f, 0f,
                            if (light) android.graphics.Color.argb(200, 0, 0, 0) else android.graphics.Color.argb(200, 255, 255, 255))
                    }
                }
                val metrics = text.fontMetrics
                for ((row, line) in p.lines.withIndex()) {
                    val width = text.measureText(line)
                    val x = when (inputs[k].second.align) {
                        "right" -> right - width
                        "center" -> left + (p.width.toFloat() - width) / 2
                        else -> left
                    }
                    val rowTop = top + (row * p.lineHeight).toFloat()
                    val baseline = rowTop + p.rowHeight.toFloat() / 2 - (metrics.ascent + metrics.descent) / 2
                    native.drawText(line, x, baseline, text)
                }
            }
        }
    }
}

/**
 * Otomatik ekran yazısının ve "Ekranı çevir"in bir bloğu, özgün yazının yerinde ve stilinde: zemin rengi (her zeminde tam
 * opak; özgün yazı arasından görünmez, #827), yazı rengi, kalınlık, dar aile, hizalama. Yerleşim TV, Mac ve iPhone ile aynı
 * ([ScreenFit.lines]): yazı boyu özgün satır yüksekliğinden; kutu özgün yazının genişliğinde kalır, yana hiç genişlemez.
 * Türkçe uzunsa yatayda biraz sıkışır, sonra küçülür, sonra satır kırılıp kutu aşağı uzar: yandaki tuş simgesi görünür
 * kalır (#1203).
 */
@androidx.compose.runtime.Composable
private fun StyledBlock(
    item: com.couchsubs.mobile.core.ScreenTranslation.Item, width: androidx.compose.ui.unit.Dp, height: androidx.compose.ui.unit.Dp,
    /** Kutu özgün yüksekliğinde dolu (telefon kartının zemini). */
    fill: Boolean = false,
) {
    val surface = item.surface ?: return
    val look = item.look
    fun color(hex: String, alpha: Float = 1f) = runCatching { Color(android.graphics.Color.parseColor(hex)).copy(alpha = alpha) }.getOrDefault(Color.Black)
    val box = item.box
    val density = androidx.compose.ui.platform.LocalDensity.current
    val widthPx = with(density) { width.toPx() }.toDouble()
    val heightPx = with(density) { height.toPx() }.toDouble()
    val basePx = (heightPx * item.lineHeight * 0.95).coerceAtLeast(8.0)
    val bold = look?.bold == true
    val paint = android.graphics.Paint().apply {
        textSize = basePx.toFloat()
        typeface = android.graphics.Typeface.create(
            if (look?.condensed == true) "sans-serif-condensed" else "sans-serif",
            if (bold) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL)
    }
    val leftPx = box.left * widthPx
    val boxWidthPx = (box.right - box.left) * widthPx
    val fit = com.couchsubs.mobile.core.ScreenFit.lines(item.translation, boxWidthPx, item.rows,
        com.couchsubs.mobile.core.ScreenFit.floor(basePx, heightPx)) { paint.measureText(it).toDouble() }
    val fontPx = basePx * fit.scale
    val boxHeightPx = (box.bottom - box.top) * heightPx
    val pitchPx = maxOf(boxHeightPx / maxOf(1, fit.lines.size), fontPx * 1.05)
    val toDp = { px: Double -> with(density) { px.toFloat().toDp() } }
    Column(
        modifier = Modifier
            .offset(x = toDp(leftPx), y = height * box.top.toFloat())
            .width(toDp(boxWidthPx))
            .then(if (fill) Modifier.height(height * (box.bottom - box.top).toFloat()) else Modifier)
            .background(color(surface.background)),
    ) {
        for (text in fit.lines) {
            Text(text, maxLines = 1, softWrap = false,
                style = Tokens.Type.caption.copy(
                    fontSize = with(density) { fontPx.toFloat().toSp() }, lineHeight = with(density) { pitchPx.toFloat().toSp() },
                    fontWeight = if (bold) androidx.compose.ui.text.font.FontWeight.Bold else androidx.compose.ui.text.font.FontWeight.Normal,
                    fontFamily = if (look?.condensed == true) androidx.compose.ui.text.font.FontFamily(android.graphics.Typeface.create("sans-serif-condensed", android.graphics.Typeface.NORMAL)) else null,
                ),
                color = color(surface.foreground),
                textAlign = when (look?.align) { "right" -> TextAlign.End; "center" -> TextAlign.Center; else -> TextAlign.Start },
                modifier = Modifier
                    // Satır sıkıştırılmadan önceki genişliğinde, yazının alanına ortalı; ortasından yatayda ölçeklenince alanın
                    // tamamını kaplar (hiza satırın içinde korunur).
                    .requiredWidth(toDp(boxWidthPx / fit.squeeze))
                    .graphicsLayer { scaleX = fit.squeeze.toFloat() })
        }
    }
}
