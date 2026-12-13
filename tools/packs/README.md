# Oyun paketi yapım araçları

Marvel's Spider-Man 2 paketi bu betiklerle yapıldı (2026-11-12).
Akış: `extract.py` (herkese açık kaynaktan İngilizce satırlar) → `poolfix.py` (ortak havuzdaki OCR satırlarını
düzeltme) → `translate.py` (Claude ile cümle cümle çeviri) → `review.py` ve `fixcase.py` (denetim) → `build.py`
(biçim 2 paket: SHA-256 anahtarlar, parçalar, bulanık imzalar) → `coverage.py` (havuz satırlarıyla kapsam ölçümü).

GTA VI için kısa OCR satırlarını kapsama önizlemesine dahil etmek üzere:
`python3 tools/packs/coverage.py yerel-rows.jsonl yerel-havuz.json - --title "Grand Theft Auto VI"`.
Başlık verilmezse genel 16 karakterlik alt sınır kullanılır; GTA başlığıyla 8 karakterlik alt sınır
kullanılır (paket GTA'ya kısa satır imzası da yazar). **Bu yalnız tahmindir:** `fuzzy>=0.6` gerçek
istemcinin benzerlik/eşsiz aday eşiği değildir; uygulamalar (dört platform) 16 karakterden kısa satırda
bulanık arama yapmaz. Yerel oyun metinleri ve
OCR dışa aktarımları repoya eklenmez.

Anthropic anahtarı `~/.config/couchsubs/anthropic-key` dosyasından okunur; depoya konmaz. Harcama `ledger.jsonl`'a
yazılır. Kaynaklar ve lisansları THIRD-PARTY-NOTICES.md'de.

`sentences.py`: çok cümleli satırların cümlelerini, Türkçesi aynı sayıda cümleye bölünüyorsa API'siz parça olarak ekler
(GTA V'te ~51 bin, RDR2'de ~47 bin yeni parça; paketler ~3 MB büyür). Henüz gömülü paketlere uygulanmadı.

## Havuzdan otomatik paket (sunucuda, her gece)

`server/pool` Worker'ı (`src/autopack.js`) bu dosyadaki temizlik kurallarıyla her gece 03:02–05:57 UTC arasında (beş dakikada bir) kendisi
paket üretir: en az 2 kurulumun okuduğu satırlar, oyun başına en az 300 temiz satır olunca `pool-<oyun kimliği>` paketi
(Worker'da `ANTHROPIC_API_KEY` secret'ı varsa Claude `claude-opus-5-5` Message Batches ile, yoksa Workers AI `@cf/zai-org/glm-5.3-flash`),
R2'ye ve `index.json`'a. Elle paket (aşağıdaki akış) her zaman öncelikli:
elle paket yüklenince `server/pool/scripts/build-known.mjs` ile `auto/known-keys.bin` yenilenir, otomatik paket o satırları
bırakır. Elle akış daha iyi çeviri (Claude + sözlük + denetim) gerektiğinde kullanılır.

Dev oyunlar (yüz binlerce satır) anahtar imleciyle (installs azalan, key artan) sayfa sayfa gezilir. Claude ile bir
tetiklemede 1000 satır tek Message Batch olarak gider (%50 indirim), sonuç sonraki tetiklemelerde toplanır; bir oyun gecede
en çok 4000, tüm oyunlar 5500 satır (`CLAUDE_LIMITS`, ~2,6 $), toplanan yanıtların usage'ına göre gecede en çok 3 $
(`NIGHT_BUDGET_USD`; gecenin harcaması R2 `auto/state.json` içinde `usd`). Model yazı tanıma çöpü satırı boş döndürürse
satır kalıcı atlanır. Workers AI ile 200 / 2000 / 5000 (`NIGHTLY_LIMIT`, nöron payı). Hesaplar `autopack.js`'te. Çevrilen oyunun paketi gecenin sonunda
(ya da payı dolunca) kurulur ve sürümü artar: `pool-<oyun>` her gece büyür.

## Havuzdan hızlı paket (`poolpack.py`)

Herkese açık bir İngilizce döküm yokken (yeni çıkan oyun) paket, oyuncuların ekranda okuyup ortak havuza gönderdiği
satırlardan yapılır. Uygulamalar her satırla PS5'te o an çalışan oyunun kimliğini (`titleId`, ör. `PPSA01234`) ve adını
gönderir (server/pool, `migrate-2026-11-14-game.sql`'den sonra tutulur), böylece bir oyunun satırları ayrı alınır.

- `poolpack.py titles` · havuzda görülen oyun kimliklerini listeleyecek **okuma** komutunu yazar.
- `poolpack.py query --title … [--game …]` · o oyunun satırlarını alacak **okuma** komutunu yazar; çalıştırmaz.
- `poolpack.py plan <dışa aktarım.json> --id <paket>` · temizler (Türkçe, OCR çöpü, kısa parça, zaten pakette olan),
  aynı anahtardakileri birleştirir, sıklığa göre sıralar, `<paket>.rows.jsonl` yazar ve çeviri maliyetini tahmin eder.
  **Kuru çalıştırmadır**: ağ ve API yok.
- Çeviri yalnız `--translate --limit N` ile yapılır (en sık N satır; `llm.py`'deki model, harcama `ledger.jsonl`'a).
  Çıktı `<paket>.tr.json`, `translate.py` çıktısıyla aynı biçimde; `build.py` doğrudan okur.
- `glossary/gta6.json` · GTA V paketinden API'siz çıkarılmış başlangıç terim ve hitap sözlüğü (`gta6glossary.py` yeniden
  üretir); `plan --translate` bunu modele verir. Denemeler: `python3 -m unittest tools/packs/test_poolpack.py`.

### GTA 6 günü (19 Kasım 2026)

Önceden, Sinan Bey'in onayıyla bir kez: havuz geçişi (`server/pool/migrate-2026-11-14-game.sql`, sonra Worker
yayını) ve oyun bilgisini gönderen uygulama sürümü. Paket sunucusu (server/packs) kurulmadıysa yeni paket yalnız uygulama
güncellemesiyle gider; kuruluysa paket R2'ye yüklenince Mac, Windows, iPhone ve Android bir hafta içinde kendisi indirir.

1. Oyun çıkıp birkaç saat oynanınca kimliği bul:
   `python3 tools/packs/poolpack.py titles` → yazdığı komutu çalıştır (yalnız okur). GTA 6 satırının `title_id`'si alınır.
2. Satırları al: `python3 tools/packs/poolpack.py query --title PPSAxxxxx --min 2 --out /tmp/gta6-pool.json`
   → yazdığı komutu çalıştır. İlk gün az kurulum varsa `--min 1`.
3. Kuru plan: `python3 tools/packs/poolpack.py plan /tmp/gta6-pool.json --id gta-6 --out-dir /tmp/gta6`
   → temiz satır sayısı, en sık satırlar ve tahmini maliyet yazılır. Sözlüğü (`glossary/gta6.json`) gözden geçir.
4. Onaydan sonra çeviri: `… plan /tmp/gta6-pool.json --id gta-6 --out-dir /tmp/gta6 --translate --limit 1000`.
5. Denetim: `python3 tools/packs/fixcase.py core/Sources/CouchSubsCore/Resources/packs /tmp/gta6/gta-6.tr.json` ve en
   sık 100 satıra göz at. İsteğe bağlı ikinci Claude denetimi: `python3 tools/packs/review.py gta-6 /tmp/gta6/gta-6.tr.json /tmp/gta6/gta-6.reviewed.json` (API maliyeti vardır; kullanılırsa 6. adımda `.tr.json` yerine `.reviewed.json` dosyasını ver).
6. Paket: `python3 tools/packs/build.py /tmp/gta6/gta-6.tr.json core/Sources/CouchSubsCore/Resources/packs/gta-6.json.gz
   gta-6 "Grand Theft Auto VI" "CouchSubs havuzu + Claude" core/Sources/CouchSubsCore/Resources/packs`
7. Dağıtım: uygulama sürümüne koy; paket sunucusu varsa `server/packs/README.md`'deki gibi R2'ye yükle ve index.json'u
   yenile (sürüm numarasını artır).
8. Çevrilen satırları havuzda işaretle ki sonraki turda yeniden çevrilmesin (yönetici anahtarıyla, yazma yapar):
   `curl -X POST -H "authorization: Bearer $ADMIN_TOKEN" --data @/tmp/gta6/gta-6.pool-keys.json
   https://couchsubs-pool.enmera.workers.dev/v1/exported`
   Gün içinde yeni satırlar biriktikçe 2-8 tekrarlanır; `--limit` her turda küçük tutulur.

## Bozuk satır temizliği (`packclean.py`)

Yayınlanmış paketten yazı tanıma kaynaklı bozuk satırları siler; API yok, çeviriye dokunmaz (küfür, ton olduğu gibi
kalır), yalnız satırı siler. Silinen türler: iki konuşmacının tek satıra birleştiği satır ("… Boobie: …"), aynı
altyazının iki kez okunduğu satır, başında/sonunda çevrilmemiş büyük harf çöpü kalan satır. Her biri yalnız asıl
parçaları pakette ayrı satır olarak zaten varsa silinir; havuz paketindeki (pool-*) anahtar ana pakette de varsa havuzdaki
silinir (döküm öncelikli). Ayrıntılar betiğin başında.

```sh
python3 scripts/fetch-packs.py   # ya da paketleri R2'den packs/ önekinden indir
python3 tools/packs/packclean.py /tmp/temiz gta-6.json.gz pool-gta-6.json.gz --report /tmp/silinen.jsonl
python3 -m unittest tools/packs/test_packclean.py
```

Yayından önce `silinen.jsonl`'dan rastgele 200 satır elle gözden geçirilir (doğru satır silinme oranı %2'nin altında
olmalı). Yayın: `server/packs/README.md` ("Yeni ya da güncellenen elle paket"): `packs/<id>.json.gz` yüklenir ve
`index.json`'da sürüm artırılıp `sha256`/`size`/`entries` güncellenir.

Havuz paketleri (`pool-*`) sunucuda her gece aynı kurallarla temizlenir (`server/pool/src/packclean.js`; ortak deneme
dosyası `tools/packs/fixtures/packclean-cases.json`, `packcleanfixture.py` üretir). Önce döküm paketleri kendi aralarında,
sonra havuz paketleri temizlenmiş döküm kanıt sayılarak temizlenir; sunucu dökümü R2'deki kanıt dosyasından okur. Elle
paket değişince kanıt yenilenir:
`cd server/pool && node scripts/build-evidence.mjs gta-6.json.gz > gta-6.bin && npx wrangler r2 object put
couchsubs-packs/auto/evidence/gta-6.bin --file gta-6.bin --remote`.

28 Kasım 2026: `gta-6` v10 bu adımla yayınlandı (v9'dan 5.728 satır silindi: 5.344 birleşik konuşmacı, 281 tekrar, 103
büyük harf çöpü; 200 satırlık elle denetimde doğru satır silinme oranı ~%1). v9 ve silinenler listesi R2'de
`arsiv/2026-11-28/` altında.

30 Kasım 2026: `gta-6` v11 aynı adımla yayınlandı (v10'dan 499 satır silindi: 493 birleşik konuşmacı, 2 tekrar, 4 büyük
harf çöpü; 200 satırlık elle denetimde doğru satır silinme bulunmadı, silinen her satırın parçaları temiz pakette ayrı
satır olarak duruyor). Havuz kanıtı değişmedi. v10, eski `index.json` ve silinenler listesi R2'de `arsiv/2026-11-30/`
altında.

1 Aralık 2026: `gta-6` v12 yayınlandı (kullanıcı bildirimleri #1460, #1463, #1464): "Hey!" artık "Selam." değil
"Hey!" (seslenme), "Got it." "Anladım." değil "Tamamdır." (eşyayı almak da olabilir), konuşmacı adı bozuk iki satır
("Lucia! Hey!", "Jason Hey.") düzeltildi. Anahtarlar değişmedi; kanıt (`auto/evidence/gta-6.bin`) yeniden yüklendi.
v11 ve eski `index.json` yerelde yedekte.

2 Aralık 2026: `gta-6` v13 yayınlandı (#1606): duş sahnesinin tuş eylemleri diyalog gibi çevrilmişti, "Scrub" "Ezik..."
değil "Ovala", "Move Hands" "Elleri Hareket Ettir" değil "Ellerini oynat", "Leave and Dress" "ÇIK VE GİYİN." değil
"Çık ve giyin"; "Welcome back." "Hoş geldiniz." değil "Hoş geldin." (Jason Lucia'ya). Anahtarlar değişmedi; kanıt
yeniden yüklendi. v12 ve eski `index.json` yerelde yedekte.

3 Aralık 2026: `gta-6` v14 yayınlandı (#1606): tuş ipucu "Locals" "Lanet olsun." değil "Bölge sakinleri", ad başlığı
"Local" "Mahallede kal!" değil "Bölge sakini", "ATM" "Hmm." değil "ATM"; Jason'ın "Yeah, let me just figure out where.
I'll text you." satırı "Tamam, önce neresi olacağına bir bakayım. Sana mesaj atarım." Anahtarlar değişmedi; kanıt
yeniden yüklendi. v13 ve eski `index.json` yerelde yedekte.

5 Aralık 2026: `gta-6` v15 yayınlandı (#1606): César'ın "In Spanish: What the hell?" satırı "Ne cehennem bu?" değil
"Ne oluyor lan?", "The party's over!" "Parti bitti mi?" değil "Parti bitti!". Anahtarlar değişmedi; kanıt yeniden
yüklendi. v14 ve eski `index.json` yerelde yedekte.

5 Aralık 2026: `gta-6` v16 yayınlandı (#1606): Lucia'nın "Don't be too long." satırı "Çok oyalanmayın." değil "Çok
oyalanma.", "Okay, great." "Tamam... harika." değil "Tamam, harika."; kaynakta bitişik yazılan otel adı "theY"
çevirilerde "theY'ı/theY'a" kalmıştı, 18 satırda "Y'ı/Y'a/Y Hotel" yapıldı (etiketler `#zenithattheY` aynen). Anahtarlar
değişmedi; kanıt yeniden yüklendi. v15 ve eski `index.json` yerelde yedekte.

5 Aralık 2026: `gta-6` v17 yayınlandı (#1606): Jason'ın Lucia'ya söylediği "I'm outside. Come back to the dock." satırı
"Dışarıdayım. İskeleye dönün." değil "Dışarıdayım. İskeleye dön."; aynı cümlenin parça çevirisi ("Come back to the
dock.") de tekil yapıldı. Anahtarlar değişmedi; kanıt yeniden yüklendi, paket dosyasına `sha256` üst verisi yazıldı
(`x-pack-sha256` başlığı yeniden geliyor). v16 ve eski `index.json` yerelde yedekte.

7 Aralık 2026: `gta-6` v18 yayınlandı (#1606): Jason'ın araba takibinde takip ettikleri arabayı kaçırınca söylediği "I think
we lost 'em, Lu." satırı "Sanırım onları ektik, Lu." değil "Sanırım onları kaybettik, Lu."; "Find this bitch!" "Bulun bu
orospuyu!" değil "Bulun şu orospuyu!". Anahtarlar değişmedi; kanıt yeniden yüklendi, paket dosyasına `sha256` üst verisi
yazıldı. v17 ve eski `index.json` yerelde yedekte.

11 Aralık 2026: `gta-6` v19 yayınlandı (#1606): "Locals"/"Local" ad başlıkları "Bölge sakinleri"/"Bölge sakini" değil
"Yerliler"/"Yerli"; ayrıca önerilen 11 satır düzeltildi. Anahtarlar değişmedi; kanıt yeniden yüklendi. v18 ve eski
`index.json` yerelde yedekte.

13 Aralık 2026: `gta-6` v20 yayınlandı (#1717): harita ekranındaki "STUDY" tuş eylemi "Çalışma Odası" değil "İncele"
(paketteki "Examine"/"Inspect" ile aynı). Anahtarlar değişmedi; kanıt yeniden yüklendi. v19 ve eski `index.json`
yerelde yedekte.
