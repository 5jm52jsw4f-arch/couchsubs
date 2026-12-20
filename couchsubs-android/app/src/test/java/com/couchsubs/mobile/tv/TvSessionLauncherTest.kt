// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.tv
import com.couchsubs.mobile.R
import org.json.JSONObject
import org.junit.Test
import org.junit.Assert.*
class TvSessionLauncherTest {
    @Test fun bothBrandsReceiveServerAndKeyWithoutAdb() {
        val address = "http://192.168.1.4:8787"
        val key = "ABCDEFGHIJKLMNOPQRSTUV"
        val lg = JSONObject(TvSessionLauncher.launchMessage(TvBrand.LG, address, key)).getJSONObject("payload")
        assertEquals("com.couchsubs.tv", lg.getString("id"))
        val samsung = JSONObject(TvSessionLauncher.launchMessage(TvBrand.SAMSUNG, address, key)).getJSONObject("params").getJSONObject("data")
        assertEquals("CouchSubsT.CouchSubs", samsung.getString("appId"))
        for (params in listOf(lg.getJSONObject("params"), JSONObject(samsung.getString("metaTag")))) {
            assertEquals(address, params.getString("server")); assertEquals(key, params.getString("key"))
        }
    }
    /** #637, #511: kurulu olmayan uygulamaya DEEP_LINK gidince Smart Hub "Sunucu bakım altında (1544007)" diyor. */
    @Test fun samsungInstalledAppListDecidesLaunch() {
        assertEquals("ed.installedApp.get", JSONObject(TvSessionLauncher.SAMSUNG_INSTALLED_APPS_REQUEST).getJSONObject("params").getString("event"))
        val listed = """{"data":{"data":[{"appId":"111299001912","app_type":2,"name":"YouTube"},{"appId":"CouchSubsT.CouchSubs","app_type":2,"name":"CouchSubs"}]},"event":"ed.installedApp.get","from":"host"}"""
        assertEquals(TvSessionLauncher.SamsungAppPresence(true, 2), TvSessionLauncher.samsungInstalledApp(listed))
        assertEquals(TvSessionLauncher.SamsungAppPresence(false, null), TvSessionLauncher.samsungInstalledApp(listed.replace("CouchSubsT.CouchSubs", "Baska.App")))
        assertNull(TvSessionLauncher.samsungInstalledApp("""{"event":"ed.edenTV.update","data":{}}"""))
        assertNull(TvSessionLauncher.samsungInstalledApp("not json"))
        assertEquals("DEEP_LINK", TvSessionLauncher.samsungActionType(2))
        assertEquals("DEEP_LINK", TvSessionLauncher.samsungActionType(null))
        assertEquals("NATIVE_LAUNCH", TvSessionLauncher.samsungActionType(4))
        val native = JSONObject(TvSessionLauncher.launchMessage(TvBrand.SAMSUNG, "http://1.2.3.4:8787", "k", "NATIVE_LAUNCH"))
        assertEquals("NATIVE_LAUNCH", native.getJSONObject("params").getJSONObject("data").getString("action_type"))
    }
    /**
     * TV'den silinmiş uygulama "kurulu" bilinirse bekçi her 30 sn'de listesiz DEEP_LINK gönderiyor, TV her seferinde
     * "Sunucu bakım altında (1544007)" diyordu: listesiz açma, uygulama her bağlandığında bir kez.
     */
    @Test fun samsungDirectLaunchIsAllowedOncePerAppConnection() {
        val host = "198.51.100.77"
        val logged = mutableListOf<String>()
        TvSessionLauncher.samsungAppConnected(host)
        assertTrue(TvSessionLauncher.samsungAllowsDirect(host, logged::add))
        // Uygulama bağlanmadı: bilgi bayat sayılır, liste belirler; satır bir kez yazılır.
        assertFalse(TvSessionLauncher.samsungAllowsDirect(host, logged::add))
        assertFalse(TvSessionLauncher.samsungAllowsDirect(host, logged::add))
        assertEquals(1, logged.size)
        assertTrue(logged[0].contains("kurulu uygulama listesine bakılıyor"))
        // Uygulama bağlandı: hak yenilenir.
        TvSessionLauncher.samsungAppConnected(" $host ")
        assertTrue(TvSessionLauncher.samsungAllowsDirect(host, logged::add))
        TvSessionLauncher.samsungAppConnected(host)
    }

    /**
     * #1158: uygulama TV'den silinince telefon onu "kurulu" gösteriyor, kurulum önerilmiyordu. Bayat bilgide liste kesin
     * "yok" derse eşli TV'nin sürümü ve "bağlandı" kaydı silinir (eşli TV kalır); yanıtsız liste ve başka TV silmez.
     */
    @Test fun samsungMissingListForgetsTheInstalledRecord() {
        val missing = TvSessionLauncher.SamsungAppPresence(false, null)
        assertTrue(TvSessionLauncher.samsungForgetsOnList(true, missing))
        assertFalse(TvSessionLauncher.samsungForgetsOnList(true, null))
        assertFalse(TvSessionLauncher.samsungForgetsOnList(true, TvSessionLauncher.SamsungAppPresence(true, 2)))
        assertFalse(TvSessionLauncher.samsungForgetsOnList(false, missing))

        val tv = InstalledTv(TvBrand.SAMSUNG, "192.168.1.40", version = "0.9.80")
        val (kept, seen) = TvSessionLauncher.samsungForgetMissing(tv, "192.168.1.40", " 192.168.1.40 ")
        assertEquals(tv.copy(version = null), kept)
        assertNull(seen)
        assertFalse(TvSessionLauncher.samsungKnownInstalled(kept!!, seen))
        // Başka TV'nin bildirimi kayda dokunmaz.
        assertEquals(tv to "192.168.1.40", TvSessionLauncher.samsungForgetMissing(tv, "192.168.1.40", "192.168.1.99"))
        val lg = InstalledTv(TvBrand.LG, "192.168.1.40", version = "0.9.80")
        assertEquals(lg, TvSessionLauncher.samsungForgetMissing(lg, null, "192.168.1.40").first)
        assertTrue(TvSessionLauncher.samsungMissingLine("1.2.3.4").contains("TV uygulaması silinmiş"))

        // Silinen bilgiden sonra yeniden kurulup bağlanınca listesiz açma hakkı yine verilir.
        val host = "192.168.1.240"
        assertTrue(TvSessionLauncher.samsungAllowsDirect(host))
        assertFalse(TvSessionLauncher.samsungAllowsDirect(host))
        TvSessionLauncher.samsungForget(host)
        assertTrue(TvSessionLauncher.samsungAllowsDirect(host))
        TvSessionLauncher.samsungForget(host)
    }

    /** beta.63: liste geliştirici moduyla kurulan uygulamayı içermiyorsa telefon uygulamayı hiç açmıyordu. */
    @Test fun samsungKnownInstalledAppLaunchesWithoutTheList() {
        val missing = TvSessionLauncher.SamsungAppPresence(false, null)
        // Uygulama bu TV'den daha önce bağlandı ya da bu telefon kurdu: liste "yok" dese de açılır.
        assertEquals("DEEP_LINK", TvSessionLauncher.samsungAction(true, missing))
        assertEquals("DEEP_LINK", TvSessionLauncher.samsungAction(true, null))
        // Hiç bağlanmamış ve kurulum kaydı yok: liste belirler; listede yoksa komut gönderilmez (#637).
        assertNull(TvSessionLauncher.samsungAction(false, missing))
        assertEquals("DEEP_LINK", TvSessionLauncher.samsungAction(false, TvSessionLauncher.SamsungAppPresence(true, 2)))
        assertEquals("NATIVE_LAUNCH", TvSessionLauncher.samsungAction(false, TvSessionLauncher.SamsungAppPresence(true, 4)))
        // Liste 3 sn'de gelmedi: kurulu olmayan uygulamaya DEEP_LINK Smart Hub'ı mağazaya yollar, TV "Samsung sunucusuna
        // bağlanılamıyor (AS400)" der (Samsung 7 Series 2018); komut gönderilmez, tvinstall.log'a yazılır.
        assertNull(TvSessionLauncher.samsungAction(false, null))
        assertTrue(TvSessionLauncher.samsungNotSentLine("1.2.3.4", null).contains("uygulama listesi 3 sn'de gelmedi; açma isteği gönderilmedi"))
        assertTrue(TvSessionLauncher.samsungNotSentLine("1.2.3.4", missing).contains("açma isteği gönderilmedi"))
        assertEquals(R.string.tv_open_not_installed, TvOpenProblem.reason(TvOpenProblem.NOT_INSTALLED))

        val unknown = InstalledTv(TvBrand.SAMSUNG, "192.168.1.40")
        assertFalse(TvSessionLauncher.samsungKnownInstalled(unknown, null))
        assertFalse(TvSessionLauncher.samsungKnownInstalled(unknown, "192.168.1.41"))
        assertTrue(TvSessionLauncher.samsungKnownInstalled(unknown, "192.168.1.40"))
        assertTrue(TvSessionLauncher.samsungKnownInstalled(unknown.copy(version = "0.9.44"), null))
        assertFalse(TvSessionLauncher.samsungKnownInstalled(InstalledTv(TvBrand.LG, "192.168.1.40", version = "0.9.44"), "192.168.1.40"))
    }
    @Test fun registrationUsesPreviouslyApprovedTvCredential() {
        val payload = JSONObject(TvSessionLauncher.registerMessage("stored-tv-key")).getJSONObject("payload")
        assertEquals("stored-tv-key", payload.getString("client-key"))
        assertEquals("PROMPT", payload.getString("pairingType"))
        assertFalse(JSONObject(TvSessionLauncher.registerMessage(null)).getJSONObject("payload").has("client-key"))
    }

    /** Android TV: uygulama telefonun adresiyle açılır, bağlanana kadar arada bir yeniden; anahtar gitmez (iPhone'daki gibi). */
    @Test fun androidTvIsOpenedWithThePhoneAddressUntilItConnects() {
        val opened = mutableListOf<String>()
        val logged = mutableListOf<String>()
        var rounds = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120", 41235), "http://192.168.1.124:8787",
            active = { rounds < 4 }, connected = { rounds >= 2 },
            open = { host, port, params, _ -> opened += "$host:$port $params"; "Starting" }, log = { logged += it },
            sleep = { rounds++; false }, now = { rounds * 30_000L })
        assertEquals(List(2) { """192.168.1.120:41235 {"server":"http://192.168.1.124:8787"}""" }, opened)
        assertEquals(1, logged.size)
    }

    /**
     * X, Android TV 8 (Mac beta.74): bağlanmış uygulamanın bağlantısı düşünce (kullanıcı kumandadan açtı, başka girişe geçti)
     * bekçi onu bir daha açmaz; hiç bağlanmayan en çok üç kez açılır, TV'de zaten çalışıyorsa açılış sayılmaz. "Otomatik
     * açmayı dene" sayacı sıfırlar.
     */
    @Test fun androidTvIsNotReopenedOnceConnectedAndAtMostThreeTimesOtherwise() {
        var rounds = 0
        var opens = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 40 }, connected = { rounds == 3 }, open = { _, _, _, _ -> opens++; "Starting" },
            sleep = { rounds++; false }, now = { rounds * 5_000L })
        assertEquals(1, opens)

        rounds = 0
        var tries = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 120 }, connected = { false },
            open = { _, _, _, restart ->
                // Çalışan ama bağlanmayan uygulama bir kez kapatılıp açılır (#1248 yolu); o aynı denemenin parçası, sayılmaz.
                if (!restart) tries++
                if (restart || rounds >= 30) "Starting" else com.couchsubs.mobile.tv.android.AndroidTvInstaller.ALREADY_RUNNING
            },
            sleep = { rounds++; rounds == 100 }, now = { rounds * 5_000L }, resumeWaitMs = 0)
        // X (beta.77), "izni sürekli yeniden istiyor": "zaten açık" da bir ADB bağlantısıdır ve sayılır (eskiden sayılmıyor,
        // 30 sn'de bir sınırsız bağlantı açılıyordu). İlk 3 deneme; 100. turda yeniden dene: 3 deneme daha.
        assertEquals(3 + 3, tries)
    }

    /** X (beta.77): onaysız TV'de her ADB bağlantısı izin sorusu açar; çeviri boyunca en çok üç kez sorulur. */
    @Test fun unapprovedAndroidTvIsNotAskedOverAndOver() {
        var rounds = 0
        var tries = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 720 }, connected = { false },
            open = { _, _, _, _ -> tries++
                throw com.couchsubs.mobile.tv.android.AndroidInstallException(com.couchsubs.mobile.tv.android.AndroidInstallError.NOT_APPROVED) },
            sleep = { rounds++; false }, now = { rounds * 5_000L })
        assertEquals(3, tries)
    }

    /**
     * #985: Android TV DHCP'den yeni adres aldı, kurulum onu yeni adreste bulup kaydı güncelledi. Bekçi eski adreste açmaya
     * çalışıp duruyordu; artık kayıtlı TV'nin yeni adresine geçer ve orada yeniden dener.
     */
    @Test fun androidTvKeeperFollowsTheNewAddress() {
        var rounds = 0
        val opened = mutableListOf<String>()
        val logged = mutableListOf<String>()
        var saved = InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120")
        TvSessionLauncher.keepAndroidTvOpen(saved, "http://192.168.1.124:8787",
            active = { rounds < 12 }, connected = { false },
            open = { host, port, _, _ -> opened += "$host:$port"; throw java.io.IOException("ADB kapalı") }, log = { logged += it },
            sleep = { rounds++; if (rounds == 4) saved = InstalledTv(TvBrand.ANDROID_TV, "192.168.1.121"); false },
            now = { rounds * 30_000L }, current = { saved })
        assertEquals(listOf("192.168.1.120:5555", "192.168.1.120:5555", "192.168.1.120:5555",
            "192.168.1.121:5555", "192.168.1.121:5555", "192.168.1.121:5555"), opened)
        assertTrue(logged.any { it.contains("192.168.1.120:5555 → 192.168.1.121:5555") })
    }

    /**
     * #1757 (CS-JQE8YD, CS-DS23XU): TV yeniden başlayınca kablosuz hata ayıklamanın portu değişti (41153 → 38981). Bekçi
     * kayıtlı porta gidip duruyordu; artık ağda bulunan yeni portla açar, kaydı günceller ve günlüğe yazar. Kayıt bekçinin
     * kendi bulduğu portla güncellenince "yeni adreste" sayılıp sayaç sıfırlanmaz.
     */
    @Test fun androidTvKeeperFollowsTheChangedWirelessDebuggingPort() {
        var rounds = 0
        val opened = mutableListOf<String>()
        val logged = mutableListOf<String>()
        var saved = InstalledTv(TvBrand.ANDROID_TV, "192.168.1.101", 41153)
        var lookups = 0
        TvSessionLauncher.keepAndroidTvOpen(saved, "http://192.168.1.102:8787",
            active = { rounds < 12 }, connected = { rounds >= 1 },
            open = { host, port, _, _ -> opened += "$host:$port"; "Starting" }, log = { logged += it },
            sleep = { rounds++; false }, now = { rounds * 30_000L }, current = { saved },
            followPort = { host, port -> lookups++; if (host == "192.168.1.101" && port == 41153) 38981 else null },
            onPortChanged = { saved = saved.copy(port = it) })
        assertEquals(listOf("192.168.1.101:38981"), opened)
        assertEquals(1, lookups)
        assertEquals(38981, saved.port)
        assertTrue(logged.contains("kablosuz hata ayıklama portu değişti: 41153 → 38981"))
        assertFalse(logged.any { it.contains("yeni adreste") })
    }

    /** Yeni portla açılamazsa (eşleşme yok, onay gerekiyor) kayıt değişmez; hata var olan yoldan bildirilir. */
    @Test fun changedPortIsNotSavedWhenOpeningFails() {
        var rounds = 0
        var saved = InstalledTv(TvBrand.ANDROID_TV, "192.168.1.101", 41153)
        val problems = mutableListOf<TvOpenProblem?>()
        TvSessionLauncher.keepAndroidTvOpen(saved, "http://192.168.1.102:8787",
            active = { rounds < 2 }, connected = { false },
            open = { _, _, _, _ ->
                throw com.couchsubs.mobile.tv.android.AndroidInstallException(com.couchsubs.mobile.tv.android.AndroidInstallError.NOT_APPROVED) },
            sleep = { rounds++; false }, now = { rounds * 30_000L }, current = { saved },
            followPort = { _, _ -> 38981 }, onPortChanged = { saved = saved.copy(port = it) }, onOpenResult = { problems += it })
        assertEquals(41153, saved.port)
        assertTrue(problems.isNotEmpty() && problems.all { it != null })
    }

    @Test fun connectedAndroidTvAppNeverGetsAnAdbConnection() {
        var rounds = 0
        var tries = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 720 }, connected = { true }, open = { _, _, _, _ -> tries++; "Starting" },
            sleep = { rounds++; false }, now = { rounds * 5_000L })
        assertEquals(0, tries)
    }

    /**
     * Android TV bekçisi Samsung'daki #1248 yolunu izler: uygulama çalışıyor ama 10 sn'de bağlanmıyorsa bir kez kapatılıp
     * (am force-stop) temiz açılır; bağlanırsa dokunulmaz (Windows AndroidTvLauncherTests, Mac/iPhone AndroidTVLauncherTests).
     */
    @Test fun runningAndroidTvAppThatDoesNotConnectIsForceStoppedAndStartedOnce() {
        val opens = mutableListOf<Boolean>()
        val logged = mutableListOf<String>()
        var clock = 0L
        val output = TvSessionLauncher.openAndroidTv({ restart -> opens += restart
            if (restart) "Starting: Intent" else com.couchsubs.mobile.tv.android.AndroidTvInstaller.ALREADY_RUNNING },
            connected = { false }, now = { clock }, sleep = { clock += it }, log = { logged += it })
        assertEquals(listOf(false, true), opens)
        assertEquals("Starting: Intent", output)
        assertEquals(TvSessionLauncher.SAMSUNG_RESUME_WAIT_MS, clock)
        assertTrue(logged.single().contains("am force-stop"))
    }

    @Test fun runningAndroidTvAppThatConnectsIsLeftAlone() {
        val opens = mutableListOf<Boolean>()
        var clock = 0L
        TvSessionLauncher.openAndroidTv({ opens += it; com.couchsubs.mobile.tv.android.AndroidTvInstaller.ALREADY_RUNNING },
            connected = { clock >= 2_000 }, now = { clock }, sleep = { clock += it })
        assertEquals(listOf(false), opens)
    }

    @Test fun closedOrBroughtToFrontAndroidTvApp() {
        val opens = mutableListOf<Boolean>()
        TvSessionLauncher.openAndroidTv({ opens += it; "Starting: Intent { cmp=com.couchsubs.tv/.MainActivity }" }, connected = { false },
            sleep = { })
        assertEquals(listOf(false), opens)
        opens.clear()
        var clock = 0L
        TvSessionLauncher.openAndroidTv({ opens += it; "Warning: Activity not started, its current task has been brought to the front" },
            connected = { false }, now = { clock }, sleep = { clock += it })
        assertEquals(listOf(false, true), opens)
        assertTrue(TvSessionLauncher.androidTvResumed(com.couchsubs.mobile.tv.android.AndroidTvInstaller.ALREADY_RUNNING))
        assertFalse(TvSessionLauncher.androidTvResumed("Starting: Intent"))
    }

    @Test fun runningTvAppIsRecognised() {
        val installer = com.couchsubs.mobile.tv.android.AndroidTvInstaller
        assertTrue(installer.isRunning("    * Hist #0: ActivityRecord{6c1b2f0 u0 com.couchsubs.tv/.MainActivity t42}"))
        assertTrue(installer.isRunning("  * ServiceRecord{9f3e2a1 u0 com.couchsubs.tv/.OverlayService}"))
        assertFalse(installer.isRunning("    * Hist #0: ActivityRecord{2a1d9e1 u0 com.android.tv.launcher/.MainActivity t1}"))
        assertFalse(installer.isRunning("  mLastPausedActivity: ActivityRecord{6c1b2f0 u0 com.couchsubs.tv/.MainActivity t42}"))
        assertFalse(installer.isRunning("/system/bin/sh: grep: not found"))
        assertFalse(installer.isRunning(""))
    }

    @Test fun closedAdbOnAndroidTvIsSilentAndLoggedOnce() {
        val logged = mutableListOf<String>()
        var rounds = 0
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 3 }, connected = { false },
            open = { _, port, _, _ -> assertEquals(5555, port); throw java.io.IOException("ADB kapalı") }, log = { logged += it },
            sleep = { rounds++; false }, now = { rounds * 30_000L })
        assertEquals(listOf("Android TV (192.168.1.120:5555) telefonun adresiyle açılamadı: ADB kapalı"), logged)
    }

    /** Mobil sürümü deneyen kullanıcı (21 Kas): açma sessizce başarısız oluyordu; nedeni ana ekrana bildirilir. */
    @Test fun androidTvReportsWhyItCouldNotOpen() {
        val results = mutableListOf<TvOpenProblem?>()
        var rounds = 0
        val failures = ArrayDeque(listOf<Exception?>(java.io.IOException("ADB kapalı"),
            com.couchsubs.mobile.tv.android.AndroidInstallException(com.couchsubs.mobile.tv.android.AndroidInstallError.NOT_APPROVED), null))
        TvSessionLauncher.keepAndroidTvOpen(InstalledTv(TvBrand.ANDROID_TV, "192.168.1.120"), "http://192.168.1.124:8787",
            active = { rounds < 3 }, connected = { false },
            open = { _, _, _, _ -> failures.removeFirst()?.let { throw it }; "Starting" }, sleep = { rounds++; false },
            onOpenResult = { results += it }, now = { rounds * 30_000L })
        assertEquals(listOf(TvOpenProblem.DEBUG_OFF, TvOpenProblem.DEBUG_NOT_APPROVED, null), results)
    }

    @Test fun openProblemDependsOnTheSavedKey() {
        assertEquals(TvOpenProblem.NOT_PAIRED, TvOpenProblem.shown(TvOpenProblem.UNREACHABLE, TvBrand.LG, hasKey = false))
        assertEquals(TvOpenProblem.UNREACHABLE, TvOpenProblem.shown(TvOpenProblem.UNREACHABLE, TvBrand.SAMSUNG, hasKey = true))
        assertEquals(TvOpenProblem.DEBUG_OFF, TvOpenProblem.shown(TvOpenProblem.DEBUG_OFF, TvBrand.ANDROID_TV, hasKey = false))
        assertNull(TvOpenProblem.shown(null, TvBrand.LG, hasKey = false))
        assertNotEquals(TvOpenProblem.openOnTv(TvBrand.ANDROID_TV), TvOpenProblem.openOnTv(TvBrand.LG))
        assertEquals(TvOpenProblem.openOnTv(TvBrand.SAMSUNG), TvOpenProblem.openOnTv(TvBrand.LG))
        assertNull(TvOpenProblem.reason(null))
        TvOpenProblem.entries.forEach { assertNotNull(TvOpenProblem.reason(it)) }
    }

    @Test fun lgKeeperReportsEachConnectAttempt() {
        val results = mutableListOf<TvOpenProblem?>()
        val control = object : LgControl {
            override fun foregroundAppId() = "com.couchsubs.tv"
            override fun launch() {}
            override fun close() {}
        }
        val controls = ArrayDeque(listOf<LgControl?>(null, control))
        var steps = 0
        LgKeeper.keep(open = { controls.removeFirstOrNull() }, active = { steps++ < 3 }, consolePort = { null }, sleep = { },
            onOpenResult = { results += it })
        assertEquals(listOf(TvOpenProblem.UNREACHABLE, null), results)
    }

    /** "Otomatik açmayı dene" LG'de TV'de ne açık olursa olsun CouchSubs'ı öne getirir. */
    @Test fun lgKeeperLaunchesOnRetry() {
        var launches = 0
        val control = object : LgControl {
            override fun foregroundAppId() = "com.webos.app.home"
            override fun launch() { launches++ }
            override fun close() {}
        }
        var steps = 0
        val retries = ArrayDeque(listOf(false, true))
        LgKeeper.keep(open = { control }, active = { steps++ < 3 }, consolePort = { null }, sleep = { },
            retry = { retries.removeFirstOrNull() ?: false })
        assertEquals(1, launches)
    }

    /** Samsung: eskiden Android telefon uygulamayı yalnız bir kez açmayı deniyordu; bağlı değilken yeniden açılır. */
    @Test fun samsungIsReopenedWhileTheAppIsAway() {
        // 15 sn'de bir bakılır; ilk açma launch()'ta (0. sn), ikincisi 30. sn'de, 60. sn'de uygulama bağlanır.
        var time = 0L
        var opens = 0
        var notOpened = 0
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.SAMSUNG, "192.168.1.50"), connected = { time >= 60_000 },
            active = { time < 90_000 }, sleep = { time += it; false }, now = { time }, notOpened = { notOpened++ }) { opens++ }
        assertEquals(1, opens)
        assertEquals(2, notOpened)
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.LG, "192.168.1.50"), connected = { false }, active = { true }) { opens++ }
        assertEquals(1, opens)
    }

    /**
     * Samsung: TV uygulaması hiç bağlanmazsa açma seyrelir (30 sn, 1, 2, 5 dk) ve en çok 6 deneme olur; eskiden çeviri boyunca
     * 30 sn'de bir yeni uzaktan kumanda bağlantısı açılıyordu, TV bir süre sonra "Otomatik açılamadı" diyordu. "Otomatik
     * açmayı dene" sayacı sıfırlar (Mac/iPhone ve Windows ile aynı).
     */
    @Test fun samsungOpenBacksOffAndStops() {
        var time = 0L
        val opens = mutableListOf<Long>()
        val labels = mutableListOf<String>()
        val logs = mutableListOf<String>()
        var retryAt: Long? = null
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.SAMSUNG, "192.168.1.50"), connected = { false },
            active = { time < 60 * 60_000L }, now = { time }, log = { logs += it },
            sleep = { time += it; if (retryAt != null && time >= retryAt!!) { retryAt = null; true } else false }) {
            opens += time
            labels += it
        }
        // ilk deneme launch()'ta (0. sn); sonra 30, 90, 210, 510, 810. sn; bir saat boyunca başka deneme yok.
        assertEquals(listOf(30_000L, 90_000L, 210_000L, 510_000L, 810_000L), opens)
        assertEquals(listOf("2/6", "3/6", "4/6", "5/6", "6/6"), labels)
        assertEquals(1, logs.count { it.contains("otomatik açma durdu") })

        time = 0L
        opens.clear()
        retryAt = 20 * 60_000L
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.SAMSUNG, "192.168.1.50"), connected = { false },
            active = { time < 25 * 60_000L }, now = { time }, sleep = { time += it; if (retryAt != null && time >= retryAt!!) { retryAt = null; true } else false }) {
            opens += time
        }
        // 20. dk'da "Otomatik açmayı dene": hemen açılır, aralık yeniden 30 sn'den başlar.
        assertEquals(listOf(30_000L, 90_000L, 210_000L, 510_000L, 810_000L, 1_200_000L, 1_230_000L, 1_290_000L, 1_410_000L), opens)
    }

    /**
     * Anynet+ döngüsü (CS-NP2RR2): TV uygulamayı açılır açılmaz kapatıyorsa bekçi son kısa düşüşten sonra 5 dk açmaz;
     * "Otomatik açmayı dene" döngüyü unutur ve hemen açar (Mac/iPhone ve Windows ile aynı).
     */
    @Test fun samsungSourceSwitchLoopHoldsOpening() {
        val loop = SamsungSourceSwitch()
        assertFalse(loop.note("link drop (app hidden; open 2s, quiet 2s)", null, 0.0))
        assertTrue(loop.note("link drop (app hidden; open 2s, quiet 2s)", null, 20.0))
        var time = 0L
        val opens = mutableListOf<Long>()
        var retried = 0
        var retryAt: Long? = 10 * 60_000L
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.SAMSUNG, "192.168.1.50"), connected = { loop.holdsOpen(time / 1000.0) },
            active = { time < 11 * 60_000L }, now = { time }, onRetry = { retried++; loop.reset() },
            sleep = { time += it; if (retryAt != null && time >= retryAt!!) { retryAt = null; true } else false }) {
            opens += time
        }
        assertTrue(opens.toString(), opens.isNotEmpty() && opens.first() >= 320_000L)
        assertEquals(1, retried)
        assertTrue(opens.toString(), 600_000L in opens)
    }

    @Test fun samsungOpenRuleResetsAfterAHealthyConnection() {
        val rule = SamsungOpenRule(maxAttempts = 2)
        assertTrue(rule.shouldTry(false, 0))
        assertTrue(rule.shouldTry(false, 30_000))
        assertFalse(rule.shouldTry(false, 10 * 60_000))
        assertTrue(rule.exhausted)
        assertFalse(rule.shouldTry(true, 11 * 60_000))   // bağlandı: TV'ye dokunulmaz
        assertFalse(rule.shouldTry(true, 21 * 60_000))   // 10 dk kesintisiz bağlı: sayaç sıfırlandı
        assertFalse(rule.exhausted)
        assertTrue(rule.shouldTry(false, 22 * 60_000))   // sonradan kapandı: yeniden açılır
    }

    /** "Otomatik açmayı dene" beklemeyi keser: "açmadı" denetimi atlanır, hemen açılır. */
    @Test fun samsungRetryOpensWithoutWaiting() {
        var sleeps = 0
        var opens = 0
        var notOpened = 0
        TvSessionLauncher.keepSamsungOpen(InstalledTv(TvBrand.SAMSUNG, "192.168.1.50"), connected = { false }, active = { opens < 1 },
            sleep = { sleeps++; true }, notOpened = { notOpened++ }) { opens++ }
        assertEquals(1, opens)
        assertEquals(1, sleeps)
        assertEquals(0, notOpened)
        assertTrue(com.couchsubs.mobile.tv.samsung.SamsungInstaller.sdbLaunched("app_id[CouchSubsT.CouchSubs] launched"))
        assertFalse(com.couchsubs.mobile.tv.samsung.SamsungInstaller.sdbLaunched("app_id[CouchSubsT.CouchSubs] launch failed"))
        assertEquals(com.couchsubs.mobile.R.string.tv_open_not_opened, TvOpenProblem.reason(TvOpenProblem.NOT_OPENED))
    }

    /**
     * Samsung 55QN70F (30 Kas): modem TV'ye yeni adres verince sdb eski adreste açamıyor, uzaktan kumanda komutu da eski
     * adrese gidiyordu. sdb açamazsa TV ağda aranır; yeni adreste bulunduysa açma yeni adresle baştan denenir. sdb açtıysa
     * ağ aranmaz (Windows SamsungLauncherTests, Mac/iPhone SSAPClientTests ile aynı).
     */
    @Test fun samsungSdbFailureLooksForMovedTvBeforeRemote() {
        var searches = 0
        assertEquals(TvSessionLauncher.SamsungFirstOpen.OPENED, TvSessionLauncher.openSamsungFirst({ true }) { searches++; true })
        assertEquals(0, searches)
        assertEquals(TvSessionLauncher.SamsungFirstOpen.MOVED, TvSessionLauncher.openSamsungFirst({ false }) { searches++; true })
        assertEquals(TvSessionLauncher.SamsungFirstOpen.NOT_OPENED, TvSessionLauncher.openSamsungFirst({ false }) { searches++; false })
        assertEquals(2, searches)
    }
}
