// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import com.couchsubs.mobile.BuildConfig
import com.couchsubs.mobile.account.ExitReport
import com.couchsubs.mobile.core.CrashSummaries
import com.couchsubs.mobile.core.LogShare
import java.io.File

/**
 * "Günlükleri paylaş" ve "Günlüğü gönder"in ortak metni: başlık (sürüm, cihaz, ekran yazısı ayarları) ve günlükler,
 * maskelenmiş ([LogShare.combined]). Ana iş parçacığında çağrılmaz (logcat okunur).
 */
internal fun collectLogText(app: Context): String {
    val logcat = runCatching {
        val process = ProcessBuilder("logcat", "-d", "-v", "threadtime", "--pid=${android.os.Process.myPid()}")
            .redirectErrorStream(true).start()
        // Kitaplık gürültüsü atılmadan kesilince günlük oturumun yalnız son birkaç dakikasını kapsıyordu (CS-QF3P3E).
        LogShare.withoutLibraryNoise(process.inputStream.bufferedReader().use { it.readText() }).takeLast(LogShare.MAX_BYTES_PER_LOG)
    }.getOrNull()
    // Sayılıp henüz yazılmamış yinelemelerin özeti kalıcı günlüğe yazılsın.
    runCatching { com.couchsubs.mobile.translation.TranslationLog.flush() }
    // Paket özeti güncel olsun (CS-23K2TN): yüklü paketler (önbellekten) ve inen paketlerin sürümleri.
    runCatching { com.couchsubs.mobile.Services.installedPacks(app) }
    runCatching { com.couchsubs.mobile.Services.packStore.installed() }
    val header = "CouchSubs Android ${BuildConfig.VERSION_NAME} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}) · " +
        "${Build.MANUFACTURER} ${Build.MODEL}" +
        // Ekran yazısı ayarları (#1391).
        (runCatching { "\n" + com.couchsubs.mobile.settings.SessionLogSummary.of(com.couchsubs.mobile.settings.AppSettings(app)) }
            .getOrDefault(""))
    return LogShare.combined(header, listOf(
        "logcat (Remote Play, altyazı)" to logcat,
        // Bağlantı ve sağlık satırları (PS5/Xbox oturumu, kopma nedeni, TV, ısı, bellek), çevrimiçi motorun hata durumu ve
        // hizmetin sınır/kota/red yanıtı (#1461, CS-EE2VKK); logcat bunları kod çözücü satırlarıyla saniyeler içinde siler.
        com.couchsubs.mobile.translation.TranslationLog.FILE_NAME to runCatching {
            LogShare.tail(File(app.filesDir, com.couchsubs.mobile.translation.TranslationLog.FILE_NAME))
        }.getOrNull(),
        "tvinstall.log" to runCatching { LogShare.tail(File(app.filesDir, "tvinstall.log")) }.getOrNull(),
    ), crashes = runCatching { collectCrashSummaries(app) }.getOrDefault(emptyList()))
}

/**
 * "=== çökme özetleri ===" bölümünün kaynakları: Android 11+ ApplicationExitInfo (son 7 gün; yerel çökme, bellek
 * yetmedi, ANR, Java çökmesi, sistemin öldürmesi; ANR'de iz metni) ve files/cokme'deki yakalanmamış Java hatası
 * yığınları. Yığını yazılmış Java çökmesinin ApplicationExitInfo kaydı tekrarlanmaz.
 */
internal fun collectCrashSummaries(app: Context): List<com.couchsubs.mobile.core.CrashSummary> {
    val own = CrashSummaries.load(com.couchsubs.mobile.Services.crashFolder(app))
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return own
    val now = System.currentTimeMillis()
    val exits = runCatching {
        app.getSystemService(android.app.ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, 16)
    }.getOrDefault(emptyList())
    val listed = exits.filter { info ->
        now - info.timestamp <= CrashSummaries.MAX_AGE_MS && info.reason in ExitReport.SUMMARIZED &&
            !(info.reason == ExitReport.REASON_CRASH && own.any { kotlin.math.abs(it.date.time - info.timestamp) < 60_000 })
    }.map { info ->
        val trace = when (info.reason) {
            ExitReport.REASON_ANR -> runCatching {
                info.traceInputStream?.use { stream -> String(stream.readBytes().let { it.copyOf(minOf(it.size, 1 shl 20)) }, Charsets.UTF_8) }
            }.getOrNull()
            // Yerel çökme: tombstone (protobuf, Android 12+) sinyal/abort/iş parçacığı/ilk 8 çerçeve özetine çevrilir.
            ExitReport.REASON_CRASH_NATIVE -> nativeCrashSummary(info)?.let { com.couchsubs.mobile.core.Tombstone.text(it) }
            else -> null
        }
        com.couchsubs.mobile.core.CrashSummary(
            "cikis-${ExitReport.reasonName(info.reason)}-${info.pid}",
            java.util.Date(info.timestamp),
            CrashSummaries.exitSummary(ExitReport.reasonName(info.reason), info.timestamp, info.description, info.importance,
                info.pss, info.rss, trace),
        )
    }
    return own + listed
}

/** Yerel çökmenin tombstone özeti (Android 12+; [com.couchsubs.mobile.core.Tombstone]); okunamazsa null. */
@androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
internal fun nativeCrashSummary(info: android.app.ApplicationExitInfo): com.couchsubs.mobile.core.Tombstone.Summary? =
    // Android 11'de yerel çökmenin izi protobuf değildir.
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || info.reason != ExitReport.REASON_CRASH_NATIVE) null
    else runCatching { info.traceInputStream?.use { com.couchsubs.mobile.core.Tombstone.read(it) } }.getOrNull()

/**
 * Profil › Hakkında › "Günlükleri paylaş": bu uygulamanın günlüğü (logcat; Remote Play, altyazı ve TV satırları; iPhone'daki
 * remoteplay.log ve altyazi.log'un karşılığı) ve varsa tvinstall.log tek metin dosyasında, kişisel veri maskelenmiş
 * ([LogShare]) paylaşım sayfasıyla gönderilir (Mesajlar, Gmail, Drive, Quick Share). Dosya önbellekte
 * (cache/logs/couchsubs-logs.txt) FileProvider ile verilir.
 */
internal fun shareLogs(context: Context) {
    val app = context.applicationContext
    Thread {
        val text = collectLogText(app)
        val file = runCatching {
            File(app.cacheDir, "logs").apply { mkdirs() }.resolve(LogShare.FILE_NAME).apply { writeText(text) }
        }.getOrNull() ?: return@Thread
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.logs", file)
        val send = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, "CouchSubs ${LogShare.FILE_NAME}")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(LogShare.FILE_NAME, uri)
        Handler(Looper.getMainLooper()).post {
            runCatching {
                context.startActivity(Intent.createChooser(send, null)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        }
    }.start()
}
