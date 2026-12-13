// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics

/// GTA 6'da elde açık telefon. Uyumlu gözlemlerle açılır (`openPoints`): iki sıkı gözlem, ya da bir sıkı gözlem ve onun
/// yerinde gevşek doğrulama / yanları zayıf aday, ya da üç zayıf gözlem. Tek menü ya da altyazı karesi telefon açmaz.
public final class GamePhoneTracker {
    public static let intervalMs = 330
    /// Aramanın aralık katsayısı: bellek sınırdayken birkaç saniye seyrekleşir (`MemoryGuard.phoneFactor`; 1 olağan).
    public var slowdown = 1
    /// Isı basamağı (`ReadPace.thermalLevel`; 0 normal … 3 kritik). Isı yüksekken telefon kapalıyken arama seyrekleşir
    /// (`ReadPace.phoneSearchFactor`); telefon açıkken ya da doğrulanmayı bekleyen gözlem varken her zamanki aralık.
    public var thermal = 0
    /// Isıdan seyrekleşme günlüğe yazıldı (ısı düşünce yeniden yazılabilir).
    private var loggedHotSearch = false
    /// Gözlem: bulunan yer, sıkı aramayla mı bulundu ve sıkı aramanın sonucu (gerçek aramada; denemelerde nil).
    typealias Sighting = (pose: GamePhoneGeometry.Pose?, strict: Bool, probe: GamePhoneGeometry.Probe?)
    private let sight: (CGImage, GamePhoneGeometry.Pose?) -> Sighting
    private var lastTime: Int?
    private var shown: GamePhoneGeometry.Pose?

    private var clock = 0
    private lazy var trace = DropLog(clock: { [unowned self] in self.clock })
    /// Telefonun açılması, kapanması ve oynadığı için açılmaması altyazı günlüğüne (`PhoneTrace`; sınırlı). nil: altyazı
    /// günlüğü (Windows ve Android ile aynı satırlar).
    public var onLog: ((String) -> Void)?

    public init() {
        sight = { image, near in
            let (pose, probe) = GamePhoneGeometry.search(image, near: near)
            return (pose, pose != nil && probe.step == .found, probe)
        }
        holds = true
        glows = true
    }
    /// Açık telefon ıskalanınca son yerinde izi karşılaştırılır mı (`PhonePrint`; gerçek aramada; denemelerin sahte
    /// gözlemlerinde kapalı).
    private var holds = false
    /// Açık telefonun izi (son gerçek gözlemden), alındığı an ve iz tutuyor mu.
    private var print: [Int]?
    private var printAt = 0
    private var holding = false
    private var lastSimilarity = 0.0
    /// İz gerçek gözlemde en çok bu aralıkla (ms) yenilenir.
    static let printRefreshMs = 1000
    /// Açık telefon arama ve izde ıskalanınca son yerinde ekranının ışığına bakılır mı (`PhoneGlow`; gerçek aramada ve
    /// ışık denemelerinde).
    private var glows = false
    /// Son gerçek gözlemde ışıklı ekran (karanlık sahnede; yoksa nil), alındığı an, ışıkla tutuluyor mu ve son ölçülen ışık.
    private var glow: PhoneGlow.Glow?
    private var glowAt: Int?
    private var glowing = false
    private var lastGlow: PhoneGlow.Glow?
    /// Açık telefonun yerindeki sahne (`PhoneScene`; son gerçek gözlemden), açıldığından beri gerçek gözlem sayısı ve sahneyle
    /// tutuluyor mu.
    private var scene: [Double]?
    private var sceneAt = 0
    private var sightings = 0
    private var sceneHolding = false
    /// Son örnek telefonu, yerindeki sahne değiştiği için kapattı (telefon indirildi): TV'deki telefon kutusu beklemeden
    /// kalkar (`RegionWatcher` telefon kutusunu `closeHoldMs` tutmaz). Telefon başka nedenle kapanınca ya da açıkken false.
    public private(set) var gone = false
    init(locate: @escaping (CGImage) -> GamePhoneGeometry.Pose?) { sight = { image, _ in (locate(image), true, nil) } }
    init(locate: @escaping (CGImage, GamePhoneGeometry.Pose?) -> GamePhoneGeometry.Pose?) {
        sight = { image, near in (locate(image, near), true, nil) }
    }
    /// Denemeler: gözlem ve gücü (strict: sıkı arama; değilse gevşek doğrulama ya da yanları zayıf aday). `glows`: açık
    /// telefon ıskalanınca ekran ışığına gerçek karede bakılır (`PhoneGlow`).
    init(sight: @escaping (CGImage) -> (pose: GamePhoneGeometry.Pose, strict: Bool)?, glows: Bool = false) {
        self.sight = { image, _ in
            guard let seen = sight(image) else { return (nil, false, nil) }
            return (seen.pose, seen.strict, nil)
        }
        self.glows = glows
    }

    private func note(_ reason: String) { trace.note(PhoneTrace.component, reason, "", log: onLog) }

    /// Sıkı aramayla bulunan telefonun gözlem puanı.
    static let strongPoints = 2
    /// Gevşek doğrulamanın (doğrulanmayı bekleyen gözlemin yerinde hoparlör, kamera ve alt çentik) ya da yanları zayıf
    /// adayın (`GamePhoneGeometry.weakSide`) gözlem puanı.
    static let weakPoints = 1
    /// Yeni telefon, art arda uyumlu gözlemlerin puanı buna varınca açılır: iki sıkı gözlem (önceki kural), sıkı gözlem ve
    /// gevşek doğrulama, ya da üç zayıf gözlem. Önceden yalnız art arda iki sıkı gözlem açıyordu: sıkı arama telefonu ara
    /// sıra bulunca (açık kasa açık zeminde, el örtüyor, karanlık) telefon hiç açılmıyor, mesajları altyazı gibi okunuyordu
    /// (#1251, beta-102: altyazı süzgeci telefonu tek sıkı gözlem ve gevşek doğrulamayla 3 sn tuttu, izleyici hiç açmadı;
    /// Windows ve Android ile aynı).
    static let openPoints = 3
    /// Doğrulanmayı bekleyen gözlem, arada ıskalı örnek olsa da bu kadar süre (ms) geçerli kalır; ıskasız art arda örnekler
    /// süreye bakılmadan birleşir (seyrek örneklemede de telefon açılır).
    static let pendingMs = 1000
    private var pending: GamePhoneGeometry.Pose?
    private var pendingAt = 0
    private var pendingPoints = 0
    private var pendingMisses = 0
    private var pendingStrict = false
    private let missLog = PhoneMissLog()
    private let status = PhoneSearchStatus()

    public func sample(_ image: CGImage, now: Int) -> (sampled: Bool, pose: GamePhoneGeometry.Pose?) {
        // Isı yüksekken telefon kapalıyken (açık telefon ve taze bekleyen gözlem yok) arama seyrekleşir; telefon görülünce
        // sonraki örnekten itibaren her zamanki aralık (CS-3KAQR6).
        let idle = shown == nil && !pendingFresh(now)
        let factor = max(1, slowdown, ReadPace.phoneSearchFactor(thermal: thermal, phoneOpen: !idle))
        if let lastTime, now >= lastTime, now - lastTime < Self.intervalMs * factor { return (false, shown) }
        lastTime = now
        clock = now
        if thermal < 2 {
            loggedHotSearch = false
        } else if idle, !loggedHotSearch {
            loggedHotSearch = true
            (onLog ?? SubtitleLog.write)(ReadPace.phoneSearchLine(thermal: thermal, intervalMs: Self.intervalMs))
        }
        let wasShown = shown != nil
        // Açık telefonun ya da doğrulanmayı bekleyen gözlemin yerinde gevşek doğrulama da denenir
        // (`GamePhoneGeometry.locate(near:)`): beyaz ya da mavi ekranlı uygulamada (haber, ayarlar, hava) telefonun yanları
        // zemine karışıyor, sıkı arama ıskalıyordu. Yeni telefonda sıkı arama ıskalarsa yanları zayıf aday (`Probe.weak`)
        // zayıf gözlem sayılır.
        let seen = sight(image, shown ?? (pendingFresh(now) ? pending : nil))
        var found = seen.pose
        var strict = seen.strict
        var probe = seen.probe
        if found == nil, shown == nil, let weak = probe?.weak {
            found = weak
            strict = false
        }
        // Akıl sınırı: telefon ekranın küçük, dikey bir parçasıdır. Dışındaki bir aday (menüde ya da koyu ekranda yanlış
        // eşleşme) kabul edilmez; TV'de büyük opak telefon kutusu oyun görüntüsünü kapatırdı (Windows ile aynı).
        if let pose = found, !Self.plausible(pose.bounds, width: image.width, height: image.height) {
            if strict { probe?.step = .implausible }
            found = nil
            strict = false
        }
        // Açık telefon bu örnekte bulunamadı: son yerinde izi tutuyorsa telefon yerinde sayılır (`PhonePrint`). Karanlıkta
        // sıkı arama telefonu ara sıra buluyor, açılan telefon iki ıskada kapanıp yeniden açılmıyordu (X, beta-107: "bir kez
        // çevrildi, sonra kayboldu").
        var held = false
        lastSimilarity = 0
        if holds, found == nil, let current = shown, let print {
            let hold = GamePhoneGeometry.hold(image, current, print: print)
            lastSimilarity = hold.similarity
            if let pose = hold.pose {
                found = pose
                strict = false
                held = true
            }
        }
        // Açık telefon aramada ve izde ıskalandı: yerindeki sahne son gerçek gözlemdekiyle aynıysa (`PhoneScene`) telefon
        // `steadyGraceMs`'e dek tutulur. #1385 CS-3XU7G3, CS-J2BUG2 (Android beta.126): elde sallanan telefonda aramaların
        // %60–85'i ıskalanıyor, iz %0–55 benziyor, telefon 1,0–1,1 sn'de kapanıp 0,7–8 sn'de yeniden açılıyordu. Telefon
        // indirilince yerinde oyunun sahnesi kalır, sahne tutmaz: her zamanki sürede kapanır.
        var sceneSame: Bool?
        if found == nil, let current = shown, let scene {
            sceneSame = GamePhoneGeometry.scene(image, current).map { PhoneScene.same(scene, $0) } ?? false
        }
        let steady = sceneSame == true && sightings >= Self.steadySightings
        // Açık telefon aramada da izde de ıskalandı: karanlık sahnede ekranı son gerçek gözlemdeki kadar aydınlıksa ve çevresi
        // karanlıksa telefon yerinde sayılır, `PhoneGlow.holdMs` dolana dek kapanmaz (#1443: kasa koyu ve düz, iz tutmuyor,
        // telefon ~1 sn'de bir kapanıp açılıyordu). Telefon indirilince son yerde ışık kalmaz, her zamanki sürede kapanır.
        var glowHeld = false, glowExpired = false
        lastGlow = nil
        if glows, found == nil, let current = shown, let glow {
            if Self.elapsed(since: lastSeen, now) < PhoneGlow.holdMs {
                lastGlow = GamePhoneGeometry.glow(image, current)
                glowHeld = lastGlow.map { PhoneGlow.holds(glow, $0, print: lastSimilarity) } ?? false
            } else {
                glowExpired = true
            }
        }
        let points = found == nil ? 0 : strict ? Self.strongPoints : Self.weakPoints
        var unseen = (ms: 0, misses: 0)
        var movedFrom: GamePhoneGeometry.Pose?
        if let current = shown, let found,
           found.bounds.isClose(to: current.bounds, tolerance: strict ? Self.strictMoveTolerance : Self.sameTolerance) {
            // Açık telefonun yakınında tek bir gözlem: aynı telefon, yeri güncellenir. Sıkı aramanın bulduğu telefon daha çok
            // oynamış da olabilir (el hızlı oynadı): yine aynı telefon sayılır, önceden ıska sayılıp telefonu kapatıyordu.
            shown = found
            misses = 0
            lastSeen = now
            if !held {
                sightings += 1
                keepPrint(image, found, now: now)
                keepGlow(image, found, now: now)
                keepScene(image, found, now: now)
            }
        } else if shown != nil, glowHeld || !Self.closes(misses: misses + 1, unseenMs: Self.elapsed(since: lastSeen, now), steady: steady) {
            // Açık telefon tek bir karede bulunamadı ya da el titredi: hemen kapanmaz. Önceden tek ıska paneli kapatıyor,
            // yeniden açılış iki gözlem bekleyip bütün sayfayı yeniden çeviriyordu; çeviriler gidip geliyordu (X'teki
            // bildirim). Telefon gerçekten indirilince `missGraceMs` sonra kapanır (`closes`).
            misses += 1
        } else if shown != nil {
            unseen = (Self.elapsed(since: lastSeen, now), misses + 1)
            shown = nil
            misses = 0
            clearPending()
        } else if let found {
            // Yeni telefon: doğrulanmayı bekleyen gözlemin yakınındaysa puanı eklenir, değilse yeni bekleyen gözlem olur.
            if let pending, found.bounds.isClose(to: pending.bounds, tolerance: Self.sameTolerance), pendingMisses == 0 || pendingFresh(now) {
                pendingPoints += points
            } else {
                if let pending, pendingMisses == 0 { movedFrom = pending }
                if pending != nil { missLog.unconfirmed(strict: pendingStrict) }
                pendingPoints = points
                pendingStrict = false
            }
            pending = found
            pendingAt = now
            pendingMisses = 0
            pendingStrict = pendingStrict || strict
            if pendingPoints >= Self.openPoints {
                shown = found
                misses = 0
                lastSeen = now
                clearPending()
                print = nil
                glow = nil
                glowAt = nil
                scene = nil
                sightings = 1
                keepPrint(image, found, now: now)
                keepGlow(image, found, now: now)
                keepScene(image, found, now: now)
            }
        } else if pending != nil {
            pendingMisses += 1
            if !pendingFresh(now) {
                missLog.unconfirmed(strict: pendingStrict)
                clearPending()
            }
        }
        gone = false
        if !wasShown, shown != nil {
            note(PhoneTrace.opened)
        } else if wasShown, shown == nil {
            note(PhoneTrace.closed(afterMs: unseen.ms, misses: unseen.misses))
            if sceneSame == false {
                gone = true
                note(PhoneTrace.sceneLost)
            }
            if holds, print != nil { note(PhoneTrace.printLost(lastSimilarity)) }
            if glowExpired {
                note(PhoneTrace.glowExpired)
            } else if glows, glow != nil, let lastGlow {
                note(PhoneTrace.glowLost(screen: lastGlow.screen, ring: lastGlow.ring))
            }
            print = nil
            glow = nil
            glowAt = nil
            lastGlow = nil
            scene = nil
            sightings = 0
        }
        // Telefon olağan sürenin (`missGraceMs`) ötesinde yalnız sahnesiyle tutuluyor.
        let sceneHeld = shown != nil && steady && !glowHeld && Self.elapsed(since: lastSeen, now) >= Self.missGraceMs
        if sceneHeld, !sceneHolding { note(PhoneTrace.sceneHeld) }
        sceneHolding = sceneHeld
        if held, !holding { note(PhoneTrace.held(lastSimilarity)) }
        holding = held && shown != nil
        if glowHeld, !glowing, let lastGlow { note(PhoneTrace.glowHeld(screen: lastGlow.screen, ring: lastGlow.ring)) }
        glowing = glowHeld && shown != nil
        // Telefon art arda iki örnekte bulundu ama yeri çok oynadı: hiç açılmıyor, okuma da başlamıyor (önceden sessizdi).
        if shown == nil, let found, let movedFrom {
            note(PhoneTrace.moving(PhoneTrace.shift(found.bounds, movedFrom.bounds)))
        }
        // İlk açılış ıskalanınca nedeni (en ileri geçilen ölçüt, en iyi aday) sınırlı aralıkla günlüğe (#1251).
        if shown != nil {
            missLog.reset()
        } else if let probe {
            missLog.note(probe, now: now) { [weak self] line in self?.note(line) }
        }
        // Arama durumu 30 sn'de bir (telefon hiç bulunamasa da): ıska ölçütü, parlaklık, kare biçimi (Android ve Windows aynı).
        if status.note(probe, seen: found != nil, now: now) {
            note(status.line(open: shown != nil, width: image.width, height: image.height,
                             median: PhoneSearchStatus.median(image), frame: PhoneSearchStatus.frame(image)))
        }
        return (true, shown)
    }

    /// Açık telefonun izini gerçek gözlemden alır (en çok `printRefreshMs`'de bir).
    private func keepPrint(_ image: CGImage, _ pose: GamePhoneGeometry.Pose, now: Int) {
        guard holds, print == nil || now < printAt || now - printAt >= Self.printRefreshMs,
              let fresh = GamePhoneGeometry.print(image, pose) else { return }
        print = fresh
        printAt = now
    }

    /// Açık telefonun ekran ışığını gerçek gözlemden alır (en çok `printRefreshMs`'de bir): karanlık sahnede ışıklı ekran
    /// (`PhoneGlow.lit`). Yenilemede ışıklı ölçülmezse önceki ışıklı kayıt kalır (`PhoneGlow.refreshed`).
    private func keepGlow(_ image: CGImage, _ pose: GamePhoneGeometry.Pose, now: Int) {
        guard glows, glowAt.map({ now < $0 || now - $0 >= Self.printRefreshMs }) ?? true else { return }
        glow = PhoneGlow.refreshed(glow, GamePhoneGeometry.glow(image, pose))
        glowAt = now
    }

    /// Açık telefonun yerindeki sahneyi gerçek gözlemden alır (`PhoneScene`; en çok `printRefreshMs`'de bir).
    private func keepScene(_ image: CGImage, _ pose: GamePhoneGeometry.Pose, now: Int) {
        guard holds, scene == nil || now < sceneAt || now - sceneAt >= Self.printRefreshMs,
              let fresh = GamePhoneGeometry.scene(image, pose) else { return }
        scene = fresh
        sceneAt = now
    }

    private func pendingFresh(_ now: Int) -> Bool { pending != nil && now >= pendingAt && now - pendingAt <= Self.pendingMs }

    private func clearPending() {
        pending = nil
        pendingPoints = 0
        pendingMisses = 0
        pendingStrict = false
    }

    /// Açık telefon bu kadar süre (ms) görülmezse kapanır; çevirisi hemen kalkar (izleyici `closePhone`). Önceden süre
    /// değil örnek sayılıyordu (art arda 4 ıska): örnekler seyrek geldiğinde (Android'de ağır kare, takılan akış) telefon
    /// indirildikten 3–4 sn sonra kalkıyordu (#1334). Tek karelik ıska yine kapatmaz: en az `minimumMisses` ıska gerekir;
    /// yalnız telefon `2 × missGraceMs` boyunca hiç görülmediyse tek ıska yeter. 330 ms aralıkla ~1 sn (Windows ve Android
    /// ile aynı).
    static let missGraceMs = 900
    /// Altyazı süzgecinin açık telefonu bulunamadığı aramalarda tuttuğu arama sayısı (`SubtitlePipeline.heldPhone`); telefon
    /// oturumunun kapanması süreyle ölçülür (`missGraceMs`).
    static let missGrace = 3
    static let minimumMisses = 2
    /// Saat geri giderse süre ölçülemez: art arda bu kadar ıskada her durumda kapanır (eski kural).
    static let maximumMisses = 4
    private var misses = 0
    /// Telefonun en son görüldüğü an (ms).
    private var lastSeen = 0

    /// Telefon açıldığından beri en az bu kadar gerçek gözlemle görüldüyse ve yerindeki sahne aynıysa (`PhoneScene`) ıskada
    /// `steadyGraceMs`'e dek tutulur (#1385 CS-3XU7G3, CS-J2BUG2; Windows ve Android ile aynı).
    static let steadySightings = 2
    /// Yerindeki sahnesi aynı kalan telefon bu kadar süre (ms) görülmezse kapanır.
    static let steadyGraceMs = 2500
    /// Saat geri giderse: sahnesi aynı telefon art arda bu kadar ıskada her durumda kapanır.
    static let steadyMaximumMisses = 10

    /// Açık telefon `misses` ıskadan, `unseenMs` görülmeden sonra kapansın mı; `steady`: yerindeki sahne aynı
    /// (`steadyGraceMs`).
    static func closes(misses: Int, unseenMs: Int, steady: Bool = false) -> Bool {
        if steady { return misses >= steadyMaximumMisses || (misses >= minimumMisses && unseenMs >= steadyGraceMs) }
        return misses >= maximumMisses || (misses >= minimumMisses && unseenMs >= missGraceMs) || unseenMs >= 2 * missGraceMs
    }

    private static func elapsed(since time: Int, _ now: Int) -> Int { now >= time ? now - time : 0 }

    /// Açık telefonun yeni gözlemi en çok bu kadar oynadıysa (kutunun her kenarı, kareye oranla) aynı telefondur; sıkı
    /// aramanın gözleminde `strictMoveTolerance` (Windows ve Android ile aynı).
    static let sameTolerance = 0.035, strictMoveTolerance = 0.1

    /// Telefon kutusunun alanı (kareye oranla) bu aralıkta olmalı.
    static let minArea = 0.04, maxArea = 0.35

    /// Telefon kutusu akla yatkın mı: alanı karenin %4–%35'i, piksel olarak dikey (yükseklik/genişlik 0,9–2,6; eğik
    /// telefonun sınır kutusu dikey telefondan geniştir), yüksekliği karenin en çok %85'i, genişliği en çok yarısı, merkezi karenin sol kenarında ya da üst üçte birinde değil.
    static func plausible(_ region: CropRegion, width: Int, height: Int) -> Bool {
        let w = region.right - region.left, h = region.bottom - region.top
        guard w > 0, h > 0, h <= 0.85, w <= 0.5 else { return false }
        let area = w * h
        guard area >= minArea, area <= maxArea else { return false }
        if width >= 64 {
            let aspect = h * Double(max(1, height)) / (w * Double(max(1, width)))
            guard aspect >= 0.9, aspect <= 2.6 else { return false }
        }
        return (region.left + region.right) / 2 >= GamePhoneGeometry.minCenterX && (region.top + region.bottom) / 2 >= 1.0 / 3
    }

    public func reset() {
        lastTime = nil
        shown = nil
        misses = 0
        lastSeen = 0
        clearPending()
        print = nil
        holding = false
        glow = nil
        glowAt = nil
        glowing = false
        lastGlow = nil
        scene = nil
        sightings = 0
        sceneHolding = false
        gone = false
        missLog.reset()
        status.reset()
    }
}

public enum GamePhoneGeometry {
    public struct Pose: Equatable, Sendable {
        public let topX: Double, topY: Double, bottomX: Double, bottomY: Double
        public init(topX: Double, topY: Double, bottomX: Double, bottomY: Double) {
            self.topX = topX
            self.topY = topY
            self.bottomX = bottomX
            self.bottomY = bottomY
        }
        public var bounds: CropRegion {
            let h = bottomY - topY, w = h * 225 / 400 * 0.25
            return CropRegion(top: topY + h * 0.012, bottom: bottomY - h * 0.015,
                              left: min(topX, bottomX) - w, right: max(topX, bottomX) + w)
        }
    }

    private struct Slot {
        let x: Double, y: Int, length: Int, contrast: Int
    }

    // Two samples per axis, one 400×225 detection grid irrespective of stream resolution.
    private struct Grid {
        let pixels: GamePhonePixels
        let left: Int
        /// Parlaklık kazancı (256 = 1×; `darkGain`). Karanlık sahnede telefonun kasası ve yarıkları aynı oranda koyulaşır,
        /// eşikler mutlak tonda kalıyordu; kazanç ızgarayı aydınlık sahnenin tonlarına taşır.
        var gain = 256
        /// Ton eşitleme (`equalization`): ham tonun (dört noktanın toplamı / 256) eşlendiği ton; nil: kazanç.
        var map: [UInt8]?

        init?(_ image: CGImage, columns: Range<Int>, height: Int) {
            let xScale = Double(image.width) / 400, yScale = Double(image.height) / 225
            let crop = CGRect(x: Double(columns.lowerBound) * xScale, y: 0,
                              width: Double(columns.count) * xScale, height: Double(height) * yScale)
            // Use the whole grid for unusual stream dimensions where rounding the crop would shift a sample.
            if crop == crop.integral {
                guard let part = GamePhonePixels(image, in: crop, width: 2 * columns.count, height: 2 * height) else { return nil }
                left = columns.lowerBound
                pixels = part
            } else {
                guard let whole = GamePhonePixels(image, width: 800, height: 450) else { return nil }
                left = 0
                pixels = whole
            }
        }

        func at(_ x: Int, _ y: Int) -> Int {
            // Izgaranın dışındaki örnek kenardan okunur: dizinin dışına okumak çöker (#1369).
            let column = min(max(0, x - left), max(0, pixels.width / 2 - 1)), row = min(max(0, y), max(0, pixels.height / 2 - 1))
            let p = (row * 2 * pixels.width + 2 * column) * 4
            let stride = pixels.width * 4
            func tone(_ i: Int) -> Int {
                77 * Int(pixels.bytes[i]) + 150 * Int(pixels.bytes[i+1]) + 29 * Int(pixels.bytes[i+2])
            }
            let sum = tone(p) + tone(p + 4) + tone(p + stride) + tone(p + stride + 4)
            if let map { return Int(map[min(map.count - 1, sum >> 8)]) }
            return gain == 256 ? sum >> 10 : min(255, (sum * gain) >> 18)
        }

        /// Kazançsız ham toplam: dört noktanın tonu × 256 (0–261120; bir ton 1024). İz karşılaştırması (`PhonePrint`) karanlıkta
        /// tam sayı tona yuvarlamadan okur.
        func raw(_ x: Int, _ y: Int) -> Int {
            let column = min(max(0, x - left), max(0, pixels.width / 2 - 1)), row = min(max(0, y), max(0, pixels.height / 2 - 1))
            let p = (row * 2 * pixels.width + 2 * column) * 4
            let stride = pixels.width * 4
            func tone(_ i: Int) -> Int {
                77 * Int(pixels.bytes[i]) + 150 * Int(pixels.bytes[i+1]) + 29 * Int(pixels.bytes[i+2])
            }
            return tone(p) + tone(p + 4) + tone(p + stride) + tone(p + stride + 4)
        }

        func with(gain: Int) -> Grid {
            var copy = self
            copy.gain = gain
            copy.map = gain == GamePhoneGeometry.equalized ? map : nil
            return copy
        }

        /// Şeritteki ortanca ton (kazançsız; her üç noktada bir örnek).
        func level(rows: Range<Int>, columns: ClosedRange<Int>) -> Int {
            var counts = [Int](repeating: 0, count: 256), total = 0
            for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 3) {
                for x in stride(from: columns.lowerBound, through: columns.upperBound, by: 3) {
                    counts[raw(x, y) >> 10] += 1
                    total += 1
                }
            }
            var sum = 0
            for (tone, count) in counts.enumerated() {
                sum += count
                if 2 * sum >= total { return tone }
            }
            return 255
        }
    }

    private static func rounded(_ value: Double) -> Int { Int(value.rounded(.toNearestOrEven)) }
    private static func limit(_ n: Int, _ low: Int, _ high: Int) -> Int { min(high, max(low, n)) }

    /// Karedeki 16:9 oyun görüntüsü (piksel). Pencereden okunan kare (PS Remote Play, chiaki-ng, OBS penceresi) başlık
    /// çubuğunu ve pencere görüntüden farklı oransa siyah şeritleri de taşır; önceden telefon yalnız tam 16:9 karede
    /// aranıyordu, pencerede hiç bulunmuyordu (ne otomatik telefon okuması ne "Ekranı çevir"in telefon kartı). Alttaki ve
    /// yanlardaki simsiyah şeritler atılır, görüntü kalan genişliğin 16:9'u kadar yüksekliktedir ve alta yaslıdır (başlık
    /// çubuğu üstte). Kare zaten 16:9 ise tamamı; görüntü bulunamazsa nil (Windows ve Android ile aynı kural).
    static func picture(width: Int, height: Int, tone: (Int, Int) -> Int) -> (x: Int, y: Int, width: Int, height: Int)? {
        guard width >= 400, height >= 225 else { return nil }
        if abs(Double(width) / Double(height) - 400.0 / 225) <= 0.04 { return (0, 0, width, height) }
        let columns = (0..<64).map { min(width - 1, Int((Double($0) + 0.5) * Double(width) / 64)) }
        func darkRow(_ y: Int) -> Bool { columns.allSatisfy { tone($0, y) < darkTone } }
        var bottom = height
        while bottom > height / 2, darkRow(bottom - 1) { bottom -= 1 }
        // Yan şeritlere başlık çubuğunun altından bakılır (başlık çubuğu bütün genişlikte uzanır).
        let from = height * 2 / 5
        let rows = (0..<48).map { from + Int((Double($0) + 0.5) * Double(bottom - from) / 48) }
        func darkColumn(_ x: Int) -> Bool { rows.allSatisfy { tone(x, $0) < darkTone } }
        var left = 0, right = width
        while left < width / 4, darkColumn(left) { left += 1 }
        while right > width * 3 / 4, darkColumn(right - 1) { right -= 1 }
        var w = right - left, h = Int((Double(w) * 9 / 16).rounded())
        if h > bottom {
            h = bottom
            w = Int((Double(h) * 16 / 9).rounded())
            left = (left + right - w) / 2
        }
        guard w >= 400, h >= 225, left >= 0, left + w <= width else { return nil }
        return (left, bottom - h, w, h)
    }

    /// Simsiyah şerit: örneklerin hepsi bu tondan koyu (0–255). Önceden 24'tü: karanlık sahnede (gece, karartılmış oyun) görüntünün kenar sütunları ve alt satırları da şerit sayılıp kırpılıyor, 16:9 olmayan pencerede (Remote Play, şeritli ya da başlık çubuklu) oyun görüntüsü küçük ve kaymış bulunuyor, telefon aranamıyordu. Oyun penceresinin şeritleri simsiyahtır (0–3).
    static let darkTone = 8

    /// Karedeki telefon. `near`: açık telefonun son yeri; sıkı arama ıskalarsa o yerin hemen çevresinde gevşek doğrulama
    /// yapılır (`confirmPicture`): hoparlör yarığı ve kamera üstte, alt çentik altta aynı yerde duruyorsa telefon
    /// yerindedir. Sinan Bey (beta.100, 3418–3425): beyaz/mavi ekranlı uygulamalarda (haber, makale, hava, ayarlar,
    /// eklenti) telefonun yan kenarları elin ve gövdenin rengine karışıyor, sıkı arama telefonu kaybediyordu; telefon
    /// kaybolunca balonlar kalkıyor ("arada kaçıyor", 3417), telefonun yazıları altyazıya (3418, 3420, 3421) ve ekran
    /// yazısı kutularına (3420–3425) gidiyordu. Gevşek doğrulama yalnız açık telefonun yerinde yapılır: yeni telefon yine
    /// sıkı aramayla ve iki gözlemle açılır (Windows ve Android ile aynı).
    public static func locate(_ image: CGImage, near: Pose? = nil) -> Pose? { search(image, near: near).pose }

    /// Sıkı aramanın ıska nedeni: aramanın geçemediği ilk ölçüt (sırayla). Telefon ekrandayken ilk açılış ıskalanınca hangi
    /// ölçütün tuttuğu günlükte görünsün diye (#1251; Windows ve Android ile aynı adlar ve sıra).
    enum Step: Int, Comparable {
        /// Karede 16:9 oyun görüntüsü yok.
        case noPicture
        /// Üst şeritte hoparlör yarığına benzer koyu çizgi yok.
        case noTopSlot
        /// Üst şeritte çok aday (menü, yazı satırları): arama bırakıldı.
        case topCrowded
        /// Hoparlör yarığının yanında ön kamera yok.
        case noCamera
        /// Alt şeritte alt çentiğe benzer koyu çizgi yok.
        case noBottomSlot
        /// Alt şeritte çok aday: arama bırakıldı.
        case bottomCrowded
        /// Yarık ile çentik telefon boyunda ve oranında değil.
        case shape
        /// Yarığın ya da çentiğin çevresi düz kasa değil.
        case rim
        /// Telefonun yan kenarları zayıf (açık kasa açık zeminde, el örtüyor).
        case sides
        /// Sıkı arama buldu ama kutu akla yatkın değil (`GamePhoneTracker.plausible`; izleyici koyar).
        case implausible
        /// Bulundu.
        case found

        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    /// Yan kenarların sıkı aramadaki eşiği (ikisi de en az bu kadar güçlü olmalı).
    static let sideThreshold = 12

    /// Yanları zayıf adayın zayıf gözlem sayılması için zayıf yanının en az gücü. Gerçek telefonsuz karelerin
    /// (testdata/frames; karartılmış, açılmış, düşük karşıtlıklı hâlleriyle) hiçbiri yan ölçütüne gelmiyor; gerçek telefon
    /// (480p akış, yukarıda tutulan) 10–11'de kalıp bulunmuyordu (Windows ve Android ile aynı).
    static let weakSide = 8

    /// Sıkı aramanın sonucu: `step` ıskanın nedeni; `side` yan ölçütüne gelen adaylardan zayıf yanı en güçlü olanın zayıf
    /// yanı (yoksa -1); `candidate` o aday (yarık, kamera, çentik, oran ve kasa tutuyor, yanları zayıf). Aday tek başına
    /// telefon açmaz.
    struct Probe: Equatable {
        var step: Step
        var side = -1
        var candidate: Pose?
        /// Üst şeridin ortanca tonu (0–255; -1: ölçülmedi) ve sonucu veren aramanın kazancı (256 = 1×; `darkGain`).
        var level = -1
        var gain = 256
        /// Telefon ekranıyla bulundu (`screenPicture`).
        var screen = false

        static func missed(_ step: Step) -> Probe { Probe(step: step) }

        /// Zayıf gözlem sayılan aday (`weakSide`).
        var weak: Pose? { side >= GamePhoneGeometry.weakSide ? candidate : nil }
    }

    /// `locate`; `probe`: sıkı aramanın ıska nedeni ve en iyi adayı (karenin tamamına göre).
    static func search(_ image: CGImage, near: Pose? = nil) -> (pose: Pose?, probe: Probe) {
        guard image.width >= 400, image.height >= 225 else { return (nil, .missed(.noPicture)) }
        if abs(Double(image.width) / Double(image.height) - 400.0 / 225) <= 0.04 { return locatePicture(image, near: near) }
        guard let view = PictureView(image) else { return (nil, .missed(.noPicture)) }
        var (pose, probe) = locatePicture(view.image, near: near.map(view.inside))
        probe.candidate = probe.candidate.map(view.outside)
        return (pose.map(view.outside), probe)
    }

    /// Telefonun izi (`PhonePrint`): `pose`'taki telefonun kasasından üst ve alt şeritte örnekler (kazançsız ham ton).
    /// Kare 16:9 değilse görüntü bulunamazsa nil.
    static func print(_ image: CGImage, _ pose: Pose) -> [Int]? {
        guard let view = PictureView(image), let grid = Grid(view.image, columns: 0..<400, height: 225) else { return nil }
        return PhonePrint.samples(view.inside(pose), dx: 0, dy: 0, raw: grid.raw)
    }

    /// `pose`'taki telefonun ekran ışığı (`PhoneGlow`). Kare 16:9 değilse görüntü bulunamazsa nil.
    static func glow(_ image: CGImage, _ pose: Pose) -> PhoneGlow.Glow? {
        guard let view = PictureView(image), let grid = Grid(view.image, columns: 0..<400, height: 225) else { return nil }
        return PhoneGlow.measure(view.inside(pose), raw: grid.raw)
    }

    /// `pose`'taki telefonun yerindeki sahnenin blokları (`PhoneScene`). Kare 16:9 değilse görüntü bulunamazsa nil.
    static func scene(_ image: CGImage, _ pose: Pose) -> [Double]? {
        guard let view = PictureView(image), let grid = Grid(view.image, columns: 0..<400, height: 225) else { return nil }
        return PhoneScene.measure(view.inside(pose), raw: grid.raw)
    }

    /// Açık telefonun son yerinde izi tutuyor mu (`PhonePrint.match`): tutarsa izin bulunduğu yer (kayma kadar oynamış) ve
    /// benzerlik, tutmazsa nil yer ve en iyi benzerlik.
    static func hold(_ image: CGImage, _ pose: Pose, print: [Int]) -> (pose: Pose?, similarity: Double) {
        guard let view = PictureView(image), let grid = Grid(view.image, columns: 0..<400, height: 225) else { return (nil, 0) }
        let local = view.inside(pose)
        let match = PhonePrint.match(print, pose: local, raw: grid.raw)
        guard match.similarity >= PhonePrint.holdSimilarity else { return (nil, match.similarity) }
        let moved = Pose(topX: local.topX + Double(match.dx) / 400, topY: local.topY + Double(match.dy) / 225,
                         bottomX: local.bottomX + Double(match.dx) / 400, bottomY: local.bottomY + Double(match.dy) / 225)
        return (view.outside(moved), match.similarity)
    }

    /// Karedeki 16:9 oyun görüntüsü (`picture`) ve yerlerin kare ile görüntü arasında taşınması. Kare zaten 16:9 ise kendisi.
    struct PictureView {
        let image: CGImage
        private let x: Double, y: Double, width: Double, height: Double, frameWidth: Double, frameHeight: Double

        init?(_ frame: CGImage) {
            guard frame.width >= 400, frame.height >= 225 else { return nil }
            frameWidth = Double(frame.width)
            frameHeight = Double(frame.height)
            if abs(Double(frame.width) / Double(frame.height) - 400.0 / 225) <= 0.04 {
                image = frame
                (x, y, width, height) = (0, 0, frameWidth, frameHeight)
                return
            }
            // Kare küçültülerek okunur (en çok 960 piksel genişlik); şeritlerin yeri piksel piksel gerekmez.
            let scale = min(1, 960 / Double(frame.width))
            let sw = max(1, Int((Double(frame.width) * scale).rounded())), sh = max(1, Int((Double(frame.height) * scale).rounded()))
            guard let small = GamePhonePixels(frame, width: sw, height: sh),
                  let area = GamePhoneGeometry.picture(width: frame.width, height: frame.height, tone: { x, y in
                      let p = (min(sh - 1, Int(Double(y) * scale)) * sw + min(sw - 1, Int(Double(x) * scale))) * 4
                      return (77 * Int(small.bytes[p]) + 150 * Int(small.bytes[p + 1]) + 29 * Int(small.bytes[p + 2])) >> 8
                  }),
                  let cropped = frame.cropping(to: CGRect(x: area.x, y: area.y, width: area.width, height: area.height)) else { return nil }
            image = cropped
            (x, y, width, height) = (Double(area.x), Double(area.y), Double(area.width), Double(area.height))
        }

        /// Karedeki yer görüntünün içine.
        func inside(_ pose: Pose) -> Pose {
            Pose(topX: (pose.topX * frameWidth - x) / width, topY: (pose.topY * frameHeight - y) / height,
                 bottomX: (pose.bottomX * frameWidth - x) / width, bottomY: (pose.bottomY * frameHeight - y) / height)
        }

        /// Görüntüdeki yer karenin içine.
        func outside(_ pose: Pose) -> Pose {
            Pose(topX: (x + pose.topX * width) / frameWidth, topY: (y + pose.topY * height) / frameHeight,
                 bottomX: (x + pose.bottomX * width) / frameWidth, bottomY: (y + pose.bottomY * height) / frameHeight)
        }
    }

    private static func locatePicture(_ image: CGImage, near: Pose? = nil) -> (pose: Pose?, probe: Probe) {
        guard image.width >= 400, image.height >= 225,
              abs(Double(image.width) / Double(image.height) - 400.0 / 225) <= 0.04 else { return (nil, .missed(.noPicture)) }
        let (strict, probe) = strictPicture(image)
        if let strict { return (strict, probe) }
        guard let near else { return (nil, probe) }
        return (confirmPicture(image, near: near), probe)
    }

    /// Gevşek doğrulamada yarıklar açık telefonun son yerinden yatayda ve dikeyde en çok bu kadar (400×225 ızgarada) uzak
    /// olabilir: izleyicinin aynı telefon saydığı oynama kadar (`GamePhoneTracker.sameTolerance`, karenin %3,5'i). Önceden
    /// her yönde 4'tü (yatayda %1, dikeyde %1,8): el titreyince ya da telefon kaldırılınca 330 ms'de %2 oynayan telefon,
    /// sıkı arama da ıskalarsa ~1,1 sn sonra kapanıyordu (#1251, beta-104 Windows günlüğü: "telefon kapandı (1141 ms
    /// görülmedi, 3 ıska)", telefon ekranda; Windows ve Android ile aynı).
    static let confirmReachX = 14.0, confirmReachY = 8.0

    /// Açık telefonun son yerinde gevşek doğrulama: üstte kameralı hoparlör yarığı ve altta alt çentik, son yerin
    /// `confirmReachX`/`confirmReachY` kadar çevresinde, sıkı aramayla aynı boy ve oran kurallarıyla; yan kenarların ve çerçevenin
    /// gücüne bakılmaz (beyaz ekranda yanlar zemine karışır). Bulunmazsa nil.
    static func confirmPicture(_ image: CGImage, near: Pose) -> Pose? {
        guard let whole = Grid(image, columns: 0..<400, height: 225) else { return nil }
        if let pose = confirmPass(whole, near: near) { return pose }
        let level = whole.level(rows: 0..<90, columns: 95...305)
        for gain in darkGains(level: level) {
            if let pose = confirmPass(whole.with(gain: gain), near: near) { return pose }
        }
        guard level < darkLevel, equalizable(whole) else { return nil }
        return confirmPass(equalize(whole), near: near)
    }

    private static func confirmPass(_ grid: Grid, near: Pose) -> Pose? {
        let topX = near.topX * 400, topY = near.topY * 225, bottomX = near.bottomX * 400, bottomY = near.bottomY * 225
        guard topX.isFinite, bottomX.isFinite,
              let upperRows = confirmRows(topY, within: 17, 75),
              let lowerRows = confirmRows(bottomY, within: 145, 217) else { return nil }
        let upper = slots(grid, rows: upperRows, lengths: 8...19, maximum: 12)
            .filter { abs($0.x - topX) <= confirmReachX && hasCamera(grid, $0) }
        let lower = slots(grid, rows: lowerRows, lengths: 5...14, maximum: 16).filter { abs($0.x - bottomX) <= confirmReachX }
        var best = Double.infinity, pose: Pose?
        for top in upper {
            for bottom in lower {
                let h = Double(bottom.y - top.y), dx = bottom.x - top.x
                guard (115...179).contains(h), abs(dx) <= h * 0.24,
                      Double(bottom.length) >= Double(top.length) * 0.46, bottom.length <= top.length,
                      h >= 7.9 * Double(top.length), h <= 16.5 * Double(top.length),
                      h >= 12 * Double(bottom.length), h <= 30 * Double(bottom.length) else { continue }
                let distance = abs(top.x - topX) + abs(Double(top.y) - topY) + abs(bottom.x - bottomX) + abs(Double(bottom.y) - bottomY)
                if distance < best {
                    best = distance
                    pose = Pose(topX: top.x / 400, topY: Double(top.y) / 225, bottomX: bottom.x / 400, bottomY: Double(bottom.y) / 225)
                }
            }
        }
        return pose
    }

    /// Gevşek doğrulamanın tarandığı satırlar: `center ± confirmReachY`, `low..<high` şeridinin içinde; şeritle kesişmiyorsa
    /// ya da yer sayı değilse nil. #1369 (beta-104, Mac): aralık sınırlar sıralanmadan kuruluyordu; son yer şeridin dışında
    /// kalınca (telefon şeridin üstünde/altında, eksi ya da karenin altını aşan yer) alt sınır üst sınırı geçiyor, Swift
    /// aralığı kurulurken uygulama çöküyordu. Önce kırpılır, boşsa atlanır (Windows ve Android ile aynı).
    static func confirmRows(_ center: Double, within low: Int, _ high: Int) -> Range<Int>? {
        guard center.isFinite, low < high else { return nil }
        let reach = Int(confirmReachY)
        let c = Int(min(Double(high + reach + 1), max(Double(low - reach - 1), center)).rounded())
        let from = max(low, c - reach), to = min(high, c + reach + 1)
        return from < to ? from..<to : nil
    }

    /// Karanlık sahne: üst şeridin ortanca tonu bundan azsa (0–255) sıkı arama kazançla da yapılır (`darkGains`).
    static let darkLevel = 56
    /// Kazançlı aramada üst şeridin ortanca tonunun en çok taşındığı ton; denenen kazançlar (256 = 1×).
    static let darkTarget = 96
    /// Denenen kazançlar (×1,5–×12). Önceden en çok ×4'tü (1024): gece sahnesinde (beta-107 günlüğü, üst şerit 2–9/255)
    /// kasa ile hoparlör yarığı arasındaki fark birkaç tonda kalıyor, ×4'te de yarık eşiğinin (14 ton) altında kalıp sıkı
    /// arama "hoparlör yarığı yok"ta, "ön kamera yok"ta ve "alt çentik yok"ta takılıyordu; ton eşitleme ise geniş koyu
    /// alanlardaki tek tonluk kıpırtıyı onlarca tona büyütüp kasayı düz göstermiyordu ("kasa kenarı düz değil"). ×7 yalnız
    /// üst şerit 13/255, ×12 yalnız 8/255 ya da daha koyuyken denenir (`darkTarget`); telefonsuz kareler bu
    /// karanlıkta da telefon açmıyor (Windows ve Android ile aynı).
    static let gainSteps = [384, 640, 1024, 1792, 3072]

    /// Kazanç yerine ton eşitleme (`equalization`): `Probe.gain`'de ve kazanç listesinde bu değer.
    static let equalized = 0

    /// Ton eşitleme: ızgaranın ham tonlarının (çeyrek ton adımıyla) sırası 0–255'e yayılır (her ton, kendinden koyu ve
    /// yarısı kendisiyle aynı noktaların oranı). Parlaklıktan, gamadan ve gece renk ayarından bağımsızdır: tonları aynı
    /// sırada kalan her karartma aynı ızgarayı verir. Kazanç (`darkGains`) karanlık sahnede yalnız ×4'e kadar aydınlatıyor,
    /// çok karanlıkta (üst şerit 10/255'ten koyu) ve gamayla koyulaşmış görüntüde (açık kasa açık kalır, gölgeler kararır)
    /// sıkı arama hoparlör yarığında, kamerada ya da kasa kenarında kalıyordu (X, beta-107: telefon gündüz çevriliyor, gece
    /// ve kapalı yerde çevrilmiyor; günlükte parlaklık 7–60/255). Karanlık sahnede kazançlardan sonra denenir (Windows ve
    /// Android ile aynı).
    private static func equalization(_ grid: Grid) -> [UInt8] {
        let counts = toneCounts(grid)
        return equalization(counts: counts, total: counts.reduce(0, +))
    }

    /// Ton eşitleme denenir mi (`equalizable(counts:total:)`).
    private static func equalizable(_ grid: Grid) -> Bool {
        let counts = toneCounts(grid)
        return equalizable(counts: counts, total: counts.reduce(0, +))
    }

    /// Izgaranın her iki noktasında bir ham ton (çeyrek ton adımıyla, 0–1020) sayıları.
    private static func toneCounts(_ grid: Grid) -> [Int] {
        var counts = [Int](repeating: 0, count: 1021)
        for y in stride(from: 0, to: 225, by: 2) {
            for x in stride(from: 0, to: 400, by: 2) { counts[min(1020, grid.raw(x, y) >> 8)] += 1 }
        }
        return counts
    }

    /// Ton eşitlemenin denendiği en koyu "parlak uç": ızgaranın en parlak %1'i (`brightShare`) en az bu tonda (0–255) olmalı.
    /// Karenin tamamı simsiyaha yakınsa (parlak uç 2–7/255; kararan geçiş, gece sahnesinin en koyusu) ton eşitleme bir iki
    /// tonluk sıkıştırma kıpırtısını 0–255'e yayıp telefonsuz karede telefon kuruyordu (Android'de gta6-n4-bildirim × 0,04:
    /// telefon açıldı). Ton eşitlemenin bulduğu gerçek telefonlarda (gamayla koyulaşmış, karanlık oda) ekran aydınlık kalır,
    /// parlak uç 22/255 ve üstü; bundan koyu karede telefonu ×7 ve ×12 kazanç bulur (`gainSteps`; Windows ve Android ile aynı).
    static let equalizeFloor = 16

    /// Parlak ucun ölçüldüğü pay: ızgara örneklerinin en parlak yüzde biri (`equalizeFloor`).
    static let brightShare = 100

    /// Ton eşitleme denenir mi (`equalizeFloor`): ham ton sayılarında (`counts`, çeyrek ton adımıyla, toplam `total`) en
    /// parlak 1/`brightShare`'ün en koyu tonu taban tonun (çeyrek ton adımıyla 4 × `equalizeFloor`) altında değilse true.
    static func equalizable(counts: [Int], total: Int) -> Bool {
        var brighter = 0
        for tone in counts.indices.reversed() {
            brighter += counts[tone]
            if brighter * brightShare >= total { return tone >= 4 * equalizeFloor }
        }
        return false
    }

    /// `counts`: ham ton (dört noktanın toplamı / 256, 0–1020) sayıları.
    static func equalization(counts: [Int], total: Int) -> [UInt8] {
        var map = [UInt8](repeating: 0, count: counts.count), below = 0
        for (tone, count) in counts.enumerated() {
            map[tone] = UInt8(min(255, 255 * (2 * below + count) / max(1, 2 * total)))
            below += count
        }
        return map
    }

    private static func equalize(_ grid: Grid) -> Grid {
        var copy = grid.with(gain: 256)
        copy.map = equalization(grid)
        return copy
    }

    /// Karanlık sahnede denenen kazançlar (256 = 1×; küçükten büyüğe); sahne karanlık değilse boş. Kullanıcı bildirimi
    /// (X, beta.104): "telefonda parlaklık varsa çeviri oluyor karanlıksa olmuyor". Gece ya da karanlık odada telefonun
    /// kasası koyu, hoparlör yarığıyla kasa arasındaki fark mutlak eşiğin (14–20 ton) altında kalıyordu; sıkı arama hoparlör
    /// yarığında kalıyor, telefon hiç açılmıyordu. Ölçütler aynı, yalnız ızgara aydınlatılır. Sahne karanlık ama telefon
    /// aydınlıksa büyük kazanç kasayı doyurur: kazançlar küçükten denenir, üst şeridi `darkTarget`'tan çok aydınlatan
    /// kazanç denenmez (Windows ve Android ile aynı).
    static func darkGains(level: Int) -> [Int] {
        guard level < darkLevel else { return [] }
        let most = 256 * darkTarget / max(8, level)
        let steps = gainSteps.filter { $0 <= most }
        return steps.isEmpty ? [gainSteps[0]] : steps
    }

    private static func strictPicture(_ image: CGImage) -> (pose: Pose?, probe: Probe) {
        guard let topBand = Grid(image, columns: 80..<350, height: 90) else { return (nil, .missed(.noPicture)) }
        let level = topBand.level(rows: 0..<90, columns: 95...305)
        var (pose, probe) = strictPass(image, topBand: topBand, gain: 256)
        probe.level = level
        guard pose == nil else { return (pose, probe) }
        var passes = darkGains(level: level)
        // Kare simsiyaha yakınsa ton eşitleme denenmez (`equalizeFloor`).
        let whole = level < darkLevel ? Grid(image, columns: 0..<400, height: 225) : nil
        if let whole, equalizable(whole) { passes.append(equalized) }
        var equalizedTop: Grid?
        for gain in passes {
            if gain == equalized, let whole {
                // Ton eşitleme ızgaranın tamamından (`equalization`); üst şerit aynı eşlemeyle okunur.
                var top = topBand
                top.map = equalization(whole)
                equalizedTop = top
            }
            var (dark, darkProbe) = strictPass(image, topBand: equalizedTop ?? topBand, gain: gain)
            darkProbe.level = level
            darkProbe.gain = gain
            if dark != nil { return (dark, darkProbe) }
            // Iskada en ileri geçilen ölçüt ve en iyi aday bütün aramalardan.
            if darkProbe.step > probe.step { (probe.step, probe.gain) = (darkProbe.step, gain) }
            if darkProbe.side > probe.side { (probe.side, probe.candidate) = (darkProbe.side, darkProbe.candidate) }
        }
        if level < screenLevel, let lit = (whole ?? Grid(image, columns: 0..<400, height: 225)).flatMap(screenPicture) {
            var found = Probe(step: .found)
            found.level = level
            found.screen = true
            return (lit, found)
        }
        return (nil, probe)
    }

    /// Ekranıyla aranan telefonda denenen parlaklık eşikleri (0–255; küçükten büyüğe). Karanlık sahnede ekran 70–130,
    /// aydınlıkta 200'ün üstünde.
    static let screenThresholds = [64, 96, 128, 176]
    /// Ekranıyla yalnız karanlık ya da loş sahnede aranır: üst şeridin ortanca tonu (`darkLevel` gibi) bundan az. Aydınlık
    /// sahnede kasa zeminden ayrılır, sıkı arama telefonu bulur (#1616, #1621 gece ve araba karelerinde 14–72).
    static let screenLevel = 100
    /// Satırdaki aydınlık parçalar arasında bu kadar (ızgara noktası) koyu boşluk ekranın içi sayılır (yazı, simge, avatar).
    static let screenGap = 14
    /// Ekran satırının eni (ızgara noktası; 400 genişlikte).
    static let screenWidths = 50...120
    /// Ekranın yüksekliği (ilk ve son satır arası, ızgara noktası; 225 yükseklikte).
    static let screenSpans = 96...160
    /// Zincirin (iki yanı kasada biten aydınlık parçalar) en az satırı.
    static let screenMinRows = 60
    /// Ekranın eninin yüksekliğine oranı (GTA 6 telefonu 0,52–0,57).
    static let screenAspect = 0.45...0.70
    /// Hoparlör yarığı ekranın üstünden, alt çentik ekranın altından ekran yüksekliğinin bu kadarı uzakta (#1616 gece
    /// karelerinde sıkı aramanın da bulduğu telefonlarla ölçüldü).
    static let screenTopReach = 0.04, screenBottomReach = 0.04

    /// Yalnız ekranıyla arama (`screenPicture`), karenin tamamına göre; sıkı arama denenmez (denemeler için).
    static func screenLocate(_ image: CGImage) -> Pose? {
        guard let view = PictureView(image), let grid = Grid(view.image, columns: 0..<400, height: 225) else { return nil }
        return screenPicture(grid).map(view.outside)
    }

    /// Izgaranın 400×225 kazançsız tonları (`Grid.raw` / 1024), satır satır.
    private static func screenPicture(_ grid: Grid) -> Pose? {
        var tones = [UInt8](repeating: 0, count: 400 * 225)
        let pixels = grid.pixels
        if grid.left == 0, pixels.width == 800, pixels.height == 450 {
            // `Grid.raw` ile aynı toplam, doğrudan baytlardan (her noktada fonksiyon çağrısı yok).
            pixels.bytes.withUnsafeBufferPointer { bytes in
                tones.withUnsafeMutableBufferPointer { out in
                    let stride = 800 * 4
                    for y in 0..<225 {
                        for x in 0..<400 {
                            let p = (2 * y * 800 + 2 * x) * 4
                            let a = 77 * Int(bytes[p]) + 150 * Int(bytes[p + 1]) + 29 * Int(bytes[p + 2])
                            let b = 77 * Int(bytes[p + 4]) + 150 * Int(bytes[p + 5]) + 29 * Int(bytes[p + 6])
                            let c = 77 * Int(bytes[p + stride]) + 150 * Int(bytes[p + stride + 1]) + 29 * Int(bytes[p + stride + 2])
                            let d = 77 * Int(bytes[p + stride + 4]) + 150 * Int(bytes[p + stride + 5]) + 29 * Int(bytes[p + stride + 6])
                            out[y * 400 + x] = UInt8((a + b + c + d) >> 10)
                        }
                    }
                }
            }
        } else {
            for y in 0..<225 {
                for x in 0..<400 { tones[y * 400 + x] = UInt8(grid.raw(x, y) >> 10) }
            }
        }
        return screenPicture(tones: tones)
    }

    /// Ekranıyla telefon: sıkı arama (hoparlör yarığı, ön kamera, alt çentik) bulamazsa aydınlık ekranın kendisi aranır.
    /// #1616 ve #1621 (Windows, beta.119, GTA 6; gece sokakta, araba içinde, capture card): siyah kasa karanlık zemine
    /// karışınca hoparlör yarığı da kamera da görünmüyor, sıkı arama dakikalarca "hoparlör yarığı yok"ta kalıyor, telefon
    /// hiç açılmıyordu (günlüklerde 30 sn'de 60–80 arama, 0 bulundu; telefonun mesajları sağ kenardaki bildirim kartı sanılıp
    /// atılıyordu). Ekran ise aydınlıktır: her satırda, içindeki yazı ve simge boşluklarıyla birleşen, iki yanı koyu kasa
    /// olan aydınlık bir parça; bu parçalar yukarıdan aşağı düz kenarlarla (eğik tutulmuş telefonda da) telefon ekranı
    /// boyunda ve oranında sürer, üstünde koyu kasa, içinde yazı vardır. Ekrandan hoparlör yarığının ve alt çentiğin yeri
    /// çıkarılır; boy ve eğiklik kuralları sıkı aramayla aynı. `raw`: görüntünün 400×225 ızgarasının kazançsız ham
    /// tonları / 1024 (`Grid.raw`), satır satır. Windows ve Android ile birebir aynı.
    static func screenPicture(tones: [UInt8]) -> Pose? {
        tones.withUnsafeBufferPointer { buffer in
            var best: (pose: Pose, rows: Int)?
            for bright in screenThresholds {
                guard let found = screenPass(buffer, bright: bright), found.rows > (best?.rows ?? 0) else { continue }
                best = found
            }
            return best?.pose
        }
    }

    private static func screenPass(_ tones: UnsafeBufferPointer<UInt8>, bright: Int) -> (pose: Pose, rows: Int)? {
        func tone(_ x: Int, _ y: Int) -> Int { Int(tones[min(224, max(0, y)) * 400 + min(399, max(0, x))]) }
        let dark = bright / 2
        func darkSide(_ y: Int, _ from: Int, _ to: Int) -> Bool {
            var count = 0
            for x in from...to where tone(x, y) <= dark { count += 1 }
            return 2 * count >= to - from + 1
        }
        // Her satırda iki yanı kasada biten aydınlık parçalar (satırın parçaları `first[y]..<first[y + 1]`).
        var lefts: [Int] = [], rights: [Int] = [], first = [Int](repeating: 0, count: 226)
        for y in 0..<225 {
            first[y] = lefts.count
            guard y >= 8, y < 217 else { continue }
            let row = y * 400
            var x = 6
            while x < 394 {
                guard Int(tones[row + x]) >= bright else { x += 1; continue }
                let l = x
                var r = x, gap = 0, k = x + 1
                while k < 394 {
                    if Int(tones[row + k]) >= bright {
                        r = k
                        gap = 0
                    } else {
                        gap += 1
                        if gap > screenGap { break }
                    }
                    k += 1
                }
                x = r + 1
                guard screenWidths.contains(r - l + 1), darkSide(y, l - 5, l - 2), darkSide(y, r + 2, r + 5) else { continue }
                lefts.append(l)
                rights.append(r)
            }
        }
        first[225] = lefts.count
        // En uzun zincir: satırdan satıra kenarları en çok 3 nokta (atlanan satır başına 1 daha) oynayan parçalar; arada en çok
        // 6 satır eksik olabilir (koyu resim, kalın yazı). Bir zincire giren parçadan başlayan zincir onun kuyruğudur, yeniden
        // kurulmaz.
        var used = [Bool](repeating: false, count: lefts.count)
        var chain: [(y: Int, l: Int, r: Int)] = []
        for start in 8..<217 {
            for index in first[start]..<first[start + 1] where !used[index] {
                var rows = [(y: start, l: lefts[index], r: rights[index])]
                var y = start + 1
                while y < 217, y - rows[rows.count - 1].y <= 7 {
                    let last = rows[rows.count - 1], reach = 3 + (y - last.y - 1)
                    for next in first[y]..<first[y + 1] where abs(lefts[next] - last.l) <= reach && abs(rights[next] - last.r) <= reach {
                        rows.append((y, lefts[next], rights[next]))
                        used[next] = true
                        break
                    }
                    y += 1
                }
                if rows.count > chain.count { chain = rows }
            }
        }
        guard chain.count >= screenMinRows else { return nil }
        // Kenarlar düz: her kenarın doğrusundan ortalama sapması en çok 1,5 nokta.
        func fit(_ value: ((y: Int, l: Int, r: Int)) -> Double) -> (a: Double, b: Double, error: Double) {
            let n = Double(chain.count)
            var my = 0.0, mv = 0.0
            for row in chain {
                my += Double(row.y)
                mv += value(row)
            }
            my /= n
            mv /= n
            var sxy = 0.0, sxx = 0.0
            for row in chain {
                sxy += (Double(row.y) - my) * (value(row) - mv)
                sxx += (Double(row.y) - my) * (Double(row.y) - my)
            }
            let b = sxx > 0 ? sxy / sxx : 0, a = mv - b * my
            var error = 0.0
            for row in chain { error += abs(value(row) - (a + b * Double(row.y))) }
            return (a, b, error / n)
        }
        let left = fit { Double($0.l) }, right = fit { Double($0.r) }
        guard left.error <= 1.5, right.error <= 1.5 else { return nil }
        // Ekranın üst ve alt ucundaki satırlar (yanındaki zemin de aydınlıksa parça kasada bitmez, zincire girmez): kenar
        // doğruları arasında içi çoğunlukla aydınlık olan satırlar da ekrandandır.
        func lit(_ y: Int) -> Bool {
            let l = Int((left.a + left.b * Double(y)).rounded()) + 3, r = Int((right.a + right.b * Double(y)).rounded()) - 3
            guard l < r else { return false }
            var count = 0, total = 0
            for x in stride(from: l, through: r, by: 2) {
                total += 1
                if tone(x, y) >= bright { count += 1 }
            }
            return 2 * count >= total
        }
        var top = chain[0].y, bottom = chain[chain.count - 1].y
        while top > 8, lit(top - 1) { top -= 1 }
        while bottom < 216, lit(bottom + 1) { bottom += 1 }
        let span = bottom - top
        let covered = chain.count + (chain[0].y - top) + (bottom - chain[chain.count - 1].y)
        guard screenSpans.contains(span), 100 * covered >= 85 * (span + 1) else { return nil }
        let widths = chain.map { $0.r - $0.l + 1 }.sorted()
        let width = widths[widths.count / 2]
        guard screenAspect.contains(Double(width) / Double(span)) else { return nil }
        let a = (left.a + right.a) / 2, b = (left.b + right.b) / 2
        // Ekranın üstünde koyu kasa: üstündeki beş satırın ortadaki %60'ının en az %60'ı koyu.
        let inset = width / 5
        var above = 0, aboveCount = 0
        for y in (top - 6)...(top - 2) {
            let center = Int((a + b * Double(y)).rounded())
            for x in stride(from: center - width / 2 + inset, through: center + width / 2 - inset, by: 2) {
                aboveCount += 1
                if tone(x, y) <= dark { above += 1 }
            }
        }
        guard aboveCount > 0, 10 * above >= 6 * aboveCount else { return nil }
        // İçinde yazı: zincir satırlarının en az dörtte birinde ekranın içinde koyu nokta (düz aydınlık kapı, pencere değil).
        var written = 0
        for row in chain where row.r - row.l > 10 {
            if (row.l + 4...row.r - 4).contains(where: { tone($0, row.y) < bright }) { written += 1 }
        }
        guard 4 * written >= chain.count else { return nil }
        let topY = Double(top) - screenTopReach * Double(span), bottomY = Double(bottom) + screenBottomReach * Double(span)
        let topX = a + b * topY, bottomX = a + b * bottomY
        let h = bottomY - topY
        guard (115...179).contains(h), abs(bottomX - topX) <= h * 0.24 else { return nil }
        return (Pose(topX: topX / 400, topY: topY / 225, bottomX: bottomX / 400, bottomY: bottomY / 225), covered)
    }

    private static func strictPass(_ image: CGImage, topBand whole: Grid, gain: Int) -> (pose: Pose?, probe: Probe) {
        let topBand = whole.with(gain: gain)
        let map = gain == equalized ? whole.map : nil
        // Normal gameplay ends here. Only sample the body after seeing both a speaker and a camera in the upper band.
        let speakers = scan(topBand, rows: 17..<75, lengths: 8...19, maximum: 12)
        guard !speakers.slots.isEmpty else { return (nil, .missed(speakers.crowded ? .topCrowded : .noTopSlot)) }
        let upper = speakers.slots.filter { hasCamera(topBand, $0) }
        guard !upper.isEmpty else { return (nil, .missed(.noCamera)) }
        guard var grid = Grid(image, columns: 0..<400, height: 225)?.with(gain: gain) else { return (nil, .missed(.noPicture)) }
        grid.map = map
        let notches = scan(grid, rows: 145..<217, lengths: 5...14, maximum: 16)
        guard !notches.slots.isEmpty else { return (nil, .missed(notches.crowded ? .bottomCrowded : .noBottomSlot)) }
        var best = 0.0, pose: Pose?
        var probe = Probe(step: .shape)
        for top in upper {
            for bottom in notches.slots {
                let h = Double(bottom.y - top.y), dx = bottom.x - top.x
                guard (115...179).contains(h), abs(dx) <= h * 0.24,
                      Double(bottom.length) >= Double(top.length) * 0.46, bottom.length <= top.length,
                      h >= 7.9 * Double(top.length), h <= 16.5 * Double(top.length),
                      h >= 12 * Double(bottom.length), h <= 30 * Double(bottom.length) else { continue }
                probe.step = max(probe.step, .rim)
                guard smoothRim(grid, top, dx, h), smoothRim(grid, bottom, dx, h) else { continue }
                probe.step = max(probe.step, .sides)
                let left = sideStrength(grid, top, dx, h, side: -1)
                let right = sideStrength(grid, top, dx, h, side: 1)
                let found = Pose(topX: top.x / 400, topY: Double(top.y) / 225, bottomX: bottom.x / 400, bottomY: Double(bottom.y) / 225)
                guard left >= sideThreshold, right >= sideThreshold else {
                    if min(left, right) > probe.side {
                        probe.side = min(left, right)
                        probe.candidate = found
                    }
                    continue
                }
                let edges = Double(min(left, right)) + 0.25 * Double(max(left, right))
                let rims = rimBoundary(grid, top, dx, h, lower: false) + rimBoundary(grid, bottom, dx, h, lower: true)
                let score = edges + 0.1 * Double(min(top.contrast, bottom.contrast)) + 0.5 * Double(rims)
                if score > best {
                    best = score
                    pose = found
                }
            }
        }
        return pose == nil ? (nil, probe) : (pose, Probe(step: .found))
    }

    private static func slots(_ grid: Grid, rows: Range<Int>, lengths: ClosedRange<Int>, maximum: Int) -> [Slot] {
        scan(grid, rows: rows, lengths: lengths, maximum: maximum).slots
    }

    /// Yarıkların arandığı en sağ sütun (400×225 ızgarada; arama `scanLeft`'ten başlar). Önceden 294'tü (karenin %73,5'i): GTA 6
    /// telefonu sağ elde ~%70'te durur, hoparlör yarığının sağ ucu sınıra değiyordu; telefon %1,5 sağa oynayınca yarık
    /// kesiliyor, sıkı arama da gevşek doğrulama da "hoparlör yarığı yok"ta kalıyordu (#1251, beta-104 günlüğü: telefon
    /// açılıp ~1,1 sn içinde kapanıyor, sonraki aramaların çoğu hoparlör yarığında kalıyor). Kamera, kasa ve yan kenar
    /// örnekleri için ızgara karenin tamamı okunur (Windows ve Android ile aynı).
    static let scanRight = 324

    /// Yarıkların arandığı en sol sütun: `scanRight`'ın aynası (400 − 324). Telefon sol elde tutulunca (#1385, beta-105)
    /// görüntü aynalanır, hoparlör yarığı karenin ~%30'unda durur; arama önceden 105'ten (%26) başlıyordu, telefon biraz sola
    /// oynayınca yarık kesiliyordu (Windows ve Android ile aynı).
    static let scanLeft = 400 - scanRight

    /// Telefon kutusunun merkezi bu sınırın solundaysa akla yatkın değil (karenin sol kenarındaki HUD, harita). Önceden 0,35'ti:
    /// sol eldeki telefonun merkezi ~0,30'da kaldığından izleyici onu hiç açmıyordu, telefon ne okunuyor ne de ekran yazısından
    /// dışlanıyordu (#1385; Windows ve Android ile aynı).
    static let minCenterX = 0.2

    /// Şeritteki yarıklar; `maximum`'dan çoksa hiçbiri (`crowded`: menü ya da yazı satırları, telefon aranmaz).
    private static func scan(_ grid: Grid, rows: Range<Int>, lengths: ClosedRange<Int>, maximum: Int) -> (slots: [Slot], crowded: Bool) {
        guard !rows.isEmpty, rows.lowerBound >= 4, rows.upperBound <= 221 else { return ([], false) }
        let left = scanLeft - 10, width = scanRight + 11 - left
        var band = [UInt8](repeating: 0, count: (rows.count + 8) * width)
        for y in (rows.lowerBound - 4)..<(rows.upperBound + 4) {
            let row = (y - rows.lowerBound + 4) * width
            for i in 0..<width { band[row + i] = UInt8(grid.at(left + i, y)) }
        }
        var found: [Slot] = []
        for y in rows {
            let row = (y - rows.lowerBound + 4) * width
            var start: Int?
            for x in (scanLeft - left)...(scanRight - left) {
                let p = row + x
                let surround = Int(min(band[p - 3 * width], band[p + 3 * width]))
                if x < scanRight - left, surround - Int(band[p]) >= limit(surround / 3, 14, 25) {
                    if start == nil { start = x }
                    continue
                }
                if let s = start, lengths.contains(x - s) {
                    let center = row + s + (x - s) / 2, end = p + 1, border = row + s - 2
                    let rim = [band[border-4*width], band[center-4*width], band[end-4*width],
                               band[border+4*width], band[center+4*width], band[end+4*width],
                               band[border], band[end]].sorted()
                    let tone = (Int(rim[3]) + Int(rim[4])) / 2
                    let contrast = tone - Int(band[center])
                    if contrast >= limit(tone / 3, 20, 33), Int(rim[7]) - Int(rim[0]) <= max(24, contrast * 3 / 4) {
                        guard found.count < maximum else { return ([], true) }
                        found.append(Slot(x: Double(left) + Double(s + x - 1) / 2, y: y, length: x - s, contrast: contrast))
                    }
                }
                start = nil
            }
        }
        return (found, false)
    }

    private static func hasCamera(_ grid: Grid, _ top: Slot) -> Bool {
        let nearest = max(5, rounded(Double(top.length) * 0.62)), farthest = rounded(Double(top.length) * 1.15)
        guard nearest <= farthest else { return false }
        for side in [-1, 1] {
            for d in nearest...farthest {
                for y in (top.y - 2)...(top.y + 2) {
                    let x = rounded(top.x) + side * d
                    let above = grid.at(x,y-3), below = grid.at(x,y+3), left = grid.at(x-3,y), right = grid.at(x+3,y)
                    let low = min(above, below, left, right), high = max(above, below, left, right)
                    if low - grid.at(x,y) >= limit(low / 3, 15, 23), Double(high - low) < max(25, Double(top.contrast) * 0.9) { return true }
                }
            }
        }
        return false
    }

    private static func smoothRim(_ grid: Grid, _ slot: Slot, _ dx: Double, _ h: Double) -> Bool {
        let r = Int(h * 0.14)
        return [-r, 3-r, r-3, r].filter { k in
            let x = rounded(slot.x) + k, y = slot.y + rounded(-Double(k) * dx / h)
            return abs(grid.at(x,y-2) - grid.at(x,y+2)) < 16
        }.count >= 3
    }

    private static func rimBoundary(_ grid: Grid, _ slot: Slot, _ dx: Double, _ h: Double, lower: Bool) -> Int {
        var best = 0
        for distance in stride(from: lower ? -10 : 3, through: lower ? -4 : 7, by: 2) {
            let samples = (-2...2).map { i -> Int in
                let k = Double(i) * 0.08, d = Double(distance) * 0.01
                let x = rounded(slot.x + k * h + dx * d)
                let y = rounded(Double(slot.y) + h * d - (lower ? 0.8 : 0.52) * dx * k)
                return abs(grid.at(x,y-2) - grid.at(x,y+2))
            }.sorted()
            best = max(best, samples[2])
        }
        return best
    }

    private static func sideStrength(_ grid: Grid, _ slot: Slot, _ dx: Double, _ h: Double, side: Int) -> Int {
        var best = 0
        for width in 23...27 {
            let r = Double(side * width) * 0.01
            let samples = [0.10, 0.24, 0.39, 0.54, 0.69, 0.84].map { t -> Int in
                let x = rounded(slot.x + t * dx + r * h), y = rounded(Double(slot.y) + t * h - r * dx)
                return max(abs(grid.at(x-4,y) - grid.at(x,y)), abs(grid.at(x-2,y) - grid.at(x+2,y)), abs(grid.at(x,y) - grid.at(x+4,y)))
            }.sorted()
            best = max(best, (samples[2] + samples[3]) / 2)
        }
        return best
    }
}
