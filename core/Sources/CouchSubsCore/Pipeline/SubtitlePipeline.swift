// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation

/// Altyazıları TV'ye ileten taraf (gerçekte `SubtitleServer`).
public protocol SubtitleSending: AnyObject {
    /// `box`: oyundaki altyazının karedeki yeri (kenarlara oranla), bilinmiyorsa nil.
    /// `replaces`: satır az önce gösterilenin uzamış ya da düzelmiş okumasıdır; TV onu öncekinin üstüne yığmaz.
    func sendSubtitle(_ text: String, durationMs: Int, box: TextBox?, replaces: Bool)
    func clear()
    /// Ekrandaki görev satırının karedeki yeri (yoksa nil): altyazı kutusu onu örtmez, üstüne kayar (`MissionLine.clearance`).
    func sendObjective(_ box: TextBox?)
    /// Çevirisi beklenen yeni satırın karedeki yeri: TV "Üstünü örtsün" örtüsünü çeviri gelmeden yeni İngilizce satıra
    /// büyütür (`SubtitleServer.sendSubtitleBox`).
    func sendSubtitleBox(_ box: TextBox)
}

extension SubtitleSending {
    public func sendObjective(_ box: TextBox?) {}
    public func sendSubtitleBox(_ box: TextBox) {}
}

extension SubtitleServer: SubtitleSending {}

/// Kare → bölge → yazı tanıma → kararlılık → çeviri → TV.
@MainActor
public final class SubtitlePipeline {
    /// Satır ekrandan bundan uzun süre önce kalktıysa geç gelen çevirisi gösterilmez (sonraki sahnenin üstüne düşmesin).
    /// Yavaş çeviride (ücretsiz motor, zayıf işlemci) art arda gelen satırların çevirisi satır kalktıktan bir iki saniye
    /// sonra gelir; sınır 1 sn iken üç satırlık konuşmanın yalnız ilki görünüyordu.
    /// Süre satırın kalktığı andan, satır sırada beklediyse çevirisinin başladığı andan sayılır: önceki satırların
    /// çevirisini bekleyen satır sıranın gecikmesi yüzünden atılmaz.
    public static let lateResultMs = 2500
    /// Arkasından yeni satır gelmiş (konuşma sürüyor) satırın geç gelen çevirisi bu süreye kadar yine gösterilir; yeni
    /// satır onun ardından gider, sıra bozulmaz. Daha eskisi hiçbir zaman gösterilmez. GitHub #893: yapay zekâ çevirisi
    /// satır başına bir iki saniye sürüyor; art arda gelen satırların ilki yenisi geldikten 2,5 sn sonra çevrilince
    /// atılıyor ya da yarıda bırakılıyordu, bazı satırlar TV'ye hiç gitmiyordu (ücretsiz motorda olmuyordu).
    public static let queuedLateResultMs = 8000
    /// Çeviri sürerken sırada en çok bu kadar satır bekler; daha eskisi atlanır (kuyruk konuşma hızıyla büyümesin).
    public static let maxWaiting = 4
    private static let rememberedPairs = 8
    /// Bozuk okunan (OCR izi taşıyan) ve pakette bulunmayan satır en çok bu kadar bekletilir: aynı satırın düzgün okuması
    /// gelirse o çevrilir (Windows: PackWaitMs).
    public static let packWaitMs = 800
    /// Temiz ama yarım olabilecek satırın (küçük harfle başlıyor ya da cümle sonu işareti yok) bekleme süresi. iPhone ve
    /// Mac yarım okumayı ("Get Franklin close to the") hemen çevirmene gönderiyordu; çeviri Windows'takinden kötü
    /// görünüyordu (Windows: CleanWaitMs).
    public static let cleanWaitMs = 300
    /// Çevrilen satırın daha iyi olmayan yeniden okuması bu süre içinde yeni satır sayılmaz.
    public static let rereadWithinMs = 4000
    /// Aynı yerde bu süre içinde gelen bozuk okunuş (`Rereads.isMisreadVariant`) az önce çevrilen satırın okunuşudur
    /// (Windows: MisreadVariantMs, Android: MISREAD_VARIANT_MS).
    public static let misreadVariantMs = 2000
    /// Bu süre içinde aynı yerde gelen, az önce çevrilen adlı satırın adı düşmüş okunuşu (`isShortenedReread`) yeni satır
    /// değildir (Windows: ShortenedRereadMs, Android: SHORTENED_REREAD_MS).
    public static let shortenedRereadMs = 3000

    /// Bekletilen okuma: kaynak, yer, bekletilmeye başlandığı an, en çok bekleme, puanı, ilk okunduğu kare.
    private struct Held {
        var source: String
        var box: TextBox?
        var since: Int
        var wait: Int
        var score: Int
        var read: ReadInfo
    }
    private var held: Held?
    /// "Yalnızca Oyun Paketi" (#1431, `PackOnlyMode`): pakette eşleşmeyen okuma motora gitmez, bekletilmez; ekrandaki
    /// altyazı temizlenir. Altyazı bölgesine düşen tabela ve menü satırları diyalog arasında görünmesin. Sessizlik bekçisi
    /// de satır göndermez. Windows (PackOnly) ve Android (packOnly) aynı.
    private let packOnly: Bool
    /// Son çevrilen (motora ya da pakete giden) okuma, puanı ve zamanı.
    private var lastSent: (source: String, score: Int, at: Int)?
    /// Çeviriye verilen son kart, önüne eklenen önceki kart ve zamanı (`CardContinuation`).
    private var lastCard: (text: String, lead: String?, at: Int)?
    /// Çeviriye verilen son satırlar, yerleri ve zamanları (en çok `recentLines`; `SentencePart`, #1735).
    private var recentSent: [(source: String, box: TextBox?, at: Int)] = []
    static let recentLines = 3
    private var lastClearAt = Int.min
    /// Yarım ya da bozuk okuma kısa süre bekletilip aynı satırın en iyi okuması mı çevrilsin (Windows'ta yazım denetimiyle
    /// açık). Mac ve iPhone'da açık (Windows ve Android ile aynı); kapalıyken her kararlı okuma hemen çevrilir.
    public var holdReadings = true
    /// Bozuk okumanın bekleme süresi (0: beklenmez); testler değiştirir.
    public var packWait = SubtitlePipeline.packWaitMs
    /// Yarım olabilecek temiz okumanın bekleme süresi (0: beklenmez); testler değiştirir.
    public var cleanWait = SubtitlePipeline.cleanWaitMs

    /// Bir çeviri isteği; satır ekrandan kalkınca `leftAt` not edilir.
    private final class Request {
        let number: Int
        /// Ad sonradan okunursa (`nameRead`) adlı okumaya döner; çeviriye giden cümle aynı kalır.
        var source: String
        let box: TextBox?
        let session: Int
        /// Baştaki konuşan adı ("ARTHUR: …"); çeviriye yalnız cümle gider.
        var prefix: SpeakerPrefix.Split?
        /// Satırı kararlı yapan karenin geldiği an, o okumanın süresi ve güveni (ölçümler için).
        let read: ReadInfo
        /// Satırın ekrandan kalktığı an (hâlâ ekrandaysa nil).
        var leftAt: Int?
        /// Çevirisinin başladığı an (sırada bekliyorsa nil).
        var startedAt: Int?
        /// Yerine aynı cümlenin uzamış okuması geldi (daktilo efekti); çevirisi gösterilmez.
        var superseded = false
        /// Mevcut gösterim kurallarına göre elendi (daha yeni satır gösterildi ya da süresi doldu); iptali dinlemeyen
        /// motorun sonucu da gösterilmez.
        var abandoned = false
        /// İsteğin çeviri sırasına (ya da pakete) verildiği an.
        let enqueuedAt: Int
        /// Üstteki satırlar az önce tek başına gösterildi, alttakiler başka konuşanın sözü (`LateReply`): iki parça ayrı
        /// çevrilir. Değer üstteki satır sayısıdır.
        var replyAt: Int?
        /// Önceki kartın süren cümlesi (`CardContinuation`): çeviriye bu satırın önüne eklenip birlikte gider.
        var leadIn: String?
        init(number: Int, source: String, box: TextBox?, session: Int, read: ReadInfo, enqueuedAt: Int) {
            self.number = number
            self.source = source
            self.box = box
            self.session = session
            self.read = read
            self.enqueuedAt = enqueuedAt
            prefix = SpeakerPrefix.split(source)
        }
    }

    /// Bir karenin okunması: karenin geldiği an, yazı tanımanın süresi (ms) ve güveni (0–1); `firstSeenAt`: satırın
    /// (kararlayıcının adayının) ilk okunduğu karenin geldiği an.
    fileprivate struct ReadInfo {
        var capturedAt: Int
        var ocrMs: Int?
        var confidence: Double?
        var firstSeenAt: Int?
    }

    /// Altyazının gecikme dökümü (`StageTiming`): kare aralığı, yazı tanıma, kararlılık beklemesi (satırın ilk okunduğu
    /// kareden doğrulandığı kareye), okuma ve bekletme (doğrulanan kareden çeviri sırasına), çeviri sırası, çeviri ve toplam
    /// (ilk okumadan TV'ye). 30 sn'de bir `onTiming`'e tek satır: kullanıcı "gecikme var" dediğinde gecikmenin hangi
    /// aşamada biriktiği günlükte görünsün (beta-104). Windows ve Android aynı adlar.
    public let timing = StageTiming()
    /// `timing` satırı (uygulama altyazı günlüğüne yazar; `onLog`'dan ayrı).
    public var onTiming: ((String) -> Void)?
    static let stageFrameGap = "kare aralığı"
    static let stageOcr = "yazı tanıma"
    static let stageSettle = "kararlılık"
    static let stageHold = "okuma+bekletme"
    static let stageQueue = "çeviri sırası"
    static let stageEngine = "çeviri"
    static let stageTotal = "ilk okumadan TV'ye"
    /// Kararlayıcının son adayının başladığı an ve o adayın ilk okunduğu karenin geldiği an.
    private var stabilizerSince = Int.min
    private var candidateSeenAt = 0
    private var lastCapturedAt: Int?

    private func stage(_ name: String, _ ms: Int) {
        timing.add(name, milliseconds: max(0, ms))
    }

    /// TV'ye giden satırın aşama süreleri.
    private func measureStages(_ request: Request, translation: (started: Int, finished: Int)?) {
        let read = request.read
        let first = min(read.firstSeenAt ?? read.capturedAt, read.capturedAt)
        stage(Self.stageSettle, read.capturedAt - first)
        stage(Self.stageHold, request.enqueuedAt - read.capturedAt)
        if let translation {
            stage(Self.stageQueue, translation.started - request.enqueuedAt)
            stage(Self.stageEngine, translation.finished - translation.started)
        }
        stage(Self.stageTotal, now() - first)
    }

    private let reader: TextReader
    private let readQueue: ReadQueue
    private let translator: TextTranslator
    private let server: SubtitleSending
    private let now: () -> Int
    private var stabilizer: SubtitleStabilizer
    private var scheduler: ReadScheduler
    /// Her çeviri isteği sıra numarası alır. Aynı anda yalnız bir çeviri sürer, en çok `maxWaiting` satır sırada bekler:
    /// hızlı konuşmada satırlar sırayla çevrilir, kuyruk konuşma hızıyla büyümez. Bekleyen satırın uzamış ya da düzelmiş
    /// okuması gelirse eskisi sıradan çıkar.
    private var lastRequested = 0
    private var lastShown = 0
    private var inFlight: Request?
    private var waiting: [Request] = []
    private var pump: Task<Void, Never>?
    /// Süren çevirinin kendisi; okuma durunca iptal edilir.
    private var work: Task<String, Error>?
    /// Şu an oyun ekranında duran satırın numarası (bölge boşalınca nil).
    private var lineOnScreen: Int?
    /// Son çevrilen satırlar (kaynak → çeviri; zaten hedef dildeyse nil). Geri gelen satır bunlardan yeniden gösterilir.
    private var pairs: [(number: Int, source: String, translation: String?)] = []
    /// Okuma durdurulunca artar; önceki oturumdan dönen çeviriler gösterilmez.
    private var session = 0
    /// Son ham OCR. Gri görüntü izi aynı kalırken satırların altındaki panel rengi değişebilir.
    private var lastOcrReading = Reading.empty
    private var stickyRows = StickyRows()
    /// Tuş ipucu sayılmış yazılar; simgesiz okunuşları da çevrilmez (#1576). Hat sıfırlanınca unutulmaz.
    private var learnedPrompts = LearnedPrompts()
    /// Günlüğe son yazılan, hatırlanan ipucu diye atılan satır (her karede yinelenmesin).
    private var loggedLearnedPrompt = ""
    /// Çeviriye giden satırlardan öğrenilen konuşan adları; bozuk okunan etiket bilinen ada düzeltilir ya da atılır
    /// (`SpeakerLabels`, #1735). Hat sıfırlanınca unutulmaz.
    private let speakerLabels = SpeakerLabels()
    /// Günlüğe son yazılan etiket onarımı (her karede yinelenmesin).
    private var loggedLabelFix = ""
    /// Kamerayla kayan yazı (plaka, tabela) altyazı alanına girse de altyazı sayılmaz (`SceneMotion`).
    private var sceneMotion = SceneMotion()
    /// Az önce sahne yazısı sayılıp atılan satırın başka okunuşu altyazı olmaz (`SceneTextMemory`, #1411).
    private var sceneMemory = SceneTextMemory()
    /// Bu oturumda kesin altyazının okunduğu yükseklikler: oradaki kısa satır sahne yazısı sayılmaz (`SceneText`).
    private var subtitleBand = SubtitleBand()
    /// Oyunun altyazısı koyu yazı mı (açık zemindeki koyu yazı kuralı o oturumda kapanır, `InkTone`; GitHub #1124).
    private var darkInkStyle = DarkInkStyle()
    /// Günlüğe yazılmış son sahne yazıları (her karede yeniden yazılmasın).
    private var loggedSceneText: [String] = []
    /// Karara bağlanmış (atılan ya da gösterilen) satırlar, ekranda durdukça (`SettledText`): zaten hedef dilde olan
    /// bloğun bozuk okunmuş parçası çevrilmez, aynı satır değişmeyen ekranda yeniden işlenmez.
    private var settled = SettledText()
    private var mission = MissionLine()
    /// Görev kutusunda tutulan satır günlüğe bir kez yazıldı (görev kalkınca yeniden).
    private var missionClaimLogged = false
    /// TV'ye son bildirilen görev satırı yeri (`MissionLine.clearance`).
    private var sentClearance: TextBox?
    /// Düşürülen ya da bekletilen satırın nedeni, sınırlı ve tekrarsız (`DropLog`).
    private let drops: DropLog
    /// Bozuk okunduğu için çeviriye gönderilmeyen satırların günlüğü, seyreltilmiş (`ReadPlausibility.Log`; GitHub #1293).
    private let implausibleLog: ReadPlausibility.Log
    /// Kararlayıcının son "çevir" dediği satır: bozuk okuma reddedilince kararlayıcı onu gönderilmemiş sayar, satır yeniden okunur.
    private var stabilizerSource = ""
    /// Son reddedilen bozuk okuma (ekranda kaldıkça her karede yeniden pakette aranmasın).
    private var lastImplausible = ""
    /// Altyazı sayılmayan satırların neden başına sayacı (`RejectTally`; beta.103 kaçan altyazı).
    private let rejects = RejectTally()
    /// Görev satırının bölgesi değişti (nil: görev kalktı). Görev altyazıya girmez; bölgesi "auto-mission" ek alanı olarak
    /// kendi yerinde ve özgün stilinde gösterilir (bkz. `MissionLine`).
    public var onMissionChanged: ((CropRegion?) -> Void)?
    private var notices = ScreenNotices()
    /// Ekranın kenarındaki bildirim kartlarının alanları değişti (boş: hiç yok). Bildirim altyazıya girmez; alanları
    /// "auto-notice-<n>" ek alanı olarak kendi yerinde ve özgün stilinde gösterilir (bkz. `ScreenNotices`).
    public var onNoticesChanged: (([ExtraArea]) -> Void)?
    /// Altyazının son okunan satırları ve alanı; ekran yazısı okuyucuları bunlarla altyazıyı dışlar (bkz. `SubtitleEcho`).
    /// Uygulama `SubtitleEcho.shared` verir.
    public var echo: SubtitleEcho? {
        didSet { echo?.own = own }
    }
    /// Gösterilen çeviriler: karede okunan kendi altyazımız (OBS Program projektörü) yeni satır sayılmaz (bkz.
    /// `OwnSubtitles`). Ekran yazısı okuyucuları da `echo` üstünden bunu kullanır.
    public let own: OwnSubtitles
    /// Günlüğe yazılmış son kendi altyazısı (her karede yeniden yazılmasın).
    private var loggedOwn: String?
    /// Günlüğe yazılmış son telefon yazısı (her karede yeniden yazılmasın).
    private var loggedPhone: String?
    /// Satır yeri vermeyen yedekte telefonun yerinin kapatıldığı günlüğe yazıldı (oturumda bir kez, #1704).
    private var loggedPhoneMask = false
    /// Yersiz okumada atılan son satırlar (günlüğe değişince bir kez).
    private var loggedPlaceless = ""
    /// Sessizlik bekçisi (`watchSilence`).
    private var silence = SilenceWatch()
    /// Günlüğe yazılmış son "altyazı sayılmadı" kümesi (`logLeftOut`).
    private var loggedLeftOut = ""
    /// Son günlüğe yazılan sabit blok (`logStale`; aynı bant her karede yazılmasın).
    private var loggedStale = ""
    /// Karede açık GTA 6 telefonunun ekranındaki satırlar altyazı sayılmaz (`ScreenPhoneCard.holds`); telefonun çevirisi
    /// kendi yerindedir (telefon okuyucusu, "Ekranı çevir"). Kullanıcı bildirimleri (X, beta.79, üç kişi): telefonun alt
    /// kısmındaki mesajlar (telefon ortaya yakın tutulunca bütün sohbet) altyazı sanılıp ekranın ortasında tek uzun satır
    /// olarak çevriliyor, telefonun çevirisi de altyazının altında kalıyordu. Varsayılan açık (Windows ve Android ile aynı).
    public var findsPhone = true
    /// Oyunun altyazısı bilinen açık renkli yazı (GTA 6; uygulama `findsPhone` ile birlikte ayarlar): açık zemindeki koyu
    /// yazı kuralı (`InkTone`) oturumda kapanmaz; telefon bulunamasa da sohbet balonları altyazı olmaz (`DarkInkStyle`).
    public var lightInkGame = false
    /// GTA 6'nın sağ alttaki açık bildirim kartı (`NoticeCard`; gelen arama, mesaj, uyarı) altyazı alanı ne olursa olsun
    /// sahne yazısı süzgeçlerinden önce ayrılır, kartın tamamı "auto-notice-<n>" ek alanı olarak kendi yerinde çevrilir
    /// (#1443). Uygulama oyun GTA 6 iken ve ekran yazısı ya da telefon çevirisi açıkken açar (Windows ve Android aynı).
    public var findsNoticeCards = false
    /// Telefon aramasının aralık katsayısı: bellek sınırdayken birkaç saniye seyrekleşir (`MemoryGuard.phoneFactor`).
    public var phoneSlowdown = 1
    /// Isı basamağı (`ReadPace.thermalLevel`; 0 normal … 3 kritik): ısı yüksekken telefon ve aday yokken telefon araması
    /// seyrekleşir (`ReadPace.phoneSearchFactor`, CS-3KAQR6); `GamePhoneTracker.thermal` ile aynı.
    public var thermal = 0
    /// Günlüğe yazılmış son bildirim kartı (her karede yeniden yazılmasın).
    private var loggedCard = ""
    /// Telefon arandı (bulundu mu); `findsPhone` açıkken `GamePhoneTracker.intervalMs` arayla. Telefon çevirisi kapalıyken
    /// "Telefon çevirisi kapalı, açmak ister misiniz?" ipucu (`GamePhoneHint.observePhone`, #1282). Kararları değiştirmez.
    public var onPhoneLooked: ((Bool) -> Void)?
    private var phone: ScreenPhoneCard.Handset?
    private var phoneLookedAt: Int?
    /// Açık telefonun art arda bulunamadığı arama sayısı: telefon `GamePhoneTracker.missGrace` aramada bulunamazsa kalkar.
    /// Sinan Bey (beta.100, 3418, 3420, 3421): telefon tek aramada ıskalanınca süzgeç o an kapanıyor, gönderinin açıklaması
    /// hem balonda hem altyazıda, haber kaynağı ("Weazel News") ve makale satırı altyazıda çıkıyordu. Açık telefon artık
    /// izleyicinin toleransıyla tutulur ve son yerinde gevşek doğrulanır (`GamePhoneGeometry.locate(near:)`; Windows ve
    /// Android ile aynı).
    private var phoneMisses = 0
    /// Açık telefonun ekran ışığı: karanlıkta arama ıskalasa da ışığı tutan telefon bırakılmaz (`PhoneGlowKeeper`, #1443).
    private var phoneGlow = PhoneGlowKeeper()
    /// Doğrulanmamış telefon adayı (sıkı aramada yanları zayıf kalan; `GamePhoneGeometry.Probe.weak`) ve ilk görüldüğü an.
    /// Adayın ekranındaki satırlar `candidateHoldMs` boyunca altyazı sayılmaz; sonraki aramada adayın yerinde gevşek
    /// doğrulama telefonu bulursa süzgeç telefonu tutar, bulamazsa satırlar süre dolunca altyazıya geçer (#1251: telefon
    /// mesajları telefon bulunana dek altyazı gibi çevriliyordu; Windows ve Android ile aynı).
    private var phoneCandidate: ScreenPhoneCard.Handset?
    private var phoneCandidateSince = 0
    /// Doğrulanmamış adayın satırlarının en çok bekletildiği süre (ms).
    static let candidateHoldMs = 1500
    /// Son yazı tanımanın süresi (ms); kare değişmeyip okuma yeniden kullanılınca da o okumanın süresi geçerlidir.
    private var lastReadMs: Int?
    /// Son yazı tanımanın süresi (ms): kare sıklığı okuma yavaşsa seyrekleşir (`FrameCadence`).
    public var lastOcrMs: Int? { lastReadMs }
    /// İşlenen karenin okunması (satır kararlı olunca isteğe geçer).
    private var currentRead = ReadInfo(capturedAt: 0)

    public private(set) var lastPair: (source: String, translation: String)?
    /// Son gösterilen çevirinin oyundaki altyazının yeri.
    public private(set) var lastBox: TextBox?
    public private(set) var lastError: TranslatorError?
    public var onPair: ((String, String) -> Void)?
    /// TV'ye giden her yeni satırın ölçümleri (`onPair`'den hemen önce çağrılır).
    public var onMetrics: ((LineMetrics) -> Void)?
    /// Son gösterilen satırın ölçümleri.
    public private(set) var lastMetrics: LineMetrics?
    /// TV'ye giden her yeni altyazının seslendirilecek cümleleri (dublaj).
    public var onSpeech: (([SpokenLine]) -> Void)?
    /// Her yazı tanıma denemesinden sonra çağrılır (başarılıysa nil). Disk dolunca macOS okumayı hep hata ile bitirir.
    public var onReadResult: ((Error?) -> Void)?
    /// Her çeviri denemesinden sonra çağrılır (başarılıysa nil).
    public var onTranslationResult: ((TranslatorError?) -> Void)?
    /// Oyun paketi: kararlı satırın hazır Türkçesi (yoksa nil). Çeviri motorundan ve önbellekten önce bakılır; bulunursa
    /// motor hiç çağrılmaz ve çeviri beklemeden gösterilir. Uygulama paketler açıkken verir.
    public var packLookup: ((String) -> PackMatch?)?
    /// Konuşan adı ("ARTHUR: …") TV'ye giden çeviride gösterilir; kapalıysa yalnız cümle gider.
    public var showSpeakerNames = true
    /// Hedef dil Türkçe: yüksek güvenle Türkçe olan satır (`TurkishText.isSure`) çevirmene gönderilmez (#289). Uygulama
    /// hedef dil Türkçe değilse kapatır.
    public var skipsTurkish = true
    /// Hiçbir pakette bulunmayan kararlı satır (ortak havuz için).
    public var onPackMiss: ((String) -> Void)?
    /// Altyazı alanındaki blok sahne yazısı sayılıp atıldı (`SceneText.reason`); telefon çevirisi kapalıyken telefon
    /// listesi için ipucu (`GamePhoneHint`). Kararları değiştirmez.
    public var onSceneTextDropped: ((String) -> Void)?
    /// Son gösterilen çevirinin nereden geldiği: "paket", "motor" ya da "aslı" (ünlem, çevrilmedi; günlük ve sayım için).
    public private(set) var lastOrigin: String?
    /// Bu hatta paketten gelen satır sayısı.
    public private(set) var packHits = 0
    /// Altyazı günlüğü (`SubtitleLog`): ilk kare, okunan her kararlı satır ve akıbeti (paket, önbellek, çeviri, geç
    /// kaldı, atıldı), çöp sayılıp bırakılan ve yok sayılan yeniden okumalar. Kararları değiştirmez.
    public var onLog: ((String) -> Void)?
    /// Altyazı alanında konuşan adıyla başlayan bir satır okundu (her okumada) ya da altyazı alanından okunan konuşma
    /// satırı (`SilenceWatch.isSpokenLine`, adı olmasa da) çevrilip gönderiliyor. Uygulama ekran yazısı dedektörüne
    /// bildirir (`ScreenTextDetector.noteDialogue`): konuşma sürerken menü sayılmaz (#1240). Windows ve Android aynı.
    public var onDialogue: (() -> Void)?
    /// Altyazı alanında menünün geçmiş listesi okundu (`Reading.isHistoryList`; her okumada). Uygulama ekran yazısı
    /// dedektörüne (`ScreenTextDetector.noteList`) ve menü göndericisine (`MenuHeldSender.forget`) bildirir: liste
    /// ekranda durdukça menü sürer, listeden bekletilen satır menü kapanınca altyazı olarak gönderilmez. Windows ve
    /// Android aynı.
    public var onList: (() -> Void)?
    /// Doğruysa bu karede okunan blok `echo`'ya kaydedilmez: ekranda menü var, altyazı bekletiliyor; okunan menü satırları
    /// altyazı sayılmaz (yoksa menünün kendi çevirisi metin eşleşmesiyle atılırdı). Windows: EchoPaused.
    public var echoPaused: (() -> Bool)?
    /// Paket isabetinde satırın geldiği paket (günlük için; bilinmiyorsa nil).
    public var packName: (() -> String?)?
    /// Oturumun (hat kurulunca ya da sıfırlanınca) başladığı an; ilk karenin ne kadar sonra geldiği günlüğe yazılır.
    private var sessionStart: Int
    private var sawFrame = false
    private var sawText = false
    private var lastNote: StabilizerNote?
    /// Altyazı alanında yazı çıkmayan sürenin tanısı (`QuietReads`); sessizlik `QuietReads.reportAfterMs` sürerse nedeni
    /// (okunmadı mı, boş mu okundu, süzgeçte mi kaldı, hata mı) günlüğe yazılır.
    private var quiet: QuietReads

    /// `scheduler`: varsayılanı her kareyi okur; uygulama gereksiz okumaları atlayan planı verir.
    /// `clock`: milisaniye saati; testlerde sahtesi verilir.
    /// `readQueue`: okumaların sırası (süreç genelinde tek); testlerde kısa süreli bir sıra verilir.
    public init(reader: TextReader, translator: TextTranslator, server: SubtitleSending, scheduler: ReadScheduler = .always,
         clock: @escaping () -> Int = SubtitleStabilizer.uptimeMs, readQueue: ReadQueue = .shared, packOnly: Bool = false) {
        self.reader = reader
        self.readQueue = readQueue
        self.translator = translator
        self.server = server
        self.scheduler = scheduler
        self.packOnly = packOnly
        self.now = clock
        self.stabilizer = SubtitleStabilizer(clock: clock)
        self.own = OwnSubtitles(clock: clock)
        self.drops = DropLog(clock: clock)
        self.implausibleLog = ReadPlausibility.Log(clock: clock)
        sessionStart = clock()
        quiet = QuietReads(since: sessionStart)
    }

    /// Çeviri ekrana gider; kendi altyazısı süzgeci onu hatırlar.
    private func send(_ translation: String, source: String, durationMs: Int, box: TextBox?, replaces: Bool) {
        silence.sent()
        own.record(translation, source: source, durationMs: durationMs)
        // Altyazı alanından okunup çevrilen konuşma satırı (adı olmasa da) ekranda menü olmadığını gösterir: ara sahnede
        // ekran yazıları bir an menü sanılınca satır bekletilmesin (#1240). Menü etiketi konuşma satırı sayılmaz.
        if let onDialogue, SilenceWatch.isSpokenLine(source) { onDialogue() }
        announcedBox = box
        server.sendSubtitle(translation, durationMs: durationMs, box: box, replaces: replaces)
    }

    /// TV'ye son giden altyazı kutusu (altyazıyla ya da `announceBox` ile); aynı kutu yeniden gönderilmez.
    private var announcedBox: TextBox?

    /// Çeviriye giden yeni satırın kutusu çeviri beklenmeden TV'ye gider (`subtitle-box` olayı). TV örtüyü ekrandaki eski
    /// Türkçeyle birlikte yeni İngilizce satıra büyütür. Eskiden örtü çeviri gelene kadar önceki satırın kutusunda kalıyor,
    /// daha geniş yeni satır yanlardan görünüyordu: TCL Android TV katmanı, GTA 6, iki kayıtta 420 yeni satırın 171'i eski
    /// örtünün dışındaydı, taşma çoğunlukla yan başına 40-160 piksel (1920 genişlikte). Windows ve Android aynı.
    /// Ekrandaki satırın uzamış ya da yeniden okunmuş hali (`revisesShown`) gönderilmez: yanındaki satırdan bir kırıntı
    /// karışan okumanın kutusu 3-4 satır boyunda olabiliyor; TV aynı çeviriyle gelen böyle okumada örtüyü büyütmüyor
    /// (`sameLineBox`), kutu önceden gitse örtü çeviri gelene kadar alttaki görev satırına iniyordu.
    private func announceBox(_ box: TextBox?, source: String) {
        guard let box, box != announcedBox, !revisesShown(source) else { return }
        announcedBox = box
        server.sendSubtitleBox(box)
    }

    private func clearScreen() {
        own.cleared()
        server.clear()
    }

    private func log(_ message: @autoclosure () -> String) {
        onLog?(message())
    }

    private func log(_ request: Request, _ message: @autoclosure () -> String) {
        onLog?("#\(request.number) \(message())")
    }

    /// Okuma çeviriyi beklemez; böylece çeviri sürerken gelen satırlar da yakalanır.
    /// `capturedAt`: karenin PS5 akışından geldiği an (`clock` ile aynı saat); verilmezse şimdi.
    public func process(_ frame: CGImage, region: CropRegion, capturedAt: Int? = nil) async {
        let captured = capturedAt ?? now()
        if !sawFrame {
            sawFrame = true
            log("ilk kare: oturum başından \(now() - sessionStart) ms sonra")
        }
        quiet.frames += 1
        // Okuma sürerken hat sıfırlandıysa (çeviri durdu, hat yeniden kuruldu) bu karenin sonucu yeni oturuma karışmaz:
        // geç biten eski okuma TV'ye eski satırı göndermesin.
        let startedSession = session
        // Yazı tanıma uzun sürebilir; arayüz takılmasın diye ana iş parçacığının dışında yapılır.
        let reader = self.reader
        // Karede GTA 6 telefonu açıksa ekranındaki satırlar altyazı değildir (`findsPhone`); telefon seyrek aranır
        // (`GamePhoneTracker.intervalMs`), bulunan yer sonraki karelere de geçerlidir.
        let phoneFactor = max(1, phoneSlowdown,
                              ReadPace.phoneSearchFactor(thermal: thermal, phoneOpen: phone != nil || phoneCandidate != nil))
        let looks = findsPhone && phoneLookedAt.map {
            captured < $0 || captured - $0 >= GamePhoneTracker.intervalMs * phoneFactor
        } ?? findsPhone
        if looks { phoneLookedAt = captured }
        let near = phone ?? phoneCandidate
        let kept = phone
        let keeper = phoneGlow
        // Görev iş parçacığı Core Graphics'in geçici nesnelerini kendiliğinden bırakmıyor: kırpma, iz ve telefon araması
        // (karanlıkta her kazanç için kare yeniden çiziliyor) kendi havuzunda (#1488, #1490, #1492).
        let (area, signature, search, glowing) = await Task.detached(priority: .userInitiated) { autoreleasepool {
            let area = RegionCropper.crop(frame, to: region)
            let none: (phone: ScreenPhoneCard.Handset?, candidate: ScreenPhoneCard.Handset?) = (nil, nil)
            let search = looks ? ScreenPhoneCard.search(in: frame, near: near) : none
            // Karanlıkta arama ıskalarsa son yerinde ekranın ışığına bakılır (izleyiciyle aynı eşikler ve süre, #1443).
            var glow = keeper
            let result = looks ? glow.observe(found: search.phone?.pose, shown: kept?.pose, now: captured,
                                              measure: { GamePhoneGeometry.glow(frame, $0) }) : (holds: false, began: nil)
            return (area, RegionCropper.signature(of: area), search, (keeper: glow, holds: result.holds, began: result.began))
        } }.value
        if looks {
            phoneGlow = glowing.keeper
            if let began = glowing.began {
                log("telefon karanlıkta ekranının ışığıyla tutuluyor, ekranındaki satırlar altyazı sayılmıyor (ekran "
                    + "\(Int(began.screen.rounded(.toNearestOrAwayFromZero)))/255, çevresi "
                    + "\(Int(began.ring.rounded(.toNearestOrAwayFromZero)))/255)")
            }
            let next = Self.heldPhone(search.phone, shown: phone, misses: &phoneMisses, glowing: glowing.holds)
            (phoneCandidate, phoneCandidateSince) = Self.candidate(next == nil ? search.candidate : nil, previous: phoneCandidate,
                                                                   since: phoneCandidateSince, now: captured)
            // Telefonun bulunması/kalkması günlüğe yazılır: yanlış bulunan telefon altyazı satırlarını atarsa görünsün.
            if (next == nil) != (phone == nil) {
                log(next == nil ? "telefon kalktı" : "telefon bulundu: ekranındaki satırlar altyazı sayılmayacak")
            }
            phone = next
            onPhoneLooked?(next != nil)
        }
        var handset = findsPhone ? phone : nil
        // Telefon doğrulanmadıysa doğrulanmayı bekleyen adayın ekranındaki satırlar kısa süre bekletilir (`candidateHoldMs`).
        let unconfirmed = handset == nil && findsPhone && Self.holdsCandidate(phoneCandidate, since: phoneCandidateSince, now: captured)
        if unconfirmed { handset = phoneCandidate }
        guard session == startedSession else { return }
        var visible = lastOcrReading
        let plan = scheduler.plan(signature: signature)
        if case .read(let deep) = plan {
            let started = now()
            // Asıl okuyucu kilitli, okumalar satır yeri vermeyen yedekte (Canlı Metin): telefonun satırları yerine bakılarak
            // ayıklanamaz, telefonun yeri okumadan önce kapatılır (#1704; CS-F85PQA'da mesaj listesi altyazıya karışıyordu).
            var input = area
            if let phone = handset, readQueue.readsWithoutPlaces,
               let mask = Self.phoneMask(phone, in: TextBox(left: region.left, top: region.top, right: region.right, bottom: region.bottom)) {
                input = RegionCropper.masking(area, out: mask)
                if !loggedPhoneMask {
                    loggedPhoneMask = true
                    log("telefon yedek okuyucuda: okuma satır yeri vermiyor, telefonun yeri okumadan önce kapatıldı")
                }
            }
            let readImage = input
            // Okuma kendi sırasında (`ReadQueue`) yapılır, Swift havuzunu tutmaz; takılırsa süre dolunca kare atlanır (#507).
            let result: Result<Reading, Error>
            do {
                result = .success(try await readQueue.run(priority: .subtitle, detail: ReadQueue.detail("altyazı", area, deep: deep)) {
                    try reader.readLines(readImage, deep: deep)
                })
            } catch {
                result = .failure(error)
                if case ReadQueueError.timedOut(let ms) = error { log("okuma \(ms) ms'de bitmedi; kare atlandı") }
            }
            quiet.reads += 1
            switch result {
            case .success(let read): if read.lines.isEmpty { quiet.empty += 1 }
            case .failure(let error): quiet.failures += 1; quiet.lastError = "\(error)"
            }
            guard session == startedSession else {
                log("eski okuma \(now() - started) ms sonra bitti, hat sıfırlanmıştı; atıldı")
                return
            }
            lastReadMs = now() - started
            stage(Self.stageOcr, now() - started)
            lastOcrReading = (try? result.get()) ?? .empty
            visible = lastOcrReading
            onReadResult?(result.failure)
            scheduler.record(visible.text)
        }
        // Karara bağlanmış satırlar karede hâlâ okunuyor mu (ekran değişti mi; `SettledText`).
        settled.observe(visible.lines.map(\.text), at: now())
        // Kumanda ipuçları ("R2 Swing") altyazı değildir; çevrilmez, yeri de altyazının yerine katılmaz.
        // Yazı tanımanın uydurduğu sözcük çöpleri ("ou$3e") de çevirmene gitmez.
        // Alandaki menü ve köşe göstergeleri de altyazı değildir; yalnız altyazı bloğu çevrilir ve kutusu ona göre olur.
        let place = TextBox(left: region.left, top: region.top, right: region.right, bottom: region.bottom)
        // Konuşma değişirken sabit duran görev/HUD satırı ("Get in the sea plane", GTA 6) altyazı bloğuna katılmaz.
        // Karede kendi altyazımız (OBS Program projektörü, CouchSubs'ın OBS katmanı) varsa okunmaz (bkz. `OwnSubtitles`).
        var (seen, ownLines) = own.split(visible, place: place)
        // Satır yeri vermeyen okumada (Canlı Metin yedeği) altyazı bloğu yerinden bulunamaz: yalnız altyazıya benzeyen
        // satırlar kalır; menü, silah çarkı ve harita yazıları altyazı sayılmaz (#1737, #1731). Yalnız okuma gerçekten
        // yedekten geliyorsa: satır yeri vermeyen eski/sahte okuyucularda (`TextReader.read`) seçim yapılmaz.
        if seen.lacksPlaces, readQueue.readsWithoutPlaces {
            let picked = PlacelessSubtitle.pick(seen)
            if picked.lines.count < seen.lines.count {
                let dropped = seen.lines.filter { !picked.lines.contains($0) }.map(\.text).joined(separator: " / ")
                if dropped != loggedPlaceless {
                    loggedPlaceless = dropped
                    log("yersiz okuma: \(SubtitleLog.excerpt(dropped)) altyazıya benzemiyor, altyazı sayılmadı")
                }
                countReject("yersiz okumada altyazıya benzemiyor")
            }
            seen = picked
        }
        if let phone = handset {
            let kept = seen.lines.filter { line in
                line.box.map { box in
                    let placed = box.placed(in: place)
                    return unconfirmed ? !ScreenPhoneCard.holdsUnconfirmed(line.text, box: placed, handset: phone)
                        : !ScreenPhoneCard.holds(placed, handset: phone)
                } ?? true
            }
            if kept.count < seen.lines.count {
                let text = seen.lines.filter { !kept.contains($0) }.map(\.text).joined(separator: " ")
                if text != loggedPhone {
                    loggedPhone = text
                    log(unconfirmed ? "telefon adayı: \(SubtitleLog.excerpt(text)) telefon doğrulanana dek bekletildi, altyazı sayılmadı"
                        : "telefon yazısı: \(SubtitleLog.excerpt(text)) telefonun ekranında, altyazı sayılmadı")
                }
                if !unconfirmed {
                    sceneMemory.remember(seen.lines.filter { !kept.contains($0) }.map(\.text),
                                         reason: SceneTextMemory.phoneReason, at: now())
                }
                seen = Reading(lines: kept)
                countReject(unconfirmed ? "telefon adayı bekletti" : "telefon yazısı")
            }
        }
        if let first = ownLines.first, first.text != loggedOwn {
            loggedOwn = first.text
            log("kendi altyazısı: \(SubtitleLog.excerpt(ownLines.map(\.text).joined(separator: " "))) karede okundu, yok "
                + "sayıldı (görüntü kaynağı CouchSubs'ın OBS katmanını da içeriyor; OBS'te Kaynak projektörünü seçin)")
        }
        var joined = repairingSpeakerLabels(learnedPrompts.filter(seen).withLatinLetters().withoutOcrNoise()
            .joiningRows().withoutLeadingMarks().withoutRepeatedNames())
        for prompt in learnedPrompts.removed where prompt != loggedLearnedPrompt {
            loggedLearnedPrompt = prompt
            log("tuş ipucu: \(SubtitleLog.excerpt(prompt)) daha önce tuş ipucu sayılan yazının simgesiz okunuşu, çevrilmiyor")
        }
        for action in learnedPrompts.removedActions where action != loggedLearnedPrompt {
            loggedLearnedPrompt = action
            log("tuş ipucu: \(SubtitleLog.excerpt(action)) yalnız menü tuş çubuğu eylemi, çevrilmiyor")
        }
        // Sağ alttaki bildirim kartı (#1443) görev/HUD, sahne yazısı ve koyu yazı (kâğıt/tabela) süzgeçlerinden önce ayrılır:
        // altyazı alanı kartı kesse de kartın tamamı kendi yerinde çevrilir (`NoticeCard`).
        var cards: [(block: Reading, card: TextBox)] = []
        if findsNoticeCards {
            (joined, cards) = NoticeCard.split(joined, in: place, card: NoticeCard.sampler(frame))
            logCards(cards)
            // Kartı henüz bulunamayan sağ kenar bloğu (kayan uzun mesaj, karanlık sahne) da altyazı değildir (#1443). "Tam
            // ekran" alanda kenar bloğu zaten altyazıya girmez, kenar bildirimi olarak izlenir (`ScreenNotices`).
            if !ScreenNotices.isWholeScreen(place) {
                let side: [Reading]
                (joined, side) = NoticeCard.withoutSide(joined, in: place)
                for block in side { logSceneText(block.text, NoticeCard.sideReason) }
            }
        }
        // Görev sayılmış satır (kendi kutusunda gösteriliyor) tek başına kalsa ya da ıskadan sonra dönse de altyazı olmaz
        // (`MissionLine.claim`); görev satırı olarak görülmüş sayılır.
        let (cleaned, claimed) = mission.claim(joined, area: place)
        if !claimed.isEmpty, !missionClaimLogged {
            missionClaimLogged = true
            log("görev satırı: \(SubtitleLog.excerpt(claimed.map(\.text).joined(separator: " "))) görev kutusunda kalıyor, altyazı sayılmadı")
        } else if mission.region == nil {
            missionClaimLogged = false
        }
        // Kamerayla kayan yazı (plaka, tabela, dükkân adı) altyazı değildir (`SceneMotion`, GitHub #1259).
        let moving = sceneMotion.filter(stickyRows.filter(cleaned, at: now()), in: place, at: now())
        for row in stickyRows.newlySticky { log("sabit satır: \(SubtitleLog.excerpt(row)) görev/HUD yazısı sayıldı, çevrilmiyor") }
        for row in stickyRows.newlyHud {
            log("sabit satır: \(SubtitleLog.excerpt(row)) daha önce HUD yazısı sayılan satırın yeniden okunuşu, tek başına da çevrilmiyor")
        }
        for line in sceneMotion.removed { logSceneText(line.text, SceneMotion.reason) }
        // Hareketsiz ürün/ambalaj yazısı (bira kutusu, süt kartonu) altyazı değildir (`PackageText`, Sinan Bey beta.101).
        let packaged = PackageText.filter(moving, in: place, look: PackageText.sampler(area))
        for line in packaged.removed { logSceneText(line.text, PackageText.reason) }
        // Az önce sahne yazısı (plaka, tabela, telefon mesajı) sayılıp atılan satırın başka okunuşu (`SceneTextMemory`, #1411).
        // Satırlarının çoğu böyle çıkarılan bloğun (tabela, kitap kapağı, telefon sohbeti) kalan satırı da çıkarılır;
        // konuşan adlı satır ve altyazının okunduğu yükseklik hariç (`SceneTextMemory.leftovers`).
        let rows = sceneMemory.filter(packaged.kept, at: now(), in: place, band: subtitleBand)
        for (line, first) in sceneMemory.removed { logSceneText(line.text, "\(SceneTextMemory.reason) (\(first))") }
        for (line, first) in sceneMemory.leftovers { logSceneText(line.text, "\(SceneTextMemory.blockReason) (\(first))") }
        // Kâğıt yazısının yeniden okunuşu da bekçiye aday olmaz (`SilenceWatch.paper`, #1913).
        silence.paper((sceneMemory.removed + sceneMemory.leftovers).filter { $0.reason == InkTone.reason }.map(\.line.text), at: now())
        if mission.observe(stickyRows.removed + claimed, area: place, at: now()) {
            log(mission.region == nil ? "görev satırı kalktı" : "görev satırı kendi yerinde gösteriliyor")
            onMissionChanged?(mission.region)
        }
        if mission.clearance != sentClearance {
            if (mission.clearance == nil) != (sentClearance == nil) {
                log(mission.clearance.map { "görev satırının yeri " + String(format: "y %.2f-%.2f", $0.top, $0.bottom)
                    + ": altyazı kutusu onu örtmez, üstüne kayar" }
                    ?? "görev satırının yeri kalktı: altyazı kutusu yerine döner")
            }
            sentClearance = mission.clearance
            server.sendObjective(mission.clearance)
        }
        for line in mission.dropped {
            drops.note("MissionLine", "\(MissionLine.settleMs / 1000) sn dolmadan kalktı, görev sayılmadı, çevrilmedi", line, log: onLog)
        }
        var edge: [Reading] = []
        var sceneTexts: [String] = []
        var staleTexts: [String] = []
        let sticky = stickyRows, readAt = now()
        // Açık zemindeki koyu yazı (duvardaki kâğıt ilan) altyazı değildir (`InkTone`, GitHub #1124); oyunun altyazısı koyu
        // yazıysa (`DarkInkStyle`) renge bakılmaz.
        var darkBlocks: [Reading] = []
        // Menünün geçmiş listesi (`Reading.isHistoryList`; sabit satır süzgecinden önce: liste bir satır kayınca yalnız yeni
        // satır "sabit değil" kalıp altyazı seçiliyordu): hiçbir satırı altyazı olmaz, konuşan adlı satırı menü durumunu
        // bitirmez, bekçi de listeden satır çevirmez. Uygulama ekran yazısı dedektörüne bildirir.
        let listed = cleaned.isHistoryList
        if listed {
            onList?()
            logSceneText(cleaned.text, Reading.listReason)
        }
        darkInkStyle.lightInk = lightInkGame
        let darkInk = darkInkStyle.isGameStyle ? nil : InkTone.sampler(area)
        let reading = listed ? Reading.empty : rows.subtitleBlock(in: place, band: subtitleBand, darkInk: darkInk, dropped: { [weak self] block, reason in
            sceneTexts += block.lines.map(\.text)
            self?.sceneMemory.remember(block.lines.map(\.text), reason: reason, at: readAt)
            if reason == InkTone.reason {
                darkBlocks.append(block)
                self?.silence.paper(block.lines.map(\.text), at: readAt)
            }
            self?.logSceneText(block.text, reason)
            self?.onSceneTextDropped?(reason)
        }, notices: { edge.append($0.placed(in: place)) },
           age: { sticky.unchangedMs($0, at: readAt) }, stale: { staleTexts += $0.lines.map(\.text) })
        for block in darkBlocks where darkInkStyle.observe(block, in: place) {
            sceneMemory.forget(reason: InkTone.reason)
            silence.forgetPaper()
            log("koyu yazılı altyazı: bu oyunun altyazısı koyu yazı sayıldı, açık zemindeki koyu yazı bu oturumda atılmıyor")
        }
        logStale(staleTexts)
        logLeftOut(rows, chosen: reading, logged: sceneTexts + staleTexts + edge.flatMap { $0.lines.map(\.text) })
        // Kenardaki bildirim kartı altyazının yerinde (ekranın ortasında) değil, kendi yerinde çevrilir.
        if notices.observe(edge, cards: cards.map(\.card), at: now()) {
            log(notices.areas.isEmpty ? "kenar bildirimi kalktı" : "kenar bildirimi kendi yerinde gösteriliyor (\(notices.areas.count))")
            onNoticesChanged?(notices.areas)
        }
        subtitleBand.record(reading, in: place)
        if let onDialogue, reading.lines.contains(where: { SpeakerPrefix.split($0.text) != nil }) { onDialogue() }
        // Ekran yazısı okuyucuları altyazıyı ikinci kez çizmesin (bkz. `SubtitleEcho`).
        if echoPaused?() != true { echo?.record(reading, region: region) }
        currentRead = ReadInfo(capturedAt: captured, ocrMs: lastReadMs, confidence: reading.confidence)
        let box = reading.box?.placed(in: place).centeredOnScreen()
        frameLines = reading.lines.map { ($0.text.trimmingCharacters(in: .whitespaces), $0.box?.placed(in: place).centeredOnScreen()) }
        if !sawText, !reading.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sawText = true
            log("ilk yazı: oturum başından \(now() - sessionStart) ms sonra \(SubtitleLog.excerpt(reading.text))")
        }
        if reading.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !rows.lines.isEmpty { quiet.dropped += 1 } else if !visible.lines.isEmpty { quiet.filtered += 1 }
            reportQuiet()
        } else {
            quiet = QuietReads(since: now())
        }
        // Bölge izi ve satırın yeri: okuma boş dönse de satırın yeri değişmediyse satır silinmez (parlak zemin).
        // Altyazının yerinde yalnız kendi çevirimiz okunduysa (örtme ya da üst üste binen katman) satır kalkmış sayılmaz.
        let ownOnly = !ownLines.isEmpty && reading.lines.isEmpty && OwnSubtitles.coversLine(ownLines, line: lastBox)
        var action: StabilizerAction = ownOnly ? .none
            : stabilizer.feed(reading.text, signature: signature, box: reading.box)
        // Gecikme dökümü: kararlayıcının adayı bu karede başladıysa satır bu karede ilk kez okundu.
        if stabilizer.candidateStartedAt != stabilizerSince {
            stabilizerSince = stabilizer.candidateStartedAt
            candidateSeenAt = captured
        }
        if case .translate(let text) = action {
            currentRead.firstSeenAt = candidateSeenAt
            stabilizerSource = text
        }
        // Değişmeyen ekranda kare gelmez; uzun boşluklar kare aralığı sayılmaz.
        if let previous = lastCapturedAt, captured > previous, captured - previous <= 2000 { stage(Self.stageFrameGap, captured - previous) }
        lastCapturedAt = captured
        // Gecikme dökümü 30 sn'de bir tek satır (`StageTiming` kendi sınırlar).
        if let line = timing.report(now: now()) { onTiming?("altyazı " + line) }
        // Ekranda duran kötü yeniden okuma her karede not edilir; günlüğe bir kez yazılır.
        if let note = stabilizer.note, note != lastNote {
            lastNote = note
            switch note {
            case .worseReread(let text): log("yeniden-okuma: \(SubtitleLog.excerpt(text)) gösterilenden kötü, yok sayıldı")
            case .garbledDropped(let text): log("çöp: \(SubtitleLog.excerpt(text)) kararlı olmadan kalktı, gönderilmedi")
            }
        }
        if let waiting = held {
            let time = now()
            switch action {
            case .translate(let source):
                // Bozuk ve yarım okumaların her biri kararlayıcıya yeni satır gibi görünür.
                let wait = max(waiting.wait, waitFor(source))
                if findPack(source) != nil {
                    // Pakette bulundu: bekleyen okuma çevrilmez, bu okuma her zamanki yoldan gider.
                    held = nil
                    log("bekleyen atıldı: \(SubtitleLog.excerpt(waiting.source)) yerine paketteki satır geldi")
                } else if TextMatch.addsMeaning(source, to: waiting.source),
                          TextMatch.isSimilar(TextMatch.normalize(source), TextMatch.normalize(waiting.source)) {
                    // Olumsuzluk/sayı düzeltmesi bekleyenin yerini alır; yanlış ilk okuma çevrilmez.
                    let merged = Rereads.keepMissingLines(source, older: waiting.source)
                    held = Held(source: merged, box: box ?? waiting.box, since: waiting.since, wait: wait,
                                score: Rereads.score(merged), read: waiting.read)
                    action = .none
                    lineLeft()
                    if time - waiting.since >= wait { flushHeld() }
                } else if TextMatch.isLooseGrowth(source, of: waiting.source) {
                    // Bekleyen yarım okumanın uzamış hali (daktilo efekti, iki satırlık altyazının ikinci satırı; sözcükleri
                    // yazı tanıma farkıyla başka okunmuş olabilir): yarım okuma çevrilmez, yerine uzamış okuma bekler.
                    // Bekleme süresi baştan başlamaz (gecikme birikmesin). Windows ve Android aynı.
                    held = Held(source: source, box: box ?? waiting.box, since: waiting.since, wait: wait,
                                score: Rereads.score(source), read: waiting.read)
                    action = .none
                    lineLeft()
                    if time - waiting.since >= wait { flushHeld() }
                } else if Rereads.isRereadOf(source, waiting.source) || Rereads.isRereadOf(waiting.source, source)
                            || (time - waiting.since < Self.misreadVariantMs && Self.sameSpot(box, waiting.box)
                                && Rereads.isMisreadVariant(source, waiting.source)),
                          time - waiting.since < wait {
                    // Aynı satırın başka bir okuması: daha iyisi tutulur, süre baştan başlamaz. Bozuk okunuşlardan bilinen
                    // sözcüğü çok olan iyidir (`Rereads.readsBetter`).
                    let variant = Rereads.isMisreadVariant(source, waiting.source)
                    if variant ? Rereads.readsBetter(source, than: waiting.source) : Rereads.score(source) > waiting.score {
                        let merged = Rereads.keepMissingLines(source, older: waiting.source)
                        held = Held(source: merged, box: box ?? waiting.box, since: waiting.since, wait: wait,
                                    score: Rereads.score(merged), read: waiting.read)
                    }
                    action = .none
                    lineLeft()
                } else if Rereads.discards(waiting.source) {
                    // Bekleyen bozuk okumaydı ve yerine başka bir okuma geldi: bozuk okuma çevrilmez.
                    held = nil
                    log("bozuk okuma atıldı: \(SubtitleLog.excerpt(waiting.source)) yerine başka satır geldi")
                } else if Rereads.looksMisread(source), time - waiting.since < waiting.wait {
                    // Araya giren bozuk ve ilgisiz okuma bekleyeni bozmaz; yok sayılır.
                    // Kararlayıcı onu gönderilmiş saymasın: gerçek yeni satırsa bekleme bitince çevrilir.
                    stabilizer.withdrawSent()
                    action = .none
                } else {
                    // Bekleyen temiz bir satırdı, yerine başka satır geldi: önce o çevrilir.
                    flushHeld()
                }
            case .clear, .restore:
                // Bölge boşaldı ya da eski satır geri geldi: bekleyen temiz satır çevrilir, bozuk okuma çevrilmez.
                if Rereads.discards(waiting.source) {
                    held = nil
                    log("bozuk okuma atıldı: \(SubtitleLog.excerpt(waiting.source)) beklerken kalktı")
                } else {
                    flushHeld()
                }
            case .none:
                // Kararlayıcı aynı satır saydı; okuma daha iyiyse (ör. yarım okumanın tamamı) o tutulur.
                let text = reading.text.trimmingCharacters(in: .whitespacesAndNewlines)
                var current = waiting
                if text.count >= 3, Rereads.related(text, waiting.source), Rereads.score(text) > waiting.score {
                    let merged = Rereads.keepMissingLines(text, older: waiting.source)
                    current.source = merged
                    current.box = box ?? waiting.box
                    current.score = Rereads.score(merged)
                    held = current
                }
                if time - current.since >= current.wait { flushHeld() }
            }
        }
        switch action {
        case .none:
            break
        case .clear:
            lastClearAt = now()
            lineLeft()
            clearScreen()
            log("kalktı: bölge boş okundu, ekran temizlendi")
        case .translate(let source):
            translateOrHold(source, box: box)
        case .restore(let source):
            lineLeft()
            restore(source, box: box)
        }
        // Restore önce işlenir: geri görünen satırın leftAt bilgisi temizlenmeden iptal edilmemeli.
        abandonUndisplayableTranslation()
        // Menü listesi okunurken bekçi saymaz: listenin bir satırı 10 sn sonra süzgeçleri atlayıp altyazı olmasın.
        if listed {
            silence = SilenceWatch()
            return
        }
        watchSilence(visible, stages: [("kendi altyazısı", ownLines), ("telefon yazısı", seen.lines),
                                       ("kumanda ipucu ya da okuma gürültüsü", cleaned.lines),
                                       ("sabit satır (görev/HUD)", rows.lines),
                                       ("altyazı bloğu seçilmedi (sahne yazısı, menü ya da başka blok)", reading.lines)],
                     place: place)
    }

    /// Sessizlik bekçisi (`SilenceWatch`): alanda konuşmaya benzeyen satır 10 sn okunup hiçbir şey gönderilmediyse
    /// süzgeçleri atlayıp o satırı doğrudan çevirir (en çok 10 sn'de bir, aynı satırı bir kez). Hangi aşamanın tuttuğu
    /// günlüğe yazılır. Kendi altyazımız ve telefon yazısı hiçbir zaman gönderilmez. İlke: fazladan bir HUD çevirisi
    /// kabul, diyaloğun kaybolması kabul değil (Windows, Android ile aynı).
    private func watchSilence(_ raw: Reading, stages: [(String, [TextLine])], place: TextBox) {
        guard !packOnly else { return }
        guard let candidate = silence.due(raw.lines.map(\.text), at: now()) else { return }
        let key = TextMatch.normalize(candidate)
        func holds(_ lines: [TextLine]) -> Bool {
            lines.contains { line in
                let text = TextMatch.normalize(line.text)
                return text.contains(key) || (!text.isEmpty && key.contains(text) && text.count * 2 >= key.count)
            }
        }
        // İlk aşama kendi altyazısı (satır onun içindeyse tutan odur); sonrakiler satırın kalmadığı ilk aşama.
        let holder = holds(stages[0].1) ? stages[0].0 : stages.dropFirst().first { !holds($0.1) }?.0
            ?? "kararlayıcı ya da bekleme (çeviri gönderilmedi)"
        guard holder != "kendi altyazısı", holder != "telefon yazısı" else { return }
        silence.fired(candidate, at: now())
        log("bekçi: \(SubtitleLog.excerpt(candidate)) \(SilenceWatch.silenceMs / 1000) sn'dir okunuyor, hiçbir şey "
            + "gönderilmedi (tutan: \(holder)); doğrudan çevriliyor")
        let box = raw.lines.first { $0.text == candidate }?.box?.placed(in: place).centeredOnScreen()
        lineLeft()
        enqueue(candidate, box: box)
    }

    /// Süren çeviri artık gösterilemeyecekse üretimi iptal eder, böylece sıradaki satır onu beklemez. Yalnız iki durumda:
    /// daha yeni bir satır ekranda gösterilmişse, ya da satırın çevirisi artık geç (`isLate`), satır ekranda değil ve
    /// sırada gösterilebilir yeni bir satır bekliyorsa. Ekranda duran satır üretimi ne kadar uzarsa uzasın iptal edilmez.
    /// İptal edilen satır ekrana geri gelirse (`restore`) yeniden çevrilir. Windows (SubtitlePipeline.cs) ve Android
    /// (SubtitlePipeline.kt) aynı kuralları uygular.
    private func abandonUndisplayableTranslation() {
        guard let current = inFlight, current.session == session, !current.superseded, !current.abandoned,
              work != nil else { return }
        let time = now()
        let replaced = current.number < lastShown
        let expired = current.number > lastShown && current.number != lineOnScreen && isLate(current, at: time)
        guard replaced || expired else { return }
        let hasWaiting = waiting.contains {
            $0.session == session && !$0.superseded && !$0.abandoned && !isLate($0, at: time)
        }
        guard replaced || hasWaiting else { return }
        current.abandoned = true
        log(current, replaced ? "bırakıldı: daha yeni satır gösterildi" : "bırakıldı: gösterim süresi doldu, yeni satır bekliyor")
        work?.cancel()
    }

    /// Satırın çevirisi artık gösterilemeyecek kadar geç mi. Ekrandaki satır hiçbir zaman geç değildir. Süre satırın
    /// kalktığı andan, sırada beklediyse çevirisinin başladığı andan sayılır (`lateResultMs`); arkasından yeni satır
    /// gelmişse yeni satır onu beklediği için `queuedLateResultMs`'e kadar gösterilir (GitHub #893). Windows ve Android aynı.
    private func isLate(_ request: Request, at time: Int) -> Bool {
        guard let left = request.leftAt else { return false }
        if time - left > Self.queuedLateResultMs { return true }
        if request.number < lastRequested { return false }
        return time - max(left, request.startedAt ?? time) > Self.lateResultMs
    }

    /// Süren ve sırada bekleyen istekler.
    private var requests: [Request] { (inFlight.map { [$0] } ?? []) + waiting }

    /// Ekrandaki satır kalktı (ya da yerine başkası geldi); çevirisi sürüyorsa ne zaman kalktığı not edilir.
    private func lineLeft() {
        guard let number = lineOnScreen else { return }
        let time = now()
        for request in requests where request.number == number && request.leftAt == nil {
            request.leftAt = time
        }
        lineOnScreen = nil
    }

    /// Bekletilen okumayı çeviriye gönderir.
    private func flushHeld() {
        guard let waiting = held else { return }
        held = nil
        enqueue(waiting.source, box: waiting.box, read: waiting.read)
    }

    private func findPack(_ source: String) -> PackMatch? {
        if let pending = held, isPackedFragment(source, of: pending.source),
           Rereads.allLinesCovered(source, by: pending.source), Rereads.score(source) <= pending.score { return nil }
        guard let packLookup else { return nil }
        if let found = packLookup(source) { return found }
        guard let prefix = SpeakerPrefix.split(source) else { return nil }
        return packLookup(prefix.body)
    }

    /// Bozuk ya da yarım olabilecek okuma hemen çevrilmez, kısa süre bekletilir; aynı satırın daha iyi okuması gelirse o
    /// çevrilir. Temiz ve tam cümle ya da pakette bulunan satır beklemeden gider (Windows: TranslateOrHold).
    private func translateOrHold(_ source: String, box: TextBox?) {
        if quietDrop(source, box: box) { return }
        if restoreQueued(source) { return }
        if nameRead(source) { return }
        // Bozuk okuma beklemeye de alınmaz: önceki altyazı kalır, satır yeniden okunur.
        if rejectsImplausible(source) { return }
        // Başına çöp ya da bozuk ad okunmuş aynı replik (bekletme kapalıyken de) yeni satır değildir (#1443).
        if let sent = lastSent, sent.at > lastClearAt, now() - sent.at < Self.rereadWithinMs,
           Self.isPrefixedReread(source, of: sent.source) {
            lastSent = (sent.source, sent.score, now())
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce çevrilen satırın başına işaret ya da bozuk ad okunmuş hali, yeniden çevrilmedi")
            return
        }
        // Araya başka satır girmiş olsa da az önce gösterilen satırlardan birinin bozuk adla okunuşu ("Lucia: Okay. Go time." →
        // "Lucia: Okay. Go time. Zia." → "I-ucja: Okay. Go time."; #1735 g0049). Aynı okunan satır sayılmaz: oyun araya başka
        // satır girdikten sonra aynı repliği yeniden söyleyebilir (gta6-882-arama). Windows ve Android aynı.
        if let index = recentSent.lastIndex(where: { sent in
            sent.at > lastClearAt && now() - sent.at < Self.rereadWithinMs
                && TextMatch.normalize(sent.source) != TextMatch.normalize(source) && Self.isPrefixedReread(source, of: sent.source)
        }) {
            recentSent[index].at = now()
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce gösterilen satırın başına işaret ya da bozuk ad okunmuş hali, yeniden çevrilmedi")
            return
        }
        // Aynı yerde az önce çevrilen satırın bozuk okunuşu ("Come on, Come on." / "Conmion. Corns on"; GTA 5, CS-5EVH2Y):
        // daha iyi değilse yeni satır değildir, Geçmiş bozuk varyantlarla dolmasın. Windows ve Android aynı.
        if let sent = lastSent, sent.at > lastClearAt, now() - sent.at < Self.misreadVariantMs, Self.sameSpot(box, lastBox),
           Rereads.isMisreadVariant(source, sent.source), !Rereads.readsBetter(source, than: sent.source), findPack(source) == nil {
            lastSent = (sent.source, sent.score, now())
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce çevrilen satırın bozuk okunuşu, yeniden çevrilmedi")
            return
        }
        // Adlı satırın adı düşmüş ya da sonu kalmış okunuşu ("Karim: Alright, Jason." → "Jason." → "Alright, Jason."), sonundaki
        // "?" "0" okunmuş hali (#1735 g1212): aynı yerde kısa süre içinde gelirse yeni satır değildir. Windows ve Android aynı.
        if let sent = lastSent, sent.at > lastClearAt, now() - sent.at < Self.shortenedRereadMs, Self.sameSpot(box, lastBox),
           Self.isShortenedReread(source, of: sent.source) {
            lastSent = (sent.source, sent.score, now())
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce çevrilen satırın adı ya da başı düşmüş okunuşu, yeniden çevrilmedi")
            return
        }
        // Az önce gösterilen satırın (araya başka satır girmiş olsa da) cümle sınırından kesilmiş önü ya da sonu, tam satırdaki
        // yerinde okununca yeni satır değildir ("Really? We gotta go!" → "We gotta go!" → "Really?"; #1735 g1406-1217).
        // Windows ve Android aynı.
        if let index = recentSent.lastIndex(where: { sent in
            sent.at > lastClearAt && now() - sent.at < Self.shortenedRereadMs
                && SentencePart.isPartReread(source, box: box, of: sent.source, previousBox: sent.box)
        }) {
            recentSent[index].at = now()
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce gösterilen satırın bir cümlesi, yeniden çevrilmedi")
            return
        }
        if packOnly || !holdReadings { lineLeft(); return enqueue(source, box: box) }
        let packed = findPack(source) != nil
        let time = now()
        // Az önce çevrilen satırın daha iyi olmayan yeniden okuması yeni satır değildir (TV'de üst üste binmesin).
        if let last = lastSent, (!packed || (last.at > lastClearAt && isPackedFragment(source, of: last.source))),
           time - last.at < Self.rereadWithinMs, Rereads.allLinesCovered(source, by: last.source), Rereads.score(source) <= last.score {
            lastSent = (last.source, last.score, time)
            log("yeniden-okuma: \(SubtitleLog.excerpt(source)) az önce çevrilenden iyi değil, yok sayıldı")
            return
        }
        lineLeft()
        if packed { return enqueue(source, box: box) }
        let wait = waitFor(source)
        guard wait > 0 else { return enqueue(source, box: box) }
        held = Held(source: source, box: box, since: time, wait: wait, score: Rereads.score(source), read: currentRead)
        log("bekletiliyor (en çok \(wait) ms): \(SubtitleLog.excerpt(source))")
    }

    /// Kararlı satır altyazı adayı değil (`SettledText`): karara bağlanmış ve hâlâ ekranda duruyor (sessizce geçilir),
    /// Türkçe (harfleri bozulmuş da olsa; bekletilmeden atılır), zaten hedef dilde olan aynı yerdeki bloğun bozuk okunmuş
    /// parçası, ya da kapanmayan parantezle bölünmüş çöp okuma (`OcrNoise.looksBracketGarbled`). Atılan satır günlüğe bir
    /// kez yazılır. Windows (QuietDrop) ve Android (quietDrop) aynı kuralları uygular.
    private func quietDrop(_ source: String, box: TextBox?) -> Bool {
        if settled.isSettled(source) {
            if let reason = settled.noteSkip(source) {
                drops.note("SettledText", "karara bağlanmış satırla \(reason), yeniden işlenmedi", source, log: onLog)
            }
            return true
        }
        let note: String
        let target = skipsTurkish && TurkishText.looksTurkish(source)
        if target {
            note = "\(SubtitleLog.excerpt(source)) → zaten Türkçe, çevrilmedi"
        } else if settled.isTargetFragment(source, box: box) {
            note = "altyazı sayılmadı: \(SubtitleLog.excerpt(source)) zaten hedef dilde olan satırın bozuk okunmuş parçası, çevrilmedi"
        } else if OcrNoise.looksBracketGarbled(source) {
            note = "altyazı sayılmadı: \(SubtitleLog.excerpt(source)) çöp okuma (kapanmayan parantezle bölünmüş sözcük), çevrilmedi"
        } else {
            return false
        }
        // Ekrandaki satırın yerine altyazı olmayan yazı geldi: önceki satır kalkmış sayılır.
        lineLeft()
        settled.settle(source, box: box, target: target, shown: false, loose: true, at: now())
        log(note)
        return true
    }

    /// Konuşan adı sonradan okundu: ilk karede renkli ad okunamayıp cümle adsız gitmiş, sonraki karede aynı cümle
    /// "JASON: …" diye okunmuş. Bu yeni satır değildir; cümle yeniden çevrilmez, ekrandaki (ya da süren) çeviriye ad
    /// eklenir ve TV'de aynı satırın yerine geçer. Yoksa her diyalog satırı önce adsız beyaz, sonra adlı renkli iki kez
    /// görünüyordu (X: "çift altyazı"). Windows (NameRead) ve Android (nameRead) aynı kuralı uygular.
    private func nameRead(_ source: String) -> Bool {
        guard let prefix = SpeakerPrefix.split(source) else { return false }
        if let request = requests.last(where: {
            $0.session == session && !$0.superseded && !$0.abandoned && $0.prefix == nil && Self.sameSentence(prefix.body, $0.source)
        }) {
            request.source = source
            request.prefix = prefix
            request.leftAt = nil
            lineOnScreen = request.number
            lastSent = (source, Rereads.score(source), now())
            log(request, "konuşan adı okundu (\(SubtitleLog.excerpt(prefix.name))): çeviri adla gösterilecek, yeniden çevrilmedi")
            return true
        }
        // Önceki satır dil notuyla başlıyorsa ("In Italian: Enough! Fuck!") konuşan adı onun önüne okunur ("Giorgio: In Italian:
        // Enough! Fuck!"; #1735 g1245): aynı nottan sonra aynı cümleyse yine adın sonradan okunmasıdır, yeniden gösterilmez.
        guard let shown = lineOnScreen, shown == lastShown, let last = lastPair,
              SpeakerPrefix.split(last.source).map({ $0.name == SpeakerPrefix.split(prefix.body)?.name }) ?? true,
              Self.sameSentence(prefix.body, last.source) else { return false }
        let translated = SpeakerPrefix.present(last.translation, source: source, show: showSpeakerNames)
        remember(shown, source, translated)
        lastSent = (source, Rereads.score(source), now())
        log("#\(shown) konuşan adı okundu (\(SubtitleLog.excerpt(prefix.name))): ekrandaki çeviriye eklendi, yeniden çevrilmedi")
        if translated != last.translation {
            send(translated, source: source, durationMs: 15000, box: lastBox, replaces: true)
            onPair?(source, translated)
        }
        lastPair = (source, translated)
        return true
    }

    /// Adın ayrıldığı cümle, adsız okunan cümleyle aynı mı (yazı tanıma farkı kadar; olumsuzluk ya da sayı eklenmemiş).
    static func sameSentence(_ body: String, _ unnamed: String) -> Bool {
        let a = TextMatch.normalize(body), b = TextMatch.normalize(unnamed)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || (TextMatch.isSimilar(a, b, threshold: 0.9) && !TextMatch.addsMeaning(body, to: unnamed)
            && !TextMatch.addsMeaning(unnamed, to: body))
    }

    /// `source`, az önce çevrilen `previous` cümlesinin başına bir iki parça çöp ya da bozuk okunmuş konuşan adı eklenmiş
    /// hali mi (".1- Text from Raul…", "Kat fill: And we got…", "Jason- That sounds nice.", "Strat-Iger: Ha! Never!" /
    /// "Stranger: Ha! Never!!"). GitHub #1443 (beta.113, GTA 6): konuşma işareti ve renkli ad her karede başka okunuyor,
    /// aynı replik yeni satır sayılıp ikinci, üçüncü kez çevriliyor ve TV'de yeniden çiziliyordu. Ek parça en çok iki sözcük
    /// ve iki nokta, tire, tırnak, madde imi ya da alt çizgiyle biter (ya da hiç harf taşımaz); cümle en az iki sözcük.
    /// "Okay. Let's go." gibi başına gerçek cümle eklenen satır yenidir. İkisi de geçerli konuşan adı taşıyorsa adlar
    /// birbirine benzemeli (aynı cümleyi söyleyen iki kişi ayrı satırdır). Windows (IsPrefixedReread) ve Android aynı.
    static func isPrefixedReread(_ source: String, of previous: String) -> Bool {
        let before = SpeakerPrefix.split(previous)
        let body = before?.body ?? previous
        guard TextMatch.normalize(body).split(separator: " ").count >= 2 else { return false }
        let tokens = source.split(whereSeparator: \.isWhitespace).map(String.init)
        var count = 1
        while count <= 2 && count < tokens.count {
            defer { count += 1 }
            let extra = tokens[..<count].joined(separator: " ")
            guard extra.count <= prefixedRereadChars,
                  sameSentence(tokens[count...].joined(separator: " "), body) else { continue }
            if extra.contains(where: \.isLetter), let end = extra.last, !prefixedRereadEnds.contains(end),
               !isLowercaseCrumb(extra, before: tokens[count]), !isLetterCrumb(extra, body: body) { continue }
            if let before, let after = SpeakerPrefix.split(source), !similarNames(after.name, before.name) {
                return false
            }
            return true
        }
        // İki noktası okunmamış konuşan adı ("Andre, Hey easy, tiger." / "Hey easy, tiger. Easy, tiger."; GitHub #1735
        // beta.124, GTA 6): tek, büyük harfli, sık sözcük olmayan ad parçası ve ardından büyük harfle süren aynı cümle.
        if tokens.count > 2, isBareName(tokens[0]),
           tokens[1].drop(while: { "\"'“‘".contains($0) }).first?.isUppercase == true,
           sameSentence(tokens[1...].joined(separator: " "), body),
           before.map({ similarNames(tokens[0], $0.name) }) ?? true {
            return true
        }
        // Konuşan adıyla okunan tek satır, az önce adsız çevrilen iki satırlık altyazının bir satırı (Hogwarts Legacy,
        // #1443 beta.114: "Yes. A powerful magic … that seems / to have been lost to time." ardından "Professor Fig: Yes. A
        // powerful-magic … that seems"): ad sonradan okunmuş, satırın biri kaçmış; yeni replik değildir.
        return isNamedRow(source, of: before, body: body)
    }

    /// `source`, az önce çevrilen `previous` satırının kısalmış okunuşu mu (GitHub #1735 g1212, Windows beta.126 GTA 6): (1) adlı
    /// satırın adı düşmüş cümlesi ya da cümlenin sözcük sınırından başlayan sonu ("Karim: Alright, Jason." ardından "Jason." ve
    /// "Alright, Jason."; "Omar: Man, I'm sorry." ardından "I'm sorry."); renkli ad ve satırın solu bir iki karede okunmuyor, her
    /// parça yeni satır sayılıp yeniden çevriliyor, TV'de replik üç kez değişiyordu. Okuma ad taşımamalı (başka konuşanın
    /// "Lucia: Jason." yanıtı yenidir), en az üç harf olmalı, olumsuzluk ya da sayı eklememeli; önceki satır ad taşımıyorsa kural
    /// uygulanmaz ("I swear to God, you kill me!" / "You kill me!" ayrı satırdır). (2) Cümle sonundaki "?" ya da "." tek
    /// "0"/"O"/"o" okunmuş aynı cümle ("These guys didn't think of that 0"). Süre ve yer şartını hat koyar (`shortenedRereadMs`).
    /// Windows (IsShortenedReread) ve Android (isShortenedReread) aynı.
    static func isShortenedReread(_ source: String, of previous: String) -> Bool {
        guard !source.contains("\n") else { return false }
        let trimmed = source.trimmingCharacters(in: .whitespaces)
        var before = previous
        while before.last?.isWhitespace == true { before.removeLast() }
        let chars = Array(trimmed)
        if chars.count > 2, "0Oo".contains(chars[chars.count - 1]), chars[chars.count - 2].isWhitespace,
           let end = before.last, "?.!".contains(end) {
            let stem = TextMatch.normalize(String(trimmed.dropLast()))
            if !stem.isEmpty && stem == TextMatch.normalize(before) { return true }
        }
        guard let named = SpeakerPrefix.split(previous) else { return false }
        // Adı düşen cümle kendisi dil notuyla başlıyorsa ("Giorgio: In Italian: Fine!…" ardından "In Italian: Fine!…"; #1735
        // g1446) okuma ad taşıyor sayılır; cümlenin aynısıysa yeni satır değildir.
        if SpeakerPrefix.split(named.body) != nil, TextMatch.normalize(trimmed) == TextMatch.normalize(named.body) { return true }
        guard SpeakerPrefix.split(source) == nil else { return false }
        let line = TextMatch.normalize(trimmed)
        let body = TextMatch.normalize(named.body)
        guard line.filter(\.isLetter).count >= 3, !body.isEmpty, !TextMatch.addsMeaning(source, to: named.body) else { return false }
        return line == body || body.hasSuffix(" " + line)
    }

    /// İki noktası okunmamış (virgül ya da ünlem okunan) konuşan adı olabilecek tek parça ("Andres", "Andre,", "Raul!"; #1735
    /// g1212 "Raul! Money bags coming through."): 3-14 harf, büyük harfle başlar, küçük
    /// harf taşır, yalnız harf, tire ve kesme; sık sözcük (`OcrNoise.commonWords`) ve ad olmayan başlık ("Okay", "Look",
    /// "Wait"; SpeakerPrefix) değil (`isPrefixedReread`). Windows (IsBareName) ve Android (isBareName) aynı.
    private static func isBareName(_ token: String) -> Bool {
        var core = token
        while core.hasSuffix(",") || core.hasSuffix("!") { core.removeLast() }
        return (3...prefixedRereadChars).contains(core.count) && core.first?.isUppercase == true
            && core.contains(where: \.isLowercase) && core.allSatisfy({ $0.isLetter || "-'’".contains($0) })
            && !OcrNoise.commonWords.contains(core.lowercased()) && SpeakerPrefix.nameOnly(core + ":") != nil
    }

    private static func isNamedRow(_ source: String, of before: SpeakerPrefix.Split?, body: String) -> Bool {
        guard !source.contains("\n"), let after = SpeakerPrefix.split(source),
              TextMatch.normalize(after.body).split(separator: " ").count >= 3 else { return false }
        let rows = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard rows.count >= 2, let row = rows.firstIndex(where: { sameSentence(after.body, $0) }) else { return false }
        // Adsız alt satır başka konuşanın sözü olabilir ("Stranger: Yo, this a no loitering… / They go for our shit…" ardından
        // "Cat-plSan: They go for our shit…"; #1735 g0049): uzun satırsa (en az `unnamedRowWords` sözcük) adı ilk konuşanınkine
        // benzemese de aynı satırdır; kısa yanıt ("Lucia: I don't know.") yeni satır olabilir.
        guard let before else { return true }
        if row > 0, SpeakerPrefix.split(rows[row]) == nil,
           TextMatch.normalize(after.body).split(separator: " ").count >= unnamedRowWords { return true }
        return similarNames(after.name, before.name)
    }

    /// İki konuşan adı (biri bozuk okunmuş) aynı ad mı: yazı tanımanın karıştırdığı harfler ("I"/"|"/"1" → "l", "j" → "i")
    /// eşlenip harfler %60 benzer ("I-ucja" / "Lucia", "I-ua'a" / "Lucia"; #1735 g0049). Windows (SimilarNames) ve Android aynı.
    static func similarNames(_ a: String, _ b: String) -> Bool {
        TextMatch.isSimilar(foldedName(a), foldedName(b), threshold: 0.6)
    }

    private static func foldedName(_ name: String) -> String {
        String(name.compactMap { c -> Character? in
            if c == "I" || c == "|" || c == "1" { return "l" }
            guard c.isLetter else { return nil }
            let lower = Character(c.lowercased())
            return lower == "j" ? "i" : lower
        })
    }

    /// Cümlenin önüne okunmuş bir iki harflik kırıntı ("El Oh shit! You! Help! Please!"; #1735 g0049): yalnız harf, sık
    /// sözcük değil; cümle en az üç sözcük. Windows (IsLetterCrumb) ve Android aynı.
    private static func isLetterCrumb(_ extra: String, body: String) -> Bool {
        (1...2).contains(extra.count) && extra.allSatisfy(\.isLetter) && !OcrNoise.commonWords.contains(extra.lowercased())
            && !spokenShortWords.contains(extra.lowercased()) && TextMatch.normalize(body).split(separator: " ").count >= 3
    }

    /// Adsız alt satırın başka adla yeniden okunuşu sayılması için en az sözcük (`isNamedRow`).
    private static let unnamedRowWords = 6

    /// Kırıntı sayılmayan kısa sözcük ve ünlemler (`isLetterCrumb`).
    private static let spokenShortWords: Set<String> = ["hi", "ah", "uh", "eh", "ha", "hm", "mm", "my", "we", "he", "i"]

    /// Büyük harfle başlayan cümlenin önüne okunmuş küçük harfli çöp ("g icy You'll see…", "a I-ft Well, your pal…"; #1735 g1446):
    /// küçük harf ya da rakamla başlar, noktalama taşımaz. "Okay. Let's go." gibi başına gerçek cümle eklenen satır yenidir.
    private static func isLowercaseCrumb(_ extra: String, before next: String) -> Bool {
        guard let first = extra.first, (first.isLetter && first.isLowercase) || first.isNumber,
              !extra.contains(where: { ".,!?;…".contains($0) }) else { return false }
        return next.drop(while: { "\"'“‘".contains($0) }).first?.isUppercase == true
    }

    /// Başa eklenen parçanın en çok uzunluğu (`isPrefixedReread`).
    private static let prefixedRereadChars = 14
    /// Başa eklenen parçanın bitebileceği imler: ad ayracı ya da işaret çöpü (`isPrefixedReread`).
    private static let prefixedRereadEnds: Set<Character> = [":", "：", "-", "–", "—", "\"", "“", "”", "•", "_", "|", "/", ")"]

    // Paket eşleşmesi tek başına eksik parçayı yeni replik yapmaz. Tam kısa cümleler korunur.
    private func isPackedFragment(_ source: String, of previous: String) -> Bool {
        if Rereads.looksComplete(source) { return false }
        let fragment = TextMatch.normalize(source), full = TextMatch.normalize(previous)
        return !fragment.isEmpty && fragment.count < full.count && (" " + full + " ").contains(" " + fragment + " ")
    }

    /// Bozuksa `packWait`, temiz ama yarım olabilecekse `cleanWait`, temiz ve tam cümleyse 0.
    private func waitFor(_ source: String) -> Int {
        guard holdReadings else { return 0 }
        if Rereads.looksMisread(source) { return max(0, packWait) }
        return Rereads.looksComplete(source) ? 0 : max(0, cleanWait)
    }

    /// Okuma, son istenen ya da ekranda duran uzun satırın yalnız yazı tanıma farkıyla başka okunmuş hali mi
    /// (`TextMatch.isJitter`): öyleyse motora yeniden gitmez. Çevirisi bekleniyorsa o istek ekrandaki satır sayılır;
    /// gösterildiyse aynı çeviri yerine konur (temizlendiyse yeniden görünür). Uzun satırda bir harfi başka okunan her okuma
    /// ayrı çevrilip TV'de aynı cümlenin çevirileri art arda geliyordu (beta-104, Mafia: The Old Country). Windows
    /// (KeepsJittered) ve Android (keepsJittered) aynı.
    private func keepsJittered(_ source: String, box: TextBox?) -> Bool {
        let pending = requests.filter { $0.session == session && !$0.superseded && !$0.abandoned }
        if let newest = pending.last {
            guard TextMatch.isJitter(source, of: newest.source) else { return false }
            newest.leftAt = nil
            lineOnScreen = newest.number
            lastSent = (newest.source, Rereads.score(newest.source), now())
            log(newest, "yazı tanıma farkıyla yeniden okundu: \(SubtitleLog.excerpt(source)) çevirisi bekleniyor, motora gitmedi")
            return true
        }
        guard let last = lastPair, lastShown > 0, TextMatch.isJitter(source, of: last.source) else { return false }
        lineOnScreen = lastShown
        lastSent = (last.source, Rereads.score(last.source), now())
        log("#\(lastShown) yazı tanıma farkıyla yeniden okundu: \(SubtitleLog.excerpt(source)) ekrandaki çeviri kaldı, motora gitmedi")
        send(last.translation, source: last.source, durationMs: 15000, box: box ?? lastBox, replaces: true)
        return true
    }

    /// Pakette olmayan, yazı tanımanın bozduğu satır (`ReadPlausibility`) çeviri motoruna gitmez (GitHub #1293): Windows'un
    /// yazı tanıması güven değeri vermediği için düşük güven süzgeci orada çalışmıyor, bozuk okumalar Gemini'ye gidip TV'de
    /// anlamsız çeviriler beliriyordu. Önceki altyazı ekranda kalır; kararlayıcı satırı gönderilmemiş sayar, sonraki
    /// karelerde yeniden okunur (düzgün okunursa çevrilir). Günlüğe seyreltilmiş tek satır yazılır. Türkçe satır ve
    /// pakette bulunan satır dokunulmaz. Windows (RejectsImplausible) ve Android (rejectsImplausible) aynı.
    private func rejectsImplausible(_ source: String) -> Bool {
        if skipsTurkish && TurkishText.looksTurkish(source) { return false }
        guard source == lastImplausible || ReadPlausibility.reason(source) != nil else { return false }
        if source != lastImplausible, let packLookup,
           packLookup(source) != nil || SpeakerPrefix.split(source).flatMap({ packLookup($0.body) }) != nil { return false }
        lastImplausible = source
        if source == stabilizerSource { stabilizer.withdrawSent() }
        if let line = implausibleLog.line(source, reason: ReadPlausibility.reason(source) ?? "") { log(line) }
        return true
    }

    /// Bozuk okunan konuşan etiketi bilinen ada düzeltilir ya da atılır, iki noktasız ad etikete döner (`SpeakerLabels`,
    /// #1735, #1835). Windows
    /// (RepairingSpeakerLabels) ve Android (repairingSpeakerLabels) aynı.
    private func repairingSpeakerLabels(_ reading: Reading) -> Reading {
        Reading(lines: reading.lines.map { line in
            let (text, fix) = speakerLabels.repair(line.text)
            guard let fix else { return line }
            let note = fix.name == fix.label ? "konuşan adı: \"\(fix.label)\" iki noktasız okundu, konuşan etiketi sayıldı"
                : fix.name.map { "konuşan adı: \"\(fix.label):\" bilinen \"\($0):\" adının bozuk okunuşu, düzeltildi" }
                ?? "konuşan adı: \"\(fix.label):\" bozuk okunmuş, bilinen bir ada benzemiyor, atıldı (cümle kaldı)"
            if note != loggedLabelFix {
                loggedLabelFix = note
                log(note)
            }
            var repaired = line
            repaired.text = text
            return repaired
        })
    }

    private func enqueue(_ source: String, box: TextBox?, read: ReadInfo? = nil) {
        if keepsJittered(source, box: box) { return }
        if rejectsImplausible(source) { return }
        speakerLabels.learn(source)
        lastRequested += 1
        let request = Request(number: lastRequested, source: source, box: box, session: session, read: read ?? currentRead,
                              enqueuedAt: now())
        lineOnScreen = request.number
        if let shown = lastSent, shown.at > lastClearAt, now() - shown.at < LateReply.withinMs,
           let head = LateReply.headLines(source: source, shown: shown.source) {
            request.replyAt = head
            log(request, "alttaki satır başka konuşanın sözü (üstteki az önce tek başına gösterildi): ayrı çevrilir")
        }
        if request.replyAt == nil, let card = lastCard, now() - card.at < CardContinuation.withinMs,
           let lead = CardContinuation.leadIn(source: source, shown: card.text, shownLead: card.lead) {
            request.leadIn = lead
            log(request, "önceki kartın süren cümlesi: iki kart birlikte çevrilir")
        }
        lastCard = (source, request.leadIn, now())
        lastSent = (source, Rereads.score(source), now())
        recentSent.append((source, box, now()))
        if recentSent.count > Self.recentLines { recentSent.removeFirst(recentSent.count - Self.recentLines) }
        // Türkçe satır (harfleri bozulmuş da olsa) pakette aranmaz: paket anahtarları İngilizcedir; PS5'in Türkçe menü
        // satırı ("Yakin zamanda olu...") paketteki bozuk bir parçayla eşleşip "Yakın zamanda öldü." gösteriliyordu.
        if skipsTurkish, TurkishText.looksTurkish(source) {
            remember(request.number, source, nil)
            settled.settle(source, box: box, target: true, shown: false, loose: true, at: now())
            log(request, "\(SubtitleLog.excerpt(source)) → zaten Türkçe, çevrilmedi")
            return
        }
        // Yalnız ünlemden oluşan satır ("Hey!", "Oh.", "Lucia: Uh...") motora ve pakete gitmez: aslı gösterilir (#1576).
        if Interjection.isOnly(source) {
            showOriginal(request)
            return
        }
        if let packed = packMatch(request) {
            showPacked(request, packed)
            return
        }
        onPackMiss?(source)
        if packOnly {
            lineOnScreen = nil
            remember(request.number, source, nil)
            if lastPair != nil {
                clearScreen()
                lastPair = nil
            }
            log(request, "\(SubtitleLog.excerpt(source)) → pakette yok, atlandı")
            return
        }
        // Çeviri sürerken TV'deki örtü yeni İngilizce satırı da kaplasın.
        announceBox(box, source: source)
        guard let current = inFlight else {
            log(request, "\(SubtitleLog.excerpt(source)) → çeviriye")
            inFlight = request
            pump = Task { [weak self] in await self?.runPump() }
            return
        }
        log(request, "\(SubtitleLog.excerpt(source)) → sırada (çeviri sürüyor: #\(current.number))")
        // Aynı cümlenin eski okuması sırada bekliyorsa çıkar; sıra dolduysa en eski bekleyen atlanır.
        for old in waiting where replacesQueued(source, old.source) {
            log(old, "atıldı: yerine düzelmiş okuması geldi (#\(request.number))")
        }
        waiting.removeAll { replacesQueued(source, $0.source) }
        waiting.append(request)
        if waiting.count > Self.maxWaiting {
            for old in waiting.prefix(waiting.count - Self.maxWaiting) { log(old, "atıldı: sıra doldu") }
            waiting.removeFirst(waiting.count - Self.maxWaiting)
        }
        // Süren çeviri bu cümlenin yarım okumasınınsa (daktilo efekti) beklenmez: bırakılır, tamamı hemen çevrilir.
        if !current.superseded, !current.abandoned, current.session == session, TextMatch.isLooseGrowth(source, of: current.source) {
            log(current, "bırakıldı: uzamış okuması geldi (#\(request.number))")
            current.superseded = true
            work?.cancel()
        }
    }

    // Tam okuma geri gelirse aradaki kısalmış kayıtları birleştir; sıra ve okuma zamanı korunur.
    // Doğrulanmış boş bölgeyi aşma: kısa metin ayrı bir replik olabilir.
    private func restoreQueued(_ source: String) -> Bool {
        guard let full = waiting.last(where: { $0.source == source }),
              let left = full.leftAt, left > lastClearAt else { return false }
        let fragment: (Request) -> Bool = { $0.number > full.number && TextMatch.isLooseGrowth(source, of: $0.source) }
        guard waiting.contains(where: fragment) else { return false }
        for old in waiting where fragment(old) { log(old, "atıldı: tam okuması geri geldi (#\(full.number))") }
        waiting.removeAll(where: fragment)
        lineLeft()
        full.leftAt = nil
        lineOnScreen = full.number
        lastSent = (source, Rereads.score(source), now())
        return true
    }

    // Yerleşim benzerliği simetriktir; kısalan okuma daha tam kuyruk kaydını silemez.
    private func replacesQueued(_ source: String, _ previous: String) -> Bool {
        TextMatch.isRevision(source, of: previous) && !TextMatch.isLooseGrowth(previous, of: source)
    }

    /// Satır az önce gösterilenin uzamış ya da düzelmiş okuması mı (TV yerine koyar, üstüne yığmaz).
    private func revisesShown(_ source: String) -> Bool {
        guard let shown = lastPair?.source else { return false }
        return TextMatch.isRevision(source, of: shown) || Rereads.isMisreadVariant(source, shown)
    }

    /// İki kutu aynı yerde mi (dikeyde örtüşüyor); yeri bilinmeyen okuma aynı yerde sayılır.
    static func sameSpot(_ a: TextBox?, _ b: TextBox?) -> Bool {
        guard let a, let b else { return true }
        return a.top < b.bottom && b.top < a.bottom
    }

    /// Paket önce adlı satırla, bulunmazsa adsız cümleyle aranır (paket anahtarları çoğu zaman adsızdır).
    private func packMatch(_ request: Request) -> PackMatch? {
        guard let packLookup else { return nil }
        if let found = packLookup(request.source) { return found }
        guard let prefix = request.prefix, let found = packLookup(prefix.body) else { return nil }
        return PackMatch(text: found.text, spoken: SpeakerPrefix.voiced(found.spoken, prefix: prefix))
    }

    /// Gösterilecek çeviri: konuşan adı ayara göre başa eklenir ya da atılır.
    private func present(_ translation: String, _ request: Request) -> String {
        SpeakerPrefix.present(translation, source: request.source, show: showSpeakerNames)
    }

    /// Bu karede okunan satırlar ve ekrandaki yerleri (`keptBox`).
    private var frameLines: [(text: String, box: TextBox?)] = []

    /// Paket köşe yazısını, plakayı ya da tabelayı atladıysa (`PackMatch.skipped`) TV'ye giden kutu yalnız kalan satırları
    /// kaplar. GTA 6'da altyazının üstündeki plaka ve tabela ("HB65", "MAY LEONIDA IN TEL") aynı bloğa düşüyor, Türkçe
    /// doğru gelse de "Üstünü örtsün" örtüsü iki satır yukarı uzanıyordu (Android TV kaydı, 81-95 px yerine 51 px). Satırlar
    /// bu karede bulunamazsa (eski okuma, bekletilmiş satır) bütün bloğun kutusu kalır. Windows ve Android aynı.
    private func keptBox(_ request: Request, _ packed: PackMatch) -> TextBox? {
        guard !packed.skipped.isEmpty else { return request.box }
        let lines = request.source.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var kept: TextBox?
        for (index, line) in lines.enumerated() where !packed.skipped.contains(index) {
            guard let box = frameLines.first(where: { $0.text == line })?.box else { return request.box }
            kept = kept?.union(box) ?? box
        }
        return kept ?? request.box
    }

    /// Paketteki Türkçe hemen gösterilir; süren çevirinin sonucu (eski satır) artık gösterilmez.
    /// Satırların kaynağı (paket, önbellek, sözlük, aslı, motor) 30 sn'de bir tek satır (`TranslationSources`; CS-UPX35S).
    private let sources = TranslationSources()

    /// Paketlerin neden kullanılmadığı (`PackLogSummary.unusedReason`); kaynak özetinde paket 0 iken bir kez yazılır.
    public var packsUnusedReason: String? {
        get { sources.packsUnused }
        set { sources.packsUnused = newValue }
    }

    /// Gösterilen satırı kaynak özetine sayar; pencere dolduysa özet satırı günlüğe yazılır.
    private func countSource(_ origin: String, engine: String? = nil, source: String) {
        if let line = sources.record(origin: origin, engine: engine, source: source, at: now()) { log(line) }
    }

    private func showPacked(_ request: Request, _ packed: PackMatch) {
        for old in waiting { log(old, "atıldı: sonraki satır paketten geldi (#\(request.number))") }
        waiting.removeAll()
        packHits += 1
        let source = request.source
        let translated = present(packed.text, request)
        let shouldSend = stabilizer.shouldSend(source: source, translation: translated)
        remember(request.number, source, shouldSend ? translated : nil)
        let pack = packName?().map { "paket:" + $0 } ?? "paket"
        settled.settle(source, box: request.box, target: !shouldSend, shown: shouldSend, at: now())
        guard shouldSend else {
            log(request, "\(SubtitleLog.excerpt(source)) → \(pack), zaten hedef dilde, gösterilmedi")
            return
        }
        let metrics = measure(request, translation: nil, origin: .pack)
        log(request, "\(SubtitleLog.excerpt(source)) → \(pack)")
        countSource(TranslationSources.pack, source: source)
        lastShown = request.number
        let box = keptBox(request, packed)
        send(translated, source: source, durationMs: 15000, box: box, replaces: revisesShown(source))
        lastPair = (source, translated)
        lastBox = box
        lastOrigin = "paket"
        lastMetrics = metrics
        onMetrics?(metrics)
        onPair?(source, translated)
        onSpeech?(packed.spoken)
    }

    /// Yalnız ünlemden oluşan satır (`Interjection`): çeviri motoruna gitmeden, pakete bakılmadan aslı gösterilir (konuşan adı
    /// ayara göre); motor "Hey!"i her seferinde başka çeviriyordu (#1576). Seslendirilmez. Windows (ShowOriginal) ve Android
    /// (showOriginal) aynı.
    private func showOriginal(_ request: Request) {
        for old in waiting { log(old, "atıldı: sonraki satır ünlem, aslı gösterildi (#\(request.number))") }
        waiting.removeAll()
        let source = request.source
        let shown = present(SpeakerPrefix.split(source)?.body ?? source, request)
        remember(request.number, source, shown)
        settled.settle(source, box: request.box, target: false, shown: true, at: now())
        let metrics = measure(request, translation: nil, origin: .pack)
        log(request, "\(SubtitleLog.excerpt(source)) → ünlem, aslı gösterildi")
        countSource(TranslationSources.original, source: source)
        lastShown = request.number
        send(shown, source: source, durationMs: 15000, box: request.box, replaces: revisesShown(source))
        lastPair = (source, shown)
        lastBox = request.box
        lastOrigin = Self.originalOrigin
        lastMetrics = metrics
        onMetrics?(metrics)
        onPair?(source, shown)
    }

    /// `lastOrigin`: satır çevrilmeden aslıyla gösterildi (ünlem).
    public static let originalOrigin = "aslı"

    /// Az önce kalkıp geri gelen satır: çevirmene gitmeden eski çevirisi yeniden gösterilir.
    private func restore(_ source: String, box: TextBox?) {
        if restoreQueued(source) { return }
        if let pair = pairs.last(where: { $0.source == source }) {
            lineOnScreen = pair.number
            // Atılan satır ekranda durdukça her geri gelişi günlüğe yazılmaz (`SettledText`).
            guard let translation = pair.translation else {
                if !settled.isSettled(source) { log("#\(pair.number) geri geldi: \(SubtitleLog.excerpt(source))") }
                return
            }
            log("#\(pair.number) geri geldi: \(SubtitleLog.excerpt(source))")
            send(translation, source: source, durationMs: 15000, box: box, replaces: revisesShown(source))
            lastPair = (source, translation)
            lastBox = box
            return
        }
        // Çevirisi henüz gelmediyse istek sürüyordur; satır yeniden ekranda sayılır.
        for request in requests where request.source == source && request.session == session && !request.superseded && !request.abandoned {
            request.leftAt = nil
            lineOnScreen = request.number
            return
        }
        // Çevirisi hiç yoksa (atlanmış ya da başarısız olmuş) normal yoldan çevrilir; altyazı adayı olmayan satır
        // (Türkçe, Türkçe bloğun parçası, çöp ya da ekranda duran atılmış satır) yine atılır.
        if quietDrop(source, box: box) { return }
        enqueue(source, box: box)
    }

    /// Süren çeviriyi, bitince de sıradakini çevirir; sıra boşalınca durur.
    private func runPump() async {
        while let request = inFlight {
            await translate(request)
            // Ekrandan çoktan kalkmış satır çevrilmez; çevirisi zaten gösterilmeyecekti.
            let time = now()
            for old in waiting {
                if old.session != session {
                    log(old, "atıldı: oturum bitti")
                } else if let left = old.leftAt, isLate(old, at: time) {
                    log(old, "atıldı: çevrilmeden ekrandan kalktı (\(time - left) ms önce)")
                }
            }
            waiting.removeAll { $0.session != session || isLate($0, at: time) }
            inFlight = waiting.isEmpty ? nil : waiting.removeFirst()
        }
    }

    /// Süren bütün çevirilerin bitmesini bekler.
    public func waitForTranslations() async {
        while inFlight != nil, let pump { await pump.value }
    }

    /// Satır ekrandan kalktıktan sonra gelen çevirinin TV'de kalacağı süre (TV uygulamasıyla aynı kural).
    public static func readingTime(for text: String) -> Int {
        min(8000, 2000 + text.count * 60)
    }

    private func translate(_ request: Request) async {
        var source = request.source
        let started = now()
        request.startedAt = started
        let probe = TranslationProbe()
        do {
            let translator = self.translator
            let body = request.prefix?.body ?? source
            let input = request.leadIn.map { "\($0) \(CardContinuation.flat(body))" } ?? body
            // Ayrılan ad çevirmene gitmez; cümle içinde geçtiğinde korunsun diye ayrıca bildirilir (#287).
            if let name = request.prefix?.name { translator.noteSpeaker(name) }
            let replyAt = request.replyAt
            let work = Task {
                try await TranslationProbe.$current.withValue(probe) {
                    try await LateReply.translate(input, head: replyAt) { try await translator.translate($0) }
                }
            }
            self.work = work
            defer { self.work = nil }
            let sentence = try await work.value
            // Çeviri sürerken konuşan adı okunduysa (`nameRead`) çeviri adlı okumayla gösterilir.
            source = request.source
            let translated = present(sentence, request)
            let finished = now()
            let result = "\(probe.outcome()) \(finished - started) ms"
            guard request.session == session, !request.abandoned else {
                log(request, "\(result), atıldı: \(request.abandoned ? "istek bırakıldı" : "oturum bitti")")
                return
            }
            lastError = nil
            onTranslationResult?(nil)
            let shouldSend = stabilizer.shouldSend(source: input, translation: sentence)
            remember(request.number, source, shouldSend ? translated : nil)
            if !shouldSend { settled.settle(source, box: request.box, target: true, shown: false, at: now()) }
            guard request.number > lastShown, shouldSend, !request.superseded else {
                let reason = !shouldSend ? "zaten hedef dilde"
                    : request.superseded ? "uzamış okuması geldi" : "daha yeni satır gösterildi (#\(lastShown))"
                log(request, "\(result), atıldı: \(reason)")
                return
            }
            let onScreen = request.number == lineOnScreen
            // Ekranda daha eski bir satır geri gelip eski çevirisiyle gösterildi: bu geç sonuç onun üstüne yazmaz. Kayıt
            // (GTA 6): tam satır (#329) geri gelmişken yarım okumasının (#330) çevirisi gelip yerine geçiyordu.
            if !onScreen, let current = lineOnScreen, current < request.number {
                log(request, "\(result), atıldı: önceki satır (#\(current)) geri geldi, ekranda")
                return
            }
            // Satır ekrandan çoktan kalktıysa çevirisi sonraki sahnenin üstüne düşmesin.
            if !onScreen, let left = request.leftAt, isLate(request, at: now()) {
                log(request, "\(result), geç: satır \(now() - left) ms önce kalktı, gösterilmedi")
                return
            }
            let metrics = measure(request, translation: (started, finished), origin: .engine)
            log(request, "\(result), gösterildi\(onScreen ? "" : " (satır kalkmıştı)")")
            let origin = probe.origin()
            countSource(origin.origin, engine: origin.engine, source: source)
            settled.settle(source, box: request.box, target: false, shown: true, at: now())
            lastShown = request.number
            // Satır hâlâ ekrandaysa kalkınca silinir; kalktıysa okunacak kadar gösterilir.
            send(translated, source: source, durationMs: onScreen ? 15000 : Self.readingTime(for: translated), box: request.box,
                 replaces: revisesShown(source))
            lastPair = (source, translated)
            lastBox = request.box
            lastOrigin = "motor"
            lastMetrics = metrics
            onMetrics?(metrics)
            onPair?(source, translated)
            if let onSpeech { onSpeech(SpeakerPrefix.voiced(translator.spokenLines(for: input), prefix: request.prefix)) }
        } catch {
            // Yerine uzamış okuması gelen satırın bırakılan çevirisi hata sayılmaz.
            guard request.session == session, !request.superseded, !request.abandoned else { return }
            let retry = request.number == lineOnScreen ? ", satır ekrandayken yeniden denenecek" : ""
            log(request, "hata (\(now() - started) ms): \(error)\(retry)")
            // Dil paketi eksikse ya da geçici bir hata olduysa satır ekranda kaldıkça (saniyede en çok bir kez) yeniden denenir.
            lastError = error as? TranslatorError
            onTranslationResult?(lastError)
            if request.number == lineOnScreen {
                stabilizer.forgetSent()
                // Çevrilemeyen satırın yeniden okuması "az önce çevrilen" sayılıp atlanmasın; yeniden denensin.
                if lastSent?.source == request.source { lastSent = nil }
            }
        }
    }

    /// Satır şimdi TV'ye gidiyor: okunduğu kareden bu ana kadarki ölçümler.
    private func measure(_ request: Request, translation: (started: Int, finished: Int)?, origin: LineMetrics.Origin) -> LineMetrics {
        measureStages(request, translation: translation)
        return LineMetrics.measure(capturedAt: request.read.capturedAt, ocrMs: request.read.ocrMs, translation: translation, sentAt: now(),
                            confidence: request.read.confidence, origin: origin)
    }

    private func remember(_ number: Int, _ source: String, _ translation: String?) {
        pairs.removeAll { $0.source == source }
        pairs.append((number, source, translation))
        if pairs.count > Self.rememberedPairs { pairs.removeFirst() }
    }

    /// Okumanın hemen başlaması için modelleri önceden yükler; ilk okuma yoksa saniyelerce sürer.
    public func warmUp() {
        let reader = self.reader
        let readQueue = self.readQueue
        Task.detached(priority: .utility) {
            let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            if let image = context?.makeImage() {
                _ = try? await readQueue.run(priority: .background, detail: "ısınma (ilk okuma, model yükleniyor)") { try reader.read(image) }
            }
        }
        guard !packOnly else { return }
        let translator = self.translator
        Task { await translator.warmUp() }
    }

    /// Sahne yazısı sayılıp atılan blok günlüğe nedeniyle bir kez yazılır (GitHub #822: atılan altyazı günlükte görünsün).
    /// Her eleme nedeniyle sayılır (`RejectTally`): satır sonunda o nedenin sayısı, dakikada bir neden başına özet.
    private func logSceneText(_ text: String, _ reason: String) {
        let key = text + "|" + reason
        let fresh = !loggedSceneText.contains(key)
        if fresh {
            loggedSceneText.append(key)
            if loggedSceneText.count > 20 { loggedSceneText.removeFirst() }
        }
        let line = fresh ? "sahne yazısı: \(SubtitleLog.excerpt(text)) altyazı sayılmadı (\(reason))" : nil
        for entry in rejects.note(reason, line: line, now: now()) { log(entry) }
    }

    /// Kendi satırı ayrıca yazılan eleme (telefon, sabit blok) yalnız sayılır (`RejectTally`).
    private func countReject(_ reason: String) {
        for entry in rejects.note(reason, line: nil, now: now()) { log(entry) }
    }

    /// Uzun süredir değişmeyen ortalı blok (haber bandı) yeni beliren bloğun yanında altyazı sayılmadı (GitHub #933).
    /// Bulunan bildirim kartları günlüğe (yazısı değişince bir kez): yazısı, karedeki yeri ve altyazı sayılmadığı.
    private func logCards(_ cards: [(block: Reading, card: TextBox)]) {
        let line = cards.map { entry in
            "\(SubtitleLog.excerpt(entry.block.lines.map(\.text).joined(separator: " / "))) sağda açık kart ("
                + String(format: "x %.2f-%.2f, y %.2f-%.2f", entry.card.left, entry.card.right, entry.card.top, entry.card.bottom) + ")"
        }.joined(separator: "; ")
        guard line != loggedCard else { return }
        loggedCard = line
        if !line.isEmpty { log("bildirim kartı: \(line), altyazı sayılmadı; kart kendi yerinde çevrilecek") }
    }

    private func logStale(_ texts: [String]) {
        if !texts.isEmpty { countReject("sabit blok (\(Reading.staleMs / 1000) sn değişmeyen)") }
        let key = texts.joined(separator: "\n")
        guard key != loggedStale else { return }
        loggedStale = key
        guard !texts.isEmpty else { return }
        log("sabit blok atlandı: \(SubtitleLog.excerpt(key)) \(Reading.staleMs / 1000) sn'dir değişmiyor, yanında yeni ortalı blok var")
    }

    /// Alanda okunup altyazı bloğu seçilmeyen satırlar (menü, HUD etiketi, seçilmeyen alt/üst blok) günlüğe yazılır;
    /// sahne yazısı ve kenar bildirimi kendi satırıyla yazıldığı için burada yoktur. Eskiden sessizce atılıyordu: iPhone
    /// 1.0.6'da (2026-11-22) altyazı hiç çevrilmeyince günlükte nedeni görünmüyordu. Aynı küme art arda yazılmaz.
    private func logLeftOut(_ rows: Reading, chosen: Reading, logged: [String]) {
        let kept = Set(chosen.lines.map(\.text)), skip = Set(logged)
        let left = rows.lines.map(\.text).filter { !kept.contains($0) && !skip.contains($0) }
        let key = left.joined(separator: "\n")
        guard key != loggedLeftOut else { return }
        loggedLeftOut = key
        guard !left.isEmpty else { return }
        let picked = chosen.lines.isEmpty ? "altyazı bloğu yok" : "seçilen: \(SubtitleLog.excerpt(chosen.text))"
        log("altyazı sayılmadı: \(SubtitleLog.excerpt(left.joined(separator: "\n"))) (\(picked))")
    }

    /// Ekranda menü var (otomatik ekran yazısı menü durumunda): bu karenin altyazısı gönderilmez, bekletilir
    /// (`MenuHeldSender`). Sessizlik özetinde sayılır. Eskiden bu
    /// atlama günlüğe hiç yazılmıyordu: Mac'te (beta.80, PS5, GTA 6) ekranda diyalog varken altyazı günlüğüne dakikalarca
    /// hiçbir satır düşmüyor, okunmadığı mı, boş mu okunduğu mu anlaşılmıyordu.
    public func skipForMenu() {
        // Geçiş günlüğe uygulamada yazılır (`ScreenTextDetector.menuLog`); burada yalnız sessizlik özetine sayılır.
        quiet.menu += 1
        reportQuiet()
    }

    /// Altyazı alanında `QuietReads.reportAfterMs`'dir yazı çıkmadıysa nedeni günlüğe yazılır, sayaç yeniden başlar.
    private func reportQuiet() {
        let time = now()
        guard time - quiet.since >= QuietReads.reportAfterMs else { return }
        log(quiet.summary(at: time))
        quiet = QuietReads(since: time)
    }

    /// Aramanın sonucundan sonra süzgecin kullanacağı telefon: bulunduysa o; açık telefon bulunamadıysa
    /// `GamePhoneTracker.missGrace` arama boyunca son yeri kalır, sonra nil.
    /// Aramadan sonra doğrulanmamış telefon adayı ve ilk görüldüğü an: aday yoksa nil; önceki adayın yakınındaysa ilk
    /// görüldüğü an korunur (bekletme süresi uzamaz), değilse şimdi başlar (Windows ve Android ile aynı).
    static func candidate(_ weak: ScreenPhoneCard.Handset?, previous: ScreenPhoneCard.Handset?, since: Int,
                          now: Int) -> (ScreenPhoneCard.Handset?, Int) {
        guard let weak else { return (nil, 0) }
        func region(_ box: TextBox) -> CropRegion { CropRegion(top: box.top, bottom: box.bottom, left: box.left, right: box.right) }
        let same = previous.map { region(weak.bounds).isClose(to: region($0.bounds), tolerance: 0.035) } ?? false
        return (weak, same && now >= since ? since : now)
    }

    /// Satır yeri vermeyen yedekte (#1704) altyazı alanında kapatılacak telefon kutusu, alana oranla (0–1); telefon alana
    /// değmiyorsa nil. Telefonun gövdesi (`Handset.bounds`) yanlardan `phoneMaskPad` kadar genişletilir; alttan kesik
    /// telefonun ekranı alanın altına dek sürer.
    nonisolated static func phoneMask(_ phone: ScreenPhoneCard.Handset, in area: TextBox) -> TextBox? {
        let width = area.right - area.left, height = area.bottom - area.top
        guard width > 0, height > 0 else { return nil }
        let body = phone.bounds
        let box = TextBox(left: max(0, (body.left - phoneMaskPad - area.left) / width),
                          top: max(0, (body.top - phoneMaskPad - area.top) / height),
                          right: min(1, (body.right + phoneMaskPad - area.left) / width),
                          bottom: min(1, (body.bottom + phoneMaskPad - area.top) / height))
        return box.right > box.left && box.bottom > box.top ? box : nil
    }

    /// Telefon kutusunun kapatılırken genişletildiği pay (karenin eni/boyuna oranla).
    nonisolated static let phoneMaskPad = 0.01

    /// Doğrulanmamış adayın satırları hâlâ bekletilir mi (`candidateHoldMs`).
    static func holdsCandidate(_ candidate: ScreenPhoneCard.Handset?, since: Int, now: Int) -> Bool {
        candidate != nil && now >= since && now - since < candidateHoldMs
    }

    /// `glowing`: açık telefon son yerinde ekran ışığıyla tutuluyor (`PhoneGlowKeeper`, #1443): telefon bırakılmaz, ıskalar
    /// `missGrace`'te durur; ışık tutmayınca (süre doldu, telefon indirildi) ilk ıskada kalkar (izleyiciyle aynı süre).
    static func heldPhone(_ found: ScreenPhoneCard.Handset?, shown: ScreenPhoneCard.Handset?, misses: inout Int,
                          glowing: Bool = false) -> ScreenPhoneCard.Handset? {
        if let found {
            misses = 0
            return found
        }
        if let shown, glowing {
            misses = min(misses + 1, GamePhoneTracker.missGrace)
            return shown
        }
        guard let shown, misses < GamePhoneTracker.missGrace else {
            misses = 0
            return nil
        }
        misses += 1
        return shown
    }

    /// Okuma durunca TV'deki son altyazıyı kaldırır.
    /// Hafızalarının eleman sayıları (bellek dökümü, CS-ESXRNP; Android aynı adlar).
    public var memoryCounts: [MemoryBreakdown.Count] {
        [MemoryBreakdown.Count("sahne yazısı", sceneMemory.count), MemoryBreakdown.Count("çeviri kuyruğu", waiting.count),
         MemoryBreakdown.Count("satır çifti", pairs.count)]
    }

    public func reset() {
        log("hat sıfırlandı (paketten \(packHits) satır)")
        sessionStart = now()
        quiet = QuietReads(since: sessionStart)
        sawFrame = false
        sawText = false
        lastNote = nil
        stabilizerSource = ""
        lastImplausible = ""
        phone = nil
        phoneLookedAt = nil
        phoneMisses = 0
        phoneGlow.reset()
        phoneCandidate = nil
        phoneCandidateSince = 0
        loggedLeftOut = ""
        loggedStale = ""
        loggedPhone = nil
        loggedPhoneMask = false
        silence = SilenceWatch()
        session += 1
        lineOnScreen = nil
        held = nil
        lastSent = nil
        lastCard = nil
        recentSent.removeAll()
        lastClearAt = Int.min
        waiting.removeAll()
        // Apple'ın çevirisi görev iptaline uyar; süren çeviri beklenmeden bırakılır.
        work?.cancel()
        pairs.removeAll()
        lastOcrReading = .empty
        lastReadMs = nil
        stabilizerSince = Int.min
        lastCapturedAt = nil
        scheduler.reset()
        stickyRows.reset()
        sceneMotion.reset()
        sceneMemory.reset()
        subtitleBand.reset()
        darkInkStyle.reset()
        loggedSceneText.removeAll()
        rejects.reset()
        settled.reset()
        mission.reset()
        missionClaimLogged = false
        if sentClearance != nil {
            sentClearance = nil
            server.sendObjective(nil)
        }
        announcedBox = nil
        notices.reset()
        loggedCard = ""
        echo?.reset()
        loggedOwn = nil
        if stabilizer.reset() == .clear { clearScreen() }
        own.reset()
    }
}

/// Altyazı alanında yazı çıkmayan pencerenin sayaçları (tanı): kaç kare geldi, kaçı okundu, okumalar boş mu döndü,
/// satırlar hangi süzgeçte kaldı, okuma hata mı verdi, menü yüzünden mi okunmadı.
struct QuietReads: Equatable {
    /// Bu kadar süre altyazı alanından yazı çıkmazsa günlüğe özet yazılır (sessizlik boyunca bu aralıkla bir satır).
    static let reportAfterMs = 60_000

    var since: Int
    var frames = 0
    var menu = 0
    var reads = 0
    /// Yazı tanıma alanda hiç satır bulmadı.
    var empty = 0
    /// Satırlar kendi altyazısı ya da telefon yazısı sayıldı, ya da kumanda ipucu/gürültü/sabit satır olarak ayıklandı.
    var filtered = 0
    /// Satırlar kaldı ama altyazı bloğu seçilmedi (sahne yazısı, kenar bildirimi).
    var dropped = 0
    var failures = 0
    var lastError: String?

    func summary(at time: Int) -> String {
        var text = "altyazı alanında \((time - since) / 1000) sn'dir yazı yok: \(frames) kare, \(menu) kare menü yüzünden okunmadı, "
            + "\(reads) okuma (\(empty) boş, \(filtered) ayıklandı, \(dropped) altyazı sayılmadı, "
            + "\(failures) hata)"
        if let lastError { text += "; son hata: \(lastError)" }
        return text
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
