// SPDX-License-Identifier: AGPL-3.0-only

namespace CouchSubs.Core;

/// <summary>Ek alanların çevirisini TV'ye ileten taraf (gerçekte <see cref="SubtitleServer"/>).</summary>
public interface IRegionSender
{
    /// <summary><paramref name="text"/> boşsa alanın kutusu kalkar.</summary>
    void SendRegion(string id, string text, TextBox? box, double? lineHeight = null);

    /// <summary>Çevirinin içinde kumanda simgeleri varsa (<see cref="ButtonIcons"/>); simgeyi bilmeyen gönderici düz metni yollar.</summary>
    void SendRegion(string id, string text, TextBox? box, double? lineHeight, IReadOnlyList<IconPlacement>? icons) =>
        SendRegion(id, text, box, lineHeight);

    /// <summary>
    /// Alanda birbirinden ayrı duran yazı grupları varsa (görev başlığı ve ayrı sütundaki hedef) <paramref name="blocks"/>
    /// her grubun çevirisini kendi yeriyle taşır; TV her birini kendi İngilizce yazısının üstüne koyar. Blokları bilmeyen
    /// gönderici birleşik metni yollar.
    /// </summary>
    void SendRegion(string id, string text, TextBox? box, double? lineHeight, IReadOnlyList<IconPlacement>? icons,
                    IReadOnlyList<ScreenTranslation.Item>? blocks) =>
        SendRegion(id, text, box, lineHeight, icons);
    void ClearRegions();

    /// <summary>
    /// Okuma turu sürüyor (her tur başında ve her alandan sonra): gösterilen alanlar yalnız tur dönerken TV'de yenilenir
    /// (<see cref="SubtitleServer.RegionAliveMs"/>). Turu bilmeyen gönderici yok sayar.
    /// </summary>
    void RegionsAlive() { }
}

/// <summary>Sürekli okunan ek alan (görev yazısı, telefon mesajı, bildirim).</summary>
/// <param name="Id">TV'deki kutunun kimliği.</param>
/// <param name="Name">Günlükte görünen ad.</param>
public sealed record WatchedArea(string Id, string Name, CropRegion Region)
{
    /// <summary>Geçici panel ekran yazısı olarak okunur; kapanınca bekleyen çevirisi geçersiz olur.</summary>
    public CancellationToken? PanelLifetime { get; init; }
    /// <summary>
    /// Ekran yazısı olarak kendiliğinden bulunmuş alan (<see cref="ScreenTextDetector"/>): gürültü yazısı (sayaç, etiket)
    /// çevrilmez, yazısız ya da gürültülü okuma <see cref="RegionWatcher.Rejected"/> ile bildirilir; okuma aralığı en çok 500 ms.
    /// </summary>
    public bool Auto { get; init; }
    /// <summary>Otomatik alan ekrandaki bir menüde (<see cref="ScreenTextDetector.InMenu"/>): kısa etiketler de çevrilir.</summary>
    public bool Menu { get; init; }
    /// <summary>
    /// Menü alanı harita düzeninde (<see cref="ScreenTextDetector.InMapLayout"/>, #1365): haritanın üstüne ikiz kutu çizilmez.
    /// </summary>
    public bool Map { get; init; }
    /// <summary>
    /// Oyuna göre hazır alan (<see cref="GameAreaPresets"/>): yazı ancak düz panel zemininde duruyorsa okunur
    /// (<see cref="UiPanel.HasText"/>). Oyun yanlış seçiliyse ya da bölgede yalnız oyun dünyası varsa hiçbir şey çevrilmez.
    /// </summary>
    public bool RequiresPanel { get; init; }
    internal GamePhoneGeometry.Pose? PhonePose { get; init; }
    /// <summary>
    /// Kapanan telefonun paneli kısa süre tutuluyor (<see cref="RegionWatcher.PhoneCloseHoldMs"/>): okunmaz, telefon sayılmaz,
    /// gönderilmiş kutusu ekranda kalır. Telefon aynı yerde yeniden açılınca aynı panel sürer, kutu yeniden gönderilmez.
    /// </summary>
    public bool Parked { get; init; }
}

/// <summary>
/// Ek alanları ana altyazıdan ayrı ve seyrek okur, çevirip TV'ye kendi yerleriyle gönderir (Mac: RegionWatcher.swift ile
/// aynı kurallar).
/// <list type="bullet">
/// <item>Ana okuma hattını beklemez, onu bekletmez: <see cref="Offer"/> hemen döner, tur arka planda sürer.</item>
/// <item>Sabit alanlar varsayılan olarak saniyede bir, algılanmış telefon ise en sık 450 ms'de bir okunur.</item>
/// <item>Bölge izi değişmeyen alan yeniden okunmaz.</item>
/// <item>Sabit alanlar kararlılık bekler. Telefonda ilk okunabilir balonla çeviri başlar ve bekleyen yanıtın sayfası doğrulanır.</item>
/// <item>Yazı değişmedikçe yeniden çevrilmez; boşalan alanın kutusu kalkar.</item>
/// <item>Paket ve çeviri motoru altyazıyla aynıdır; ama ek alan satırları ortak havuza önerilmez.</item>
/// </list>
/// </summary>
public sealed partial class RegionWatcher
{
    /// <summary>Hareketli ek alanlar en fazla saniyede bir normal OCR turuna girer.</summary>
    public const int DefaultIntervalMs = 1000;

    /// <summary>Otomatik bulunmuş alan varken okuma aralığı en çok bu kadardır (yazı belirdikten ~1 sn içinde Türkçesi).</summary>
    public const int AutoIntervalMs = 500;

    // Okunmuş bir aday aynı görüntüde kalıyorsa ikinci OCR turunu beklemeden gösterilebilir.
    private const int ConfirmationMs = 250;

    /// <summary>
    /// Ekrandakinden yalnız biraz farklı (ya da eksik) kararlı okuma en çok bu kadar tur bekletilir; o hâlde kalırsa
    /// gerçekten değişmiş sayılır ve gösterilir (görevin tek sözcüğü değişebilir: "Go to the barn" → "Go to the bank").
    /// </summary>
    internal const int HoldLimit = 4;

    /// <summary>
    /// Hazır alanda arayüz kutusu (<see cref="UiPanel.HasText"/>) art arda bu kadar tur bulunamazsa çeviri kalkar; tek
    /// karelik ıska çeviriyi silmez (#1202; Mac/iPhone ve Android aynı eşik).
    /// </summary>
    internal const int PanelMissTurns = 3;

    /// <summary>Çevirisi saklanan en çok yazı sayısı (oyun görev yazısını arada silip yeniden gösteriyor).</summary>
    private const int RenderedLimit = 64;

    private sealed class State
    {
        public byte[]? Signature;
        /// <summary>Günlüğe son yazılan, güveni düşük olduğu için çevrilmeyen satırlar (aynı satırlar her turda yeniden yazılmaz).</summary>
        public IReadOnlyList<string> UnsureLogged = [];
        public CropRegion? ReadRegion;
        public GamePhonePage? ReadPhonePage;
        public GamePhoneReader? PhoneReader;
        /// <summary>Okunan telefon satırlarının özeti (<see cref="CouchSubs.Core.PhoneRowsLog"/>).</summary>
        public PhoneRowsLog? PhoneRowsLog;
        /// <summary>TV'ye giden düzenin özeti ve liste kartı bölünmeleri (<see cref="CouchSubs.Core.PhoneCardLog"/>, #1654).</summary>
        public PhoneCardLog? PhoneCardLog;
        public IReadOnlyList<ScreenTranslation.Item>? SentPhoneBlocks;
        /// <summary>Son gönderilen düzen, ayarı ve Yanda Panel'in dayandığı telefon yeri (<see cref="PhoneSteady.SteadyPose"/>).</summary>
        public IReadOnlyList<ScreenTranslation.Item>? SentPhoneShown;
        public PhonePanelOptions? SentPhoneOptions;
        public double PhoneScale;
        /// <summary>Boş okumanın art arda kaç turdur sürdüğü: <see cref="PhoneSteady.MissTurns"/> tur sürmeden ekran silinmez.</summary>
        public int PhoneEmpties;
        /// <summary>Telefonun okunduğu karenin eni / boyu (sohbet panelinin yeri için).</summary>
        public double PhoneAspect = 16.0 / 9;
        /// <summary>Telefonun son okunduğu kare: liste kartlarının avatarı, rozeti ve seçim çerçevesi bundan kesilir (<see cref="PhoneListLook"/>).</summary>
        public Frame? PhoneFrame;
        /// <summary>Telefonun bu açılışındaki izi (<see cref="PhonePrint"/>; PhoneMissing) ve ait olduğu açılış.</summary>
        public int[]? PhonePrint;
        /// <summary>Telefonun bu açılışındaki ekran ışığı (<see cref="CouchSubs.Core.PhoneGlow"/>; karanlık sahnede ışıklı ekran, yoksa null).</summary>
        public PhoneGlow.Glow? PhoneGlow;
        public CancellationToken? PhonePrintLifetime;
        public Frame? LastReadCrop;
        public TextBox[] Lines = [];
        public long LastFullCheck;
        public string? LastRead;
        /// <summary>Hazır alanda arayüz kutusunun art arda bulunamadığı tur sayısı (<see cref="PanelMissTurns"/>).</summary>
        public int PanelMisses;
        public Candidate? Candidate;
        public string Shown = "";
        /// <summary>Gösterilen yazının <see cref="Candidate.Text"/>'i.</summary>
        public string ShownText = "";
        /// <summary>Gösterilen yazıdaki tuş simgesi sayısı.</summary>
        public int ShownIcons;
        /// <summary>Son gösterilen (boş olmayan) yazı; alan boşalınca da hatırlanır (yarım okumayı tanımak için).</summary>
        public string Remembered = "";
        /// <summary>Bekletilen okuma ve kaç turdur bekletildiği (<see cref="HoldLimit"/>).</summary>
        public string? Held;
        /// <summary>Bekletilen okumanın yazısı (günlük için).</summary>
        public string? HeldText;
        public int Holds;
        public string? RenderedKey;
        public string? RenderedText;
        public IReadOnlyList<IconPlacement>? RenderedIcons;
        public TextBox? RenderedBox;
        public double? RenderedLineHeight;
        public IReadOnlyList<Block>? RenderedLayout;
        public IReadOnlyList<string>? RenderedPhoneParagraphs;
        /// <summary>Gösterilen telefon sayfasının bütün parçaları çevrildi (motor düşürmedi, kısmi değil; Mac'te shownPage).</summary>
        public bool RenderedPhoneComplete;
        public Candidate? DegradedPhoneRead;
        public int DegradedPhoneTurns;
        /// <summary>Gönderilen bloklar ve her birinin <see cref="Candidate.Blocks"/> içindeki sırası.</summary>
        public IReadOnlyList<(int Group, ScreenTranslation.Item Item)>? RenderedBlocks;
        /// <summary>
        /// Çevirisi gösterilirken art arda kaç turdur okuma değişip doğrulanamadı (<see cref="UnsteadyTurns"/>) ve ilkinin
        /// zamanı (<see cref="UnsteadyMs"/>).
        /// </summary>
        public int Unsteady;
        public long? UnsteadySince;
        /// <summary>Çevirinin gönderildiği turdaki alan izi: özgün yazının izi (<see cref="TraceGone"/>).</summary>
        public byte[]? ShownTrace;
        /// <summary>Bir önceki turun izi (<see cref="BigChangeShare"/> için; <see cref="Signature"/> yalnız okumada güncellenir).</summary>
        public byte[]? PassSignature;
        public int NextPhoneBlock;
        public (string Prefix, double X, double Y)[] PhoneOrderAnchors = [];
        /// <summary>Son taze telefon okumasının balonları (yazı, telefona oranlı üst kenar): kaydırmayı tanımak için.</summary>
        public (string Text, double Top)[]? PhoneLastBubbles;
        /// <summary>Son taze okumada telefon kaydırılıyordu (<see cref="PhoneSteady.Scrolled"/>): bekletme ve konum sabitleme yok.</summary>
        public bool PhoneScrolling;
        /// <summary>
        /// Ekrandaki telefon sayfasının türü (<see cref="PhoneSteady.PageKind"/>; boşken null), metni ve öbür türü veren ardışık
        /// okuma sayısı (<see cref="PhoneSteady.TurnsToChange"/>). Mac ile aynı.
        /// </summary>
        public PhoneSteady.PageKind? PhoneShownList;
        public string PhoneShownKindText = "";
        public int PhoneKindVotes;
    }

    /// <summary>Alanda ayrı duran bir yazı grubu: <see cref="Candidate.Paragraphs"/> içinde <paramref name="Start"/>'tan
    /// başlayan <paramref name="Count"/> parça, karedeki yeri ve satır yüksekliği (kareye oranla).</summary>
    /// <param name="Look">Otomatik ekran yazısında özgün yazının görünüşü (<see cref="TextStyleSampler"/>); diğerlerinde null.</param>
    /// <param name="Phone">GTA 6 telefonunda grubun rolü ve düz ekrandaki yeri (<see cref="GamePhoneText.Roles"/>); sohbet paneli bununla dizilir.</param>
    internal sealed record Block(int Start, int Count, TextBox Box, double LineHeight, PhoneTextStyle? Style = null, TextLook? Look = null,
                                 ScreenPhoneCard.Placement? Phone = null)
    {
        /// <summary>Yerinde birebir çizim ölçüleri (<see cref="TextPainter"/>), karedeki yeriyle; otomatik ekran yazısında.</summary>
        public TextPaint? Paint { get; init; }
        /// <summary>Özgün yazının satır sayısı (<see cref="ScreenTranslation.Group.Rows"/>); TV çeviriyi bu satır aralığıyla dizer.</summary>
        public int Rows { get; init; } = 1;
        /// <summary>Görev/hedef satırının bloğu (<see cref="MissionLine.AreaId"/>): çevirisi altyazıdan ayrı görünüşte
        /// (<see cref="MissionLine.Style"/>, başında <see cref="MissionLine.Marker"/>).</summary>
        public bool Mission { get; init; }
    }

    /// <param name="Icons">Her parçadaki kumanda simgeleri (kareden kesilmiş), parçadaki sırasıyla.</param>
    /// <param name="Blocks">Alanda birden çok ayrı yazı grubu varsa grupları; tek grupta null (tek kutu).</param>
    internal sealed record Candidate(IReadOnlyList<string> Paragraphs, TextBox? Box, double? LineHeight, string Key,
                                     IReadOnlyList<IReadOnlyList<IconSlot>>? Icons = null, IReadOnlyList<Block>? Blocks = null)
    {
        /// <summary>Yazının sadeleştirilmiş hâli (simgeler dahil, yerleşim hariç); okumaları karşılaştırmak için.</summary>
        public string Text { get; init; } = "";
        public GamePhonePage? PhonePage { get; init; }
        /// <summary>Otomatik alanda haritanın görev kartı var (yardım köşesinde değil): türü "Görev ve hedef yazısı".</summary>
        public bool MissionCard { get; init; }
        /// <summary>Menüde güveni düşük okunduğu için çeviriye gönderilmeyen satırlar (<see cref="ScreenTextNoise.IsUnsure"/>; günlük için).</summary>
        public IReadOnlyList<string> Unsure { get; init; } = [];
        /// <summary>Harita kartının tanı satırı (<see cref="CouchSubs.Core.MissionCard.Trace"/>, #1717); kart ya da kart adayı yoksa null.</summary>
        public string? CardTrace { get; init; }
        /// <summary>Okunan satırların hangi süzgeçte atıldığı (<see cref="ReadTally"/>, #1774; "yazı okunmadı" ret satırı için).</summary>
        public ReadTally Tally { get; init; } = new();
    }

    /// <summary>
    /// Sadeleştirilmiş yazı; tuş simgeleri <see cref="ButtonIcons.Marker"/> olarak kalır. Simgesi sonradan bulunan okuma
    /// ("SET DESTINATION ✕") eskisinden ayrılsın.
    /// </summary>
    internal static string TextKey(IEnumerable<string> paragraphs) =>
        string.Join(' ', string.Join(' ', paragraphs).Split(ButtonIcons.Marker).Select(TextMatch.Normalize)
            .Aggregate(new List<string>(), (parts, part) =>
            {
                if (parts.Count > 0) parts.Add(ButtonIcons.Marker.ToString());
                parts.Add(part);
                return parts;
            }).Where(part => part.Length > 0));

    private readonly ITextReader reader;
    private readonly ITextTranslator translator;
    private readonly IRegionSender server;
    private readonly int intervalMs;
    private readonly Func<long> now;
    /// <summary>Düşürülen ya da bekletilen okumanın nedeni, sınırlı ve tekrarsız (<see cref="DropLog"/>).</summary>
    private readonly DropLog drops;
    /// <summary>"Yazı okunmadı" ret satırının seyreltmesi (<see cref="ReadTally"/>, #1774).</summary>
    private readonly ReadTally.Log readTallyLog = new();
    /// <summary>Bozuk okunduğu için çeviriye gönderilmeyen parçaların günlüğü, seyreltilmiş (<see cref="ReadPlausibility"/>; GitHub #1293).</summary>
    private readonly ReadPlausibility.Log implausibleLog;
    /// <summary>Telefonun sessiz yolları (<see cref="PhoneTrace"/>): ayrı sınır, öbür düşen satırları bastırmasın.</summary>
    private readonly DropLog phoneTrace;
    /// <summary>Telefonun açılışları arasında kalan çeviriler ve panelin yazı boyu (<see cref="PhoneMemory"/>); <see cref="Reset"/> unutturur.</summary>
    private readonly PhoneMemory phoneMemory = new();

    /// <summary>
    /// Hafızalarının eleman sayıları (bellek dökümü, CS-ESXRNP; iPhone/Mac/Android aynı adlar). Sayılar kilitsiz okunur
    /// (yalnız günlük; o an değişen sözlükte bir eksik/fazla önemsiz).
    /// </summary>
    public IReadOnlyList<(string Name, int Count)> MemoryCounts
    {
        get
        {
            int paints;
            lock (rowPaints) paints = rowPaints.Count;
            return [("ek alan durumu", states.Count), ("satır kipi", paints), ("kaldırma geçmişi", steadiness.Count),
                    ("telefon hafızası", phoneMemory.Known.Count)];
        }
    }
    private Dictionary<string, State> states = [];
    private long? lastPass;
    private long? lastPhonePass;
    private long? confirmAt;
    private readonly object captureGate = new();
    private (Frame Frame, IReadOnlyList<WatchedArea> Areas)? latest;
    private int busy;
    private int session;
    private int passes;
    private int reads;

    /// <summary>Oyun paketi: satırın hazır Türkçesi (ana altyazıyla aynı arama).</summary>
    public Func<string, PackMatch?>? PackLookup { get; set; }
    /// <summary>Hedef dil Türkçe: yüksek güvenle Türkçe olan parça çevrilmez, aslı sayılır (#289).</summary>
    public bool SkipsTurkish { get; set; } = true;
    /// <summary>İngilizceden Türkçeye çeviride tuş çubuğu komutları, simgeleriyle birlikte, sözlükten gelir.</summary>
    public bool TranslatesUiCommands { get; set; }
    /// <summary>
    /// "Menülerde Türkçeyi yanına yaz" (ScreenTextBeside, varsayılan kapalı). Kapalıyken menü, görev, kart, yardım ve tuş
    /// istemi Türkçesi özgün yazının kendi dikdörtgenine, o kutunun ölçülen zemininde örtülerek çizilir (InPlaceKind,
    /// CoveredInPlace); oyun dünyasındaki tabela ve sahne yazısı (#1300) eskisi gibi kalır. Değişince satırların saklı kipi
    /// unutulur. Mac/iPhone (RegionWatcher.writesBeside) ve Android aynı.
    /// </summary>
    public bool WritesBeside
    {
        get => writesBeside;
        set
        {
            if (writesBeside == value) return;
            writesBeside = value;
            lock (rowPaints) rowPaints.Clear();
            screenLock.Release("çizim ayarı değişti");
        }
    }
    private volatile bool writesBeside;

    /// <summary>
    /// Ekran kilidi (<see cref="ScreenLock"/>): otomatik ekran yazısının ve hazır alanların (#1391) kararlı ekranı kilitlenir;
    /// küçük değişiklikte kutu taşınmaz, eklenmez, kalkmaz. Altyazı, görev kutusu, kenar bildirimi ve telefon kilidin dışında.
    /// Mac/iPhone ve Android aynı.
    /// </summary>
    public bool LocksScreen
    {
        get => locksScreen;
        set
        {
            locksScreen = value;
            if (!value) screenLock.Release("kilit kapatıldı");
        }
    }
    private volatile bool locksScreen = true;
    private readonly ScreenLock screenLock = new();
    internal ScreenLock ScreenLock => screenLock;
    /// <summary>Alanların bu turda (ya da iz değişmediyse en son) okunan ekran yazısı blokları (<see cref="ScreenLock.Observe"/>).</summary>
    private readonly Dictionary<string, List<ScreenLock.Block>> observedBlocks = [];
    /// <summary>Alanın gürültü/sahne yazısı sayılıp çizilmeyen okuması; aynı okuma kilidin bloklarına girmez.</summary>
    private readonly Dictionary<string, string> rejectedKeys = [];
    /// <summary>
    /// Konsolun Türkçe arayüzü (#1576): kilidin altındaki alanların son okumasındaki konsol arayüzü satırı sayısı
    /// (<see cref="TurkishText.ConsoleLines"/>). Toplam <see cref="TurkishText.ConsoleScreenLines"/> ve üstüyse ekran konsolun
    /// Türkçe arayüzüdür (PS5'in Türkçe ana ekranı, oyun kartı, ayarlar): o ekranın hiçbir yazısı çevrilmez, çizilmez. Oyun
    /// kartlarının İngilizce logoları ("BLACK", "WUKONG", "share factory", "PLAYROOM") Türkçe satırların arasında okunup
    /// çevriliyor, ikiz kutuları ana ekranın öğelerini örtüyordu. İngilizce ana ekran eskisi gibi çevrilir. Mac/iPhone ve
    /// Android aynı.
    /// </summary>
    private readonly Dictionary<string, int> consoleLines = [];
    /// <summary>Konsolun arayüzündeyken çevrilmeyen alanlar; arayüz kalkınca yeniden okunur.</summary>
    private readonly HashSet<string> consoleHeld = [];
    private volatile bool consoleScreen;
    /// <summary>Ekran şu an konsolun Türkçe arayüzü (<see cref="consoleLines"/>).</summary>
    internal bool ConsoleScreen => consoleScreen;
    /// <summary>Denemeler: iz değişmese de her turda okunur (art arda okumaların oynatılması).</summary>
    internal bool RereadsEveryPass { get; set; }
    public bool EnglishPhoneMessages { get; set; }
    /// <summary>"GTA 6 Telefon Mesajları: Yanda Panel / Balonların Üstünde" ve panelin yazı boyu; her gönderide okunur (Mac ile aynı).</summary>
    public Func<PhonePanelOptions> PhonePanel { get; set; } = () => new PhonePanelOptions();
    /// <summary>Oynanan oyunun adı (bilinmiyorsa null); oyuna özgü yerleşim kuralları için.</summary>
    public Func<string?>? Game { get; set; }

    /// <summary>
    /// Menü satırları ayrı ayrı yerleştirilir (<see cref="ScreenTranslation.Groups"/>): yalnız GTA 6. Etkileşim
    /// menüsünde her satırın sağında kendi tuş simgesi var; başka oyunlarda yerleşim değişmez.
    /// </summary>
    internal static bool SplitsMenuRows(string? game) => GameName.Key(game) == "gta 6";
    public Action<string>? Log { get; set; }

    /// <summary>
    /// Aşama süreleri (<see cref="StageTiming"/>; okuma, çizim ölçümü, tur, telefon okuması); 30 sn'de bir <see cref="Log"/>'a
    /// tek satır. Uygulama kare işlerini (telefon izleme) de ekleyebilir. Mac/iPhone ve Android aynı.
    /// </summary>
    public StageTiming Timing { get; } = new();
    /// <summary><see cref="Timing"/> satırı (uygulama altyazı günlüğüne yazar; <see cref="Log"/>'dan ayrı, günlük satırlarını sayan denemeler karışmasın).</summary>
    public Action<string>? TimingLog { get; set; }
    public const string StageRead = "okuma";
    public const string StagePaint = "çizim";
    public const string StagePass = "tur";
    public const string StagePhone = "telefon okuması";
    public const string StageTrack = "telefon izleme";
    /// <summary>Altyazı hattının son satırları ve alanı (bkz. <see cref="CouchSubs.Core.SubtitleEcho"/>); uygulama altyazı hattınınkini verir.</summary>
    public SubtitleEcho? SubtitleEcho { get; set; }
    /// <summary>
    /// Bu tür ekran yazısı çevrilir mi (Ayarlar'daki türler, <see cref="ScreenTextKind"/>); verilmezse hepsi.
    /// </summary>
    public Func<ScreenTextKind, bool>? Allows { get; set; }
    /// <summary>Otomatik alan okundu ama yazı yok ya da gürültü (<see cref="ScreenTextNoise"/>): alanın kimliği.</summary>
    public Action<string>? Rejected { get; set; }
    /// <summary>
    /// Menü durumundaki otomatik alanın yazısı tuş ipucu ya da görev/HUD yazısı (<see cref="ScreenTextKinds.IsHud"/>): alanın
    /// kimliği. Dedektör bu alanı menü bileşeni saymaz (<see cref="ScreenTextDetector.MarkHud"/>, #1240).
    /// </summary>
    public Action<string>? Hud { get; set; }
    /// <summary>Her okumanın süresi (ms; ölçüm için).</summary>
    public Action<long>? ReadMeasured { get; set; }
    /// <summary>Alanda okunan yazı (boş değilse; süzülmeden): konsolun ana ekranı görülünce tanınan oyun bırakılır (<see cref="GameSense.NoteScreenText"/>, #1576).</summary>
    public Action<string>? TextRead { get; set; }
    public int Passes => Volatile.Read(ref passes);
    public int Reads => Volatile.Read(ref reads);
    public bool IsBusy => Volatile.Read(ref busy) == 1;

    public RegionWatcher(ITextReader reader, ITextTranslator translator, IRegionSender server, int intervalMs = DefaultIntervalMs,
                         Func<long>? clock = null)
    {
        this.reader = reader;
        this.translator = translator;
        this.server = server;
        this.intervalMs = intervalMs;
        now = clock ?? (() => Environment.TickCount64);
        drops = new DropLog(now);
        implausibleLog = new ReadPlausibility.Log(now);
        phoneTrace = new DropLog(now);
        screenLock.Log = line => Log?.Invoke(line);
    }

    /// <summary>Son <see cref="Offer"/>'da telefon paneli var mıydı (açılışında <see cref="ClearScreenText"/>).</summary>
    private bool phoneOffered;

    /// <summary>
    /// Açık telefonun kutusu (kareye oranla): bu alanda başka yolların okuduğu satırlar atılır (<see cref="PhoneShield"/>,
    /// #1443). Telefon kapalıyken null.
    /// </summary>
    private volatile CropRegion? phoneShield;
    /// <summary>Telefonun bu açılışında satırları bastırıldığı günlüğe yazılan alanlar.</summary>
    private readonly HashSet<string> shieldLogged = [];

    /// <summary>Tur aralığının çarpanı (<see cref="ReadPressure.Slowdown"/>); verilmezse 1.</summary>
    public Func<int>? Slowdown { get; set; }

    /// <summary>Her karede çağrılır; tur zamanı geldiyse ve önceki tur bittiyse turu arka planda başlatır, hemen döner.</summary>
    public void Offer(Frame frame, IReadOnlyList<WatchedArea> areas)
    {
        // Telefon paneli yeni açıldı: telefonun ekranına çizilmiş otomatik ekran yazısı kutuları beklemeden kalkar.
        var phoneOpen = areas.Any(area => area.PanelLifetime.HasValue && !area.Parked);
        if (phoneOpen != phoneOffered) lock (shieldLogged) shieldLogged.Clear();
        phoneShield = areas.FirstOrDefault(area => area.PanelLifetime.HasValue && !area.Parked)?.PhonePose?.Bounds;
        if (phoneOpen && !phoneOffered) ClearScreenText();
        phoneOffered = phoneOpen;
        var time = now();
        bool confirmOnly, regularDue, phoneDue;
        int started;
        lock (captureGate)
        {
            if (IsBusy)
            {
                latest = (frame, areas);
                return;
            }
            if (areas.Count == 0 && !AnyShown() && !(locksScreen && screenLock.Holds)) return;
            // Tutulan (kapanmış) telefon paneli okunmaz (WatchedArea.Parked).
            var hasPhone = areas.Any(area => area.PanelLifetime.HasValue && !area.Parked);
            var hasRegular = !hasPhone || areas.Any(area => !area.PanelLifetime.HasValue);
            // Altyazı okuması yavaşladıysa ek alanlar seyrek okunur: altyazı her zaman önce (ReadPressure).
            var interval = (areas.Any(area => area.Auto) ? Math.Min(intervalMs, AutoIntervalMs) : intervalMs)
                * Math.Max(1, Slowdown?.Invoke() ?? 1);
            regularDue = hasRegular && (lastPass is null || time - lastPass.Value >= interval);
            phoneDue = hasPhone
                && (lastPhonePass is null || time - lastPhonePass.Value >= Math.Min(450, intervalMs));
            confirmOnly = false;
            if (!regularDue && confirmAt is { } due && time >= due)
            {
                confirmAt = null;
                var map = states;
                lock (map) confirmOnly = areas.Any(area => !area.PanelLifetime.HasValue
                    && map.TryGetValue(area.Id, out var state) && state.Candidate is not null);
            }
            if (!regularDue && !phoneDue && !confirmOnly) return;
            if (regularDue)
            {
                lastPass = time;
                confirmAt = time + ConfirmationMs;
            }
            if (phoneDue) lastPhonePass = time;
            started = Volatile.Read(ref session);
            Volatile.Write(ref busy, 1);
        }
        _ = Task.Run(async () =>
        {
            try { await PassAsync(frame, areas, started, regularDue, confirmOnly, phoneDue).ConfigureAwait(false); }
            catch (Exception error) { Log?.Invoke($"ek alan turu hata verdi: {error.Message}"); }
            finally
            {
                lock (captureGate)
                {
                    latest = null;
                    Volatile.Write(ref busy, 0);
                }
            }
        });
    }

    private (Frame Frame, IReadOnlyList<WatchedArea> Areas)? Latest()
    {
        lock (captureGate) return latest;
    }

    private bool AnyShown()
    {
        var map = states;
        lock (map) return map.Values.Any(state => state.Shown.Length > 0);
    }

    /// <summary>Bir tur: kaldırılan alanların kutusu kalkar, her alan gerekirse okunur ve kararlı yazısı çevrilir. Testler doğrudan çağırır.</summary>
    public Task PassAsync(Frame frame, IReadOnlyList<WatchedArea> areas) =>
        PassAsync(frame, areas, Volatile.Read(ref session), regularDue: true, confirmOnly: false, phoneDue: true);

    private async Task PassAsync(Frame frame, IReadOnlyList<WatchedArea> all, int started, bool regularDue, bool confirmOnly, bool phoneDue)
    {
        if (Volatile.Read(ref session) != started) return;
        // Tur dönüyor: TV'deki alanlar yenilenebilir (#1271). Tur takılırsa (donma) yenileme durur, TV alanları kendisi kaldırır.
        server.RegionsAlive();
        var begun = System.Diagnostics.Stopwatch.GetTimestamp();
        try
        {
            await PassAreasAsync(frame, all, started, regularDue, confirmOnly, phoneDue).ConfigureAwait(false);
        }
        finally
        {
            server.RegionsAlive();
            Timing.Add(StagePass, System.Diagnostics.Stopwatch.GetElapsedTime(begun));
            if (Timing.Report(now()) is { } line) TimingLog?.Invoke(line);
        }
    }

    /// <summary>
    /// Menüdeki otomatik alanla kesişen hazır alan o turda okunmaz: haritanın tuş listesi iki alana bölünüp bölünme
    /// yerindeki satır ("ADD MARKER") çevrilmiyordu (beta.100; Mac/Android ile aynı).
    /// Menü dışındaki otomatik alan da (#1391): hazır alanlar artık dedektörde dışlanmıyor; haritanın konum kartı (dükkân,
    /// garaj açıklaması) sağdaki mesaj alanına taşınca kart iki alana bölünüyordu: otomatik alan cümlenin solunu, hazır alan
    /// sağdaki kesik parçaları ("ctibles, like", "nd") ayrı ayrı çeviriyordu ("Hayır!"); örtü cümlenin yalnız bir kısmını
    /// kapatıyordu. Hazır alana en az bir karo taşan otomatik alan varken hazır alan o turda okunmaz; hazır alanın içinde
    /// kalan (alanının en az <see cref="PresetInsideShare"/>'i) otomatik alan ise okunmaz (hazır alan okuyor, eskisi gibi).
    /// <para>
    /// Menü ya da harita düzeni sürerken (menüde otomatik alan varken) hazır alanlar hiç okunmaz (#1365 beta.105): ekranın
    /// yazıları menü alanlarında okunuyor; hazır yardım/mesaj alanı aynı ekranı yeniden okuyup listenin satırlarını
    /// haritanın üstünde yüzen ikiz kutulara, kartın üstüne yarım örtülere yazıyordu.
    /// </para>
    /// <para>
    /// Kenar bildirimi (<see cref="ScreenNotices"/>) kullanıcının kendi ek alanının içinde kalıyorsa (alanının en az
    /// <see cref="PresetInsideShare"/>'i) okunmaz; kartı kendi alan okur (CS-6KK497, Mac beta.123: GTA 6 sağ alttaki mesaj
    /// kartı hem kullanıcının "Telefon" alanında hem kenar bildirimi alanında çevrilip aynı yere farklı boyda iki ikiz kutu
    /// çiziliyordu).
    /// </para>
    /// <para>
    /// Otomatik alan (kenar bildirimi de) yalnız bu turda gerçekten okunan hazır alana yol verir (#1717, beta.124 günlüğü
    /// CS-T5EBG4): #1738 mesaj alanını y 0,98'e uzatınca sağ alttaki mesaj kartının kenar bildirimi alanı hazır alanın
    /// içinde kaldı ve okunmadı; hazır alan da o sırada başka bir otomatik alana yol verdiği için kartı hiç kimse okumuyor,
    /// gelen mesajlar çevrilmeden kayboluyordu ("kenar bildirimi kendi yerinde gösteriliyor" ardından okumasız "kalktı").
    /// </para>
    /// <para>
    /// Harita ekrandayken (<paramref name="map"/>: son <see cref="MapTextHoldMs"/> içinde haritanın yazısı okundu, menü
    /// sayılmayan harita da; #1664) otomatik alan hazır alanın içinde sayılmaz: haritanın sağ alttaki tuş çubuğu
    /// ("RECENTER … EXIT") beta.123'teki gibi otomatik alanda okunur. Uzatılan mesaj alanı onu okuyunca örtüler iki kat
    /// boyda (5,6-6,4 × satır aralığı 4,8) çizilip komşu tuşların yazısını kapatıyordu (#1717). Mac/iPhone ve Android aynı.
    /// </para>
    /// </summary>
    internal static IReadOnlyList<WatchedArea> YieldingPresets(IReadOnlyList<WatchedArea> areas, bool map = false)
    {
        static bool IsPreset(WatchedArea a) => a.Id is GameAreaPresets.HelpId or GameAreaPresets.PhoneId;
        static (double Width, double Height) Overlap(CropRegion a, CropRegion b) =>
            (Math.Max(0, Math.Min(a.Right, b.Right) - Math.Max(a.Left, b.Left)),
             Math.Max(0, Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top)));
        static bool Inside(CropRegion r, List<CropRegion> others)
        {
            var size = Math.Max(1e-9, (r.Right - r.Left) * (r.Bottom - r.Top));
            return others.Any(o =>
            {
                var v = Overlap(r, o);
                return v.Width * v.Height >= PresetInsideShare * size;
            });
        }
        var owns = areas.Where(IsOwnArea).Select(a => a.Region).ToList();
        if (owns.Count > 0) areas = [.. areas.Where(a => !(ScreenNotices.IsNotice(a.Id) && Inside(a.Region, owns)))];
        var presets = areas.Where(IsPreset).Select(a => a.Region).ToList();
        if (presets.Count == 0) return areas;
        if (areas.Any(a => a.Auto && a.Menu)) return [.. areas.Where(a => !IsPreset(a))];
        bool InsidePreset(WatchedArea area, List<CropRegion> among)
        {
            var r = area.Region;
            var size = Math.Max(1e-9, (r.Right - r.Left) * (r.Bottom - r.Top));
            return !area.Menu && !map && among.Any(p =>
            {
                var o = Overlap(r, p);
                return o.Width * o.Height >= PresetInsideShare * size;
            });
        }
        var autos = areas.Where(a => a.Auto && !InsidePreset(a, presets)).ToList();
        bool Reads(WatchedArea preset) => !autos.Any(a =>
        {
            var o = Overlap(a.Region, preset.Region);
            return a.Menu ? o.Width > 0 && o.Height > 0
                : o.Width >= 1.0 / ScreenTextDetector.Columns && o.Height >= 1.0 / ScreenTextDetector.Rows;
        });
        var read = areas.Where(area => IsPreset(area) && Reads(area)).ToList();
        var readRegions = read.Select(area => area.Region).ToList();
        return [.. areas.Where(area => IsPreset(area) ? read.Contains(area) : !(area.Auto && InsidePreset(area, readRegions)))];
    }

    /// <summary>Otomatik alanın en az bu kadarı hazır alanın içindeyse hazır alan okur (<see cref="YieldingPresets"/>).</summary>
    internal const double PresetInsideShare = 0.8;

    /// <summary>Kullanıcının kendi ek alanı: otomatik bulunmamış, hazır alan ve görev satırı değil.</summary>
    internal static bool IsOwnArea(WatchedArea area) =>
        !area.Auto && area.Id is not (GameAreaPresets.HelpId or GameAreaPresets.PhoneId)
        && area.Id != MissionLine.AreaId && !ScreenNotices.IsNotice(area.Id);

    /// <summary>Son turda öbürüne yol verdiği için okunmayan alanlar (<see cref="YieldingPresets"/>; günlüğe değişince yazılır).</summary>
    private HashSet<string> yieldLogged = [];

    private async Task PassAreasAsync(Frame frame, IReadOnlyList<WatchedArea> all, int started, bool regularDue, bool confirmOnly, bool phoneDue)
    {
        // Ayarlar'da kapalı türün alanı (menü, hazır yardım/mesaj alanı, görev satırı) okunmaz; kutusu kalkar.
        IReadOnlyList<WatchedArea> offered = Allows is { } allows ? [.. all.Where(area => ScreenTextKinds.Reads(area, allows))] : all;
        var areas = YieldingPresets(offered, MapRecentlyRead);
        var map = states;
        // Tanı (#1391): ekran yazısına yol veren hazır alan ve hazır alanın içinde kaldığı için okunmayan otomatik alan.
        var readIds = areas.Select(area => area.Id).ToHashSet();
        var yielded = offered.Where(area => !readIds.Contains(area.Id)).Select(area => area.Id).ToHashSet();
        if (!yielded.SetEquals(yieldLogged))
        {
            foreach (var area in offered.Where(area => yielded.Contains(area.Id) && !yieldLogged.Contains(area.Id)))
                Log?.Invoke(area.Id is GameAreaPresets.HelpId or GameAreaPresets.PhoneId
                    ? $"ek alan {area.Name}: ekran yazısı bu alana taşıyor, alan bu sırada okunmuyor"
                    : ScreenNotices.IsNotice(area.Id) && !offered.Any(a => a.Id is GameAreaPresets.HelpId or GameAreaPresets.PhoneId)
                    ? $"ek alan {area.Name}: kart kendi ek alanınızın içinde, o alan okuyor"
                    : $"ek alan {area.Name}: yazı hazır alanın içinde, hazır alan okuyor");
            yieldLogged = yielded;
        }
        if (regularDue || phoneDue) Interlocked.Increment(ref passes);
        var ids = areas.Select(area => area.Id).ToHashSet();
        List<string> removed;
        lock (map)
        {
            removed = [.. map.Where(pair => !ids.Contains(pair.Key) && pair.Value.Shown.Length > 0).Select(pair => pair.Key)];
            foreach (var id in map.Keys.Where(id => !ids.Contains(id)).ToList()) map.Remove(id);
        }
        foreach (var id in removed) Emit(id, "", null);
        KeepMapAreas(ids);
        lock (consoleLines)
        {
            foreach (var id in consoleLines.Keys.Where(id => !ids.Contains(id)).ToList()) consoleLines.Remove(id);
            consoleHeld.RemoveWhere(id => !ids.Contains(id));
        }
        RefreshConsole();
        foreach (var area in areas)
        {
            var current = Latest();
            if (area.PanelLifetime.HasValue)
            {
                if (!phoneDue || area.Parked) continue;
                var observed = current is null ? area : current.Value.Areas.FirstOrDefault(item => item.PanelLifetime == area.PanelLifetime);
                if (observed is not null)
                {
                    var phoneBegun = System.Diagnostics.Stopwatch.GetTimestamp();
                    await VisitPhoneAsync(observed, current?.Frame ?? frame, map, started).ConfigureAwait(false);
                    Timing.Add(StagePhone, System.Diagnostics.Stopwatch.GetElapsedTime(phoneBegun));
                }
            }
            else if ((regularDue || confirmOnly) && (current is null || current.Value.Areas.Contains(area)))
                await VisitAsync(area, current?.Frame ?? frame, map, started, confirmOnly).ConfigureAwait(false);
            server.RegionsAlive();
            if (Volatile.Read(ref session) != started) return;
        }
        if (!regularDue || !locksScreen || Volatile.Read(ref session) != started) return;
        // Ekran kilidi turun bütün ekran yazısına bakar (ScreenLock): kilitlenir, açılır ya da bekleyen yazı güncellenir.
        // Hazır alan da kilide girer; iki yolun aynı yerde okuduğu satır öncelikli yolunki sayılır (#1391).
        List<ScreenLock.Block> blocks;
        var covered = areas.Where(area => screenLock.CoversArea(area.Id)).ToList();
        List<WatchedArea> filled;
        lock (observedBlocks)
        {
            foreach (var id in observedBlocks.Keys.Where(id => !ids.Contains(id)).ToList()) observedBlocks.Remove(id);
            foreach (var id in rejectedKeys.Keys.Where(id => !ids.Contains(id)).ToList()) rejectedKeys.Remove(id);
            blocks = screenLock.Merge([.. covered.Select(area =>
                (area.Id, (IReadOnlyList<ScreenLock.Block>)(observedBlocks.GetValueOrDefault(area.Id) ?? [])))]);
            filled = [.. covered.Where(area => observedBlocks.GetValueOrDefault(area.Id) is { Count: > 0 })];
        }
        // Dedektörün bir an önermediği alanın kilitli kutuları hemen ekran değişikliği sayılmaz (ScreenLock.UnreadMs). Boş
        // okunan alan da (menü durumu kapanınca menü dışı okunan liste) bir an okunmamış sayılır.
        List<ScreenLock.Block>? read = screenLock.Routes
            ? [.. filled.Select(area => new ScreenLock.Block("",
                new TextBox(area.Region.Left, area.Region.Top, area.Region.Right, area.Region.Bottom), ScreenLock.Rank(area.Id)))]
            : null;
        Deliver(screenLock.Observe(blocks, now(), read));
    }

    /// <summary>Alanın son okumasındaki konsol arayüzü satırı sayısı (<see cref="consoleLines"/>); ekranın durumu yeniden değerlendirilir.</summary>
    private void NoteConsole(string id, int lines)
    {
        lock (consoleLines)
        {
            if (lines > 0) consoleLines[id] = lines;
            else consoleLines.Remove(id);
        }
        RefreshConsole();
    }

    /// <summary>
    /// Ekran konsolun Türkçe arayüzüne geçti ya da çıktı. Geçince kilidin altındaki bütün kutular kalkar, kilit ve önbelleği
    /// bırakılır (aynı ekrana dönüşte eski çeviriler yeniden çizilmesin); alanlar unutulur, yeniden okunur ama çevrilmez.
    /// Çıkınca arayüzdeyken çevrilmeyen alanlar unutulur: yazıları yeniden okunup çevrilir.
    /// </summary>
    private void RefreshConsole()
    {
        int total;
        List<string> held;
        bool active;
        lock (consoleLines)
        {
            total = consoleLines.Values.Sum();
            active = SkipsTurkish && total >= TurkishText.ConsoleScreenLines;
            if (active == consoleScreen) return;
            consoleScreen = active;
            held = [.. consoleHeld];
            if (!active) consoleHeld.Clear();
        }
        var map = states;
        if (active)
        {
            List<string> cleared;
            lock (map)
            {
                cleared = [.. map.Where(pair => ScreenLock.Covers(pair.Key)
                    && (pair.Value.Shown.Length > 0 || !string.IsNullOrEmpty(pair.Value.RenderedText))).Select(pair => pair.Key)];
                cleared = [.. cleared.Union(screenLock.DisplayedIds).Distinct().OrderBy(id => id, StringComparer.Ordinal)];
                foreach (var id in cleared) map.Remove(id);
            }
            screenLock.Release("konsolun Türkçe arayüzü");
            screenLock.DropCache();
            foreach (var id in cleared) server.SendRegion(id, "", null);
            Log?.Invoke($"konsolun Türkçe arayüzü: ekran yazısı çevrilmiyor ({total} Türkçe arayüz satırı), {cleared.Count} alanın kutusu kaldırıldı");
        }
        else
        {
            lock (map) foreach (var id in held) map.Remove(id);
            Log?.Invoke("konsolun Türkçe arayüzü kalktı: ekran yazısı yeniden çevriliyor");
        }
    }

    /// <summary>Ekran yazısı alanının gönderisi ekran kilidinden geçer (<see cref="ScreenLock.Offer"/>); diğer alanlar doğrudan gider.</summary>
    private void Emit(string id, string text, TextBox? box, double? lineHeight = null) =>
        Emit(id, text, box, lineHeight, null, null, plain: true);

    private void Emit(string id, string text, TextBox? box, double? lineHeight, IReadOnlyList<IconPlacement>? icons,
                      IReadOnlyList<ScreenTranslation.Item>? blocks, bool plain = false)
    {
        // Konsolun Türkçe arayüzünde kilidin altındaki alan çizilmez (#1576).
        if (consoleScreen && ScreenLock.Covers(id) && !(text.Length == 0 && icons is null && blocks is null))
        {
            Emit(id, "", null);
            return;
        }
        if (!locksScreen || !screenLock.CoversArea(id))
        {
            if (plain) server.SendRegion(id, text, box, lineHeight);
            else server.SendRegion(id, text, box, lineHeight, icons, blocks);
            // Görev kutusu kilidin dışında ama öncelikli yol: onunla çakışan ekran yazısı çizilmez (#1391).
            if (locksScreen && ScreenLock.Blocks(id))
                Deliver(screenLock.Blocker(id, text.Length == 0 ? null : new ScreenLock.Payload(text, box, lineHeight, icons, blocks)));
            return;
        }
        var payload = text.Length == 0 ? null : new ScreenLock.Payload(text, box, lineHeight, icons, blocks);
        Deliver(screenLock.Offer(id, payload));
    }

    private void Deliver(List<ScreenLock.Send> sends)
    {
        foreach (var send in sends)
        {
            // Konsolun Türkçe arayüzünde kilit de (önbellekten) çizmez (#1576).
            if (send.Payload is { } p && !(consoleScreen && ScreenLock.Covers(send.Id)))
                server.SendRegion(send.Id, p.Text, p.Box, p.LineHeight, p.Icons, p.Blocks);
            else server.SendRegion(send.Id, "", null);
            // Kilit kutuyu izleyicinin bilmeden kaldırdı: alan unutulur, yazı geri gelince yeniden çizilir.
            if (send.Forget)
            {
                var map = states;
                lock (map) map.Remove(send.Id);
            }
        }
    }

    /// <summary>Bu okumanın ekran kilidine giren blokları: gürültü, boş ya da az önce çizilmeyip atılan okuma girmez.</summary>
    private void NoteObserved(Candidate candidate, WatchedArea area)
    {
        if (!locksScreen || !screenLock.CoversArea(area.Id)) return;
        var labelLike = area.Menu || IsUiLabel(candidate);
        lock (observedBlocks)
        {
            if (candidate.Key.Length == 0 || rejectedKeys.GetValueOrDefault(area.Id) == candidate.Key
                || ScreenTextNoise.IsNoise(string.Join(' ', candidate.Paragraphs), labelLike))
            {
                observedBlocks[area.Id] = [];
                return;
            }
            observedBlocks[area.Id] = [.. BlockTexts(candidate).Select(b => new ScreenLock.Block(ScreenLock.Key(b.Text), b.Box))
                .Where(b => b.Key.Length > 0)];
        }
    }

    /// <summary>
    /// Çevirisi gösterilen alanda okuma en az bu kadar tur ve en az <see cref="UnsteadyMs"/> boyunca art arda değişip
    /// doğrulanamazsa (yazı gitti, yerinde sahne oynuyor) çeviri kaldırılır: menü, tabela ve ipucu kutusunun çevirisi yazı
    /// oyundan kalktıktan sonra TV'de kalıyordu (#1198). Yalnız tur sayısı (3 tur, 500 ms'lik turlarda 1,5 sn) arkası
    /// oynayan sabit yazının çevirisini kaldırıp önbellekten geri getiriyordu: koyu kutu 2-3 sn'de bir yanıp sönüyordu
    /// (Samsung'da parlaklık sıçraması). Mac ve Android ile aynı.
    /// </summary>
    public const int UnsteadyTurns = 4;
    public const int UnsteadyMs = 3000;
    /// <summary>Kaldırılan yazı bu süre içinde yeniden gösterilirse yerindeydi: alanın kaldırma eşiği uzar (<see cref="MaxPatience"/>).</summary>
    public const int ReboundMs = 10_000;
    /// <summary>Kaldırma eşiği en çok (1 + bu) katına uzar.</summary>
    public const int MaxPatience = 2;
    /// <summary>Ekrandaki yazının en az bu kadar harfli bir sözcüğü okumada geçiyorsa yazı hâlâ (kısmen) görünür (<see cref="PartlyVisible"/>).</summary>
    public const int VisibleWordLength = 4;

    /// <summary>Alanın kaldırma geçmişi; alanın durumu silinse de (otomatik alan listeden çıkıp dönünce) kalır.</summary>
    private sealed class Steadiness
    {
        /// <summary>Kaldırma eşiğinin çarpanı eksi bir (<see cref="MaxPatience"/>); kaldırılan yazı hemen geri geldikçe artar.</summary>
        public int Patience;
        /// <summary>Son kaldırılan yazı ve zamanı (<see cref="ReboundMs"/>).</summary>
        public string ClearedText = "";
        public long? ClearedAt;
    }

    private readonly Dictionary<string, Steadiness> steadiness = [];
    /// <summary>Alanın izindeki örneklerin bu kadarı bir turda değiştiyse görüntü bütünüyle değişmiştir: beklemeden kaldırılır.</summary>
    public const double BigChangeShare = 0.5;
    /// <summary>Çeviri motoru bu süreyi aşarsa tur biter (aday sonraki turda yeniden denenir): asılı istek turu kilitliyordu.</summary>
    public int TranslationTimeoutMs { get; set; } = 8000;

    private async Task VisitAsync(WatchedArea area, Frame frame, Dictionary<string, State> map, int started, bool confirmOnly)
    {
        State state;
        lock (map)
        {
            if (!map.TryGetValue(area.Id, out state!))
            {
                if (confirmOnly) return;
                map[area.Id] = state = new State();
            }
        }
        if (confirmOnly && state.Candidate is null) return;
        var crop = RegionCropper.Crop(frame, area.Region);
        if (confirmOnly)
        {
            if (state.LastReadCrop is { } before && before.Width == crop.Width && before.Height == crop.Height
                && before.Pixels.AsSpan().SequenceEqual(crop.Pixels) && state.Candidate is { } ready)
            {
                state.Candidate = null;
                await CommitAsync(ready, area, state, started).ConfigureAwait(false);
            }
            return;
        }
        var signature = RegionCropper.Signature(crop);
        var passSignature = state.PassSignature;
        state.PassSignature = signature;
        var changed = PixelsChanged(state, crop, signature);
        // Örneklerin arasına düşen ya da eski satır kutusunun dışında beliren bir yazıyı da yakala.
        // Birebir aynı görüntüde süre dolsa bile OCR çalışmaz.
        var time = now();
        if (!changed && time - state.LastFullCheck >= 5000 && state.LastReadCrop is { } last)
        {
            state.LastFullCheck = time;
            changed = !last.Pixels.AsSpan().SequenceEqual(crop.Pixels);
        }
        if (RereadsEveryPass) changed = true;
        if (!changed)
        {
            // İz bir tur değişmedi: okunan yazı kararlıdır.
            (state.Unsteady, state.UnsteadySince) = (0, null);
            if (state.Candidate is { } stable)
            {
                state.Candidate = null;
                await CommitAsync(stable, area, state, started).ConfigureAwait(false);
            }
            return;
        }
        if (area.RequiresPanel && !UiPanel.HasText(crop))
        {
            // Hazır alanda arayüz kutusu yok (PS5 ana ekranı, başka oyun, oyun dünyası): OCR çalışmaz. İz unutulur: sonraki
            // tur görüntü değişmese de yeniden bakar, panel aynı yazıyla geri gelince yeniden okunup gösterilir (önceden
            // iz aynı kaldığı için çeviri bir daha gelmiyordu, #1202). Gösterilen kutu tek karelik ıskada silinmez;
            // ancak PanelMissTurns tur art arda kutu yoksa kalkar.
            state.Signature = null;
            state.LastReadCrop = null;
            state.Candidate = null;
            (state.Held, state.Holds) = (null, 0);
            lock (consoleLines) consoleLines.Remove(area.Id);
            if (++state.PanelMisses < PanelMissTurns && state.Shown.Length > 0) return;
            // Kilit de bu alanın yazısını gitmiş sayar (#1391: hazır alan kilitte).
            if (locksScreen && screenLock.CoversArea(area.Id))
            {
                lock (observedBlocks) observedBlocks[area.Id] = [];
                Deliver(screenLock.Withdraw(area.Id));
            }
            state.LastRead = null;
            if (state.Shown.Length > 0)
            {
                state.Shown = state.ShownText = "";
                state.ShownIcons = 0;
                state.RenderedKey = state.RenderedText = null;
                state.RenderedBox = null;
                state.RenderedLineHeight = null;
                state.RenderedLayout = null;
                state.RenderedBlocks = null;
                Emit(area.Id, "", null);
                Log?.Invoke($"ek alan {area.Name}: arayüz kutusu yok, kaldırıldı");
            }
            return;
        }
        state.PanelMisses = 0;
        var candidate = ReadCandidate(frame, crop, signature, area, state, started);
        if (candidate is null) return;
        // Konsolun Türkçe arayüzü (#1576): okumadaki Türkçe arayüz satırları sayılır; ekran arayüze geçerse kutular kalkar.
        if (ScreenLock.Covers(area.Id))
        {
            NoteConsole(area.Id, SkipsTurkish ? TurkishText.ConsoleLines(candidate.Paragraphs) : 0);
            lock (map)
            {
                if (!map.TryGetValue(area.Id, out var kept) || !ReferenceEquals(kept, state))
                {
                    // Alan arayüze geçişte unutuldu: bu okuma yeni durumla sürer.
                    var fresh = new State();
                    map[area.Id] = fresh;
                    state = fresh;
                }
            }
        }
        if (!(candidate.Key.Length == 0 && candidate.Unsure.Count > 0)) NoteObserved(candidate, area);
        if (!candidate.Unsure.SequenceEqual(state.UnsureLogged))
        {
            state.UnsureLogged = candidate.Unsure;
            if (candidate.Unsure.Count > 0)
                Log?.Invoke($"ek alan {area.Name}: güveni düşük okunan satır çeviriye gönderilmedi: "
                            + string.Join(", ", candidate.Unsure.Select(text => $"«{SubtitleLog.Excerpt(IconText.Plain(text))}»")));
        }
        if (candidate.Key.Length == 0 && candidate.Unsure.Count > 0)
        {
            // Okunan her satır güvensiz: boş alan değildir (alan reddedilmez, gösterilen kutu kalır); sonraki tur yeniden okur.
            state.Signature = null;
            state.LastRead = null;
            state.Candidate = null;
            return;
        }
        // Çevirisi gösterilen alanda art arda boş okuma (görüntü değişirken) yazının gittiğini tek başına kanıtlamaz: kaldırma
        // kararı ClearIfUnsteady'de (özgün yazının izi ya da süre).
        var emptyWhileShown = candidate.Key.Length == 0 && !string.IsNullOrEmpty(state.RenderedText);
        if (state.LastRead == candidate.Key && !emptyWhileShown)
        {
            (state.Unsteady, state.UnsteadySince) = (0, null);
            state.Candidate = null;
            await CommitAsync(candidate, area, state, started).ConfigureAwait(false);
        }
        else
        {
            // Seçim kaydı (#1267): gösterilen bir satırın zemini açıktan koyuya (ya da tersine) döndüyse eski kutular o satırın
            // eski renginde kalıyor, yeni okuma doğrulanana dek bozuk çeviri görünüyordu. Eski kutular hemen kalkar; yeni okuma
            // her zamanki gibi çizilir (Mac ve Android ile aynı).
            // Liste kaydı (Sinan Bey beta.100 3381, 3383): menüde liste kayınca eski kutular eski yerinde başka satırın
            // üstünde kalıyordu; yazının bir kısmı hâlâ göründüğü için kararsız okuma da kaldırmıyordu. Gösterilen bir satır
            // başka yerde okunuyor ya da yerinde başka yazı var: eski kutular hemen kalkar.
            // Satır farkı (#1359, #1362): seçim çubuğu ya da liste oynayınca bütün kutular kalkıp ancak iki aynı okumayla
            // geri geliyordu; kumandaya basıldıkça menü boş kalıyordu (GTA 6 duraklatma menüsü, kumanda şeması önizlemesi).
            // Artık yalnız yazısı değişen satır kalkar: yazısı aynı kalan satırın çevirisi korunur, yeri ve stili bu okumadan
            // (kendi satırının şimdiki zemininden) alınır; bu turda okunamayan satır (seçili satırın açık zemindeki soluk
            // yazısı) yerinde kalır, stili kendi yerinden yeniden örneklenir. Yeni satır önbellekteki çevirisiyle hemen,
            // yoksa okuma doğrulanınca çizilir. Mac ve Android aynı.
            var shownItems = (state.RenderedBlocks ?? []).Select(block => block.Item).ToList();
            var texts = BlockTexts(candidate);
            // Haritanın konum kartı da (#1391): imleç gezip kart kayınca yazısı aynı kalan blok çevirisiyle yeni yerine taşınır,
            // kart iki aynı okumayı beklerken kalkıp gelmez (yanıp sönmez).
            var listShifted = (area.Menu || candidate.MissionCard) && ListMoved(shownItems, texts);
            if (!string.IsNullOrEmpty(state.RenderedText)
                && (listShifted || SelectionMoved(shownItems, candidate.Blocks ?? [])))
            {
                var diff = CarriedRows(shownItems, texts, listShifted);
                var kept = new List<(int Group, ScreenTranslation.Item Item)>();
                var unread = 0;
                foreach (var (r, c) in diff.Kept)
                {
                    var item = shownItems[r];
                    if (c is { } at && candidate.Blocks is { } current && at < current.Count)
                    {
                        var block = current[at];
                        kept.Add((at, item with
                        {
                            Box = block.Box,
                            LineHeight = block.LineHeight,
                            Style = block.Style ?? item.Style,
                            Look = block.Look ?? item.Look,
                            Paint = block.Paint ?? item.Paint,
                        }));
                    }
                    else
                    {
                        unread++;
                        kept.Add((-1, Restyled(item, crop, area.Region)));
                    }
                }
                var fresh = 0;
                foreach (var c in diff.Fresh)
                {
                    if (candidate.Blocks is not { } current || c >= current.Count || current[c].Count != 1
                        || FreshRow(current[c], texts[c].Text) is not { } item) continue;
                    kept.Add((c, item));
                    fresh++;
                }
                if (kept.Count == 0)
                {
                    Emit(area.Id, "", null);
                    state.ShownText = "";
                    state.RenderedText = null;
                    state.RenderedBlocks = null;
                    Log?.Invoke($"ek alan {area.Name}: seçim kaydı, eski kutular kaldırıldı");
                }
                else
                {
                    kept = [.. kept.OrderBy(row => row.Item.Box.Top).ThenBy(row => row.Item.Box.Left)];
                    var text = string.Join("\n", kept.Select(row => row.Item.Translation));
                    Send(area, text, candidate.Box, candidate.LineHeight, null, [.. kept.Select(row => row.Item)]);
                    state.ShownText = candidate.Text;
                    state.RenderedText = text;
                    state.RenderedBlocks = kept;
                    Log?.Invoke($"ek alan {area.Name}: seçim kaydı, {kept.Count - unread - fresh} satır yerinde kaldı, "
                                + $"{unread} okunamayan satır korundu, {fresh} satır önbellekten, "
                                + $"{shownItems.Count - kept.Count + fresh} satır kaldırıldı{(listShifted ? " (liste kaydı)" : "")}");
                }
                // Bütün çeviri yeni okuma doğrulanınca yeniden kurulur (önbellekten, motora gitmeden).
                state.Shown = "";
                state.ShownIcons = 0;
                state.RenderedKey = null;
                state.RenderedIcons = null;
                state.RenderedBox = null;
                state.RenderedLineHeight = null;
                state.RenderedLayout = null;
            }
            Stage(candidate, state);
            if (!string.IsNullOrEmpty(state.RenderedText)) ClearIfUnsteady(candidate, area, state, passSignature, signature);
        }
    }

    /// <summary>
    /// Seçim kaydı (#1267): gösterilen bir kutunun yerindeki (satırının en az yarısı örtüşen) yeni bloğun zemini öbür tonda
    /// (biri açık, öbürü koyu: seçili menü satırının ters rengi). Mac ve Android aynı kuralı uygular.
    /// </summary>
    internal static bool SelectionMoved(IReadOnlyList<ScreenTranslation.Item> rendered, IReadOnlyList<Block> current)
    {
        static bool Light(string hex)
        {
            var c = TextPainter.Rgb(hex);
            return (0.299 * c.R) + (0.587 * c.G) + (0.114 * c.B) > 127.5;
        }
        foreach (var item in rendered)
        {
            if (item.Style is not { } style) continue;
            var before = Light(style.Background);
            foreach (var block in current)
            {
                if (block.Style is not { } now || Light(now.Background) == before) continue;
                var (a, b) = (item.Box, block.Box);
                var rows = Math.Max(0, Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top))
                    / Math.Max(1e-9, Math.Min(a.Bottom - a.Top, b.Bottom - b.Top));
                if (rows >= 0.5 && Math.Min(a.Right, b.Right) > Math.Max(a.Left, b.Left)) return true;
            }
        }
        return false;
    }

    /// <summary>
    /// Çevirisi gösterilen alanda okuma doğrulanamadı. Çeviri iki durumda kaldırılır (#1198; Mac ve Android ile aynı):
    /// <list type="bullet">
    /// <item>Yazı gitti: okuma boş ve özgün yazının izi yok (<see cref="TraceGone"/>); görüntü de bütünüyle değiştiyse
    /// (<see cref="BigChangeShare"/>) ilk turda, değilse ikinci turda. Gerçekten kalkan yazının çevirisi beklemez.</item>
    /// <item>Okuma en az <see cref="UnsteadyTurns"/> tur ve <see cref="UnsteadyMs"/> boyunca gösterilen yazıya benzemedi
    /// (<see cref="UnsteadyLong"/>).</item>
    /// </list>
    /// Okumada gösterilen yazının bir parçası hâlâ görünüyorsa (<see cref="PartlyVisible"/>) tur kararsız sayılmaz: arkası
    /// oynayan sabit yazının çevirisi kalkıp geri gelmez.
    /// </summary>
    private void ClearIfUnsteady(Candidate candidate, WatchedArea area, State state, byte[]? before, byte[] signature)
    {
        // Görev kutusunun ömrü görev satırınındır (MissionLine.HoldMs histerezisi): satır ekrandan kalkınca alan listeden çıkar
        // ve kutu o turda kalkar. Alanın boş ya da kararsız okuması kutuyu kaldırmaz (Mac/iPhone ve Android aynı).
        if (area.Id == MissionLine.AreaId) return;
        if (PartlyVisible(candidate.Text, state.ShownText))
        {
            (state.Unsteady, state.UnsteadySince) = (0, null);
            return;
        }
        var time = now();
        var turns = ++state.Unsteady;
        var since = state.UnsteadySince ?? time;
        state.UnsteadySince = since;
        int patience;
        lock (steadiness) patience = steadiness.TryGetValue(area.Id, out var known) ? known.Patience : 0;
        var bigChange = before is not null && ChangedShare(before, signature) >= BigChangeShare;
        // Kaldırılan yazı daha önce geri geldiyse (patience) boş okuma da art arda o kadar tur daha görülmeli.
        var gone = candidate.Key.Length == 0 && TraceGone(state.ShownTrace, signature) && (bigChange || turns >= 2)
                   && turns > patience;
        if (!gone && !UnsteadyLong(turns, time - since, patience)) return;
        var shownText = state.ShownText;
        Emit(area.Id, "", null);
        state.Shown = state.ShownText = "";
        state.ShownIcons = 0;
        state.RenderedKey = state.RenderedText = null;
        state.RenderedIcons = null;
        state.RenderedBox = null;
        state.RenderedLineHeight = null;
        state.RenderedLayout = null;
        state.RenderedPhoneParagraphs = null;
        state.RenderedBlocks = null;
        (state.Unsteady, state.UnsteadySince) = (0, null);
        state.ShownTrace = null;
        lock (steadiness)
        {
            if (steadiness.Count >= 64 && !steadiness.ContainsKey(area.Id)) steadiness.Clear();
            if (!steadiness.TryGetValue(area.Id, out var memory)) steadiness[area.Id] = memory = new Steadiness();
            memory.ClearedText = shownText;
            memory.ClearedAt = time;
        }
        drops.Note("RegionWatcher", gone ? $"{area.Name}: yazı kalktı (boş okuma, iz yok), çevirisi kaldırıldı"
                                         : $"{area.Name}: {UnsteadyMs * (1 + patience) / 1000} sn kararlı okunmadı, çevirisi kaldırıldı",
                   IconText.Plain(shownText), Log);
    }

    /// <summary>Kaldırılan yazı <see cref="ReboundMs"/> içinde yeniden gösterildi: yazı yerindeydi; alanın kaldırma eşiği uzar, günlüğe yazılır.</summary>
    private void NoteRebound(Candidate candidate, WatchedArea area)
    {
        int? patience = null;
        lock (steadiness)
        {
            if (!steadiness.TryGetValue(area.Id, out var memory) || memory.ClearedAt is not { } at) return;
            memory.ClearedAt = null;
            if (now() - at > ReboundMs || !PartlyVisible(candidate.Text, memory.ClearedText)) return;
            patience = memory.Patience = Math.Min(MaxPatience, memory.Patience + 1);
        }
        drops.Note("RegionWatcher", $"{area.Name}: kaldırılan yazı geri geldi, kaldırma eşiği {1 + patience} katına uzadı",
                   IconText.Plain(string.Join(' ', candidate.Paragraphs)), Log);
    }

    /// <summary>
    /// Okumada ekrandaki yazının bir parçası görünüyor: benzer ya da eksik okuma, ya da ekrandakinin en az bir uzun sözcüğü
    /// (<see cref="VisibleWordLength"/>) okumada geçiyor (arkası oynayan yazı yarım okunur).
    /// </summary>
    internal static bool PartlyVisible(string reading, string shown)
    {
        if (reading.Length == 0 || shown.Length == 0) return false;
        if (Matches(reading, shown) || IsPartOf(reading, shown)) return true;
        var have = Words(reading);
        return Words(shown).Any(word => word.Count(char.IsLetter) >= VisibleWordLength && have.Any(it => Matches(it, word)));
    }

    /// <summary>
    /// Kararsız okuma kaldırmaya yetecek kadar sürdü mü: en az <see cref="UnsteadyTurns"/> tur ve <see cref="UnsteadyMs"/>;
    /// alanın kaldırılan yazısı daha önce geri geldiyse ikisi de (1 + <paramref name="patience"/>) katı.
    /// </summary>
    internal static bool UnsteadyLong(int turns, long elapsedMs, int patience)
    {
        var scale = 1 + Math.Clamp(patience, 0, MaxPatience);
        return turns >= UnsteadyTurns * scale && elapsedMs >= (long)UnsteadyMs * scale;
    }

    /// <summary>
    /// Çevirinin gönderildiği turdaki alan izi (<paramref name="trace"/>) bu turdakine benzemiyor: özgün yazı yerinde değil
    /// (<see cref="ScreenPresence.GoneCorrelation"/>; izlerden biri düzse de yok sayılır).
    /// </summary>
    internal static bool TraceGone(byte[]? trace, byte[] signature)
    {
        if (trace is null) return true;
        var score = ScreenPresence.Correlation([.. trace.Select(value => (int)value)], [.. signature.Select(value => (int)value)]);
        return score is not { } value || value < ScreenPresence.GoneCorrelation;
    }

    /// <summary>İzdeki örneklerin <see cref="ReadScheduler.ChangeThreshold"/>'dan çok değişen payı.</summary>
    internal static double ChangedShare(byte[] a, byte[] b)
    {
        if (a.Length != b.Length || a.Length == 0) return 1;
        var changed = 0;
        for (var i = 0; i < a.Length; i++) if (Math.Abs(a[i] - b[i]) > ReadScheduler.ChangeThreshold) changed++;
        return (double)changed / a.Length;
    }

    private static void Stage(Candidate candidate, State state)
    {
        state.LastRead = candidate.Key;
        (state.Held, state.Holds) = (null, 0);
        state.Candidate = candidate;
    }

    // Alanın seyrek izinin arasına sığan kısa komutlar için son okunan satırların içinden örnek al.
    // Birkaç parlaklık seviyesindeki sıkıştırma gürültüsü yeniden OCR başlatmaz.
    private static bool PixelsChanged(State state, Frame crop, byte[] signature)
    {
        if (state.Signature is not { } previous || ReadScheduler.Changed(previous, signature, ReadScheduler.ChangeThreshold)) return true;
        if (state.LastReadCrop is not { } before || before.Width != crop.Width || before.Height != crop.Height) return true;
        foreach (var line in state.Lines)
        {
            var x0 = Math.Clamp((int)(line.Left * crop.Width), 0, crop.Width);
            var x1 = Math.Clamp((int)Math.Ceiling(line.Right * crop.Width), 0, crop.Width);
            var y0 = Math.Clamp((int)(line.Top * crop.Height), 0, crop.Height);
            var y1 = Math.Clamp((int)Math.Ceiling(line.Bottom * crop.Height), 0, crop.Height);
            var dx = Math.Max(1, (x1 - x0 + 63) / 64);
            var dy = Math.Max(1, (y1 - y0 + 7) / 8);
            int changes = 0;
            for (var y = y0; y < y1; y += dy)
                for (var x = x0; x < x1; x += dx)
                {
                    var p = y * crop.Stride + x * 4;
                    if ((Math.Abs(crop.Pixels[p] - before.Pixels[p]) > ReadScheduler.ChangeThreshold
                        || Math.Abs(crop.Pixels[p + 1] - before.Pixels[p + 1]) > ReadScheduler.ChangeThreshold
                        || Math.Abs(crop.Pixels[p + 2] - before.Pixels[p + 2]) > ReadScheduler.ChangeThreshold) && ++changes >= 2) return true;
                }
        }
        return false;
    }

    private Candidate? ReadCandidate(Frame frame, Frame crop, byte[] signature, WatchedArea area, State state, int started)
    {
        var clock = now();
        Reading reading;
        // Alan "Ekranı çevir" gibi okunur (ham okuma + yalnız beyaz yazının eklediği satırlar): altyazının hazırlık zinciri
        // gölgeli-beyaz hazırlığı seçince görev yazısındaki renkli sözcük ("Fly to a drop point" içinde pembe "drop
        // point") ve koyu zeminli ipucu kutusu yazıları düşüyordu. 720p akışta küçük yazı (telefon mesajı, ipucu) iki kat
        // büyütülerek okunur.
        var image = frame.Height < 900 ? crop.Scaled(2) : crop;
        var readBegun = System.Diagnostics.Stopwatch.GetTimestamp();
        try { reading = reader.ReadScreen(image); }
        catch
        {
            // OCR hatası boş alan değildir. Eski kutuyu koru; aynı kareyi sonraki normal turda yeniden oku.
            // Başarısız kare, önceki adayın kararlılığını da doğrulayamaz.
            state.Signature = null;
            state.LastRead = null;
            state.Candidate = null;
            return null;
        }
        if (Volatile.Read(ref session) != started) return null;
        Interlocked.Increment(ref reads);
        ReadMeasured?.Invoke(now() - clock);
        Timing.Add(StageRead, System.Diagnostics.Stopwatch.GetElapsedTime(readBegun));
        if (TextRead is { } textRead && reading.Lines.Count > 0) textRead(reading.Text);
        state.Signature = signature;
        state.LastReadCrop = crop;
        state.LastFullCheck = now();
        state.Lines = [.. reading.Lines.Where(line => line.Box.HasValue).Take(32).Select(line => line.Box!.Value)];
        // Telefon açıkken telefonun alanındaki satırlar telefon okuyucusunundur; bu yol onları okumaz (PhoneShield, #1443).
        var shielded = area.PanelLifetime.HasValue ? (Kept: reading, Dropped: 0) : PhoneShield.Filter(reading, area.Region, phoneShield);
        // Okumadan önceki süzgeçlerin attığı satırlar da sayılır (#1774 tanısı; "yazı okunmadı" ret satırı).
        var tally = new ReadTally(reading.Lines.Count);
        tally.Dropped("telefon", reading.Lines, shielded.Kept.Lines);
        if (shielded.Dropped > 0)
        {
            bool first;
            lock (shieldLogged) first = shieldLogged.Add(area.Id);
            if (first) Log?.Invoke($"telefon açık: {area.Name} yolunun telefonun alanındaki {shielded.Dropped} satırı bastırıldı, telefon önde");
        }
        reading = shielded.Kept;
        // Altyazı alanındaki ya da altyazı hattının okuduğu satırlar ekran yazısı değildir; altyazı iki yerde çizilmesin
        // (bkz. SubtitleEcho). Menüde ve görev satırının kendi alanında yalnız metin eşleşmesi uygulanır.
        if (SubtitleEcho is { } echo)
        {
            var place = new TextBox(area.Region.Left, area.Region.Top, area.Region.Right, area.Region.Bottom);
            var geometry = (area.Auto || area.RequiresPanel) && !area.Menu && area.Id != MissionLine.AreaId
                && !ScreenNotices.IsNotice(area.Id);
            var heard = reading;
            reading = echo.Filter(reading, place, geometry);
            tally.Dropped("altyazı", heard.Lines, reading.Lines);
        }
        // "Tuş ipuçlarını da çevir" kapalıyken (#1662) hazır alanın ve menü dışı otomatik alanın tuş çubuğu satırları
        // çevrilmez; görev kartı ve açıklaması kalır. Mac/iPhone ve Android aynı.
        var mapLines = reading.Lines.Select(line => line.Text).ToList();
        // Harita açıkken hazır mesaj alanı tuş çubuğunu okumaz; o yalnız otomatik alandan çizilir (#1717, CS-YE6CTV).
        // Haritayı gösteren satırlar (mapLines) yine sayılır.
        if (ScreenTextKinds.DropsMapBar(area, mapLines))
        {
            tally.Dropped("harita tuş çubuğu", reading.Lines, []);
            reading = Reading.Empty;
            bool first;
            lock (shieldLogged) first = shieldLogged.Add("map:" + area.Id);
            if (first) Log?.Invoke($"ek alan {area.Name}: haritanın tuş çubuğu okundu, bu alan harita açıkken çizilmiyor (tuş çubuğu otomatik alanda)");
        }
        if (ScreenTextKinds.DropsButtonBar(area, Allows))
        {
            var barred = reading;
            reading = ScreenTextKinds.WithoutButtonBar(reading);
            tally.Dropped("tuş çubuğu", barred.Lines, reading.Lines);
        }
        // Kullanıcının kendi ek alanı da (#1324: "Telefon (sağ alt)" alanındaki tuş ipuçları) hazır ve otomatik alan gibi
        // özgün stilinde, grup grup ve çizim kipiyle (yanına yazma, ikiz kutu) çizilir: önceden tek kutu tuş simgelerinin
        // üstünü örtüyor, yazı boyu her okumada alanın kutusuna göre değişiyordu. Mac ve Android aynı.
        var paintBegun = System.Diagnostics.Stopwatch.GetTimestamp();
        var made = MakeCandidate(reading, area.Region, image, SplitsMenuRows(Game?.Invoke()), auto: area.Auto, menu: area.Menu,
                                 styled: true, kind: ScreenTextKinds.Of(area), screen: frame, beside: WritesBeside, tally: tally);
        // Harita düzeninde ikiz kutu yok; kullanıcının kendi alanında da (#1385): harita, okunan yazıdan anlaşılır (MapText).
        // Otomatik alanda da (#1664): dedektör yan paneli olmayan haritayı bulmuyor; tuş çubuğu ("RECENTER", "2D VIEW") okunur.
        // Tuş çubuğu çevrilmese de (#1662) haritayı gösterir: süzgeçten önceki satırlara da bakılır.
        var mapRead = MapText([.. made.Paragraphs, .. mapLines], area.Id);
        var map = area.Map || mapRead;
        if (made.Blocks is { } blocks)
        {
            IReadOnlyList<Block> steady;
            lock (rowPaints) steady = SteadyPaints(blocks, [.. BlockTexts(made).Select(row => row.Text)], rowPaints, map, !WritesBeside);
            var kept = blocks.Zip(steady).Count(pair => pair.First.Paint?.Mode != pair.Second.Paint?.Mode);
            made = made with { Blocks = steady };
            if (kept > 0) Log?.Invoke($"ek alan {area.Name}: {kept} satırın çizim kipi korundu{(map ? " (harita düzeni)" : "")}");
        }
        Timing.Add(StagePaint, System.Diagnostics.Stopwatch.GetElapsedTime(paintBegun));
        return made;
    }

    private static int IconCount(Candidate candidate) =>
        candidate.Paragraphs.Sum(paragraph => paragraph.Count(c => c == ButtonIcons.Marker));

    /// <summary>
    /// Okuma bekletilmeli mi (gösterilmeden önce bir iki tur daha okunur):
    /// <list type="bullet">
    /// <item>Az önce gösterilen yazının başı: yazı belirirken renkli sözcük geç geliyor ("Fly to a" ← "Fly to a drop");
    /// görev her belirişinde iki kez çevrilip değişiyordu.</item>
    /// <item>Ekrandakiyle neredeyse aynı ya da onun eksik hâli, ve daha çok simge bulmamış: harita arkada oynarken tuş
    /// çubuğu "SET DESTINATION ✕ EXIT ○" / "SET DESTINATIPN EXIT ○" diye okunup kutu sürekli değişiyordu.</item>
    /// <item>Daha çok simge bulmuş ama ekrandakinin bir sözcüğünü simgeyle değiştirmiş ("Find □" ← "Find Donnie").</item>
    /// </list>
    /// </summary>
    private static bool ShouldHold(Candidate candidate, State state)
    {
        if (candidate.Text.Length == 0) return false;
        if (state.Remembered.Length > candidate.Text.Length && state.Remembered.StartsWith(candidate.Text + " ", StringComparison.Ordinal))
            return true;
        if (state.ShownText.Length == 0 || state.ShownText == candidate.Text || TextMatch.AddsMeaning(candidate.Text, state.ShownText)) return false;
        var icons = IconCount(candidate);
        return icons <= state.ShownIcons
            ? TextMatch.IsSimilar(state.ShownText, candidate.Text, 0.85) || IsPartOf(candidate.Text, state.ShownText)
            : LosesWords(candidate.Text, state.ShownText);
    }

    private static bool Matches(string a, string b) => a == b || TextMatch.IsSimilar(a, b, 0.75);

    private static string[] Words(string text) =>
        [.. text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Where(token => token.Any(char.IsLetterOrDigit))];

    /// <summary>Okuma ekrandakinin eksik hâli mi: sözcükleri (biri tanınmayabilir) ekrandakinde sırasıyla geçiyor.</summary>
    internal static bool IsPartOf(string reading, string shown)
    {
        var part = reading.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var whole = shown.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (part.Length == 0 || part.Length >= whole.Length) return false;
        int at = 0, misses = 0;
        foreach (var word in part)
        {
            var found = Array.FindIndex(whole, at, w => Matches(w, word));
            if (found < 0) { if (++misses > 1) return false; continue; }
            at = found + 1;
        }
        return misses < part.Length;
    }

    /// <summary>
    /// Okumanın bütün sözcükleri ekrandakinde geçiyor ama ekrandakinin bir sözcüğü kayıp (simge onun yerine okunmuş).
    /// </summary>
    internal static bool LosesWords(string reading, string shown)
    {
        var have = Words(reading);
        var whole = Words(shown);
        return have.Length > 0 && whole.Any(word => !have.Any(w => Matches(w, word))) && have.All(word => whole.Any(w => Matches(w, word)));
    }

    /// <summary>
    /// Okumadan çevrilecek parçalar: kumanda ipuçları, yazı tanıma çöpleri ve harfsiz göstergeler atılır; satırlar
    /// yukarıdan aşağı parçalara toplanır. Yazının içindeki kumanda simgeleri <paramref name="frame"/>'den (okunan alan)
    /// kesilir; çeviride yerleri korunur.
    /// </summary>
    /// <param name="auto">Otomatik bulunmuş alan: her yazı grubu (tek grup da) blok olur ve özgün stili çıkarılır.</param>
    /// <param name="menu">Otomatik alan menüde: satır yükseklikleri farklı olabilir (başlık, etiket).</param>
    /// <param name="styled">
    /// Ek alan (oyunun hazır alanı <see cref="GameAreaPresets"/> ya da kullanıcının alanı, #1324): otomatik alan gibi her grup kendi bloğu, özgün stilinde; saat ve
    /// sayaç ("12:00 pm") çevrilmez. Önceden hazır alanın çevirisi tek siyah kutuda görev resminin de üstünü örtüyordu (#856).
    /// </param>
    /// <param name="screen">Bütün kare: verilirse çizim kipi ve boş alan onda ölçülür (<paramref name="frame"/> yalnız okunan
    /// alandır; #1339).</param>
    internal static Candidate MakeCandidate(Reading reading, CropRegion region, Frame? frame = null, bool menuRows = false, bool phone = false,
                                            bool auto = false, bool menu = false, bool styled = false, ScreenTextKind? kind = null,
                                            Frame? screen = null, bool beside = true, ReadTally? tally = null)
    {
        styled = (auto || styled) && !phone;
        // Süzgeçlerin attığı satırlar sayılır (#1774 tanısı); çağıran okumadan önceki süzgeçleri (telefon, altyazı, tuş
        // çubuğu) kendisi sayıp verebilir. Davranış değişmez.
        tally ??= new ReadTally(reading.Lines.Count);
        // Ekran yazısı (otomatik alan, oyunun hazır yardım/mesaj alanı): simge ve bozuk okuma süzgeçleri menü durumundan
        // bağımsız (#1365 beta.105: menü düşünce "KM Collect…", "ocdich for the onurn Ape" geçip motora gidiyordu).
        var screenText = auto || kind is ScreenTextKind.Help or ScreenTextKind.Phone;
        var marked = frame is null || phone ? reading.WithButtonIcons() : reading.WithButtonIcons(frame, monochrome: auto);
        // Menü şeridinin sekmeleri tek satır okunsa da ayrı satırlardır (#859); kutular alana oranlı.
        var aspect = (region.Right - region.Left) * 16 / Math.Max(1e-6, (region.Bottom - region.Top) * 9);
        // Otomatik alanda (menü, kontrol şeması) tuşlu etiketler ("HOLSTER (L1)", "SELECT (✕)") yazının kendisidir, atılmaz.
        // Otomatik alanda ürün/ambalaj yazısı (bira kutusu, süt kartonu; sahnede, desenli zeminde) ekran yazısı değildir
        // (PackageText, Sinan Bey beta.101: buzdolabındaki ambalajların yazıları ürünlerin üstüne çiziliyordu).
        var unpacked = (auto ? marked : marked.WithoutButtonPrompts()).WithoutOcrNoise(phone);
        tally.Dropped("çöp", marked.Lines, unpacked.Lines);
        var cleaned = (auto && !phone && kind != ScreenTextKind.Phone
            ? PackageText.Filter(unpacked, new TextBox(region.Left, region.Top, region.Right, region.Bottom), PackageText.Sampler(frame)).Kept
            : unpacked).Lines;
        tally.Dropped("paket etiketi", unpacked.Lines, cleaned);
        // Otomatik alanda aynı satırın yan yana okunan parçaları (simgeden, renkli addan bölünen cümle) tek satırdır.
        // Kartın yanındaki harita işaretinin uzaklığı yazı tanımada kartın satırına katılmışsa ayrılır (#1391 beta.115).
        var lines = (auto && !phone ? JoinedPieces([.. cleaned.Select(line => WithoutEdgeDistance(line, aspect))], aspect) : cleaned)
            // Menü satırının başındaki görev simgesi ("KM", "KK"; daire içinde harfler) yazı değildir (#1365).
            // Kullanıcının kendi ek alanında da (#1606: "Kk Find The Effigies" → "Kk Ağaç Heykelleri Arama", simge örtülüyordu).
            .Select(line => screenText || styled ? ScreenTranslation.WithoutBadge(line) : line)
            .SelectMany(line => phone ? [line] : ScreenTranslation.MenuPieces(line, aspect, frame))
            // Bölünmeyen sekme şeridi arayüz sözlüğüyle bölünür ("JASON LUCIA MAP BRIEF PROGRESS", #1375).
            .SelectMany(line => auto && !phone ? ScreenTranslation.GlossaryPieces(line) : [line])
            .Where(line => tally.Keep("sözcük değil", line.Text, ScreenTranslation.IsWords(line.Text)))
            .Where(line => tally.Keep("saat", line.Text, !styled || !ScreenTranslation.IsClock(line.Text)))
            // Otomatik alanda yayın katmanı (logo, alan adı, "Canlı") ve karenin kenarında kesilmiş tek sözcük atılır.
            // Menüde alanın kenarında kesilmiş satır da atılır (CutAtAreaEdge).
            .Where(line => tally.Keep("kenar", line.Text, !auto || !(ScreenTextNoise.IsOverlay(line.Text) || CutAtEdge(line)
                                      || (menu && !phone && CutAtAreaEdge(line, region)))))
            // Ekran yazısında güveni düşük okuma, sözlükte karşılığı yoksa atılır ("1 Мар" güven 0,3 ama sözlükte "Map").
            .Where(line => tally.Keep("düşük güven", line.Text,
                !screenText || !(line.Confidence < 0.5 && UiCommands.TranslateLabelLoosely(IconText.Plain(line.Text)) is null)))
            .OrderBy(line => line.Box?.Top ?? 0)
            .ToList();
        // Hazır alanın kenarından taşan yazı yarım çevrilmez (#1391, #1385): mesaj alanında sol kenara değen kesik satır ve
        // onunla aynı paragrafın satırları (PresetCut), yardım alanında alt kenarın dışına süren liste (ListCutAtAreaBottom).
        if (!auto && !phone && kind == ScreenTextKind.Phone)
        {
            var edgeCut = PresetCut(lines, region);
            lines = [.. lines.Where((line, i) => tally.Keep("kenar", line.Text, !edgeCut[i]))];
        }
        if (!auto && !phone && kind == ScreenTextKind.Help && ListCutAtAreaBottom(lines, region))
        {
            foreach (var line in lines) tally.Drop("kenar", line.Text);
            lines = [];
        }
        // Menüde güveni düşük okunan satır (bozuk okuma: "scarch rol the onuin Ape", "AUD MARNER") çeviri motoruna gitmez;
        // satır bu okumada yok sayılır, gösterilen çevirisi yerinde kalır, temiz okumada çevrilir (#1365).
        List<string> unsure = [];
        if (screenText)
        {
            unsure = [.. lines.Where(ScreenTextNoise.IsUnsure).Select(line => line.Text)];
            foreach (var line in unsure) tally.Drop("emin değil", line);
            lines.RemoveAll(ScreenTextNoise.IsUnsure);
        }
        // Aynı yazının iki okunuşu tek satır kalır; satırın başındaki/sonundaki simge kutunun dışında kalır (#827; "Ekranı
        // çevir" ile aynı). Telefon alanı girmez.
        // Kenardaki kumanda simgesi ("RECENTER L3") çeviriye girmez, görünür kalır (#860).
        // Otomatik alanda etiketin sonuna tuş simgesinden okunan tek harf ("RADIO CONTROLS f") çeviriye girmez (#1362).
        if (!phone)
            lines = [.. ScreenTranslation.WithoutDuplicateLines([.. lines.Select(ScreenTranslation.WithoutEdgeMarks)
                .Select(ScreenTranslation.WithoutEdgeIcons)
                .Select(line => line with { Text = auto ? UiCommands.WithoutKeyGlyph(line.Text) : UiCommands.WithoutCommandGlyph(line.Text) })])];
        var paragraphs = ScreenTranslation.Paragraphs(lines);
        var place = new TextBox(region.Left, region.Top, region.Right, region.Bottom);
        var boxes = lines.Where(line => line.Box is not null).Select(line => line.Box!.Value).ToList();
        TextBox? box = boxes.Count == 0 ? null : boxes.Skip(1).Aggregate(boxes[0], (a, b) => a.Union(b)).PlacedIn(place);
        var height = region.Bottom - region.Top;
        var heights = boxes.Select(b => (b.Bottom - b.Top) * height).Order().ToList();
        double? lineHeight = heights.Count == 0 ? null : heights[heights.Count / 2];
        var icons = ScreenTranslation.ParagraphIcons(lines);
        // Alanda birbirinden ayrı duran yazılar (başlık ile ayrı sütundaki hedef, alt alta iki bildirim) "Ekranı çevir"deki
        // gibi gruplanır; her grubun çevirisi TV'de kendi yerine konur. Tek grupta (ya da yeri bilinmeyen satır varsa)
        // eskisi gibi tek kutu. Anahtar grup yapısını da içerir: aynı yazı farklı gruplanırsa bloklar yeniden kurulur.
        IReadOnlyList<Block>? blocks = null;
        var key = TextKey(paragraphs);
        // Görev kartı her alanda kendi parçalarına ayrılır (başlık, açıklama): hazır ya da kullanıcının alanında da başlık
        // açıklamaya katılıp ikisi tek kutuda, görev resminin üstünde çiziliyordu (#856).
        var cards = !phone && lines.Count > 0 && boxes.Count == lines.Count
            ? CouchSubs.Core.MissionCard.Find(lines, place) : [];
        var groups = (phone || styled || lines.Count > 1) && boxes.Count == lines.Count
            ? (phone ? GamePhoneText.Groups(reading) : styled ? AutoGroups(lines, menuRows, menu, cards) : CardGroups(lines, menuRows, cards)) : [];
        if (((phone || styled) && groups.Count > 0) || groups.Count is > 1 and < ScreenTranslation.MaxGroups)
        {
            paragraphs = [.. groups.SelectMany(group => group.Paragraphs)];
            icons = [.. groups.SelectMany(group => group.Icons
                ?? [.. group.Paragraphs.Select(_ => (IReadOnlyList<IconSlot>)[])])];
            var list = new List<Block>(groups.Count);
            var start = 0;
            foreach (var group in groups)
            {
                var style = phone && frame is not null ? GamePhonePalette.Sample(frame, group.Box) : null;
                TextLook? look = null;
                if (styled && frame is not null)
                {
                    // Çeviri özgün yazının stilinde çizilsin: renkler, kalınlık, dar aile, hiza, büyük harf.
                    var own = lines.Where(line => Inside(line.Box!.Value, group.Box)).ToList();
                    (style, look) = TextStyleSampler.Sample(frame, group.Box, own, string.Join(' ', group.Paragraphs));
                }
                list.Add(new Block(start, group.Paragraphs.Count, group.Box.PlacedIn(place), group.LineHeight * height, style, look,
                                   phone ? group.Phone : null) { Rows = group.Rows });
                start += group.Paragraphs.Count;
            }
            if (styled) list = AlignByNeighbours(list);
            // Yerinde birebir çizim: örtü kutusu, zemin/degrade, satır aralığı, boş alan ve grup bütün karede ölçülür
            // (screen; yoksa okunan alanın karesinde, alan koordinatında, sonra karedeki yere taşınır). Okuma turunda bir kez
            // (her karede değil). Okunan alan yazının karolarından yalnız bir karo geniştir: yanına yazmanın boş alanı alanın
            // kenarında bitiyordu; GTA 6 duraklatma menüsünde en uzun satır ("Photo Studio") sağa sığmayıp örtülüyor, ayrı
            // alana düşen "Settings" altına yazılıyordu (#1339). Ortak deneme kareleri de bütün karede ölçer. Mac ve Android aynı.
            if (styled && frame is not null)
            {
                var measured = screen ?? frame;
                var painted = Enumerable.Range(0, list.Count).Where(i => list[i].Style is not null && list[i].Look is not null).ToList();
                var kinds = InPlaceKinds([.. painted.Select(i => PaintKind(groups[i], lines, cards, kind))], beside, fixedArea: !auto);
                var targets = painted.Select((i, n) =>
                {
                    var group = groups[i];
                    var block = list[i];
                    var rows = group.Paragraphs.Count > 1 ? Math.Max(2, group.Rows) : group.Rows;
                    var joined = string.Join(' ', group.Paragraphs);
                    return new TextPainter.Target(screen is null ? group.Box : group.Box.PlacedIn(place),
                                                  screen is null ? group.LineHeight : group.LineHeight * height, rows,
                                                  block.Style!.Background, block.Style.Foreground,
                                                  block.Look!.Upper, block.Look.Align, TextPainter.WordCount(joined),
                                                  kinds[n],
                                                  // Bilinen tuş çubuğu komutu ("MOVE HANDS", simgesi okunmamış; #1606) da tuş istemidir.
                                                  joined.Contains(ButtonIcons.Marker) || ButtonPrompts.IsPrompt(IconText.Plain(joined))
                                                      || UiCommands.TranslateCommand(joined) is not null);
                }).ToList();
                var paints = TextPainter.Paints(targets, measured)
                    .Select(paint => beside ? paint : CoveredInPlace(paint))
                    .Select(paint => paint.Portrait is { } face ? paint with { PortraitImage = TextPainter.PortraitImage(face, measured) } : paint)
                    .ToList();
                for (var k = 0; k < painted.Count && k < paints.Count; k++)
                {
                    var block = list[painted[k]] with { Paint = screen is null ? paints[k].PlacedIn(place) : paints[k] };
                    // Kutunun ucunda simge varsa yazı simgeye yaslanır (#1266: "SEÇ" tuş simgesinin yanında).
                    if (paints[k].IconSide is { } side && block.Look is { } look) block = block with { Look = look with { Align = side } };
                    // Simgesi kutuya katılan kısa etiketin dar yazısı simgesiz harf genişliğiyle yeniden ölçülür (#1360).
                    var own = groups[painted[k]];
                    if (paints[k].IconSide is not null && block.Look is { Condensed: false } plain && own.Paragraphs.Count == 1
                        && block.Paint?.Cover is { } cover)
                    {
                        var width = (cover.Right - cover.Left) / Math.Max(1e-9, region.Right - region.Left) * frame.Width;
                        var characters = TextStyleSampler.Characters(IconText.Plain(own.Paragraphs[0]));
                        block = block with
                        {
                            Look = plain with
                            {
                                Condensed = TextStyleSampler.IsCondensed(width, own.LineHeight * frame.Height, characters),
                            },
                        };
                    }
                    list[painted[k]] = block;
                }
                list = CondensedTogether(list);
            }
            // Görev/hedef satırı altyazıdan ve öbür ekran yazılarından ayrı görünür: koyu kehribar kutu, başında hedef imi
            // (MissionLine.Style, MissionLine.Marker). Yerinde birebir çizim (örtü/yanına yazma) uygulanmaz; kutu görevin
            // kendi yerindedir (#1273). TV ve dört platformun önizlemesi bunu öğenin zemininden çizer (Mac/Android aynı).
            if (kind == ScreenTextKind.Mission)
                list = [.. list.Select(block => block with { Mission = true, Style = MissionLine.Style, Paint = null })];
            blocks = list;
            key = TextKey(paragraphs) + "|" + string.Join(',', list.Select(block => block.Count));
        }
        IReadOnlyList<IReadOnlyList<IconSlot>>? cut = frame is null || icons.All(list => list.Count == 0) ? null
            : [.. icons.Select(list => ButtonIcons.WithImages(list, frame))];
        if (phone && paragraphs.Count > 0)
            key = string.Join('\n', paragraphs) + (blocks is null ? "" : "|" + string.Join(',', blocks.Select(block => block.Count)));
        var missionCard = cards.Any(card =>
        {
            var own = card.All.Select(i => lines[i].Box!.Value).ToList();
            return !CouchSubs.Core.MissionCard.InHelpCorner(own.Skip(1).Aggregate(own[0], (a, b) => a.Union(b)).PlacedIn(place));
        });
        return new Candidate(paragraphs, box, lineHeight, key, cut, blocks)
        {
            Text = TextKey(paragraphs), MissionCard = missionCard, Unsure = unsure,
            CardTrace = phone ? null : CouchSubs.Core.MissionCard.Trace(lines, cards, groups, place),
            Tally = tally,
        };
    }

    /// <summary>
    /// Otomatik alanın grupları: kısa etiket satırları (menü satırı, tuş etiketi) her biri kendi bloğudur; stili (seçili
    /// satırın ters rengi) satır başına çıkarılır. Uzun yazı satırları eskisi gibi paragraflara toplanır.
    /// </summary>
    /// <remarks>
    /// <paramref name="cards"/>: satırlardaki görev kartları (<see cref="CouchSubs.Core.MissionCard.Find"/>); kartın parçaları
    /// kendi bloklarıdır (başlık, alt başlık, açıklama, ayrıntı), kalan satırlar her zamanki gibi.
    /// </remarks>
    internal static List<ScreenTranslation.Group> AutoGroups(List<TextLine> lines, bool menuRows, bool menu = false,
                                                            IReadOnlyList<CouchSubs.Core.MissionCard.Card>? cards = null)
    {
        // Gruplar önce birlikte kurulur. Bütün satırları kısa etiket olan grup (menü, tuş çubuğu) satır satır blok olur;
        // uzun satırı olan grup paragraf kalır, baştaki BÜYÜK HARF başlığı ayrı blok olur ("ROB VICKI'S BOSS" + gövde; gövdenin
        // kısa son satırı "cash. Meet her at Delights." ayrı çevrilmiyordu).
        var result = (cards ?? []).SelectMany(card => CouchSubs.Core.MissionCard.Groups(card, lines)).ToList();
        var taken = (cards ?? []).SelectMany(card => card.All).ToHashSet();
        var rest = Enumerable.Range(0, lines.Count).Where(i => !taken.Contains(i)).Select(i => lines[i]).ToList();
        static ScreenTranslation.Group Single(TextLine line)
        {
            var icons = ScreenTranslation.ParagraphIcons([line]);
            return new ScreenTranslation.Group(ScreenTranslation.Paragraphs([line]), line.Box!.Value,
                line.Box!.Value.Bottom - line.Box!.Value.Top, icons.Any(list => list.Count > 0) ? icons : null);
        }
        foreach (var group in ScreenTranslation.GroupsFromLines(rest, menuRows))
        {
            var members = rest.Where(line => Inside(line.Box!.Value, group.Box)).OrderBy(line => line.Box!.Value.Top).ToList();
            if (members.Count == 0) { result.Add(group); continue; }
            if (members.All(IsLabelLine))
            {
                // Kısa satırlara sarılmış cümle tek paragraftır; öbür satırlar satır satır (WrappedRun).
                var run = WrappedRun(members) ?? [];
                result.AddRange(members.Where((_, i) => !run.Contains(i)).Select(Single));
                if (run.Count > 0) result.AddRange(ScreenTranslation.GroupsFromLines([.. run.Select(i => members[i])], menuRows));
                continue;
            }
            var body = members;
            if (members.Count >= 2 && IsLabelLine(members[0]) && TextStyleSampler.IsUpper(members[0].Text))
            {
                result.Add(Single(members[0]));
                body = members.Skip(1).ToList();
            }
            // Arayüz yazısı perspektifsizdir: menü dışında satır yükseklikleri ±%15'ten çok farklı paragraf (eğik ya da
            // ölçekli dünya yazısı: poster, tabela) çevrilmez.
            // Kısa satırlar (etiket kadar) sayılmaz: sarılmış cümlenin kısa son satırı ve kısa satırlara sarılmış cümle
            // (WrappedSentence) yazı tanımada daha alçak okunabilir (Mac ve Android ile aynı).
            var heights = body.Where(line => !IsLabelLine(line)).Select(line => line.Box!.Value.Bottom - line.Box!.Value.Top).ToList();
            if (!menu && heights.Count >= 2 && heights.Max() > heights.Min() * (1.15 / 0.85)) continue;
            result.AddRange(body.Count == members.Count ? [group] : ScreenTranslation.GroupsFromLines(body, menuRows));
        }
        return ReadingOrder(result);
    }

    /// <summary>
    /// Grupların okuma sırası (#1372): tek satırlık gruplar dikeyde en az yarısı örtüşüyorsa aynı satırdadır, satır içi
    /// soldan sağa, satırlar yukarıdan aşağı. Önceden yalnız üst kenara göre diziliyordu: sekme şeridinde üst kenar seçili
    /// sekmenin rengi, uçtaki simge ve okuma oynamasıyla bir iki nokta oynuyor, sekmeler her karede başka sırada diziliyor;
    /// anahtar değişip çeviri yeniden kuruluyor, şerit yanıp sönüyordu. Çok satırlı grup (paragraf) satıra katılmaz;
    /// eşitlikte özgün sıra korunur. Mac ve Android aynı.
    /// </summary>
    internal static List<ScreenTranslation.Group> ReadingOrder(IReadOnlyList<ScreenTranslation.Group> groups)
    {
        static bool Single(ScreenTranslation.Group group) => group.Paragraphs.Count == 1 && group.Rows <= 1;
        static bool SameRow(TextBox a, TextBox b) =>
            Math.Max(0, Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top)) >= 0.5 * Math.Min(a.Bottom - a.Top, b.Bottom - b.Top);
        var sorted = groups.Select((group, index) => (Group: group, Index: index))
            .OrderBy(item => item.Group.Box.Top).ThenBy(item => item.Group.Box.Left).ThenBy(item => item.Index).ToList();
        var rows = new List<List<(ScreenTranslation.Group Group, int Index)>>();
        foreach (var item in sorted)
        {
            var row = Single(item.Group)
                ? rows.FirstOrDefault(r => r.All(other => Single(other.Group)) && r.Any(other => SameRow(other.Group.Box, item.Group.Box)))
                : null;
            if (row is not null) row.Add(item);
            else rows.Add([item]);
        }
        return [.. rows.SelectMany(row => row.OrderBy(item => item.Group.Box.Left).ThenBy(item => item.Index).Select(item => item.Group))];
    }

    /// <summary>Kullanıcının alanında görev kartının parçaları kendi gruplarıdır, kalan satırlar her zamanki gibi.</summary>
    private static List<ScreenTranslation.Group> CardGroups(List<TextLine> lines, bool menuRows, IReadOnlyList<CouchSubs.Core.MissionCard.Card> cards)
    {
        var taken = cards.SelectMany(card => card.All).ToHashSet();
        var rest = Enumerable.Range(0, lines.Count).Where(i => !taken.Contains(i)).Select(i => lines[i]).ToList();
        return [.. cards.SelectMany(card => CouchSubs.Core.MissionCard.Groups(card, lines))
            .Concat(ScreenTranslation.GroupsFromLines(rest, menuRows)).OrderBy(group => group.Box.Top)];
    }

    /// <summary><see cref="WrappedRun"/>: sarılmış kısa satırların birlikte en az bu kadar sözcüğü olur.</summary>
    internal const int WrappedWords = 6;
    /// <summary><see cref="WrappedRun"/>: dizinin iki satırı arasında en çok satır boyunun bu katı boşluk.</summary>
    internal const double WrappedGap = 1.0;

    /// <summary>
    /// Kısa satırlara sarılmış cümle (#1555, #1385, Android beta.115, GTA 6 haritasının dar kartı): satırların hepsi kısa
    /// etiket kadar (<see cref="ScreenTranslation.MenuLabelWords"/>) olsa da alt alta (yatayda örtüşen, satır aralığından
    /// yakın) satırlar cümle bitmeden sürüyor, birlikte cümle gibi yazılmış (<see cref="CouchSubs.Core.MissionCard.SentenceCased"/>,
    /// en az <see cref="WrappedWords"/> sözcük) ve en az bir satır, üstündeki bitmemiş cümlenin küçük harfle süren devamı.
    /// Kartın başlığı o okumada okunmayınca kart tanınmıyor, açıklamanın her satırı menü satırı gibi ayrı blok oluyor, ayrı
    /// ayrı çevrilip ("bir bulucu ücreti ödemek", "okyanus katında,") dört küçük kutuda çiziliyordu. Dizi cümle bitince,
    /// BÜYÜK HARFLİ satırda ya da uzak satırda biter; başlık, yandaki sütun ("SOUVENIR") ve alttaki etiket ("STYLE") diziye
    /// girmez, satır satır kalır. Menü sütunu ("Retry Checkpoint", "Restart Mission") ve tuş etiketleri ("ADD MARKER")
    /// cümle değildir. Dizinin satırlarının sırası (<paramref name="lines"/> içinde); yoksa null. Mac/iPhone ve Android aynı;
    /// ortak deneme dosyası core/Tests/CouchSubsCoreTests/Fixtures/wrapped-card.json.
    /// </summary>
    internal static List<int>? WrappedRun(IReadOnlyList<TextLine> lines)
    {
        bool Caps(int i) => lines[i].Text.Any(char.IsLetter) && !lines[i].Text.Any(char.IsLower);
        static double Height(TextBox box) => box.Bottom - box.Top;
        string Trimmed(int i) => lines[i].Text.Trim();
        var sorted = Enumerable.Range(0, lines.Count).Where(i => lines[i].Box is not null).OrderBy(i => lines[i].Box!.Value.Top).ToList();
        for (var position = 0; position < sorted.Count; position++)
        {
            if (Caps(sorted[position])) continue;
            List<int> run = [sorted[position]];
            foreach (var next in sorted.Skip(position + 1))
            {
                var above = lines[run[^1]].Box!.Value;
                var below = lines[next].Box!.Value;
                if (SubtitleStabilizer.EndsSentence(Trimmed(run[^1]))) break;
                var tall = Math.Max(Height(above), Height(below));
                if (below.Top - above.Bottom > tall * WrappedGap) break;
                var overlap = Math.Min(below.Right, above.Right) - Math.Max(below.Left, above.Left);
                if (overlap <= 0 || overlap < 0.5 * Math.Min(below.Right - below.Left, above.Right - above.Left)) continue;
                if (below.Top < above.Bottom - 0.5 * Height(above) || Caps(next)
                    || tall > Math.Min(Height(above), Height(below)) * 1.6) break;
                run.Add(next);
            }
            if (run.Count < 2 || !CouchSubs.Core.MissionCard.SentenceCased(string.Join(" ", run.Select(Trimmed)), WrappedWords)) continue;
            if (run.Zip(run.Skip(1)).Any(pair => lines[pair.Second].Text.FirstOrDefault(char.IsLetter) is var first && char.IsLower(first)
                                               && !SubtitleStabilizer.EndsSentence(Trimmed(pair.First))))
                return run;
        }
        return null;
    }

    private static bool IsLabelLine(TextLine line) =>
        line.Text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length <= ScreenTranslation.MenuLabelWords;

    /// <summary>
    /// Tek satırlık etiketin hizası komşularından: sağ kenarı başka etiketlerle hizalıysa (kol resminin solundaki tuş
    /// etiketleri) sağa, sol kenarı hizalıysa sola, ortası hizalıysa ortaya yaslıdır.
    /// </summary>
    internal static List<Block> AlignByNeighbours(List<Block> blocks)
    {
        const double tolerance = 0.012;
        var result = new List<Block>(blocks.Count);
        foreach (var block in blocks)
        {
            if (block.Look is not { } look || block.Count > 1) { result.Add(block); continue; }
            var others = blocks.Where(other => !ReferenceEquals(other, block)).ToList();
            var left = others.Count(other => Math.Abs(other.Box.Left - block.Box.Left) < tolerance);
            var right = others.Count(other => Math.Abs(other.Box.Right - block.Box.Right) < tolerance);
            var center = others.Count(other => Math.Abs((other.Box.Left + other.Box.Right) / 2 - (block.Box.Left + block.Box.Right) / 2) < tolerance);
            var align = right > left && right >= center ? "right" : center > left && center > right ? "center" : left > 0 ? "left" : ScreenFit.LoneAlign(block.Box, block.Rows) ?? look.Align;
            result.Add(block with { Look = look with { Align = align } });
        }
        return result;
    }

    /// <summary>Satır alanın sol kenarına (karenin kenarı değilse) <see cref="AreaEdgeTiles"/> karodan yakın değiyor (hazır mesaj alanı, #1391).</summary>
    internal static bool CutAtAreaLeftEdge(TextLine line, CropRegion region)
    {
        if (line.Box is not { } box || region.Left <= 0.001 || region.Right - region.Left <= 0) return false;
        return box.Left <= AreaEdgeTiles / ScreenTextDetector.Columns / (region.Right - region.Left);
    }

    /// <summary>
    /// Hazır mesaj alanında çevrilmeyecek satırlar: sol kenara değen kesik satır (<see cref="CutAtAreaLeftEdge"/>) ve onunla
    /// aynı paragrafın satırları. #1385 (Android beta.111, GTA 6 haritasının görev kartı "Behind on Payments"): kartın sağ
    /// yarısı mesaj alanına taşıyor, alan cümleleri kenarından kesiyordu; "cklace as" kesik sayılsa da üstündeki "motel room."
    /// sözcük arasından kesildiği için kenara değmiyor, tek başına "Motel odası." diye çevrilip açıklamanın ortasına küçük bir
    /// örtüyle biniyordu, İngilizcenin geri kalanı açıkta kalıyordu. Kesik satırın hemen altında ya da üstünde
    /// (<see cref="CutColumnGap"/> satır boyu) duran ve alanın sol kenarından en çok <see cref="CutColumnIndent"/> satır boyu
    /// içeride başlayan satır aynı paragrafın parçasıdır, o da çevrilmez. Mac/iPhone (presetCut) ve Android aynı.
    /// </summary>
    internal static bool[] PresetCut(IReadOnlyList<TextLine> lines, CropRegion region)
    {
        var cut = lines.Select(line => CutAtAreaLeftEdge(line, region)).ToArray();
        if (!cut.Contains(true)) return cut;
        // Satır boyu alanın yüksekliğine oranlı; sol kenardan uzaklık genişliğine. Oran alanın en/boy oranıyla çevrilir.
        var aspect = (region.Right - region.Left) * 16 / Math.Max(1e-6, (region.Bottom - region.Top) * 9);
        var changed = true;
        while (changed)
        {
            changed = false;
            for (var i = 0; i < lines.Count; i++)
            {
                if (cut[i] || lines[i].Box is not { } box) continue;
                var joins = Enumerable.Range(0, lines.Count).Any(j =>
                {
                    if (!cut[j] || lines[j].Box is not { } other) return false;
                    var height = Math.Max(box.Bottom - box.Top, other.Bottom - other.Top);
                    var gap = Math.Max(box.Top - other.Bottom, other.Top - box.Bottom);
                    return gap <= CutColumnGap * height && box.Left <= CutColumnIndent * height / aspect;
                });
                if (joins)
                {
                    cut[i] = true;
                    changed = true;
                }
            }
        }
        return cut;
    }

    /// <summary><see cref="PresetCut"/>: kesik satırla aynı paragraf sayılan satırın ona dikey uzaklığı (satır boyu cinsinden).</summary>
    internal const double CutColumnGap = 1.0;
    /// <summary><see cref="PresetCut"/>: aynı paragraf sayılan satırın alanın sol kenarından en çok bu kadar içeride başlaması (satır boyu).</summary>
    internal const double CutColumnIndent = 2.0;

    /// <summary>
    /// Hazır yardım alanında alanın alt kenarına (karenin kenarı değilse) dayanan liste: en az üç satırlık, aynı sütunda, eşit
    /// aralıklı (<see cref="Reading.ListPitch"/>..<see cref="Reading.ListMaxPitch"/>, <see cref="Reading.ListSpread"/>) liste
    /// okumanın en alttaki yazısına iniyor ve son satırın altında alanın kenarına bir aralıktan az yer kalıyor; liste alanın
    /// dışında sürüyor. #1385 (GTA 6 haritası, Hikâye listesi): sol üstteki yardım alanı listenin yalnız ilk üç satırını
    /// okuyup çeviriyordu ("Ambulansı çek", "Ödemeler Gecikmiş"), altındakiler İngilizce kalıyordu. Yarım liste çevrilmez;
    /// listenin tamamı otomatik ekran yazısında okunur. Yardım kutusunun satırları bitişiktir, liste sayılmaz. Mac/iPhone ve
    /// Android aynı.
    /// </summary>
    internal static bool ListCutAtAreaBottom(IReadOnlyList<TextLine> lines, CropRegion region)
    {
        if (region.Bottom >= 0.999) return false;
        var rows = lines.Where(line => line.Box is not null && line.Text.Any(char.IsLetter)).OrderBy(line => line.Box!.Value.Top).ToList();
        if (rows.Count < 3) return false;
        var lowest = rows.Max(line => line.Box!.Value.Bottom);
        var heights = rows.Select(line => line.Box!.Value.Bottom - line.Box!.Value.Top).Order().ToList();
        var height = heights[heights.Count / 2];
        if (height <= 0) return false;
        static bool Column(TextBox a, TextBox b)
        {
            var overlap = Math.Min(a.Right, b.Right) - Math.Max(a.Left, b.Left);
            return overlap > 0 && overlap >= 0.5 * Math.Min(a.Right - a.Left, b.Right - b.Left);
        }
        for (var start = 0; start < rows.Count; start++)
        {
            List<int> run = [start];
            double? first = null;
            while (true)
            {
                var current = run[^1];
                var next = Enumerable.Range(current + 1, rows.Count - current - 1)
                    .Where(k => Column(rows[current].Box!.Value, rows[k].Box!.Value)).Select(k => (int?)k).FirstOrDefault();
                if (next is not { } n) break;
                var pitch = rows[n].Box!.Value.Top - rows[current].Box!.Value.Top;
                if (pitch < Reading.ListPitch * height || pitch > Reading.ListMaxPitch * height) break;
                if (first is { } f && Math.Max(pitch, f) > Reading.ListSpread * Math.Min(pitch, f)) break;
                first ??= pitch;
                run.Add(n);
            }
            if (run.Count < 3 || first is not { } step) continue;
            var last = rows[run[^1]].Box!.Value;
            if (last.Bottom >= lowest - 1e-9 && 1 - last.Bottom < step) return true;
        }
        return false;
    }

    /// <summary><see cref="CutAtAreaEdge"/> payı (karo genişliği cinsinden).</summary>
    internal const double AreaEdgeTiles = 0.25;

    /// <summary>
    /// Menüdeki otomatik alanın sol ya da sağ kenarına (karenin kenarı değilse) <see cref="AreaEdgeTiles"/> karodan yakın
    /// değen satır alanın dışına taşıyor: uzun satırın bir parçasıdır. Alan yazının karolarından bir karo geniş tutulur;
    /// içindeki yazı kenara değmez. Sinan Bey beta.100 (3381-3383): yarım okunan satırın kalan parçası ayrı blok sanılıp
    /// yanına küçük kutuyla çevriliyordu ("Delik", "bunun bedelini ödemek!"). Kesik satır çevrilmez; bütün okunduğu alanda
    /// çevrilir (Mac/iPhone, Android ile aynı).
    /// </summary>
    internal static bool CutAtAreaEdge(TextLine line, CropRegion region)
    {
        if (line.Box is not { } box) return false;
        var width = region.Right - region.Left;
        if (width <= 0) return false;
        var margin = AreaEdgeTiles / ScreenTextDetector.Columns / width;
        return (region.Left > 0.001 && box.Left <= margin) || (region.Right < 0.999 && box.Right >= 1 - margin);
    }

    /// <summary><see cref="WithoutEdgeDistance"/>: uzaklık ile satırın kalanı arasındaki en dar boşluk (satır yüksekliğine oranla).</summary>
    internal const double DistanceGap = 0.3;

    /// <summary><see cref="WithoutEdgeDistance"/>: satırın ucunda ayrılan parçanın en çok sözcüğü (uzaklık ve işaret kırıntısı).</summary>
    internal const int EdgeDistanceWords = 3;

    /// <summary>
    /// Satırın başında ya da sonunda, kalanından en az <see cref="DistanceGap"/> satır boyu boşlukla ayrı duran harita uzaklığı
    /// (<see cref="ScreenTranslation.IsMapDistance"/>; bir iki sözcük: "1.00km", "402 m", "km") satırdan çıkarılır; kutu kalan
    /// sözcüklerin kutusudur. #1391 (beta.115, Windows): kartın solundaki işaretin uzaklığı açıklamanın satırıyla aynı hizada
    /// durunca yazı tanıma ikisini tek satır okuyordu ("km When ready, pack up and"); satır kartın sınırından haritaya uzanıyor,
    /// açıklama kart sayılmıyor, örtüsü kartın 38×7'lik yerine 64×10 çiziliyordu (günlük "örtü 64.4×10.1"), Türkçesi kartın
    /// solunda gri kutuda haritanın üstüne taşıyordu. Sözcük kutusu yoksa satıra dokunulmaz. Mac/iPhone ve Android aynı.
    /// #1589 (beta.118, Windows + Xbox): uzaklık işaretin çizgisiyle ("207m-") ya da simgesinden okunan kırıntıyla ("J 207m")
    /// okununca ayrılmıyordu; açıklamanın kutusu kartın solundan haritaya uzanıyor, uzaklığın yüksek kutusu satır boyunu da
    /// büyütüyordu: Türkçesi kartın sol kenarından taşan, "Sadece Jason"dan iri yazılı bir kutuda çiziliyor, "Sadece Jason"
    /// kimi okumada açıklamanın kutusuna katılıyordu. Çizgi/noktalama ve kırıntı (en çok <see cref="EdgeDistanceWords"/>
    /// sözcük) uzaklıkla birlikte ayrılır; kartın satırları kartın sol kenarında ve aynı satır boyunda kalır.
    /// </summary>
    internal static TextLine WithoutEdgeDistance(TextLine line, double aspect)
    {
        if (line.Box is not { } box || line.Words is not { Count: >= 2 } words) return line;
        var height = box.Bottom - box.Top;
        if (height <= 0) return line;
        bool Apart(TextWord left, TextWord right) => (right.Box.Left - left.Box.Right) * aspect >= DistanceGap * height;
        // Uzaklığın yanında işaretin simgesinden okunan kırıntı ("J 207m") da parçanın içindedir (#1589).
        bool Distance(int from, int to)
        {
            var piece = IconText.Plain(string.Join(' ', words.Skip(from).Take(to - from).Select(w => w.Text)))
                .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            var rest = piece.Where(word => !ScreenTranslation.IsMarkerCrumb(word)).ToList();
            return rest.Count is > 0 and <= 2 && ScreenTranslation.IsMapDistance(string.Join(' ', rest));
        }
        int start = 0, end = words.Count;
        for (var k = 1; k <= EdgeDistanceWords && k < words.Count; k++)
            if (Distance(0, k) && Apart(words[k - 1], words[k])) { start = k; break; }
        for (var k = 1; k <= EdgeDistanceWords && end - k > start; k++)
            if (Distance(end - k, end) && Apart(words[end - k - 1], words[end - k])) { end -= k; break; }
        if (start == 0 && end == words.Count) return line;
        var kept = words.Skip(start).Take(end - start).ToList();
        var span = kept.Select(word => word.Box).Aggregate((a, b) => a.Union(b));
        return line with { Text = string.Join(' ', kept.Select(word => word.Text)), Box = span, Words = kept };
    }

    /// <summary><see cref="JoinedPieces"/>: parçalar arası boşluk (satır yüksekliğine oranla); satır içi simge sığar.</summary>
    internal const double PieceGap = 2.5;

    /// <summary>
    /// Aynı satırda yan yana okunan parçalar (dikeyde küçüğün %60'ı örtüşür, yazı boyları 1,3 kattan az farklı, aradaki
    /// boşluk satır yüksekliğinin en çok <see cref="PieceGap"/> katı) soldan sağa tek satır olur; en az birinde küçük harf
    /// olmalı (BÜYÜK HARFLİ sekmeler ve tuş etiketleri ayrı kalır, MenuPieces). Yazı tanıma uzun satırı satır içi simgeden
    /// ya da renkli konuşan adından bölüyor, parçalar ayrı blok olup ayrı ayrı çevriliyordu (Sinan Bey beta.100 3380:
    /// "görmek için", "Ev" yardım paragrafının içine küçük kutularla biniyordu). <paramref name="aspect"/>: alanın
    /// genişlik/yükseklik oranı (Mac/iPhone, Android ile aynı).
    /// </summary>
    internal static IReadOnlyList<TextLine> JoinedPieces(IReadOnlyList<TextLine> lines, double aspect)
    {
        if (lines.Count < 2 || lines.Any(line => line.Box is null)) return lines;
        var rows = new List<TextLine>();
        foreach (var line in lines.OrderBy(line => line.Box!.Value.Left))
        {
            var box = line.Box!.Value;
            var index = rows.FindIndex(row => PieceOf(box, line.Text, row, aspect));
            if (index < 0)
            {
                rows.Add(line);
                continue;
            }
            var row = rows[index];
            var words = row.Words is not null && line.Words is not null ? row.Words.Concat(line.Words).ToList() : null;
            var icons = (row.Icons ?? []).Concat(line.Icons ?? []).ToList();
            double? confidence = row.Confidence is null ? line.Confidence
                : line.Confidence is null ? row.Confidence : Math.Min(row.Confidence.Value, line.Confidence.Value);
            rows[index] = row with
            {
                Text = row.Text + " " + line.Text, Box = row.Box!.Value.Union(box), Words = words,
                Icons = icons.Count == 0 ? null : icons, Confidence = confidence,
            };
        }
        return rows.Count == lines.Count ? lines
            : [.. rows.OrderBy(row => row.Box!.Value.Top).ThenBy(row => row.Box!.Value.Left)];
    }

    /// <summary>
    /// Günlük için blokların çizim kipi ve boyu (kareye oranla yüzde, genişlik×yükseklik): "ikiz 43.8×33.9 (yazı 9.1×3.9)",
    /// "yan 6.3×3.9", "örtü 6.3×3.9". Tuş istemi ekranın altında dev bir ikiz kutuda çiziliyordu (beta.103, TCL Android
    /// TV); sonraki günlük kutunun boyunu gösterir. Mac paintSummary, Android paintSummary aynı.
    /// </summary>
    internal static string? PaintSummary(IEnumerable<Block> blocks)
    {
        static string Size(TextBox b) => string.Format(System.Globalization.CultureInfo.InvariantCulture, "{0:0.0}×{1:0.0}",
            (b.Right - b.Left) * 100, (b.Bottom - b.Top) * 100);
        var parts = blocks.Where(block => block.Paint is not null).Select(block =>
        {
            var paint = block.Paint!;
            return paint.Mode switch
            {
                PaintMode.Twin => $"ikiz {(paint.Twin is { } twin ? Size(twin) : "?")} (yazı {Size(paint.Cover)})",
                PaintMode.Beside => $"yan {(paint.Spot is { } spot ? Size(spot) : "?")}",
                _ => $"örtü {Size(paint.Cover)}",
            };
        }).ToList();
        return parts.Count == 0 ? null : string.Join(", ", parts);
    }

    private static bool PieceOf(TextBox next, string text, TextLine row, double aspect)
    {
        var box = row.Box!.Value;
        double a = next.Bottom - next.Top, b = box.Bottom - box.Top;
        if (Math.Min(a, b) <= 0 || Math.Max(a, b) > 1.3 * Math.Min(a, b)) return false;
        if (Math.Min(next.Bottom, box.Bottom) - Math.Max(next.Top, box.Top) < 0.6 * Math.Min(a, b)) return false;
        if (!text.Any(char.IsLower) && !row.Text.Any(char.IsLower)) return false;
        // Haritadaki uzaklık ("1.13 km", "4 ft") kartın solundaki işaretin yazısıdır, kartın satırıyla aynı hizada dursa da
        // ona katılmaz (#1391 beta.109: açıklamanın satırına katılıp çeviriye "1,13 km kulübü" diye giriyor, örtüsü kartın
        // dışına, işaretin üstüne taşıyor, açıklama bölünüyordu). Mac/iPhone ve Android aynı.
        if (ScreenTranslation.IsMapDistance(IconText.Plain(text)) || ScreenTranslation.IsMapDistance(IconText.Plain(row.Text))) return false;
        // Tuş çubuğu ("◯ Back  ✕ Select"): her parça kendi başına bir istemse ayrı kalır, ayrı küçük etiket olarak çizilir.
        if (ButtonPrompts.IsBarPiece(text) && ButtonPrompts.IsBarPiece(row.Text)) return false;
        var gap = (next.Left - box.Right) * aspect;
        return gap >= -0.5 * Math.Max(a, b) && gap <= PieceGap * Math.Max(a, b);
    }

    /// <summary>
    /// Aynı gruptaki (<see cref="TextPaint.Group"/>: tuş çubuğu, menü sütunu) etiketlerden biri dar yazıysa hepsi dar yazıyla
    /// çizilir: tuş çubuğunda kimi etiket dar, kimi geniş yazı tipiyle çiziliyordu (#1360). Mac ve Android aynı.
    /// </summary>
    internal static List<Block> CondensedTogether(List<Block> blocks)
    {
        var narrow = blocks.Where(block => block.Look?.Condensed == true && block.Paint?.Group is not null)
            .Select(block => block.Paint!.Group!.Value).ToHashSet();
        if (narrow.Count == 0) return blocks;
        return [.. blocks.Select(block =>
            block.Paint?.Group is { } group && narrow.Contains(group) && block.Look is { } look
                ? block with { Look = look with { Condensed = true } }
                : block)];
    }

    /// <summary>
    /// Satır farkı (#1359, #1362): seçim ya da liste kaydında gösterilen satırlardan hangileri kalır.
    /// <list type="bullet">
    /// <item>Yazısı yeni okumada da olan satır (okuma oynamaları aynı yazı sayılır) kalır; yeni yeri o bloktur (Current).
    /// Liste kaymadıysa blok satırın yerinde (satırının en az yarısı örtüşen) olmalı; kaydıysa aynı yazının en yakın yeri.</item>
    /// <item>Yeni okumada olmayan satır (seçili satırın soluk yazısı o tur okunamadı) liste kaymadıysa ve yerinde başka yazı
    /// yoksa yerinde kalır (Current null); liste kaydıysa kalkar.</item>
    /// </list>
    /// Fresh: gösterilen hiçbir satıra denk gelmeyen yeni bloklar. Mac/iPhone ve Android aynı kuralı uygular.
    /// </summary>
    internal static (List<(int Rendered, int? Current)> Kept, List<int> Fresh) CarriedRows(
        IReadOnlyList<ScreenTranslation.Item> rendered, IReadOnlyList<(TextBox Box, string Text)> current, bool listMoved)
    {
        static bool Same(string a, string b)
        {
            var (x, y) = (IconText.Plain(a).Replace('\n', ' '), IconText.Plain(b).Replace('\n', ' '));
            return Matches(TextKey([x]), TextKey([y])) || IsPartOf(x, y) || IsPartOf(y, x);
        }
        static double Rows(TextBox a, TextBox b) =>
            Math.Max(0, Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top)) / Math.Max(1e-9, Math.Min(a.Bottom - a.Top, b.Bottom - b.Top));
        static bool Across(TextBox a, TextBox b) => Math.Min(a.Right, b.Right) > Math.Max(a.Left, b.Left);
        var taken = new HashSet<int>();
        var kept = new List<(int Rendered, int? Current)>();
        for (var r = 0; r < rendered.Count; r++)
        {
            var item = rendered[r];
            var source = item.Source;
            var found = Enumerable.Range(0, current.Count).Where(c =>
                !taken.Contains(c) && Same(current[c].Text, source) && Across(current[c].Box, item.Box)
                && (listMoved || Rows(current[c].Box, item.Box) >= 0.5)).ToList();
            if (found.Count > 0)
            {
                var nearest = found.MinBy(c => Math.Abs(current[c].Box.Top - item.Box.Top));
                taken.Add(nearest);
                kept.Add((r, nearest));
                continue;
            }
            var occupied = current.Any(block => Rows(block.Box, item.Box) >= 0.5 && Across(block.Box, item.Box));
            if (!listMoved && !occupied && source.Any(char.IsLetter)) kept.Add((r, null));
        }
        var fresh = Enumerable.Range(0, current.Count).Where(c => !taken.Contains(c) && current[c].Text.Any(char.IsLetter)).ToList();
        return (kept, fresh);
    }

    /// <summary>
    /// Bu turda okunamayan (yerinde tutulan) satırın stili kendi yerinden, şimdiki kareden yeniden örneklenir: seçim
    /// satırdan ayrılınca çevirisi seçili satırın renginde kalıyordu (#1359). <paramref name="frame"/> okunan alan,
    /// <paramref name="region"/> onun karedeki yeri.
    /// </summary>
    internal static ScreenTranslation.Item Restyled(ScreenTranslation.Item item, Frame frame, CropRegion region)
    {
        if (item.Style is null) return item;
        double w = Math.Max(1e-9, region.Right - region.Left), h = Math.Max(1e-9, region.Bottom - region.Top);
        var local = new TextBox((item.Box.Left - region.Left) / w, (item.Box.Top - region.Top) / h,
                                (item.Box.Right - region.Left) / w, (item.Box.Bottom - region.Top) / h);
        var (surface, _) = TextStyleSampler.Sample(frame, local, [], item.Source);
        var result = item with { Style = surface };
        if (result.Paint is { } paint && paint.Mode == PaintMode.Cover)
            result = result with { Paint = paint with { Background = surface.Background, Background2 = null, Direction = null } };
        return result;
    }

    /// <summary>
    /// Satır farkında yeni beliren satır: çevirisi önbellekte (etiket sözlüğü ya da daha önce çevrilmiş etiket) varsa
    /// hemen çizilir; yoksa null (okuma doğrulanınca çevrilir).
    /// </summary>
    private ScreenTranslation.Item? FreshRow(Block block, string text)
    {
        if (text.Contains(ButtonIcons.Marker)) return null;
        var core = text.Trim();
        string? translation;
        lock (terms) terms.TryGetValue(core, out translation);
        translation ??= TranslatesUiCommands ? UiCommands.TranslateLabelLoosely(core) : null;
        if (translation is null) return null;
        if (block.Look?.Upper == true) translation = TextStyleSampler.TurkishUpper(translation);
        var item = new ScreenTranslation.Item(core, translation, block.Box, block.LineHeight)
        {
            Style = block.Style,
            Look = block.Look,
            Paint = block.Paint,
        };
        return item with { Rows = Math.Max(item.Rows, block.Rows) };
    }

    /// <summary>Adayın blokları: karedeki yeri ve yazısı (bloğun parçaları birleşik).</summary>
    internal static IReadOnlyList<(TextBox Box, string Text)> BlockTexts(Candidate candidate) =>
        [.. (candidate.Blocks ?? []).Select(block =>
        {
            var end = Math.Min(candidate.Paragraphs.Count, block.Start + block.Count);
            return (block.Box, block.Start < end ? string.Join(" ", candidate.Paragraphs.Skip(block.Start).Take(end - block.Start)) : "");
        })];

    /// <summary>
    /// Liste kaydı (Sinan Bey beta.100 3381, 3383): gösterilen bir kutunun yazısı yeni okumada satır yüksekliğinin en az
    /// yarısı kadar başka yerde, ya da kutunun yerinde (satırının en az yarısı örtüşen) başka bir yazı var. Okuma
    /// oynamaları (benzer okuma, eksik okuma) aynı yazı sayılır. Mac/iPhone ve Android aynı kuralı uygular.
    /// </summary>
    internal static bool ListMoved(IReadOnlyList<ScreenTranslation.Item> rendered, IReadOnlyList<(TextBox Box, string Text)> current)
    {
        static bool Same(string a, string b)
        {
            var (x, y) = (IconText.Plain(a).Replace('\n', ' '), IconText.Plain(b).Replace('\n', ' '));
            return Matches(TextKey([x]), TextKey([y])) || IsPartOf(x, y) || IsPartOf(y, x);
        }
        static double Rows(TextBox a, TextBox b) =>
            Math.Max(0, Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top)) / Math.Max(1e-9, Math.Min(a.Bottom - a.Top, b.Bottom - b.Top));
        foreach (var item in rendered)
        {
            var source = item.Source;
            if (!source.Any(char.IsLetter)) continue;
            var height = item.Box.Bottom - item.Box.Top;
            var found = current.Where(block => Same(block.Text, source)
                                               && Math.Min(block.Box.Right, item.Box.Right) > Math.Max(block.Box.Left, item.Box.Left)).ToList();
            if (found.Count > 0)
            {
                var nearest = found.MinBy(block => Math.Abs(block.Box.Top - item.Box.Top));
                var line = Math.Min(height, nearest.Box.Bottom - nearest.Box.Top) / Math.Max(1, item.Rows);
                if (Math.Abs(nearest.Box.Top - item.Box.Top) >= 0.5 * line) return true;
                continue;
            }
            if (current.Any(block => Rows(block.Box, item.Box) >= 0.5
                                     && Math.Min(block.Box.Right, item.Box.Right) > Math.Max(block.Box.Left, item.Box.Left)
                                     && !Same(block.Text, source))) return true;
        }
        return false;
    }

    /// <summary>
    /// Etiketin başında çevrilmeyecek kısım (ardındaki boşluk dahil): konuşan adı ("Staff Member: ", ardı cümleyse) ya da
    /// BÜYÜK HARFLİ yazıda yalnız özel adlardan oluşan baş ("JASON & LUCIA " + "MAP"; ScreenTranslation.KeepsNames).
    /// Ardında harfli yazı kalmalı. Ayar satırı ("Subtitles: On") bütün çevrilir (Mac/iPhone, Android ile aynı).
    /// </summary>
    internal static string? KeptHead(string text)
    {
        if (SpeakerPrefix.Parse(text) is { } speaker
            && (SubtitleStabilizer.EndsSentence(speaker.Body)
                || speaker.Body.Split(' ', '\t', StringSplitOptions.RemoveEmptyEntries).Length >= 3))
        {
            var at = text.LastIndexOf(speaker.Body, StringComparison.Ordinal);
            if (at > 0 && string.IsNullOrWhiteSpace(text[(at + speaker.Body.Length)..])) return text[..at];
        }
        if (!text.Contains(" & ") || !TextStyleSampler.IsUpper(text)) return null;
        var words = text.Split(' ');
        if (words.Length < 4) return null;
        for (var end = words.Length - 1; end >= 3; end--)
        {
            var head = string.Join(" ", words[..end]);
            var tail = string.Join(" ", words[end..]);
            if (tail.Any(char.IsLetter) && ScreenTranslation.KeepsNames(head)) return head + " ";
        }
        return null;
    }

    /// <summary>Tek sözcüklük satır alanın sol ya da sağ kenarına değiyor: kesilmiş bir yazının parçası ("KELI").</summary>
    private static bool CutAtEdge(TextLine line)
    {
        if (line.Box is not { } box || IconText.Plain(line.Text).Trim().Contains(' ')) return false;
        // Otomatik alan yazının yarım karo dışına kadar genişletilir: kenara değen sözcük alanın (ya da karenin) dışından taşıyor.
        return box.Left <= 0.005 || box.Right >= 0.995;
    }

    /// <summary>
    /// Otomatik alandaki grubun çizim kipini seçen türü (<see cref="TextPainter.Target.Kind"/>): alanın yerinden belli türü
    /// (menü, telefon, yardım köşesi, görev satırı), haritanın görev kartının parçası görev/hedef, kalanı okunan yazıdan
    /// (<see cref="ScreenTextKinds.Of(IReadOnlyList{string})"/>). Mac (RegionWatcher.paintKind) ve Android (paintKind) aynı.
    /// </summary>
    /// <summary>
    /// Yanına yazma kapalıyken (WritesBeside) çizim kipine verilen tür: arayüz yazısı (menü, görev/kart, yardım ve tuş
    /// istemi) null olur, TextPainter onu yerinde örter; diğer yazı (oyun dünyasındaki tabela, sahne yazısı; #1300) türünü
    /// korur. Mac/iPhone (inPlaceKind) ve Android aynı.
    /// </summary>
    internal static ScreenTextKind? InPlaceKind(ScreenTextKind kind, bool beside) =>
        beside || kind == ScreenTextKind.Other ? kind : null;

    /// <summary>
    /// Bir okumanın gruplarına <see cref="InPlaceKind"/>: yanına yazma kapalıyken okumada arayüz yazısı (menü, görev/kart,
    /// yardım) varsa aynı okumanın "diğer" sayılan kısa etiketleri de o arayüzün parçasıdır, yerinde örtülür (#1391 beta.109:
    /// harita menü sayılmayınca kartın başlığı ve açıklaması örtülüyor, "MEDIUM", "TAKE VALUE" gibi kısa etiketleri ve
    /// sekmeler yanına yazılıyordu). Yalnız "diğer" yazı taşıyan okuma (oyun dünyasındaki tabela, #1300) türünü korur.
    /// Mac/iPhone (inPlaceKinds) ve Android aynı.
    /// <paramref name="fixedArea"/>: kullanıcının kendi ek alanı ya da oyunun hazır alanı (otomatik bulunmamış, ekranda sabit
    /// yer): orada okunan her yazı arayüzdür, yanına yazma kapalıyken hepsi yerinde örtülür (#1606: kendi "Ek alan"ındaki
    /// "TAUNT", "LOCALS" gibi tek sözcüklük istemler "diğer" sayılıp ayar kapalıyken de yanına yazılıyordu).
    /// </summary>
    internal static IReadOnlyList<ScreenTextKind?> InPlaceKinds(IReadOnlyList<ScreenTextKind> kinds, bool beside,
                                                                bool fixedArea = false)
    {
        if (!beside && fixedArea) return [.. kinds.Select(_ => (ScreenTextKind?)null)];
        var ui = !beside && kinds.Any(kind => InPlaceKind(kind, false) is null);
        return [.. kinds.Select(kind => ui ? null : InPlaceKind(kind, beside))];
    }

    /// <summary>
    /// Yanına yazma kapalıyken ikiz kutu çizilmez: kutunun yazısı kendi dikdörtgenine, kutunun ölçülen zemin renginde örtülür.
    /// Yanına yazılan sahne yazısı (#1300) olduğu gibi kalır. Mac/iPhone (coveredInPlace) ve Android aynı.
    /// </summary>
    internal static TextPaint CoveredInPlace(TextPaint paint) => paint.Mode != PaintMode.Twin ? paint : CoverOnly(paint);

    internal static ScreenTextKind PaintKind(ScreenTranslation.Group group, IReadOnlyList<TextLine> lines,
                                             IReadOnlyList<CouchSubs.Core.MissionCard.Card> cards, ScreenTextKind? area)
    {
        if (area is { } known) return known;
        var card = cards.Any(c => c.All.Any(i => lines[i].Box is { } box && Inside(box, group.Box)));
        return card ? ScreenTextKind.Mission : ScreenTextKinds.Of(group.Paragraphs);
    }

    private static bool Inside(TextBox line, TextBox group)
    {
        var x = (line.Left + line.Right) / 2;
        var y = (line.Top + line.Bottom) / 2;
        return x >= group.Left - 1e-6 && x <= group.Right + 1e-6 && y >= group.Top - 1e-6 && y <= group.Bottom + 1e-6;
    }

    private static bool SameLayout(IReadOnlyList<Block>? a, IReadOnlyList<Block>? b) =>
        a is null ? b is null : b is not null && a.SequenceEqual(b);

    /// <summary>
    /// Okunan yazı arayüz etiketi mi: bütün parçaları arayüz sözlüğünde (yalnız İngilizceden Türkçeye) ya da parçalarından
    /// birinde kareden kesilmiş tuş simgesi var (ipucu: "EXIT ○").
    /// </summary>
    internal bool IsUiLabel(Candidate candidate)
    {
        if (candidate.Icons?.Any(list => list.Count > 0) == true) return true;
        if (!TranslatesUiCommands || candidate.Paragraphs.Count == 0) return false;
        return candidate.Paragraphs.All(paragraph => UiCommands.TranslateLabelLoosely(IconText.Plain(paragraph)) is not null);
    }

    /// <summary>
    /// Otomatik alandaki yazının türü: haritanın görev kartı (menüde de) görevdir; yoksa alanın yerinden (hazır alan, görev
    /// satırı, menü) ya da okunan yazıdan çıkar. Kullanıcının kendi alanı null (her zaman çevrilir).
    /// </summary>
    /// <remarks><paramref name="map"/>: harita açık (<see cref="MapShown"/>); kartın başlıksız okunan açıklaması görevdir
    /// (<see cref="ScreenTextKinds.IsMapCardText"/>).</remarks>
    internal static ScreenTextKind? Kind(WatchedArea area, Candidate candidate, bool map = false)
    {
        if (area.Auto && candidate.MissionCard) return ScreenTextKind.Mission;
        if (ScreenTextKinds.Of(area) is { } kind) return kind;
        return area.Auto ? ScreenTextKinds.Of(candidate.Paragraphs, candidate.Box, map) : null;
    }

    private async Task CommitAsync(Candidate candidate, WatchedArea area, State state, int started)
    {
        // Görev kutusu boş ya da gürültü okumayla kalkmaz (ClearIfUnsteady): görev satırı ekrandan kalkınca alan listeden
        // çıkar (MissionLine.HoldMs). Mac/iPhone ve Android aynı.
        if (area.Id == MissionLine.AreaId && state.Shown.Length > 0
            && (candidate.Key.Length == 0 || ScreenTextNoise.IsNoise(string.Join(' ', candidate.Paragraphs), false)))
            return;
        // Menü dışındaki otomatik alanın türü okunan yazıdan çıkar (yardım/eylem ya da diğer); kapalı tür gürültü gibi
        // çizilmez, dedektöre bildirilir.
        if (area.Auto && area.Menu && !candidate.MissionCard && ScreenTextKinds.IsHud(candidate.Paragraphs)
            && Volatile.Read(ref session) == started)
            Hud?.Invoke(area.Id);
        // Harita açık mı (CS-8H8GWC): kartın başlıksız okunan açıklaması yardım değil görevdir.
        if (area.Auto && candidate.MissionCard) Interlocked.Exchange(ref cardSeenAt, now());
        var map = area.Auto && MapShown(area);
        var unwanted = area.Auto && Allows is { } allows && Kind(area, candidate, map) is { } kind && !allows(kind);
        // Arayüz sözlüğündeki tek sözcüklük menü/ipucu etiketi ("Map", "Settings", "EXIT") ve tuş simgeli ipucu kısa olsa da
        // menü etiketi gibi çevrilir: kısa metin filtresi (en az 8 harf, iki sözcük) menü durumu kısa süre kaçınca onları
        // atıyordu (Sinan Bey, beta.93: "Map", "Settings", "EXIT" İngilizce kaldı).
        var labelLike = area.Menu || IsUiLabel(candidate);
        // Reddin nedeni günlüğe (#1576 tanısı: Mortal Shell II menüleri ve eğitim kartları okunduğu hâlde hiçbir satır
        // yazılmadan çevrilmiyordu; hangi süzgecin attığı görünmüyordu). DropLog sınırlı yazar. Mac/iPhone ve Android aynı.
        var rejected = !area.Auto ? null
            : candidate.Key.Length == 0 ? "yazı okunmadı"
            : ScreenTextNoise.IsNoise(string.Join(' ', candidate.Paragraphs), labelLike) ? "gürültü ya da kısa yazı"
            : !area.Menu && IsWorldText(candidate) ? "dünya yazısı (yeri ya da boyu değişti)"
            : unwanted ? $"kapalı tür ({Kind(area, candidate, map)})"
            : null;
        // Kutunun yeri de (CS-J2BUG2): görev hedefi mi, haritanın kartı mı, yer adı mı günlükten ayrılsın.
        var rejectedBox = rejected?.StartsWith("kapalı tür", StringComparison.Ordinal) == true && candidate.Box is { } rejectedAt
            ? $"kutu {MissionCard.BoxText(rejectedAt)}" : null;
        if (rejected is not null)
        {
            if (candidate.Key.Length == 0)
            {
                // Okunan satırların hangi süzgeçte atıldığı (#1774): DropLog'un dakika ve tekrar sınırına takılmaz; aynı alan
                // ve aynı sayılar 15 sn'de bir (ReadTally.Log). Mac/iPhone ve Android aynı.
                if (readTallyLog.Due(area.Id, candidate.Tally.Counts, now()))
                    Log?.Invoke($"düşen satır [RegionWatcher] {area.Name}: otomatik alan çevrilmedi, {rejected}"
                                + $"{(area.Menu ? ", menü" : "")} ({candidate.Tally.Summary})");
            }
            else
                drops.Note("RegionWatcher", $"{area.Name}: otomatik alan çevrilmedi, {rejected}{(area.Menu ? ", menü" : "")}",
                           IconText.Plain(string.Join(' ', candidate.Paragraphs)), Log, rejectedBox);
            // Kendiliğinden bulunan alanda yazı yok ya da gürültü (sayaç, harita, kısa etiket): çevrilmez, dedektöre
            // bildirilir; o görüntü değişmedikçe alan yeniden önerilmez.
            if (state.Shown.Length > 0 || !string.IsNullOrEmpty(state.RenderedText)) Emit(area.Id, "", null);
            if (locksScreen && screenLock.CoversArea(area.Id))
                lock (observedBlocks)
                {
                    rejectedKeys[area.Id] = candidate.Key;
                    observedBlocks[area.Id] = [];
                }
            state.Shown = candidate.Key;
            state.ShownText = candidate.Text;
            state.RenderedKey = candidate.Key;
            state.RenderedText = "";
            state.RenderedBox = null;
            state.RenderedLineHeight = null;
            if (Volatile.Read(ref session) == started) Rejected?.Invoke(area.Id);
            return;
        }
        if (state.Shown == candidate.Key)
        {
            if (state.RenderedKey != candidate.Key || string.IsNullOrEmpty(state.RenderedText)) return;
            if (state.RenderedBox == candidate.Box && state.RenderedLineHeight == candidate.LineHeight
                && SameLayout(state.RenderedLayout, candidate.Blocks)) return;
            // Görev kutusu okuma kutusunun küçük oynamasıyla (satır yüksekliğinin çeyreğinden az) yer ve boy değiştirmez
            // (MissionLine.Near; Mac/iPhone ve Android aynı).
            if (area.Id == MissionLine.AreaId && state.RenderedBox is { } before && candidate.Box is { } now
                && MissionLine.Near(before, now)) return;
            // Aynı yazı kaydı: çeviriler korunur, bloklar yeni yerlerine taşınır (anahtar aynıysa grup sayısı da aynıdır).
            var moved = state.RenderedBlocks is { } rendered && candidate.Blocks is { } current
                ? rendered.Select(block => block.Group < 0 || block.Group >= current.Count ? block : (Group: block.Group, Item: block.Item with
                    {
                        Box = current[block.Group].Box, LineHeight = current[block.Group].LineHeight,
                        // Seçim gezince yalnız renkler değişir: çeviri yeniden istenmez, zemin/yazı rengi güncellenir.
                        Style = current[block.Group].Style ?? block.Item.Style, Look = current[block.Group].Look ?? block.Item.Look,
                        Paint = current[block.Group].Paint ?? block.Item.Paint,
                    })).ToList()
                : null;
            Send(area, state.RenderedText, candidate.Box, candidate.LineHeight, state.RenderedIcons,
                 moved?.Select(block => block.Item).ToList());
            state.RenderedBox = candidate.Box;
            state.RenderedLineHeight = candidate.LineHeight;
            state.RenderedLayout = candidate.Blocks;
            state.RenderedBlocks = moved;
            return;
        }
        // Konsolun Türkçe arayüzü (#1576): ekranın hiçbir yazısı çevrilmez (oyun kartlarının İngilizce logoları da), kutu
        // çizilmez. Arayüz kalkınca alan yeniden okunur (RefreshConsole).
        if (consoleScreen && ScreenLock.Covers(area.Id))
        {
            if (!string.IsNullOrEmpty(state.RenderedText)) Emit(area.Id, "", null);
            drops.Note("RegionWatcher", $"{area.Name}: konsolun Türkçe arayüzü, çevrilmedi",
                       IconText.Plain(string.Join(' ', candidate.Paragraphs)), Log);
            (state.Held, state.Holds) = (null, 0);
            state.Shown = candidate.Key;
            state.ShownText = candidate.Text;
            state.ShownIcons = 0;
            state.RenderedKey = candidate.Key;
            state.RenderedText = "";
            state.RenderedIcons = null;
            state.RenderedBox = null;
            state.RenderedLineHeight = null;
            state.RenderedLayout = null;
            state.RenderedBlocks = null;
            lock (consoleLines) consoleHeld.Add(area.Id);
            return;
        }
        // Bekletilen okuma gösterilmeden yerine başka okuma geldi: o okuma hiç çevrilmedi (günlüğe bir kez).
        if (state.Held is { } held && held != candidate.Key)
        {
            drops.Note("RegionWatcher", $"{area.Name}: bekletilen okuma gösterilmeden yerine yenisi geldi, çevrilmedi", state.HeldText ?? "", Log);
            state.Held = null;
        }
        if (ShouldHold(candidate, state))
        {
            if (state.Held != candidate.Key)
                (state.Held, state.HeldText, state.Holds) = (candidate.Key, IconText.Plain(string.Join(' ', candidate.Paragraphs)), 0);
            if (++state.Holds <= HoldLimit)
            {
                // Sonraki tur (iz değişmese de) bu okumayı yeniden dener; o hâlde kalırsa sınırda gösterilir.
                state.Candidate = candidate;
                return;
            }
        }
        (state.Held, state.Holds) = (null, 0);
        var previous = (state.Shown, state.ShownText, state.ShownIcons);
        state.Shown = candidate.Key;
        state.ShownText = candidate.Text;
        state.ShownIcons = IconCount(candidate);
        if (candidate.Key.Length == 0)
        {
            Emit(area.Id, "", null);
            state.RenderedKey = candidate.Key;
            state.RenderedText = "";
            state.RenderedBox = null;
            state.RenderedLineHeight = null;
            Log?.Invoke($"ek alan {area.Name}: boşaldı");
            return;
        }
        var key = TranslationKey(candidate);
        Translation? cached;
        lock (translations) translations.TryGetValue(key, out cached);
        Translation translation;
        var waited = false;
        using var cancel = new CancellationTokenSource();
        try
        {
            if (cached is not null) translation = cached;
            else
            {
                var request = TranslateAsync(candidate.Paragraphs, labelsFirst: area.Auto, cancel.Token);
                waited = !request.IsCompleted;
                // Yeni komut doğrulandı; yavaş motor yanıtını beklerken eski Türkçe onun üstünde kalmasın.
                if (waited && !string.IsNullOrEmpty(state.RenderedText) && Volatile.Read(ref session) == started)
                {
                    Emit(area.Id, "", null);
                    state.RenderedText = null;
                    state.RenderedKey = null;
                    previous = ("", "", 0);
                }
                translation = await Deadline(request, cancel).ConfigureAwait(false);
            }
        }
        catch (Exception error)
        {
            if (Volatile.Read(ref session) == started)
            {
                if (state.Shown == candidate.Key)
                {
                    (state.Shown, state.ShownText, state.ShownIcons) = previous;
                    state.Candidate = candidate;
                }
                Log?.Invoke($"ek alan {area.Name}: {SubtitleLog.Excerpt(IconText.Plain(string.Join(' ', candidate.Paragraphs)))} çevrilemedi ({error.Message})");
            }
            return;
        }
        lock (translations)
        {
            if (Volatile.Read(ref session) != started || state.Shown != candidate.Key) return;
            if (cached is null)
            {
                if (translations.Count >= RenderedLimit) translations.Clear();
                translations[key] = translation;
            }
        }
        // Motor çalışırken araya giren kareler kuyruğa alınmaz. Yalnız en son karede bu alan değiştiyse
        // tekrar oku: arka plandaki hareket geçerli bir çeviriyi silemez, eski menü komutu da geri dönmez.
        if (waited && Latest() is { } newest)
        {
            if (!newest.Areas.Contains(area))
            {
                (state.Shown, state.ShownText, state.ShownIcons) = previous;
                state.Signature = null;
                state.LastRead = null;
                return;
            }
            var crop = RegionCropper.Crop(newest.Frame, area.Region);
            var signature = RegionCropper.Signature(crop);
            if (PixelsChanged(state, crop, signature))
            {
                var fresh = ReadCandidate(newest.Frame, crop, signature, area, state, started);
                if (fresh is null || fresh.Key != candidate.Key || TranslationKey(fresh) != key)
                {
                    (state.Shown, state.ShownText, state.ShownIcons) = previous;
                    if (fresh is not null) Stage(fresh, state);
                    return;
                }
                // OCR sürerken de başka bir komuta geçilebilir. Motor sonucunu sakladık; tekrar motor
                // çağırmadan sonraki normal turda doğrula, burada sürekli OCR yaparak yetişmeye çalışma.
                if (Latest() is { } afterRead && (!afterRead.Areas.Contains(area)
                    || (!ReferenceEquals(afterRead.Frame, newest.Frame)
                        && PixelsChangedSinceRead(afterRead.Frame, area, state))))
                {
                    (state.Shown, state.ShownText, state.ShownIcons) = previous;
                    Stage(fresh, state);
                    return;
                }
                candidate = fresh;
            }
        }
        if (Volatile.Read(ref session) != started) return;
        state.Remembered = candidate.Text;
        var (result, readyCount) = (translation.Result, translation.ReadyCount);
        var prepared = candidate.Paragraphs.Select(IconText.Protect).ToList();
        Publish(area, state, started, candidate, result, readyCount, prepared, cached: cached is not null);
    }

    /// <param name="screen">Ekran yazısının çizimi (<see cref="Send"/>: boş kutu çizilmez); telefon gönderisi değil.</param>
    private void SendCurrent(WatchedArea area, State state, int started, string text, TextBox? box,
                             double? lineHeight = null, IReadOnlyList<IconPlacement>? icons = null,
                             IReadOnlyList<ScreenTranslation.Item>? blocks = null, bool screen = false, int pendingPhone = 0)
    {
        var map = states;
        lock (map)
        {
            if (Volatile.Read(ref session) != started || area.PanelLifetime is { IsCancellationRequested: true }
                || !map.TryGetValue(area.Id, out var current) || !ReferenceEquals(state, current)) return;
            if (area.PanelLifetime.HasValue)
            {
                double scale = area.Region.Bottom - area.Region.Top;
                // Telefon gerçekten yakınlaşıp uzaklaşınca balonların yerindeki görünüşü hemen yenilenir (Balonların Üstünde).
                if (Math.Abs(scale - state.PhoneScale) > state.PhoneScale * 0.03)
                {
                    state.PhoneScale = scale;
                    state.SentPhoneBlocks = null;
                }
                // Yanda Panel'in dayandığı telefon yeri ve yazı boyu ise el titremesiyle değişmez (PhonePanelSteady): yalnız
                // belirgin ve kalıcı yakınlaşma/kaymada yenilenir. Ekran silinince sonraki gönderi baştan ölçer.
                var time = now();
                var steady = phoneMemory.Steady;
                // Telefon yeniden açıldı (alanın ilk gönderisi) ya da ekran silindi: yer yeniden ölçülür, aynı boydaki
                // telefonun yazı boyu hatırlanır.
                if (blocks is not { Count: > 0 } || state.SentPhoneShown is null) steady.Reset();
                var placed = blocks is { Count: > 0 } && area.PhonePose is { } seen
                    ? steady.SteadyPose(seen, time) : ((GamePhoneGeometry.Pose Pose, bool Resized)?)null;
                // Aynı mesaj bir kez (PhoneSteady.WithoutRepeats); ekrandaki mesajın Türkçesi okuma okuma değişmez
                // (PhoneSteady.KeptTranslations; Mac ile aynı).
                if (blocks is not null)
                {
                    blocks = PhoneSteady.WithoutRepeats(blocks);
                    if (state.SentPhoneBlocks is { Count: > 0 } shownBefore) blocks = PhoneSteady.KeptTranslations(blocks, shownBefore);
                }
                // Kaydırılırken konum sabitlenmez (SteadyPositions atlanır): balonlar yeni yerine hemen geçer; görünüşleri
                // (boy, renk) StablePhoneBlocks ile korunur.
                if (blocks is not null && state.SentPhoneBlocks is { } previous)
                    blocks = state.PhoneScrolling ? StablePhoneBlocks(blocks, previous)
                        : PhoneSteady.SteadyPositions(StablePhoneBlocks(blocks, previous), previous, state.PhoneAspect);
                var options = PhonePanel();
                // Yazı boyu grup için bir kez ölçülür, kilitlidir; Balonların Üstünde'de de bütün mesaj balonları bu tek boyda.
                var line = blocks is { Count: > 0 } ? steady.SteadyLine(ScreenPhoneCard.MeasuredLine(blocks), time) : null;
                if (blocks is { Count: > 0 } && !options.Enabled) blocks = PhoneSteady.UniformLine(blocks, line);
                state.SentPhoneBlocks = blocks;
                if (blocks is { Count: > 0 })
                {
                    // Yanda Panel: mesajlar telefonun yanındaki sohbet panelinde; Balonların Üstünde: her biri kendi balonunda.
                    // Panel telefonun el titremesiyle kaymaz, yazı boyu değişmez (PhonePanelSteady).
                    // Kişi adının ardından önizleme gelmeyen liste satırı ayrı kart olur: araya giren satır günlüğe
                    // (PhoneCardLog, #1654; Mac ve Android ile aynı).
                    if (options.Enabled && placed is not null)
                        foreach (var split in (state.PhoneCardLog ??= new()).Splits(ScreenPhoneCard.ContactSplits(blocks), time))
                            Log?.Invoke(split);
                    var arranged = ArrangedPhone(blocks, placed?.Pose, state.PhoneAspect, options, line);
                    // Liste kartlarının avatarı, rozeti ve seçim çerçevesi kareden (satır başına bir kez kesilip saklanır;
                    // PhoneListLook; Mac ile aynı).
                    if (state.PhoneFrame is { } phoneFrame) arranged = phoneMemory.Rows.Apply(arranged, phoneFrame);
                    if (options == state.SentPhoneOptions) arranged = PhoneSteady.SteadyCard(arranged, state.SentPhoneShown);
                    if (arranged.Any(item => item.Panel == ScreenPhoneCard.PanelPart.Card))
                    {
                        text = string.Join('\n', arranged.Where(item => !ScreenPhoneCard.IsBackdrop(item)).Select(item => item.Translation));
                        box = arranged.Select(item => item.Box).Aggregate((a, b) => a.Union(b));
                    }
                    blocks = arranged.Count == 0 ? null : arranged;
                }
                // TV'de ve masaüstünde aynı görünen gönderi yinelenmez (panel mesajlarının akış kutuları önemsiz).
                if (blocks is { Count: > 0 } shown && state.SentPhoneShown is { } sent && options == state.SentPhoneOptions
                    && PhoneSteady.SamePicture(shown, sent))
                {
                    // Çeviriler aynı ama özgün mesajlar değişti: yeni mesaj TV'ye gitmedi (yalnız bu durum günlüğe; Mac ile aynı).
                    if (!shown.Select(item => item.Source).SequenceEqual(sent.Select(item => item.Source)))
                        PhoneNote("PhoneSteady", "samePicture: görüntü aynı sayıldı, gönderilmedi", string.Join(' ', shown.Select(item => item.Source)));
                    return;
                }
                state.SentPhoneShown = blocks;
                state.SentPhoneOptions = options;
                // TV'ye giden düzen: roller, liste kartları, avatar gönderildi/atlandı (PhoneCardLog; özet değişince, en çok 5 sn'de bir).
                if ((state.PhoneCardLog ??= new()).Layout(blocks ?? [], options.Enabled, time, pendingPhone) is { } layout) Log?.Invoke(layout);
            }
            if (screen) Send(area, text, box, lineHeight, icons, blocks);
            else Emit(area.Id, text, box, lineHeight, icons, blocks);
        }
    }

    /// <summary>
    /// Bloklu çeviriyi TV'ye gönderir; boş kutu çizilmez (<see cref="Drawable"/>): bloklardan hiçbiri yazı taşımıyorsa alanın
    /// kutusu kalkar.
    /// </summary>
    private void Send(WatchedArea area, string text, TextBox? box, double? lineHeight, IReadOnlyList<IconPlacement>? icons,
                      IReadOnlyList<ScreenTranslation.Item>? blocks)
    {
        if (blocks is null)
        {
            Emit(area.Id, text, box, lineHeight, icons, null);
            return;
        }
        var shown = Drawable(blocks);
        if (shown.Count < blocks.Count) Log?.Invoke($"ek alan {area.Name}: {blocks.Count - shown.Count} boş kutu çizilmedi");
        if (shown.Count == 0)
        {
            Emit(area.Id, "", null);
            return;
        }
        Emit(area.Id, text, box, lineHeight, icons, shown);
    }

    /// <summary>
    /// Yazı taşıyan bloklar (#1365 beta.105: haritada boş koyu kutular): Türkçesinde harf, rakam ya da kumanda simgesi
    /// olmayan blok (boş çeviri, yalnız görev imi) çizilmez. Mac ve Android aynı.
    /// </summary>
    /// Sohbet panelinin zemini (yazısız kart) çizilir: düşünce TV panel yerine balonları köşeli kutu olarak çiziyor, panel her
    /// yayında köşeli kutularla balonlar arasında gidip geliyordu (X, 28 Kas, beta.107).
    internal static IReadOnlyList<ScreenTranslation.Item> Drawable(IReadOnlyList<ScreenTranslation.Item> items) =>
        [.. items.Where(item => item.Panel == ScreenPhoneCard.PanelPart.Card || item.Icons is { Count: > 0 }
                                || IconText.Plain(item.Translation).Any(char.IsLetterOrDigit))];

    /// <summary>Satırın bir kez seçilen çizim kipi ve o andaki ölçüleri (<see cref="SteadyPaints"/>).</summary>
    internal sealed record RowPaint(string Mode, TextPaint Paint, TextBox Box);

    /// <summary>Satırların bir kez seçilen çizim kipi (<see cref="SteadyPaints"/>); satırın yazısıyla anılır.</summary>
    private readonly Dictionary<string, RowPaint> rowPaints = [];

    /// <summary>En çok bu kadar satırın kipi hatırlanır; aşılınca yalnız bu okumanın satırları kalır.</summary>
    internal const int RowPaintLimit = 128;
    /// <summary>Satır bundan fazla yana kaydıysa (kareye oranla) eski yanına yazma/ikiz ölçüleri taşınmaz, satır örtülür.</summary>
    internal const double RowPaintShift = 0.02;

    /// <summary>Haritanın yazısı okunduktan sonra kendi alanlar bu kadar süre harita sayılır (<see cref="MapText"/>; ms).</summary>
    internal const long MapTextHoldMs = 3000;

    /// <summary>Bir alanın haritanın yazısını son okuduğu an (<see cref="MapText"/>).</summary>
    private long? mapTextAt;

    /// <summary>Son okuması haritanın yazısı olan alanlar (<see cref="MapText"/>); alan başka yazı okuyunca ya da kalkınca çıkar.</summary>
    private readonly HashSet<string> mapAreas = [];

    /// <summary>
    /// Haritanın yazısı okundu mu (#1385, #1664): okunan yazı haritanın yazısıysa (<see cref="UiCommands.IsMapScreen"/>), son
    /// okuması haritanın yazısı olan bir alan hâlâ ekrandaysa ya da son <see cref="MapTextHoldMs"/> içinde bir alan haritanın
    /// yazısını okuduysa true; ikiz kutu çizilmez, satırın yeri örtülür. Harita düzenini (<see cref="WatchedArea.Map"/>) bulan
    /// dedektör yanda koyu liste paneli arar; kendi alanlarda hiç yok, harita yalnız kart ve tuş çubuğuyla açıkken (#1664,
    /// beta.121 Windows: "RECENTER 2D VIEW ADD MARKER" okunuyor, düzen bulunmuyor) otomatik alanda da bulunmuyordu; kartlar
    /// haritanın üstünde 29×26'lık ikiz kutulara, tuş çubuğu satırı arkasındaki koyu denizin ikizine çiziliyordu.
    /// Tuş çubuğu okunduktan sonra yazısı yerinde durup yeniden okunmasa da (alan değişmedi) harita sürer.
    /// <paramref name="area"/> verilmezse yalnız süre tutulur. Mac/iPhone (mapText) ve Android (mapText) aynı.
    /// </summary>
    internal bool MapText(IEnumerable<string> paragraphs, string? area = null)
    {
        var time = now();
        var started = false;
        lock (rowPaints)
        {
            if (UiCommands.IsMapScreen(paragraphs))
            {
                mapTextAt = time;
                started = area is not null && mapAreas.Count == 0 && mapAreas.Add(area);
            }
            else
            {
                if (area is not null) mapAreas.Remove(area);
                return mapAreas.Count > 0 || (mapTextAt is { } at && time - at <= MapTextHoldMs);
            }
        }
        if (started) Log?.Invoke($"ek alan {area}: haritanın yazısı okundu, harita sayılıyor (ikiz kutu yok)");
        return true;
    }

    /// <summary>
    /// Son <see cref="MapTextHoldMs"/> içinde bir alan haritanın yazısını ("RECENTER", "SET DESTINATION", "ADD MARKER";
    /// <see cref="UiCommands.IsMapScreen"/>) okudu: ekranda harita var. Altyazı hattı bu sırada satırları menüdeki gibi
    /// bekletir (MenuPausedSender). Dedektör yan liste paneli olmayan haritayı menü saymıyordu (#1664); harita açıkken
    /// altyazı alanına düşen yer adları ("Tequesta Retreat", "Gambit Bay", "Little Cuba", kesik "horn Station Garag")
    /// altyazı sanılıp çevriliyordu (GitHub #1735, Windows beta.123 günlüğü 7 Ara). Yalnız süreye bakılır: haritanın
    /// yazısını okumuş hazır alan sonra boş okununca listede kalabildiği için (<see cref="MapText"/>) altyazıyı uzun süre
    /// bekletmesin. Mac/iPhone (mapRecentlyRead) ve Android (mapRecentlyRead) aynı.
    /// </summary>
    public bool MapRecentlyRead
    {
        get
        {
            lock (rowPaints) return mapTextAt is { } at && now() - at <= MapTextHoldMs;
        }
    }

    /// <summary>
    /// Haritanın görev kartı tanındıktan sonra bu kadar süre harita açık sayılır (<see cref="MapShown"/>; ms). CS-8H8GWC: kart
    /// 19:35:41'de tanındı, aynı kartın açıklaması başlıksız 19:35:45 ve 19:35:56'da okundu.
    /// </summary>
    internal const long MapCardHoldMs = 20_000;

    /// <summary>Haritanın görev kartı en son ne zaman tanındı (<see cref="MapShown"/>; yoksa <see cref="long.MinValue"/>).</summary>
    private long cardSeenAt = long.MinValue;

    /// <summary>
    /// Ekranda harita var mı (CS-8H8GWC): alan harita düzeninde (<see cref="WatchedArea.Map"/>), bir alan haritanın yazısını
    /// okuyor ya da son <see cref="MapTextHoldMs"/> içinde okudu (<see cref="MapText"/>) ya da son <see cref="MapCardHoldMs"/>
    /// içinde haritanın görev kartı tanındı. Yalnız türü seçmek için; <see cref="MapText"/>'in süresini uzatmaz. Mac/iPhone
    /// (mapShown) ve Android (mapShown) aynı.
    /// </summary>
    internal bool MapShown(WatchedArea area)
    {
        if (area.Map) return true;
        var time = now();
        lock (rowPaints)
        {
            if (mapAreas.Count > 0 || (mapTextAt is { } at && time - at <= MapTextHoldMs)) return true;
        }
        var card = Interlocked.Read(ref cardSeenAt);
        return card != long.MinValue && time - card <= MapCardHoldMs;
    }

    /// <summary>Artık okunmayan alanlar haritanın yazısını okuyan alanlardan çıkar (<see cref="MapText"/>).</summary>
    internal void KeepMapAreas(IReadOnlySet<string> ids)
    {
        lock (rowPaints) mapAreas.RemoveWhere(id => !ids.Contains(id));
    }

    /// <summary>
    /// Satır başına sabit çizim kipi (#1365 beta.105, #1364'ün satır farkının devamı): kip her okumada boş alana bakılarak
    /// yeniden seçiliyordu; aynı satır art arda okumalarda örtü, yan ya da ikiz oluyordu (bir oturumda 237 yan, 139 örtü,
    /// 37 ikiz). Satırın kipi ilk çiziminde seçilir ve yazısı aynı kaldıkça değişmez:
    /// <list type="bullet">
    /// <item>Yeni ölçüm aynı kipi verdiyse yeni ölçüler kullanılır (satır kaydıysa yeni yeri).</item>
    /// <item>Başka kip verdiyse: satır önceden örtülüyorsa yine örtülür (yeni yerinde); yanına yazılıyor ya da ikizdeyse eski
    /// ölçüler satırın yeni yerine taşınır. Satır yana kaydıysa (<see cref="RowPaintShift"/>) eski ölçüler taşınamaz; satır
    /// örtülür ve bundan sonra hep örtülür (kip en çok bir kez, örtüye döner).</item>
    /// <item><paramref name="map"/>: harita düzeninde ikiz kutu çizilmez (haritanın üstünde yüzen kutular); ikiz seçilen blok
    /// örtülür, düzen bulunmadan önce ikiz saklanan satır da örtülür (saklı ikiz geri taşınmaz).</item>
    /// <item><paramref name="inPlace"/> (yanına yazma kapalı): yeni ölçüm satırı yerinde örtüyorsa örtü kazanır, saklı yan/ikiz
    /// geri taşınmaz; satır bundan sonra hep örtülür (#1391 beta.109: bir kez yana düşen kart etiketi kart bütün okununca da
    /// yanda kalıyor, aynı yazı başka alanda da yanına çiziliyordu).</item>
    /// </list>
    /// Mac (RegionWatcher.steadyPaints) ve Android (steadyPaints) aynı.
    /// </summary>
    internal static IReadOnlyList<Block> SteadyPaints(IReadOnlyList<Block> blocks, IReadOnlyList<string> texts,
                                                      Dictionary<string, RowPaint> memory, bool map, bool inPlace = false)
    {
        var result = blocks.ToList();
        var seen = new HashSet<string>();
        for (var i = 0; i < result.Count; i++)
        {
            if (result[i].Paint is not { } paint) continue;
            if (map && paint.Mode == PaintMode.Twin) paint = CoverOnly(paint);
            var key = i < texts.Count ? TextKey([IconText.Plain(texts[i])]) : "";
            if (key.Length == 0)
            {
                result[i] = result[i] with { Paint = paint };
                continue;
            }
            seen.Add(key);
            var box = result[i].Box;
            if (memory.TryGetValue(key, out var kept) && kept.Mode != paint.Mode && !(inPlace && paint.Mode == PaintMode.Cover))
            {
                double dx = box.Left - kept.Box.Left, dy = box.Top - kept.Box.Top;
                // Haritada saklı ikiz de geri gelmez (#1385, CS-SF2Y83): harita bulunmadan önce ikiz seçilen satır (tuş çubuğu
                // "RECENTER", "ADD MARKER") düzen boyunca haritanın üstünde dev ikiz kutuda kalıyordu.
                paint = kept.Mode == PaintMode.Cover || Math.Abs(dx) > RowPaintShift || (map && kept.Mode == PaintMode.Twin)
                    ? CoverOnly(paint) : Shifted(kept.Paint, dx, dy);
            }
            memory[key] = new RowPaint(paint.Mode, paint, box);
            result[i] = result[i] with { Paint = paint };
        }
        if (memory.Count > RowPaintLimit)
            foreach (var key in memory.Keys.Where(key => !seen.Contains(key)).ToList()) memory.Remove(key);
        return result;
    }

    /// <summary>Ölçünün yalnız örtüsü (yanına yazma ve ikiz bilgisi atılır).</summary>
    internal static TextPaint CoverOnly(TextPaint paint) => paint with
    {
        Mode = PaintMode.Cover,
        Spot = null,
        SpotRoom = null,
        Twin = null,
        Radius = 0,
        Scale = 1,
        Tail = null,
        Portrait = null,
        PortraitTwin = null,
        PortraitImage = null,
        Edge = null,
    };

    /// <summary>Ölçünün bütün kutuları (<paramref name="dx"/>, <paramref name="dy"/>) kadar kaymış hâli.</summary>
    internal static TextPaint Shifted(TextPaint paint, double dx, double dy)
    {
        TextBox Move(TextBox box) => new(box.Left + dx, box.Top + dy, box.Right + dx, box.Bottom + dy);
        return paint with
        {
            Cover = Move(paint.Cover),
            Grow = paint.Grow is { } grow ? Move(grow) : null,
            Spot = paint.Spot is { } spot ? Move(spot) : null,
            SpotRoom = paint.SpotRoom is { } room ? Move(room) : null,
            Twin = paint.Twin is { } twin ? Move(twin) : null,
            Portrait = paint.Portrait is { } portrait ? Move(portrait) : null,
            PortraitTwin = paint.PortraitTwin is { } portraitTwin ? Move(portraitTwin) : null,
        };
    }

    /// <summary>
    /// Gönderilecek düzen: Yanda Panel'de telefonun mesajları yanındaki sohbet panelinde (<see cref="ScreenPhoneCard.Layout"/>;
    /// ana ekran yazıları yerinde kalır), Balonların Üstünde'de her çeviri kendi balonunun yerinde (çevirisi aslıyla aynı
    /// olanlar atılır). Telefonun yeri bilinmiyorsa balonlar yerinde kalır (Mac: PhoneRegionSession.arranged).
    /// </summary>
    internal static IReadOnlyList<ScreenTranslation.Item> ArrangedPhone(IReadOnlyList<ScreenTranslation.Item> items,
        GamePhoneGeometry.Pose? pose, double aspect, PhonePanelOptions options, double? line = null)
    {
        if (!options.Enabled || pose is not { } found || items.Count == 0) return [.. items.Where(item => !item.Unchanged)];
        var handset = new ScreenPhoneCard.Handset(found, aspect);
        // Hizalı panelde balonlar da panelin sabit telefon eksenini izler.
        var anchored = items.Select(item => item.Phone is { } p && p.Role.IsBubble()
            ? item with { Box = handset.FrameBox(p.Spot) } : item).ToList();
        return [.. ScreenPhoneCard.Layout(anchored, handset, options.TextScale, line).Where(item => !item.Unchanged)];
    }

    // Aynı balon hareket ederken konumu her pakette izlenir. Küçük OCR kutu farkları punto ve satır
    // kırılımını, renk örneklemesi de zemini sürekli değiştirmesin. Esas alınan değer son çizilendir.
    internal static IReadOnlyList<ScreenTranslation.Item> StablePhoneBlocks(IReadOnlyList<ScreenTranslation.Item> items,
                                                                           IReadOnlyList<ScreenTranslation.Item> previous)
    {
        return items.Select(item =>
        {
            // Aynı balon (PhoneSteady.Match: aynı çeviri, OCR'la biraz farklı okunsa da aynı mesaj) ilk okunuşunu ve tarafını
            // (gelen/giden/not) korur: bir harf ya da hiza oynadı diye gönderi yenilenmez (Mac ile aynı).
            var match = PhoneSteady.Match(item, previous);
            if (match is null) return item;
            var box = item.Box;
            double width = box.Right - box.Left, height = box.Bottom - box.Top;
            double oldWidth = match.Box.Right - match.Box.Left, oldHeight = match.Box.Bottom - match.Box.Top;
            if (oldWidth > 0 && Math.Abs(width - oldWidth) <= oldWidth * .05)
                box = box with { Right = Math.Min(1, box.Left + oldWidth) };
            if (oldHeight > 0 && Math.Abs(height - oldHeight) <= oldHeight * .10)
                box = box with { Bottom = Math.Min(1, box.Top + oldHeight) };
            double line = Math.Abs(item.LineHeight - match.LineHeight) <= match.LineHeight * .15 ? match.LineHeight : item.LineHeight;
            var style = item.Style;
            // Örnek alınamayan turda balonun son ölçülen rengi korunur.
            if (match.Style is { } before && before != GamePhonePalette.Neutral && (style is null || style == GamePhonePalette.Neutral))
                style = before;
            else if (style is not null && match.Style is { } sampled && sampled != GamePhonePalette.Neutral)
            {
                // Ön ve arka renkler bağımsızdır: seçimin gerçek yazı/zemin rengi değişimi korunur.
                style = style with
                {
                    // Yazı rengi zeminin aynı yanında kaldıysa eskisi kalır (örnek bir siyah bir koyu gri okunuyordu); seçimde
                    // (siyahtan beyaza) değişim izlenir.
                    Foreground = NearColor(style.Foreground, sampled.Foreground, 16)
                        || PhoneSteady.SameInk(style.Foreground, sampled.Foreground, style.Background) ? sampled.Foreground : style.Foreground,
                    Background = NearColor(style.Background, sampled.Background, 16) ? sampled.Background : style.Background
                };
                // Farklı iki okunabilir paletin karışımı kontrastı düşürebilir. Bu durumda güncel çifti kullan.
                if (style != sampled && style != item.Style && DesignTokens.Contrast(style.Background, style.Foreground) < 4.5)
                    style = item.Style;
            }
            var phone = item.Phone;
            if (phone is not null && match.Phone is { } kept)
            {
                // Yanıt seçeneği gönderilmiş mesaja dönüşünce yeni rol geçer.
                if (phone.Role.IsBubble() && kept.Role.IsBubble() && phone.Role != ScreenPhoneCard.Role.Option
                    && kept.Role != ScreenPhoneCard.Role.Option) phone = phone with { Role = kept.Role };
                var slack = PhoneSteady.PositionShare * match.LineHeight;
                if (Math.Abs(phone.Spot.Top - kept.Spot.Top) <= slack &&
                    Math.Abs(phone.Spot.Left - kept.Spot.Left) * ScreenPhoneCard.Handset.ScreenShape <= slack)
                    phone = phone with { Spot = kept.Spot };
            }
            return item with { Source = match.Source, Box = box, LineHeight = line, Style = style, Phone = phone };
        }).ToList();
    }

    /// <summary>Telefon alanının "ek alan" özet satırında yazılan en çok karakter (öbür alanlarda <see cref="SubtitleLog.ExcerptLength"/>).</summary>
    internal const int PhoneExcerpt = 600;

    private void Publish(WatchedArea area, State state, int started, Candidate candidate, string?[] result, int readyCount,
                         IReadOnlyList<(string Text, IReadOnlyList<string> Names)> prepared, bool cached = false, bool partialPhone = false)
    {
        var translatedCount = partialPhone ? result.Count(text => !string.IsNullOrWhiteSpace(text)) : candidate.Paragraphs.Count;
        var slots = new List<IconSlot>();
        var text = new List<string>(candidate.Paragraphs.Count);
        for (var i = 0; i < candidate.Paragraphs.Count; i++)
        {
            var source = candidate.Paragraphs[i];
            // Telefonda motorun aynı cümleyi art arda iki kez yazdığı çeviri tek kez gösterilir (GamePhoneText.WithoutRepeat).
            if (area.PanelLifetime.HasValue)
                result[i] = GamePhoneText.KeepIdentifiers(source, result[i] is { } raw ? GamePhoneText.WithoutRepeat(raw) : null);
            text.Add(result[i]?.Trim() is not { Length: > 0 } translated ? IconText.Indexed(source, slots.Count)
                : translated.Contains(ButtonIcons.Marker) ? IconText.Indexed(translated, slots.Count)
                : IconText.Restore(translated, prepared[i].Names, slots.Count));
            slots.AddRange(candidate.Icons is { } all && i < all.Count ? all[i] : []);
        }
        // Çevirisi aslıyla aynı (ad, sayı, zaten hedef dilde): kutu gösterilmez.
        // Türkçe harfler iki yanda düzleştirilerek karşılaştırılır: yazı tanımanın "Bos alan"ı motorun "Boş alan"ıyla aynıdır (#1443).
        var similar = candidate.Paragraphs.Select((source, i) => TurkishText.IsUnchanged(IconText.Plain(source), IconText.Plain(text[i])))
            .ToList();
        var keepUnchanged = area.PanelLifetime.HasValue && PhonePanel().Enabled;
        // Sohbet panelinde yalnız aslıyla aynı mesajlar ("ok", kişinin adı) olsa da panel görünür.
        if (similar.All(same => same) && !(keepUnchanged && candidate.Blocks?.Any(block => block.Phone is not null) == true))
        {
            drops.Note("RegionWatcher", $"{area.Name}: çevirisi aslıyla aynı, gösterilmedi", IconText.Plain(string.Join(' ', candidate.Paragraphs)), Log);
            SendCurrent(area, state, started, "", null);
            state.RenderedKey = candidate.Key;
            state.RenderedText = "";
            state.RenderedBox = null;
            state.RenderedLineHeight = null;
            state.RenderedLayout = null;
            state.RenderedBlocks = null;
            return;
        }
        var origin = cached || readyCount == translatedCount ? "hazır çeviri" : readyCount > 0 ? "hazır çeviri+motor" : "motor";
        // Telefonda en alttaki balon da görünsün diye özet daha uzun (X @ErgencMehdi, CS-Q4QVHN: 120 karakterde kesiliyordu).
        var excerpt = area.PanelLifetime.HasValue ? SubtitleLog.Excerpt(IconText.Plain(string.Join(' ', candidate.Paragraphs)), PhoneExcerpt)
            : SubtitleLog.Excerpt(IconText.Plain(string.Join(' ', candidate.Paragraphs)));
        Log?.Invoke($"ek alan {area.Name}: {excerpt} → {origin}");
        if (candidate.Blocks is { } painted && PaintSummary(painted) is { } summary) Log?.Invoke($"ek alan {area.Name}: çizim {summary}");
        if (candidate.CardTrace is { } trace && CardTraceDue(area.Name, trace)) Log?.Invoke($"ek alan {area.Name}: {trace}");
        var (shown, icons) = IconText.Render(string.Join('\n', text), slots);
        var blocks = candidate.Blocks is { } layout ? RenderBlocks(candidate, layout, text, similar, slots, keepUnchanged, partialPhone ? result : null) : null;
        // Satır farkıyla yerinde tutulan, bu okumada da okunamayan satır (seçili satırın soluk yazısı, #1359) kalkmaz: ekran
        // durunca doğrulanan okumada o satır yoktu, çevirisi kayboluyordu. Yalnız satır farkından hemen sonraki çizimde
        // (RenderedKey null) ve yerinde başka yazı yoksa.
        if (!area.PanelLifetime.HasValue && blocks is not null && state.RenderedBlocks is { } carried && state.RenderedKey is null)
        {
            var diff = CarriedRows([.. carried.Select(row => row.Item)], BlockTexts(candidate), listMoved: false);
            foreach (var (r, c) in diff.Kept)
                if (c is null) blocks.Add((-1, carried[r].Item));
        }
        var box = candidate.Box;
        if (partialPhone && blocks is not null)
        {
            if (blocks.Count == 0) return;
            shown = string.Join('\n', blocks.Select(block => block.Item.Translation));
            box = blocks.Select(block => block.Item.Box).Aggregate((first, next) => first.Union(next));
            icons = []; // Her görünür bloğun kendi simgeleri ve konumları Item içinde taşınır.
        }
        // Kısmi gönderide çevirisi bekleyen balonlar düzen satırına yazılır (PhoneCardLog.Layout).
        var pending = partialPhone && candidate.Blocks is { } waiting
            ? waiting.Count(block => Enumerable.Range(block.Start, block.Count).Any(i => i < result.Length && string.IsNullOrWhiteSpace(result[i])))
            : 0;
        SendCurrent(area, state, started, shown, box, candidate.LineHeight, icons.Count > 0 ? icons : null,
                    blocks?.Select(block => block.Item).ToList(), screen: true, pendingPhone: pending);
        state.RenderedKey = candidate.Key;
        state.RenderedText = shown;
        state.RenderedIcons = icons.Count > 0 ? icons : null;
        state.RenderedBox = box;
        state.RenderedLineHeight = candidate.LineHeight;
        state.RenderedLayout = candidate.Blocks;
        state.RenderedBlocks = blocks;
        state.ShownTrace = state.PassSignature;
        (state.Unsteady, state.UnsteadySince) = (0, null);
        NoteRebound(candidate, area);
    }

    private static bool PixelsChangedSinceRead(Frame frame, WatchedArea area, State state)
    {
        var crop = RegionCropper.Crop(frame, area.Region);
        return PixelsChanged(state, crop, RegionCropper.Signature(crop));
    }

    /// <summary>
    /// Her grubun çevirisi kendi yeriyle. Çevirisi aslıyla aynı grup (ad, sayı) atlanır; İngilizcesi görünür kalır.
    /// <paramref name="text"/> simge imlerini bütün alanın sırasıyla taşır; <paramref name="slots"/> o sıradaki simgeler.
    /// </summary>
    internal static List<(int Group, ScreenTranslation.Item Item)> RenderBlocks(
        Candidate candidate, IReadOnlyList<Block> layout, IReadOnlyList<string> text, IReadOnlyList<bool> similar,
        IReadOnlyList<IconSlot> slots, bool keepUnchanged = false, IReadOnlyList<string?>? ready = null)
    {
        var result = new List<(int, ScreenTranslation.Item)>(layout.Count);
        for (var g = 0; g < layout.Count; g++)
        {
            var block = layout[g];
            var range = Enumerable.Range(block.Start, block.Count).ToList();
            // Kısmi telefon yayınında henüz çevrilmemiş balon atlanır: Yanda Panel'deki keepUnchanged onu İngilizce basmasın
            // (Mac/iPhone ve Android PhoneRegionSession.items ile aynı).
            if (ready is not null && range.Any(i => i >= ready.Count || string.IsNullOrWhiteSpace(ready[i]))) continue;
            // Sohbet panelinde çevirisi aslıyla aynı mesaj ("ok", kişinin adı) da görünür; başka yerde atlanır.
            var unchanged = range.All(i => similar[i]);
            // İkiz panelde çevrilmeyen yazı (kişi adı) da özgün hâliyle yazılır: ikiz özgünün eksiksiz kopyası olsun.
            if (unchanged && !(keepUnchanged && block.Phone is not null) && block.Paint?.Mode != PaintMode.Twin) continue;
            var joined = string.Join('\n', range.Select(i => text[i]));
            // Özgün yazı BÜYÜK HARF: çeviri de Türkçe kurallarıyla büyük harf (simge imleri harf değildir, korunur).
            if (block.Look is { Upper: true }) joined = TextStyleSampler.TurkishUpper(joined);
            if (block.Mission) joined = MissionLine.Marker + joined;
            var (translation, icons) = IconText.Render(joined, slots);
            var source = string.Join('\n', range.Select(i => IconText.Plain(candidate.Paragraphs[i])));
            result.Add((g, new ScreenTranslation.Item(source, translation, block.Box, block.LineHeight,
                                                      icons.Count > 0 ? icons : null)
            {
                Style = block.Style, Look = block.Look, Phone = block.Phone, Unchanged = unchanged, Paint = block.Paint,
                Rows = Math.Max(1, block.Rows),
            }));
        }
        return result;
    }

    /// <summary>Paragrafların çevirisi (çevrilmeyen parça null) ve kaçının paket veya komut sözlüğünde bulunduğu.</summary>
    private sealed record Translation(string?[] Result, int ReadyCount);

    // Yalnız kararlı okumaların başarılı çevirileri saklanır.
    private readonly Dictionary<string, Translation> translations = [];

    /// <summary>
    /// Saklanan çevirinin anahtarı: paragraflar ayrı ayrı. Aynı yazı başka satırlardan bölünürse paragraf sayısı değişir;
    /// <see cref="Candidate.Key"/> aynı kalsa da eski çeviri kullanılmaz (dizinin dışına taşardı).
    /// </summary>
    private static string TranslationKey(Candidate candidate) => string.Join('\n', candidate.Paragraphs);

    /// <param name="labelsFirst">
    /// Otomatik bulunan ekran yazısı: kısa arayüz etiketi ("OFF", "Back") paket ve motordan önce, anında sözlükten
    /// (<see cref="UiCommands.TranslateLabel"/>) çevrilir; büyük/küçük harf biçimi korunur.
    /// </param>
    /// <summary>
    /// Çeviri <see cref="TranslationTimeoutMs"/> içinde bitmezse <see cref="TimeoutException"/> (aday korunur, sonraki turda
    /// yeniden denenir). İptali dinlemeyen motorun görevi beklenmez; hatası gözlenmiş sayılır.
    /// </summary>
    private async Task<Translation> Deadline(Task<Translation> request, CancellationTokenSource cancel)
    {
        if (request.IsCompleted) return await request.ConfigureAwait(false);
        var timeout = Task.Delay(TranslationTimeoutMs);
        if (await Task.WhenAny(request, timeout).ConfigureAwait(false) == request) return await request.ConfigureAwait(false);
        cancel.Cancel();
        _ = request.ContinueWith(task => _ = task.Exception, TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously);
        throw new TimeoutException($"çeviri {TranslationTimeoutMs / 1000.0:0.#} sn'de bitmedi");
    }

    private async Task<Translation> TranslateAsync(IReadOnlyList<string> paragraphs, bool labelsFirst = false, CancellationToken cancellationToken = default)
    {
        // Büyük harfli yazının harf karışmaları çeviriden önce düzelir ("NFW WEAPON ACQUIRED" → "NEW…": çeviri "Silah elde
        // edilmedi" çıkıyordu, #1576). Mac/iPhone ve Android aynı.
        paragraphs = [.. paragraphs.Select(OcrLetters.RepairCaps)];
        if (labelsFirst) return await TranslateLabelsAsync(paragraphs, cancellationToken).ConfigureAwait(false);
        // Simgeler paket aramasında yok sayılır, çeviride uydurma adlarla korunur (IconText).
        var prepared = paragraphs.Select(IconText.Protect).ToList();
        string?[] result = [.. paragraphs.Select(paragraph =>
            // Yalnız özel adlardan oluşan yazı ("JASON & LUCIA") çevrilmez (#859).
            (ScreenTranslation.KeepsNames(paragraph) ? paragraph : null)
            ?? (labelsFirst && TranslatesUiCommands ? UiCommands.TranslateLabel(IconText.Plain(paragraph)) : null)
            // Tuş çubuğu (#1606) paketten önce sözlükten: paket aynı sözcüğü diyalogdan çevirmiş olabilir ("SCRUB" → "Ezik...").
            ?? (TranslatesUiCommands ? UiCommands.TranslateCommand(paragraph) : null)
            ?? PackLookup?.Invoke(IconText.Plain(paragraph))?.Text)];
        var readyCount = result.Count(text => text is not null);
        // Zaten Türkçe olan parça (Türkçe harfleri düzleşmiş okunan PS5 menüsü de: "Bos alan", #1443) çevrilmez: aslı kalır,
        // tümü öyleyse kutu gösterilmez. Tek başına okunmuş anlamsız kırıntı ("ORY)", "gund") da motora gitmez.
        for (var i = 0; i < result.Length; i++)
            if (result[i] is null && ((SkipsTurkish && TurkishText.LooksTurkish(paragraphs[i])) || StrayWord.IsStray(paragraphs[i])))
                result[i] = paragraphs[i];
        // Yazı tanımanın bozduğu parça motora gitmez; aslı kalır (gösterilmez), sonraki okuma yeniden denenir (#1293).
        for (var i = 0; i < result.Length; i++)
            if (result[i] is null && Implausible(IconText.Plain(paragraphs[i]))) result[i] = paragraphs[i];
        var missing = Enumerable.Range(0, result.Length).Where(i => result[i] is null).ToList();
        if (missing.Count > 0)
        {
            var texts = missing.Select(i => prepared[i].Text).ToList();
            var translated = await translator.TranslateAllAsync(texts, cancellationToken).ConfigureAwait(false);
            for (var i = 0; i < missing.Count && i < translated.Count; i++) result[missing[i]] = translated[i];
        }
        return new Translation(result, readyCount);
    }

    /// <summary>Dünya yazısı listesinde kalma süresi (oturum içinde).</summary>
    internal const int WorldTextMs = 10 * 60 * 1000;
    private readonly Dictionary<string, (TextBox Box, long At)> autoSeen = new(StringComparer.Ordinal);
    private readonly Dictionary<string, long> worldText = new(StringComparer.Ordinal);

    /// <summary>
    /// Kamera hareket ederken kayan ya da ölçeklenen yazı (aynı metin başka yerde ya da boyda yeniden okundu) oyun
    /// dünyasındadır (poster, plaka, tabela): metni 10 dk dünya yazısı listesine girer, çevrilmez. Arayüz yazısı yerinde durur.
    /// </summary>
    private bool IsWorldText(Candidate candidate)
    {
        var key = candidate.Text;
        if (key.Length == 0) return false;
        var time = now();
        lock (worldText)
        {
            if (worldText.TryGetValue(key, out var until) && until > time) return true;
            if (candidate.Box is not { } box) return false;
            if (autoSeen.TryGetValue(key, out var seen))
            {
                var moved = Math.Abs((box.Left + box.Right) / 2 - (seen.Box.Left + seen.Box.Right) / 2) > 0.02
                            || Math.Abs((box.Top + box.Bottom) / 2 - (seen.Box.Top + seen.Box.Bottom) / 2) > 0.02;
                double height = box.Bottom - box.Top, before = seen.Box.Bottom - seen.Box.Top;
                var scaled = Math.Max(height, before) > 1.15 * Math.Min(height, before);
                if (moved || scaled)
                {
                    if (worldText.Count > 512) worldText.Clear();
                    worldText[key] = time + WorldTextMs;
                    return true;
                }
            }
            if (autoSeen.Count > 512) autoSeen.Clear();
            autoSeen[key] = (box, time);
            return false;
        }
    }

    /// <summary>Oturum terim sözlüğü: otomatik alanlarda çevrilen etiket ve parçalar (kaynak → çeviri).</summary>
    private readonly Dictionary<string, string> terms = new(StringComparer.Ordinal);
    private const int TermLimit = 4096;

    /// <summary>Etiketin çevrilecek parçası: önündeki ve ardındaki tuş adları ("(L1)", "(△)") olduğu gibi kalır.</summary>
    private sealed record LabelPart(string Prefix, string Core, string Suffix)
    {
        public string? Translation { get; set; }
    }

    [System.Text.RegularExpressions.GeneratedRegex(@"^(?:(?:\((?:[LR][1-3]?|[△□○✕])\)|[△□○✕]|[LR][1-3](?=\s))\s*)+")]
    private static partial System.Text.RegularExpressions.Regex KeyPrefix();

    [System.Text.RegularExpressions.GeneratedRegex(@"(?:\s*(?:\((?:[LR][1-3]?|[△□○✕])\)|[△□○✕]|(?<=\s)[LR][1-3]))+$")]
    private static partial System.Text.RegularExpressions.Regex KeySuffix();

    [System.Text.RegularExpressions.GeneratedRegex(@"\s+\d+\s*/\s*\d+$")]
    private static partial System.Text.RegularExpressions.Regex Counter();

    internal static IReadOnlyList<(string Prefix, string Core, string Suffix)> SplitLabel(string paragraph)
    {
        // Simgesi kareden kesilmiş parça bölünmez (simge imleri çeviride korunur).
        if (paragraph.Contains(ButtonIcons.Marker)) return [("", paragraph, "")];
        // Sondaki sayaç ("Default 1 / 3") dokunulmaz; " / " yalnız iki yanında harf varsa ayırıcıdır.
        var counter = Counter().Match(paragraph).Value;
        var body = paragraph[..^counter.Length];
        var pieces = body.Split(" / ");
        if (pieces.Any(piece => !piece.Any(char.IsLetter))) pieces = [body];
        var result = pieces.Select(part =>
        {
            var prefix = KeyPrefix().Match(part).Value;
            var rest = part[prefix.Length..];
            // Baştaki konuşan adı ("Staff Member: 'Sup?", menünün diyalog geçmişi) ve özel ad ("JASON & LUCIA MAP", sekmeler
            // tek parça okununca) çevrilmez, olduğu gibi kalır; yalnız ardındaki yazı çevrilir (Sinan Bey beta.100 3380).
            if (KeptHead(rest) is { } kept)
            {
                prefix += kept;
                rest = rest[kept.Length..];
            }
            var suffix = KeySuffix().Match(rest).Value;
            return (prefix, rest[..^suffix.Length], suffix);
        }).ToList();
        if (counter.Length > 0) result[^1] = result[^1] with { Item3 = result[^1].Item3 + counter };
        return result;
    }

    /// <summary>
    /// Otomatik alanın çevirisi (yoğun menüler): her paragraf " / " ayırıcısından parçalara bölünür, tuş adları ve sayaçlar
    /// olduğu gibi kalır. Parçalar önce oturum terim sözlüğünden, arayüz sözlüğünden ve paketten; kalanların hepsi tek
    /// toplu istekte motordan çevrilir ve terim sözlüğüne yazılır (aynı ekrana dönüşte anında, aynı etiket hep aynı).
    /// </summary>
    /// <summary>Aynı alanın aynı kartı için <see cref="CardTrace"/> satırı en çok bu kadar ms'de bir yazılır (#1717).</summary>
    internal const long CardTraceMs = 15_000;
    private readonly Dictionary<string, long> cardTraces = [];

    /// <summary>
    /// Kart tanı satırı (<see cref="Candidate.CardTrace"/>) yazılsın mı: anahtar alan ve kartın başlığı (satırın ilk
    /// iki noktasına kadar), her anahtar <see cref="CardTraceMs"/>'de bir. Mac/iPhone ve Android aynı.
    /// </summary>
    private bool CardTraceDue(string area, string trace)
    {
        var colon = trace.IndexOf("\": ", StringComparison.Ordinal);
        var key = area + "|" + (colon < 0 ? trace : trace[..colon]);
        var time = now();
        lock (cardTraces)
        {
            if (cardTraces.TryGetValue(key, out var last) && time >= last && time - last < CardTraceMs) return false;
            if (cardTraces.Count > 128) cardTraces.Clear();
            cardTraces[key] = time;
            return true;
        }
    }

    /// <summary>Parça yazı tanımada bozulmuş mu (<see cref="ReadPlausibility"/>); öyleyse günlüğe seyreltilmiş tek satır yazılır.</summary>
    private bool Implausible(string text)
    {
        if (ReadPlausibility.Reason(text) is not { } reason) return false;
        if (implausibleLog.Line(text, reason) is { } line) Log?.Invoke("ek alan: " + line);
        return true;
    }

    private async Task<Translation> TranslateLabelsAsync(IReadOnlyList<string> paragraphs, CancellationToken cancellationToken = default)
    {
        var parts = paragraphs.Select(paragraph => SplitLabel(paragraph).Select(part => new LabelPart(part.Prefix, part.Core, part.Suffix)).ToList()).ToList();
        var pending = new List<LabelPart>();
        foreach (var part in parts.SelectMany(list => list))
        {
            var core = part.Core.Trim();
            if (!core.Any(char.IsLetter)) { part.Translation = part.Core; continue; }
            // Yalnız özel adlardan oluşan sekme ("JASON & LUCIA") çevrilmez (#859).
            if (ScreenTranslation.KeepsNames(core)) { part.Translation = core; continue; }
            // Arayüz sözlüğü (sabit karşılıklar) oturum terim sözlüğünden ve paketten önce (Mac ile aynı).
            var known = TranslatesUiCommands ? UiCommands.TranslateLabelLoosely(core) : null;
            // Zaten Türkçe parça (harfleri düzleşmiş PS5 menüsü de: "EN COK SATANLAR", #1443) terim sözlüğüne ve pakete
            // bakılmadan aslıyla kalır.
            if (known is null && SkipsTurkish && TurkishText.LooksTurkish(core)) known = core;
            if (known is null) lock (terms) terms.TryGetValue(core, out known);
            known ??= PackLookup?.Invoke(IconText.Plain(core))?.Text;
            if (known is not null) part.Translation = known;
            // Tek başına okunmuş anlamsız kırıntı ("ORY)", "gund"): çevrilmez, yanına çizilmez.
            else if (StrayWord.IsStray(core)) part.Translation = part.Core;
            // Yazı tanımanın bozuk okuması (sözlükte ve pakette yok, harflerinin çoğu tuhaf): çevrilmez, aslı kalır.
            else if (ScreenTextNoise.IsGarbled(core)) part.Translation = part.Core;
            // Yazı tanımanın bozduğu parça motora gitmez; aslı kalır (#1293).
            else if (Implausible(IconText.Plain(core))) part.Translation = part.Core;
            else pending.Add(part);
        }
        var unique = pending.Select(part => part.Core.Trim()).Distinct().ToList();
        if (unique.Count > 0)
        {
            var protectedTexts = unique.Select(text => IconText.Protect(text)).ToList();
            var translated = await translator.TranslateAllAsync([.. protectedTexts.Select(item => item.Text)], cancellationToken).ConfigureAwait(false);
            var map = new Dictionary<string, string>(StringComparer.Ordinal);
            for (var i = 0; i < unique.Count && i < translated.Count; i++)
                if (translated[i]?.Trim() is { Length: > 0 } text) map[unique[i]] = text;
            lock (terms)
            {
                if (terms.Count + map.Count > TermLimit) terms.Clear();
                foreach (var (source, text) in map) terms[source] = text;
            }
            foreach (var part in pending) part.Translation = map.GetValueOrDefault(part.Core.Trim());
        }
        // Paket ya da motor görev başlığını olduğu gibi döndürdü ("Hit Kingpin Bowling"): yalnız fiil çevrilir, ad kalır (#1365).
        if (TranslatesUiCommands)
            foreach (var part in parts.SelectMany(list => list))
            {
                var source = part.Core.Trim();
                if (part.Translation is not { } text || !source.Any(char.IsLetter)
                    || !TextMatch.IsSimilar(TextMatch.Normalize(source), TextMatch.Normalize(text), 0.90)
                    || UiCommands.MissionTitle(source) is not { } title) continue;
                part.Translation = title;
                lock (terms)
                    if (terms.ContainsKey(source)) terms[source] = title;
            }
        string?[] result = [.. parts.Select(list => list.Any(part => part.Translation is null) ? null
            : string.Join(" / ", list.Select(part => part.Prefix + part.Translation + part.Suffix)))];
        var readyCount = parts.Count(list => list.All(part => !pending.Contains(part)));
        return new Translation(result, readyCount);
    }

    /// <summary>Çeviri durdu ya da hat yeniden kuruldu: süren tur bırakılır, TV'deki ek alan kutuları kalkar.</summary>
    public void Reset()
    {
        Interlocked.Increment(ref session);
        var anyShown = AnyShown();
        states = [];
        lock (captureGate)
        {
            lastPass = null;
            lastPhonePass = null;
            confirmAt = null;
            latest = null;
        }
        lock (translations) translations.Clear();
        phoneMemory.Clear();
        lock (steadiness) steadiness.Clear();
        lock (terms) terms.Clear();
        lock (worldText)
        {
            worldText.Clear();
            autoSeen.Clear();
        }
        lock (rowPaints)
        {
            rowPaints.Clear();
            mapTextAt = null;
            mapAreas.Clear();
            Interlocked.Exchange(ref cardSeenAt, long.MinValue);
        }
        lock (observedBlocks)
        {
            observedBlocks.Clear();
            rejectedKeys.Clear();
        }
        lock (consoleLines)
        {
            consoleLines.Clear();
            consoleHeld.Clear();
            consoleScreen = false;
        }
        if (screenLock.Holds) anyShown = true;
        screenLock.Reset();
        if (anyShown) server.ClearRegions();
    }
}
