// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// İngilizce tuş çubuğundaki kısa komutlar (GameTranslator UiPrompts, bkz. THIRD-PARTY-NOTICES.md).
enum UiCommands {
    private static let commands: [String: String] = [
        "ADD MARKER": "İşaret ekle", "SET DESTINATION": "Hedef belirle", "REMOVE DESTINATION": "Hedefi kaldır",
        "RECENTER": "Ortala", "2D VIEW": "2B görünüm", "3D VIEW": "3B görünüm",
        "ZOOM": "Yakınlaştır", "EXIT": "Çık", "BACK": "Geri",
        "SELECT": "Seç", "CLOSE": "Kapat", "CLOSE MENU": "Menüyü kapat",
        "MENU": "Menü", "OPEN": "Aç", "NEXT PAGE": "Sonraki sayfa",
        "PREVIOUS PAGE": "Önceki sayfa", "SHOW TEXT": "Metni göster", "SHOW": "Göster",
        "FLIP": "Çevir", "PUT DOWN": "Bırak", "PICK UP": "Al",
        "DRINK": "İç", "EAT": "Ye", "WEAR": "Giy",
        "TAKE OFF": "Çıkar", "BUY": "Satın al", "SELL": "Sat",
        "PAY": "Öde", "PAY LATER": "Sonra öde", "PAY NOW": "Şimdi öde",
        "ACCEPT": "Kabul et", "DECLINE": "Reddet", "YES": "Evet",
        "NO": "Hayır", "CONFIRM": "Onayla", "CANCEL": "İptal",
        "GOODBYE": "Hoşça kal", "GREET": "Selamla", "TALK": "Konuş",
        "DEFUSE": "Yatıştır", "PROVOKE": "Kışkırt", "WARN": "Uyar",
        "OFFER RIDE": "Arabaya çağır", "ENTER": "Gir", "LEAVE": "Çık",
        "SKIP": "Geç", "CONTINUE": "Devam et", "RETRY": "Tekrar dene",
        "RESTORE ALL": "Hepsini geri yükle", "RESTORE DEFAULT": "Varsayılana döndür", "PREVIEW": "Önizle",
        "PAUSE PREVIEW": "Önizlemeyi durdur", "ADJUST": "Ayarla", "SCROLL": "Kaydır",
        "REFUEL": "Yakıt al", "LIFT": "Kaldır", "ORDER": "Sipariş ver",
        "MAYBE LATER": "Belki sonra", "PHOTO STUDIO": "Fotoğraf stüdyosu", "REMINDERS": "Hatırlatıcılar",
        // GTA 6 duraklatma menüsü ve harita ipuçları (Sinan Bey, 24 Kas: sabit karşılıklar, çeviri motorundan önce).
        "ADD WAYPOINT": "İşaret ekle", "RETRY CHECKPOINT": "Kontrol noktasını yeniden dene",
        "RESTART MISSION": "Görevi yeniden başlat", "QUIT MISSION": "Görevden çık",
        "ROTATE": "Döndür", "INTERACT": "Etkileşim", "USE": "Kullan",
        "KNOCK": "Kapıyı çal", "CALL": "Ara", "HANG UP": "Telefonu kapat",
        "ANSWER": "Cevapla", "IGNORE": "Yoksay", "REPLY": "Yanıtla",
        "DELETE": "Sil", "SAVE": "Kaydet", "VIEW": "Görüntüle",
        "INSPECT": "İncele", "SEARCH": "Ara", "HIDE": "Saklan",
        "JOIN": "Katıl", "TERMS": "Koşullar", "MARKERS": "İşaretler",
        "DROP": "Bırak", "EQUIP": "Kuşan", "UNEQUIP": "Çıkar",
        "STORE": "Mağaza", "SWITCH DISPLAY": "Görünümü değiştir", "HELP": "Yardım", "OPTIONS": "Seçenekler",
        "CAMERA": "Kamera", "TOGGLE": "Aç / kapat", "GRAB": "Tut",
        "SIT": "Otur", "STAND UP": "Kalk", "SLEEP": "Uyu",
        "SHOWER": "Duş al", "TURN OFF": "Kapat", "TURN ON": "Aç",
        "WATCH": "İzle", "LISTEN": "Dinle", "DRIVE": "Sür",
        "GET IN": "Bin", "GET OUT": "İn", "STEAL": "Çal",
        "HACK": "Hackle", "LOOT": "Yağmala", "COLLECT": "Topla",
        // GTA 6 telefonu ve bar menüsü ("SCROLL / SEND / BACK", "TIP $10 / ORDER / BARTENDER").
        "SEND": "Gönder", "TIP": "Bahşiş ver", "BARTENDER": "Barmen",
        // GTA 6 duş sahnesinin tuş eylemleri (#1606): kendi ek alanda tek sözcük bağlamsız çevriliyordu ("SCRUB" → "Ezik...",
        // "LEAVE" → "Defolun."). Tuş eylemi emir kipinde: "LEAVE" her yerde "Çık".
        "SCRUB": "Ovala", "LEAVE AND DRESS": "Çık ve giyin", "MOVE HANDS": "Ellerini oynat",
        // GTA 6 sualtı ve elde eşya tuş ipuçları (#1897: sağ alttaki "DIVE", "SURFACE", "THROW (R2)").
        "DIVE": "Dal", "SURFACE": "Yüzeye çık", "THROW": "Fırlat",
    ]

    /// Bütün parçalar bilinen büyük harfli komutlarsa çevirir; aralarındaki ve sondaki simgeleri korur.
    static func translate(_ paragraph: String) -> String? {
        let marker = String(ButtonIcons.marker)
        var translated: [String] = []
        var found = false
        for part in paragraph.components(separatedBy: marker) {
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,:!?"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                translated.append("")
            } else {
                guard let command = commands[text] else { return nil }
                translated.append(command)
                found = true
            }
        }
        guard found else { return nil }
        return translated.joined(separator: " \(marker) ").split(separator: " ").joined(separator: " ")
    }

    /// Kullanıcının kendi ek alanında tuş çubuğu (`translate`), harf büyüklüğünden bağımsız (#1606, Android beta.121): yazı
    /// tanıma GTA 6'nın küçük büyük harfli yazısını "Scrub", "Move Hands L" diye okuyunca sözlükte bulunmuyor, paketteki
    /// diyalog satırı ("Scrub" → "Ezik...") ya da motor ("Elleri Hareket Ettir") çeviriyordu. Her parça sözlükteki bir komut
    /// olmalı; parçanın başında ya da sonunda simgeden okunmuş tek karakter yok sayılır. Cümle sonu imiyle biten parça
    /// ("Get out!", "Leave.") diyalog olabilir, sözlüğe bakılmaz. Windows ve Android (TranslateCommand / translateCommand) aynı.
    static func translateCommand(_ paragraph: String) -> String? {
        if let exact = translate(paragraph) { return exact }
        let marker = String(ButtonIcons.marker)
        var translated: [String] = []
        var found = false
        for part in paragraph.components(separatedBy: marker) {
            let raw = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty {
                translated.append("")
                continue
            }
            if let last = raw.last, ".!?…".contains(last) { return nil }
            // Simgenin okunuşu ("©", "(O)", "@") harf ve rakam dışında kalır: sözcük ayırıcı sayılır.
            // "R|" (R1'in okunuşu) için R/L'den sonraki "|" kalır.
            let chars = Array(raw)
            var words = String(chars.indices.map { i in
                chars[i].isLetter || chars[i].isNumber || (chars[i] == "|" && i > 0 && "RLrl".contains(chars[i - 1])) ? chars[i] : " "
            }).split(separator: " ").map(String.init)
            // Baştaki/sondaki tuş adı ("R2", yanlış okunuşu "Ri" de, #1809) düzgün adıyla kalır; başka tek karakter simge
            // kırıntısıdır, atılır.
            var head: String?, tail: String?
            if words.count >= 2, words[words.count - 1].count <= 2, let name = ButtonIcons.buttonName(words[words.count - 1]) {
                tail = name
                words.removeLast()
            } else if words.count >= 2, words[words.count - 1].count == 1 { words.removeLast() }
            if words.count >= 2, words[0].count <= 2, let name = ButtonIcons.buttonName(words[0]) {
                head = name
                words.removeFirst()
            } else if words.count >= 2, words[0].count == 1 { words.removeFirst() }
            let key = LatinLookalikes.latin(words.joined(separator: " ")).uppercased(with: Locale(identifier: "en_US_POSIX"))
            guard key.contains(where: { $0.isLetter }),
                  let command = commands[key] ?? nearCommand(key).flatMap({ commands[$0] }) else { return nil }
            translated.append([head, command, tail].compactMap { $0 }.joined(separator: " "))
            found = true
        }
        guard found else { return nil }
        return translated.joined(separator: " \(marker) ").split(separator: " ").joined(separator: " ")
    }

    /// Menünün tuş çubuğundaki eylemler (#1774, Lies of P): altyazı alanında simgesi okunmadan tek başına okunan "Equip",
    /// "Unequip", "Next", "Close", "O Select" altyazı gibi çeviriye gidiyordu. Yalnız menüde düğme olan, konuşmada çıplak
    /// (noktalamasız) söylenmeyecek sözcükler: "Yes", "No", "Help", "Listen", "Run", "Leave" gibi replik olabilenler yok.
    /// Hepsi `commands` ya da `labels` anahtarıdır. Windows ve Android (BarActions / barActions) aynı.
    static let barActions: Set<String> = [
        "EQUIP", "UNEQUIP", "NEXT", "PREVIOUS", "CLOSE", "CLOSE MENU", "BACK", "CONFIRM", "CANCEL", "SELECT", "ROTATE",
        "SWITCH DISPLAY", "EXIT", "ZOOM", "RECENTER", "NEXT PAGE", "PREVIOUS PAGE", "SHOW TEXT", "OPTIONS", "MENU",
        "APPLY", "RESET", "RESTORE DEFAULT", "RESTORE ALL", "DEFAULT", "PREVIEW", "ADJUST", "SCROLL", "INSPECT",
        "INTERACT", "TOGGLE", "SKIP", "DELETE", "ADD MARKER", "ADD WAYPOINT", "SET DESTINATION", "2D VIEW", "3D VIEW",
    ]

    /// Sözcüklerin hepsi (soldan, önce iki sözcüklü eylem) tuş çubuğu eylemi mi: "Equip", "Switch Display Select".
    static func isBarActions(_ words: [String]) -> Bool {
        let keys = words.map { LatinLookalikes.latin($0).uppercased(with: Locale(identifier: "en_US_POSIX")) }
        guard !keys.isEmpty else { return false }
        var i = 0
        while i < keys.count {
            if i + 1 < keys.count, barActions.contains(keys[i] + " " + keys[i + 1]) {
                i += 2
            } else if barActions.contains(keys[i]) {
                i += 1
            } else {
                return false
            }
        }
        return true
    }

    /// Eylem sözlükte mi (ortak deneme: her `barActions` anahtarının Türkçesi olmalı).
    static func hasEntry(_ key: String) -> Bool { commands[key] != nil || labels[key] != nil }

    /// Tuş çubuğu komutunun bir harfi yanlış okunmuşsa (#1809: "HOVE HANDS" ← "MOVE HANDS") sözlükteki komut: en az beş
    /// harfli okumada tek düzenleme farkıyla (ilk harf de) eşleşen tek komut; iki komut eşit yakınsa nil. Tek sözcüklü okuma
    /// gerçek bir sözcük olabilir ("STEEL" / "STEAL"): en az yedi harf ister. Etiket sözlüğündeki okuma komut sayılmaz.
    /// Windows ve Android (NearCommand / nearCommand) aynı.
    static func nearCommand(_ key: String) -> String? {
        let letters = key.filter(\.isLetter).count
        guard letters >= 5, labels[key] == nil, key.contains(" ") || letters >= 7 else { return nil }
        let found = commands.keys.filter { abs($0.count - key.count) <= 1 && oneEdit($0, key) }
        return found.count == 1 ? found.first : nil
    }

    /// Menülerin kısa etiketleri (ayar değerleri, sekme ve düğme adları). `commands`'ta olan bir etiketin orada kayıtlı
    /// Türkçesi kullanılır; bunlar yalnız orada olmayanlardır (Windows/Android: UiCommands ile aynı).
    private static let labels: [String: String] = [
        "ON": "Açık", "OFF": "Kapalı", "LOAD": "Yükle", "SETTINGS": "Ayarlar", "MAP": "Harita",
        "RESUME": "Sürdür", "QUIT": "Çık", "NEXT": "İleri", "PREVIOUS": "Önceki", "ALL": "Tümü",
        "NONE": "Hiçbiri", "DEFAULT": "Varsayılan", "APPLY": "Uygula", "RESET": "Sıfırla",
        "INVENTORY": "Envanter", "OUTFITS": "Kıyafetler", "OUTFIT": "Kıyafet", "WEAPONS": "Silahlar",
        "STATS": "İstatistikler", "GAME": "Oyun", "GAME STORE": "Oyun mağazası", "BRIEF": "Özet", "PROGRESS": "İlerleme", "VEHICLES": "Araçlar",
        "ANIMALS": "Hayvanlar",
        // Aksiyon RPG envanter ve seviye ekranının tek sözcüklü başlıkları (#1774, Lies of P): menü durumu dışında
        // okunan alanda kısa yazı süzgeci (en az 8 harf, iki sözcük) bunları gürültü sayıp atıyordu; sözlükteki etiket
        // kısa da olsa çevrilir.
        "EQUIPMENT": "Ekipman", "CAPACITY": "Kapasite", "TECHNIQUE": "Teknik", "ACCESSORY": "Aksesuar",
        "ACCESSORIES": "Aksesuarlar", "LEVEL UP": "Seviye atla", "WEAPON": "Silah", "ARM": "Kol",
        // Menü şeridinin sekmeleri (#1372): her sekme ayrı etiket olarak çevrilir.
        "GALLERY": "Galeri", "STATISTICS": "İstatistikler", "JOURNAL": "Günlük",
        // Ayarlar › Kumanda şeması önizlemesi (#1362): kısa arayüz komutları diyalog gibi çevriliyordu ("RUN" → "KAÇ!",
        // "MOVE" → "ÇEKİL!", "DETONATE EXPLOSIVES" → "DETONATE EXPLOSIVES YAP"). Etiket olarak sabit karşılıklar.
        "RUN": "Koş", "MOVE": "Hareket", "SPRINT": "Depar", "WALK": "Yürü", "JUMP": "Zıpla", "CLIMB": "Tırman",
        "CROUCH": "Eğil", "COVER": "Siper", "SHOOT": "Ateş et", "AIM": "Nişan al", "MELEE": "Yakın dövüş",
        "RELOAD": "Şarjör değiştir", "HOLSTER": "Silahı kılıfa koy", "CELLPHONE": "Cep telefonu", "PHONE": "Telefon",
        "RADIO CONTROLS": "Radyo kontrolleri", "RADIO MENU": "Radyo menüsü", "RADIO": "Radyo", "OBJECTIVE": "Hedef",
        "MINIMAP": "Mini harita", "DETONATE EXPLOSIVES": "Patlayıcıları patlat", "DETONATE": "Patlat",
        "LOADOUT": "Teçhizat", "QUICK NAVIGATION": "Hızlı gezinme", "PARTNER MENU": "Partner menüsü",
        "PAUSE": "Duraklat", "LOOK BEHIND": "Arkana bak", "WEAPON WHEEL": "Silah çarkı",
        "INTERACTION MENU": "Etkileşim menüsü", "ACCELERATE": "Hızlan", "BRAKE": "Fren", "REVERSE": "Geri vites",
        "HANDBRAKE": "El freni", "HORN": "Korna", "HEADLIGHTS": "Farlar", "SWIM": "Yüz", "TAKE COVER": "Siper al",
        "THROW": "Fırlat", "SPECIAL ABILITY": "Özel yetenek", "SWITCH CHARACTER": "Karakter değiştir",
        "SWITCH WEAPON": "Silah değiştir", "CONTROLS": "Kontroller",
        // Haritanın görev listesi ve görev kartı (#1365): "GOAL" motordan "GOL." dönüyordu; arayüz etiketi olarak sabit.
        "GOAL": "Hedef", "GOALS": "Hedefler", "OBJECTIVES": "Hedefler", "MISSION": "Görev", "MISSIONS": "Görevler",
        "STORY": "Hikâye", "OPTIONAL": "İsteğe bağlı", "REWARD": "Ödül", "REWARDS": "Ödüller",
        // Haritanın sekme ve bölüm başlıkları (#1365 beta.105): motordan "Stick Ups" → "Soygunları mı?", çete adı
        // "Kingfishers" → "Yalıçapkınları!" dönüyordu. Çete adı olduğu gibi kalır.
        "ROBBERIES": "Soygunlar", "STICK UPS": "Silahlı soygunlar", "TARGETS": "Hedefler", "ACTIVITIES": "Etkinlikler", "EXPLORATION": "Keşif", "KINGFISHERS": "Kingfishers",
        // Duraklatma menüsü (#1782, Indiana Jones): "RESUME GAME" sözcük sözcük "SÜRDÜR OYUN" çevriliyor (`translateTabs`),
        // "QUIT GAME" ve "RESTART CHECKPOINT" motora gidiyordu. Bütün etiket olarak sabit karşılıklar.
        "RESUME GAME": "Oyunu sürdür", "QUIT GAME": "Oyundan çık", "RESTART CHECKPOINT": "Kontrol noktasından yeniden başla",
        "GAME MANUAL": "Oyun kılavuzu", "NEW GAME": "Yeni oyun", "LOAD GAME": "Oyun yükle", "SAVE GAME": "Oyunu kaydet",
        "MAIN MENU": "Ana menü", "QUIT TO MAIN MENU": "Ana menüye dön",
    ]

    /// Görev başlığı: emir fiili ve ardında özel ad ("Hit Kingpin Bowling", "Meet Bret"). Motor özel adı görüp başlığı
    /// olduğu gibi döndürünce başlık hiç çevrilmiyordu (#1365); yalnız fiil çevrilir, ad olduğu gibi kalır ve Türkçe eki
    /// alır ("Kingpin Bowling'i Soy", "Bret ile Buluş"). Adın her sözcüğü büyük harfle başlar, yalnız harf; bağlaç/edat
    /// ("for", "the") ya da iyelik ("Vicki's") varsa başlık bu kalıba girmez. Yalnız motor çevirmediğinde kullanılır
    /// (Windows/Android aynı).
    private static let titleVerbs: [(verb: String, suffix: String, turkish: String)] = [
        ("hit", "i", "Soy"), ("rob", "i", "Soy"), ("meet", "", "ile Buluş"), ("visit", "i", "Ziyaret Et"),
        ("find", "i", "Bul"), ("check out", "a", "Göz At"), ("go to", "a", "Git"), ("head to", "a", "Git"),
        ("return to", "a", "Dön"), ("call", "i", "Ara"), ("follow", "i", "Takip Et"), ("steal", "i", "Çal"),
        ("protect", "i", "Koru"), ("chase", "i", "Kovala"), ("rescue", "i", "Kurtar"), ("defend", "i", "Savun"),
        ("explore", "i", "Keşfet"), ("investigate", "i", "Araştır"), ("pick up", "i", "Al"), ("help", "a", "Yardım Et"),
    ]

    static func missionTitle(_ title: String) -> String? {
        let words = title.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        guard (2...6).contains(words.count), !TextStyleSampler.isUpper(title) else { return nil }
        let posix = Locale(identifier: "en_US_POSIX")
        for entry in titleVerbs {
            let verb = entry.verb.split(separator: " ").map(String.init)
            guard words.count > verb.count,
                  zip(words, verb).allSatisfy({ $0.0.lowercased(with: posix) == $0.1 }),
                  words[0].first?.isUppercase == true else { continue }
            let name = Array(words.dropFirst(verb.count))
            guard name.allSatisfy({ word in
                word.first?.isUppercase == true && word.count >= 2 && word.allSatisfy { $0.isLetter || $0 == "-" }
            }) else { return nil }
            let joined = name.joined(separator: " ")
            let object = entry.suffix.isEmpty ? joined : TurkishSuffix.attach(joined, suffix: entry.suffix)
            return object + " " + entry.turkish
        }
        return nil
    }

    /// Etiketin sonunda önündeki sözcüklerden ayrı duran tek harf (yazı tanımanın tuş simgesinden okuduğu harf, #1362:
    /// "RADIO CONTROLS f" → "RADYO KONTROLLERİ F", "RADIO MENU (I") atılır. Yalnız en az iki sözcüklü (iki harften uzun)
    /// etiketin sonunda ve şu durumlarda: harf parantezle okunmuş; BÜYÜK HARFLİ etiketin sonunda küçük harf; ya da BÜYÜK
    /// HARFLİ etiketin sonunda tuş yüzü harfi (A, B, X, Y, F, E, Q, R, L, I, O). Harfin sözcüğe ait olduğu etiket ("PRESS A",
    /// "PLAN B"; önündeki sözcük `glyphOwners`'da) dokunulmaz (Windows/Android aynı).
    static func withoutKeyGlyph(_ label: String) -> String {
        let tokens = label.split(separator: " ").map(String.init)
        guard tokens.count >= 3, let last = tokens.last else { return label }
        let core = last.trimmingCharacters(in: CharacterSet(charactersIn: "([{)]}"))
        guard core.count == 1, let letter = core.first, letter.isLetter, letter.isASCII else { return label }
        let head = Array(tokens.dropLast())
        let posix = Locale(identifier: "en_US_POSIX")
        guard head.filter({ $0.filter(\.isLetter).count >= 2 }).count >= 2,
              !glyphOwners.contains(head[head.count - 1].uppercased(with: posix)) else { return label }
        let letters = head.joined().filter(\.isLetter)
        let upperHead = !letters.isEmpty && letters.allSatisfy(\.isUppercase)
        let bracketed = last != core
        let glyph = bracketed || (upperHead && (letter.isLowercase || "ABXYFEQRLIO".contains(letter)))
        return glyph ? head.joined(separator: " ") : label
    }

    /// Kullanıcının kendi ek alanında `withoutKeyGlyph`: sondaki tuş simgesi harfi yalnız kalanı bilinen bir tuş çubuğu
    /// komutuysa (`translate`) atılır (#1606: GTA 6 duş sahnesinde sol çubuk simgesi "L" okununca "MOVE HANDS L" sözlükte
    /// bulunmuyor, tuş istemi sayılmayıp İngilizcenin üstü örtülüyordu). Windows ve Android aynı.
    static func withoutCommandGlyph(_ label: String) -> String {
        let stripped = withoutKeyGlyph(label)
        return stripped != label && translate(stripped) != nil ? stripped : label
    }

    /// Ardındaki tek harf kendisine ait olan sözcükler ("PRESS A", "PLAN B", "BUTTON X").
    private static let glyphOwners: Set<String> = [
        "PRESS", "HOLD", "TAP", "USE", "KEY", "BUTTON", "PLAN", "TYPE", "CLASS", "GRADE", "PART", "SIDE", "VITAMIN",
        "ROUTE", "LEVEL", "ZONE", "AREA", "SECTOR", "GATE", "BLOCK", "TEAM", "GROUP", "OPTION", "CHAPTER", "ACT",
        "STAGE", "SEASON", "EPISODE", "FLOOR", "ROOM", "SLOT", "PLAYER", "MODE", "SECTION",
    ]

    /// `translateLabel`, yazı tanımanın etikete kattığı kırıntıyla da: simge imleriyle ayrılan her parça ayrı aranır;
    /// baştaki ya da sondaki en çok iki harflik kırıntı (simgenin yanlış okunuşu: "pi Settings", "EXIT OR") tuş adıysa
    /// düzgün adıyla kalır, değilse atılır. Bir parça bulunmazsa nil (Windows/Android ile aynı).
    static func translateLabelLoosely(_ label: String) -> String? {
        let marker = ButtonIcons.marker
        if label.contains(marker) {
            var done: [String] = []
            var any = false
            for part in label.split(separator: marker, omittingEmptySubsequences: false) {
                if part.trimmingCharacters(in: .whitespaces).isEmpty { done.append(""); continue }
                guard let turkish = translateLabelLoosely(String(part)) else { return nil }
                done.append(turkish)
                any = true
            }
            guard any else { return nil }
            return done.joined(separator: " \(marker) ").split(separator: " ").joined(separator: " ")
        }
        if let direct = translateLabel(label) { return direct }
        if let tabs = translateTabs(label) { return tabs }
        let words = label.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return nil }
        // Baştaki ya da sondaki kırıntı tuş adıysa ("R3 LOOK BEHIND", "SCRUB Ri") düzgün adıyla kalır ("R1"; #1809: "Ri"
        // Türkçe büyük harfle "Rİ" çiziliyordu); değilse ("1 Map", "pi Settings", "EXIT OR") atılır.
        if words[0].count <= 2, let rest = translateLabel(words.dropFirst().joined(separator: " ")) {
            return ButtonIcons.buttonName(words[0]).map { $0 + " " + rest } ?? rest
        }
        if words[words.count - 1].count <= 2, let head = translateLabel(words.dropLast().joined(separator: " ")) {
            return ButtonIcons.buttonName(words[words.count - 1]).map { head + " " + $0 } ?? head
        }
        return nil
    }

    /// Tek satır okunan sekme çubuğu ("JASON & LUCIA MAP BRIEF"): "AD & AD" olduğu gibi kalır, kalan her sözcük sözlükte
    /// olmalı. Motora gitmez, her karede aynı çeviri (beta.100: aynı çubuk "MAP ÖZET", "HARİTA ÖZET", "MAP ÖZETİ" oluyordu).
    /// Yalnız BÜYÜK HARFLİ yazıda (Windows/Android ile aynı).
    static func translateTabs(_ label: String) -> String? {
        let words = label.split(separator: " ").map(String.init)
        guard words.count >= 2, TextStyleSampler.isUpper(label) else { return nil }
        var out: [String] = []
        var i = 0
        while i < words.count {
            if i + 2 < words.count, words[i + 1] == "&" {
                out += words[i...(i + 2)]
                i += 3
                continue
            }
            // "&" okunmamış ad çifti ("JASON LUCIA MAP", #1372) de olduğu gibi kalır.
            if i + 1 < words.count, ScreenTranslation.isNamePair(words[i] + " " + words[i + 1]) {
                out += words[i...(i + 1)]
                i += 2
                continue
            }
            guard let word = translateLabel(words[i]) else { return nil }
            out.append(word)
            i += 1
        }
        return out.joined(separator: " ")
    }

    /// Menüdeki kısa etiketin Türkçesi ("OFF" → "KAPALI", "Off" → "Kapalı", "off" → "kapalı"): etiketin tamamı sözlükte
    /// olmalı (büyük/küçük harf fark etmez); biçimi Türkçe kurallarıyla korunur (i → İ). Sözlükte yoksa nil.
    static func translateLabel(_ label: String) -> String? {
        let words = label.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,:!?"))
            .trimmingCharacters(in: .whitespaces)
        guard words.contains(where: \.isLetter) else { return nil }
        let key = LatinLookalikes.latin(words).uppercased(with: Locale(identifier: "en_US_POSIX"))
        guard let turkish = commands[key] ?? labels[key] ?? commands[nearKey(key) ?? ""] ?? labels[nearKey(key) ?? ""]
            ?? splitU(key).flatMap({ commands[$0] ?? labels[$0] }) else { return nil }
        let letters = words.filter(\.isLetter)
        let turkishLocale = Locale(identifier: "tr_TR")
        if letters.allSatisfy(\.isUppercase) { return turkish.uppercased(with: turkishLocale) }
        if letters.allSatisfy(\.isLowercase) { return turkish.lowercased(with: turkishLocale) }
        // Her sözcüğü büyük harfle başlayan etiket ("Set Destination", "Photo Studio"): Türkçesi de öyle ("Hedef Belirle").
        let titled = words.split(separator: " ").allSatisfy { $0.first?.isUppercase == true || !$0.contains(where: \.isLetter) }
        if titled, words.contains(" ") {
            return turkish.split(separator: " ").map { word in
                String(word.prefix(1)).uppercased(with: turkishLocale) + word.dropFirst()
            }.joined(separator: " ")
        }
        return turkish
    }

    /// Büyük harfli yazıda "U" iki dikme okunur ("QUIT" → "QLIIT", "QI.IIT", "QI-IIT", "QL.IIT"; #1782 Indiana Jones
    /// duraklatma menüsü): iki büyük harfin arasındaki "LI", "II", "L.I", "I.I", "I-I" "U" olur. Yalnız sözlükte tam
    /// karşılığı olursa kullanılır (`translateLabel`). Değişen bir şey yoksa nil (Windows/Android aynı).
    static func splitU(_ key: String) -> String? {
        let fixed = key.replacingOccurrences(of: #"(?<=\p{Lu})[IL][.\-]?I(?=\p{Lu})"#, with: "U", options: .regularExpression)
        return fixed == key ? nil : fixed
    }

    /// Yazı tanımanın tek harfini yanlış okuduğu etiket ("SET DESTINATlON", "SETTINQS"): en az yedi harflik anahtarlardan
    /// tek harf farkla (değişen, eksik ya da fazla) eşleşen tek anahtar; birden çoğu eşleşirse nil (Windows/Android aynı).
    static func nearKey(_ key: String) -> String? {
        guard key.count >= 7 else { return nil }
        let found = Set(commands.keys).union(labels.keys).filter { $0.count >= 7 && abs($0.count - key.count) <= 1 && oneEdit($0, key) }
        return found.count == 1 ? found.first : nil
    }

    /// İki yazı en çok bir düzenlemeyle (bir harf değişmesi, eklenmesi ya da silinmesi) aynı mı.
    static func oneEdit(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        if x == y { return true }
        if x.count == y.count { return zip(x, y).filter { $0 != $1 }.count == 1 }
        let (long, short) = x.count > y.count ? (x, y) : (y, x)
        guard long.count == short.count + 1 else { return false }
        var i = 0, j = 0, skipped = false
        while i < long.count, j < short.count {
            if long[i] == short[j] { i += 1; j += 1 }
            else if skipped { return false }
            else { skipped = true; i += 1 }
        }
        return true
    }

    /// Haritanın tuş çubuğu komutları: biri okunduysa ekran GTA 6 haritasıdır (`isMapScreen`).
    private static let mapHints: Set<String> = [
        "RECENTER", "2D VIEW", "3D VIEW", "ADD MARKER", "ADD WAYPOINT", "SET DESTINATION", "REMOVE DESTINATION",
    ]

    /// Haritanın görev listesinin bölüm başlıkları: ikisi birlikte okunduysa ekran haritadır (`isMapScreen`).
    private static let mapSections: Set<String> = [
        "STORY", "OPTIONAL", "ROBBERIES", "STICK UPS", "TARGETS", "ACTIVITIES", "EXPLORATION",
    ]

    /// Okunan yazı haritanın yazısı mı (#1385, Android beta.118, CS-2DJKKN): kullanıcının kendi ek alanında harita düzenini
    /// bulan dedektör yok (otomatik ekran yazısı kapalıyken hiç çalışmıyor); alan haritanın listesini okuyunca liste
    /// satırları haritanın ortasına dev ikiz panele yazılıyordu. Simge imleriyle ve " / " ile ayrılan parçalardan biri
    /// haritanın tuş çubuğu komutuysa ("RECENTER", "2D VIEW", "ADD MARKER") ya da iki ayrı bölüm başlığı ("STORY",
    /// "OPTIONAL") okunduysa true. Parçanın başında ya da sonunda simgeden okunmuş en çok iki karakterlik kırıntı yok
    /// sayılır. Windows ve Android (UiCommands.IsMapScreen / isMapScreen) aynı.
    static func isMapScreen(_ paragraphs: [String]) -> Bool {
        let posix = Locale(identifier: "en_US_POSIX")
        var sections = Set<String>()
        for paragraph in paragraphs {
            for piece in paragraph.split(whereSeparator: { $0 == ButtonIcons.marker || $0 == "/" }) {
                let words = piece.uppercased(with: posix).split(separator: " ")
                    .map { word in String(word.filter { $0.isLetter || $0.isNumber }) }
                    .filter { !$0.isEmpty }
                guard !words.isEmpty else { continue }
                var forms = [words.joined(separator: " ")]
                if words.count >= 2, words[0].count <= 2 { forms.append(words.dropFirst().joined(separator: " ")) }
                if words.count >= 2, words[words.count - 1].count <= 2 { forms.append(words.dropLast().joined(separator: " ")) }
                for form in forms {
                    if mapHints.contains(form) { return true }
                    if mapSections.contains(form) { sections.insert(form) }
                }
            }
        }
        return sections.count >= 2
    }

    /// Satırlardan biri haritanın tuş çubuğu komutunu ("RECENTER", "2D VIEW", "ADD MARKER", "SET DESTINATION") sözcük olarak
    /// içeriyor mu: yazı tanıma tuş çubuğunu yanındaki yer adıyla tek satır okusa da ("STREETWEAR Bayside RECENTER 2D VIEW";
    /// `isMapScreen` yalnız parçanın tamamına bakar). Hazır mesaj alanının harita okuması için (`ScreenTextKind.dropsMapBar`,
    /// #1717). Windows ve Android aynı.
    static func mentionsMapBar(_ lines: [String]) -> Bool {
        let posix = Locale(identifier: "en_US_POSIX")
        for line in lines {
            let words = line.uppercased(with: posix)
                .split(whereSeparator: { $0 == " " || $0 == ButtonIcons.marker || $0 == "/" })
                .map { word in String(word.filter { $0.isLetter || $0.isNumber }) }
                .filter { !$0.isEmpty }
            let joined = " " + words.joined(separator: " ") + " "
            if mapHints.contains(where: { joined.contains(" " + $0 + " ") }) { return true }
        }
        return false
    }
}
