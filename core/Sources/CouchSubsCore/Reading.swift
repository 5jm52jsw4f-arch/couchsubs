// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation

/// Yazının yeri, içinde bulunduğu alanın kenarlarına oranla (0–1, üstten ve soldan).
public struct TextBox: Equatable, Sendable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public func union(_ other: TextBox) -> TextBox {
        TextBox(left: min(left, other.left), top: min(top, other.top), right: max(right, other.right), bottom: max(bottom, other.bottom))
    }

    /// Bu kutu `area` içindeki oranlarsa, aynı yerin `area`'yı içeren çerçevedeki oranları.
    public func placed(in area: TextBox) -> TextBox {
        let width = area.right - area.left, height = area.bottom - area.top
        return TextBox(left: area.left + left * width, top: area.top + top * height,
                       right: area.left + right * width, bottom: area.top + bottom * height)
    }

    /// Ekranın ortasındaki altyazının kutusu ortaya göre simetrik genişletilir. Açık zeminde ya da renkli yazıda
    /// yazı tanıma satırın bir ucunu okuyamayabilir; kutu yalnız okunan parçayı örterse İngilizcenin geri kalanı
    /// yanda görünür ve çeviri ortalanmamış durur. Ortadan uzak (köşedeki) yazıya dokunulmaz (Windows: TextBox.CenteredOnScreen).
    public func centeredOnScreen() -> TextBox {
        let middle = (left + right) / 2
        guard middle > 0.3, middle < 0.7 else { return self }
        return TextBox(left: max(0, min(left, 1 - right)), top: top, right: min(1, max(right, 1 - left)), bottom: bottom)
    }
}

/// Yazı tanımanın bulduğu bir satır.
public struct TextLine: Equatable, Sendable {
    public var text: String
    /// Okunan alana göre yeri; bilinmiyorsa nil.
    public var box: TextBox?
    /// Yazı tanımanın bu satırdan ne kadar emin olduğu (0–1); okuyucu vermiyorsa nil.
    public var confidence: Double?
    /// Okuyucu sözcüklerin yerini de veriyorsa (Vision) sözcükler, satırla aynı oranlarda; kumanda simgesini bulmak
    /// için (`ButtonIcons`).
    public var words: [TextWord]?
    /// Metindeki her `ButtonIcons.marker` için, sırasıyla, simgenin yeri ve okunan hali.
    public var icons: [IconSlot]?
    /// Telefon balonlarının eğimi düzeltilmiş ekrandaki yeri. TV için box kullanılır.
    var phoneBox: TextBox?
    /// Telefonun sohbet listesinde (`GamePhoneText.forTranslation`) satırın rolü: kişi adı, önizleme ya da bölüm başlığı.
    /// Liste değilse nil.
    var listRole: ScreenPhoneCard.Role?
    /// Telefonun sohbet dışı ekranında (`PhoneScreen`) satırın kartı: kaçıncı kart, kartın başlık satırı mı, kart kalın
    /// başlık mı. Kartsızsa nil.
    var phoneCard: PhoneScreen.Mark?

    public init(_ text: String, box: TextBox? = nil, confidence: Double? = nil, words: [TextWord]? = nil, icons: [IconSlot]? = nil) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.words = words
        self.icons = icons
    }
}

/// Yazı tanımanın bulduğu bir sözcük ve yeri (okunan alanın kenarlarına oranla).
public struct TextWord: Equatable, Sendable {
    public var text: String
    public var box: TextBox

    public init(_ text: String, box: TextBox) {
        self.text = text
        self.box = box
    }
}

/// Yazının içindeki kumanda simgesi ("Hold △ to sprint"). Yazı tanıma simgeyi harf sanar ("A", "Ä") ya da hiç okumaz
/// (Windows: Reading.cs, IconSlot).
public struct IconSlot: Equatable, Sendable {
    /// Karedeki yeri (okunan alanın kenarlarına oranla).
    public var box: TextBox
    /// Okunan hali (boş olabilir); simge kesilemezse TV'de bu yazılır.
    public var text: String
    /// Kareden kesilen simgenin PNG'si (data: adresi); kesilemediyse nil.
    public var image: String?

    public init(box: TextBox, text: String, image: String? = nil) {
        self.box = box
        self.text = text
        self.image = image
    }
}

/// Bir karenin okunan satırları, yukarıdan aşağı.
public struct Reading: Equatable, Sendable {
    public var lines: [TextLine]

    public init(lines: [TextLine]) {
        self.lines = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    public static let empty = Reading(lines: [])

    /// Satırları ayrı ayrı bilinmeyen eski okuyucular için: her satır sonu bir satırdır.
    public init(text: String) {
        self.init(lines: text.components(separatedBy: .newlines).map { TextLine($0.trimmingCharacters(in: .whitespaces)) })
    }

    public var text: String { lines.map(\.text).joined(separator: "\n") }

    /// Yazı okundu ama hiçbir satırın yeri bilinmiyor: okuma satır yeri vermeyen yedekten geldi (iPhone'da Vision
    /// kilitlenince sistemin Canlı Metin hizmeti, `LiveTextRescuer`). "Ekranı çevir" ve ekran yazısı satırları kendi
    /// yerlerine çizer; yersiz okumada çizecek yer yoktur (#1731).
    public var lacksPlaces: Bool { !lines.isEmpty && lines.allSatisfy { $0.box == nil } }

    /// Bütün satırları içine alan kutu; hiçbir satırın yeri bilinmiyorsa nil.
    public var box: TextBox? {
        lines.compactMap(\.box).reduce(nil) { total, box in total?.union(box) ?? box }
    }

    /// Satırların ortalama tanıma güveni (0–1); okuyucu güven vermiyorsa nil.
    public var confidence: Double? {
        let values = lines.compactMap(\.confidence)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Oyunun düğme ipuçları ("R2 Swing", "△ Pick up", "Press @ to open the map") çıkarılmış hali; bunlar altyazı
    /// değildir. Simgesi bulunmuş satır (`withButtonIcons`; "Ekranı çevir" ve ek alanlar) kalır: simgesiyle çevrilir,
    /// düğme görünür. Simgesi bulunamayan ipucu atılır; çevrilmediği için üstü örtülmez (Windows: WithoutButtonPrompts).
    public func withoutButtonPrompts() -> Reading {
        Reading(lines: lines.filter { !($0.icons ?? []).isEmpty || !ButtonPrompts.isPrompt($0.text) })
    }

    /// Yazı tanımanın uydurduğu sözcük çöpleri ("ou$3e", "waters2aljd") ayıklanmış hali; çevirmen bunları olduğu
    /// gibi taşıyıp TV'de anlamsız harfler gösteriyordu.
    public func withoutOcrNoise(keepIdentifiers: Bool = false) -> Reading {
        // Sözcük ve simge yerleri korunur (simgenin imi çöp sayılmaz, bkz. `OcrNoise.clean`).
        let cleaned = Reading(lines: lines.map { line in
            var cleaned = line
            cleaned.text = OcrNoise.clean(line.text, keepIdentifiers: keepIdentifiers)
            return cleaned
        })
        return keepIdentifiers ? cleaned : cleaned.withoutTrailingMarks()
    }

    /// Satır sonundaki eşsiz kapanış imi atılmış hali (`OcrNoise.withoutTrailingMark`; #1735).
    private func withoutTrailingMarks() -> Reading {
        Reading(lines: lines.enumerated().map { index, line in
            var cleaned = line
            let others = lines.enumerated().filter { $0.offset != index }.map(\.element.text).joined(separator: " ")
            cleaned.text = OcrNoise.withoutTrailingMark(line.text, others: others)
            return cleaned
        })
    }

    /// Satır başındaki konuşma işaretinin okunuşu atılmış hali (`OcrNoise.withoutLeadingMark`). İşaret ayrı bir parça
    /// okununca `joiningRows` onu cümlenin başına yapıştırır; altyazı hattı birleşmiş satırlara uygular (Windows:
    /// Reading.WithoutLeadingMarks, Android: Reading.withoutLeadingMarks). Sondaki eşsiz kapanış imi de
    /// (`OcrNoise.withoutTrailingMark`; ayrı okunan ")" birleşince "You in? )") atılır.
    public func withoutLeadingMarks() -> Reading {
        Reading(lines: lines.map { line in
            var cleaned = line
            cleaned.text = OcrNoise.withoutLeadingMark(line.text)
            return cleaned
        }).withoutTrailingMarks()
    }

    /// Latin satırda Latin harfin yerine okunan Kiril/Yunan harfler (`LatinLookalikes.fold`) ve yazı tanımanın harf hataları
    /// ("Fuck you'", "VVERE", "-r HE", "Y o!"; `OcrLetters.repair`, #1576) düzeltilmiş hali. Altyazı hattı okumanın başında
    /// uygular (Windows: Reading.WithLatinLetters, Android: Reading.withLatinLetters).
    public func withLatinLetters() -> Reading {
        Reading(lines: lines.map { line in
            var cleaned = line
            cleaned.text = OcrLetters.repair(LatinLookalikes.fold(line.text))
            return cleaned
        })
    }

    /// İki kez okunan konuşan adı teke inmiş hali (`SpeakerPrefix.collapsingRepeatedName`). Renkli ad ayrı parça okunup
    /// `joiningRows` ile cümleye katılabildiğinden altyazı hattı birleşmiş satırlara uygular (Windows:
    /// Reading.WithoutRepeatedNames, Android: Reading.withoutRepeatedNames).
    public func withoutRepeatedNames() -> Reading {
        Reading(lines: lines.map { line in
            var cleaned = line
            cleaned.text = SpeakerPrefix.collapsingRepeatedName(line.text)
            return cleaned
        })
    }

    /// Aynı satırda yan yana okunan parçalar soldan sağa tek satır olur. Renkli konuşan adını ("Arthur:", RDR2) yazı
    /// tanıma cümleden ayrı okuyor; parçalar yalnız üst kenarlarına göre dizilince ad cümlenin sonuna düşüyor ya da ayrı
    /// blok sayılıp atılıyordu. Yatayda aralarında en çok `rowGap` (alan genişliğine oranla) olan parçalar birleşir;
    /// uzaktaki köşe yazısı ayrı kalır (Android: Reading.joiningRows, Windows: Reading.JoiningRows).
    ///
    /// Tek başına okunan konuşan adı ("Lucia:", `SpeakerPrefix.nameOnly`) cümlesine katılır: aynı satırdaysa daha gevşek
    /// ölçüyle (renkli adın kutusu cümleninkinden kaymış ya da biraz uzak okunabiliyor; `nameRowOverlap`, `nameRowGap`),
    /// cümlenin hemen üstündeyse (`nameAboveGap`) altındaki satırın başına. Kullanıcı bildirimi (X): konuşan adı
    /// diyalogların yalnız ~%20'sinde görünüyordu. Ayrı satır kalan ad, aynı kişi konuşmayı sürdürdükçe değişmeden durduğu
    /// için görev/HUD satırı sayılıp (`StickyRows`) atılıyor, ad yalnız konuşan değişince görünüyordu; aynı satırda ama
    /// ayrı okunan ad ise ayrı blok sayılıp hiç gösterilmiyordu. Yerleri bilinmeyen satırlarda ad alttaki satıra katılır.
    public func joiningRows() -> Reading {
        guard lines.count > 1 else { return self }
        guard lines.allSatisfy({ $0.box != nil }) else { return joiningSpeakerNames() }
        var rows: [TextLine] = []
        for line in lines.sorted(by: { $0.box!.left < $1.box!.left }) {
            let box = line.box!
            if let index = rows.firstIndex(where: {
                Self.sameRow(box, $0.box!) || (SpeakerPrefix.nameOnly($0.text) != nil && Self.nameRow(box, $0.box!))
            }) {
                let row = rows[index]
                let confidence = [row.confidence, line.confidence].compactMap { $0 }.min()
                rows[index] = TextLine(row.text + " " + line.text, box: row.box!.union(box), confidence: confidence)
            } else {
                rows.append(line)
            }
        }
        return Reading(lines: rows.sorted { $0.box!.top < $1.box!.top }).joiningSpeakerNames()
    }

    static let rowGap = 0.05
    /// Tek başına okunan adın sağındaki cümle aynı satırda sayılır: dikeyde küçük yüksekliğin en az bu kadarı örtüşür,
    static let nameRowOverlap = 0.3
    /// ve aralarındaki boşluk en çok bu kadar (alan genişliğine oranla).
    static let nameRowGap = 0.12
    /// Tek başına okunan adın altındaki cümle ona aittir: aradaki boşluk en çok satır yüksekliğinin bu katı.
    static let nameAboveGap = 1.5

    /// `next` (solda başlayan `row`'un sağında) aynı satırda mı: dikeyde küçük yüksekliğin en az %60'ı örtüşür.
    private static func sameRow(_ next: TextBox, _ row: TextBox) -> Bool {
        let overlap = min(next.bottom, row.bottom) - max(next.top, row.top)
        let smaller = min(next.bottom - next.top, row.bottom - row.top)
        guard smaller > 0, overlap >= smaller * 0.6 else { return false }
        return next.left - row.right <= rowGap
    }

    /// `next`, solundaki tek başına ad (`name`) ile aynı satırda mı (`nameRowOverlap`, `nameRowGap`).
    private static func nameRow(_ next: TextBox, _ name: TextBox) -> Bool {
        let overlap = min(next.bottom, name.bottom) - max(next.top, name.top)
        let smaller = min(next.bottom - next.top, name.bottom - name.top)
        guard smaller > 0, overlap >= smaller * nameRowOverlap else { return false }
        return next.left - name.right <= nameRowGap
    }

    /// Tek başına okunan ad, altındaki cümle satırının başına katılır (bkz. `joiningRows`). Satırın kutusu cümleninkidir,
    /// yatayda adı da kapsar: yükseklik cümle satırınınki kalır, blok ayırma ve yazı boyu karşılaştırması bozulmaz.
    private func joiningSpeakerNames() -> Reading {
        var result = lines
        var index = 0
        while index < result.count {
            guard let name = SpeakerPrefix.nameOnly(result[index].text),
                  let partner = Self.sentenceBelow(index, in: result) else {
                index += 1
                continue
            }
            let line = result[partner], label = result[index]
            var box = line.box
            if let own = line.box, let named = label.box {
                box = TextBox(left: min(own.left, named.left), top: own.top, right: max(own.right, named.right), bottom: own.bottom)
            }
            let confidence = [label.confidence, line.confidence].compactMap { $0 }.min()
            result[partner] = TextLine(name + ": " + line.text.trimmingCharacters(in: .whitespaces), box: box, confidence: confidence)
            result.remove(at: index)
        }
        return result.count == lines.count ? self : Reading(lines: result)
    }

    /// `index`teki tek başına adın cümlesi: altındaki (üst kenarı adın ortasının altında), aradaki boşluğu satır
    /// yüksekliğinin en çok `nameAboveGap` katı olan, yatayda adla örtüşen en yakın satır. Satır kendisi adla başlamaz,
    /// harf taşır. Yerler bilinmiyorsa hemen sonraki satır.
    private static func sentenceBelow(_ index: Int, in lines: [TextLine]) -> Int? {
        func sentence(_ text: String) -> Bool {
            text.contains(where: \.isLetter) && SpeakerPrefix.nameOnly(text) == nil && SpeakerPrefix.split(text) == nil
        }
        guard let name = lines[index].box else {
            let next = index + 1
            return next < lines.count && lines[next].box == nil && sentence(lines[next].text) ? next : nil
        }
        let height = name.bottom - name.top
        return lines.indices.filter { other in
            guard other > index, let box = lines[other].box, sentence(lines[other].text) else { return false }
            let gap = box.top - name.bottom
            return box.top >= name.top + height / 2 && gap <= nameAboveGap * max(height, box.bottom - box.top)
                && min(box.right, name.right) - max(box.left, name.left) > 0
        }.min { lines[$0].box!.top < lines[$1].box!.top }
    }

    /// Alandaki altyazı bloğu. Seçilen alanda altyazının yanında menü ("MAP / HELP / SETTINGS" alt alta), köşedeki
    /// gösterge ("9", "PHOTO MODE") da okunuyordu; hepsi tek cümle gibi çevrilip TV'de bütün alanı kaplayan kutuyla
    /// gösteriliyordu. Satırlar yerlerine göre bloklara ayrılır; ortalanmış ve menü olmayan en alttaki blok altyazıdır.
    /// Ortalanmış blok yoksa en az üç sözcüklü, menü olmayan en alttaki blok alınır. Satırların yeri bilinmiyorsa
    /// okuma olduğu gibi kalır. `area`, okunan alanın karedeki yeridir (ortalanmışlık karenin ortasına göre ölçülür).
    /// Tek satırlık etkileşim/HUD etiketi ("TAKE AMMO PACK (0/3)", `ButtonPrompts.isActionLabel`) ve sahne yazısı
    /// (tabela, tişört; `SceneText`) altyazı bloğu sayılmaz. `band`: bu oturumda altyazının okunduğu yükseklikler
    /// (`SubtitleBand`); `dropped`: sahne yazısı sayılıp atılan her blok ve nedeni (altyazı günlüğü için).
    /// "Tam ekran" alanda ekranın kenarındaki bildirim kartı (`ScreenNotices.isNotice`) altyazı bloğu sayılmaz, `notices`
    /// ile bildirilir (satır kutuları alana oranlı); kendi yerinde çevrilir. Önceden ortalanmış blok yokken altyazı seçilip
    /// ekranın ortasında çiziliyordu. `age`: satırın ne kadar süredir değişmeden okunduğu (`StickyRows.unchangedMs`);
    /// verilirse `staleMs`'dir değişmeyen ortalı blok, yanında yeni beliren ortalı blok varken seçilmez (`withoutStale`),
    /// atlanan blok `stale` ile bildirilir. `darkInk`: satır kutusu açık zeminde koyu yazı mı (`InkTone.sampler`; kâğıt ilan
    /// sahne yazısıdır, GitHub #1124); verilmezse renge bakılmaz.
    public func subtitleBlock(in area: TextBox, band: SubtitleBand = SubtitleBand(),
                              darkInk: ((TextBox) -> Bool)? = nil,
                              dropped: ((Reading, String) -> Void)? = nil,
                              notices: ((Reading) -> Void)? = nil,
                              age: ((String) -> Int?)? = nil,
                              stale: ((Reading) -> Void)? = nil) -> Reading {
        guard !lines.isEmpty, lines.allSatisfy({ $0.box != nil }) else { return isActionLabel ? .empty : self }
        // Menünün konuşma/yardım geçmişi listesi (`isHistoryList`) altyazı değildir: hiçbir satırı altyazı seçilmez.
        if isHistoryList {
            dropped?(self, Self.listReason)
            return .empty
        }
        let blocks = Self.blocks(lines, in: area).map { $0.map { lines[$0] } }
        // Tabela, tişört, plaka gibi sahne yazısı (`SceneText`) altyazı alanına düşse de altyazı değildir.
        let candidates = blocks.flatMap(Self.withoutSignLines).map { Reading(lines: $0) }.filter { block in
            guard !block.isMenu, !block.isActionLabel else { return false }
            guard let reason = SceneText.reason(block, in: area, band: band, darkInk: darkInk) else { return true }
            dropped?(block, reason)
            return false
        }.filter { block in
            guard ScreenNotices.isWholeScreen(area), let box = block.box?.placed(in: area), ScreenNotices.isNotice(box)
            else { return true }
            notices?(block)
            return false
        }
        let middle = candidates.filter { reading in
            guard let box = reading.box?.placed(in: area) else { return false }
            return abs((box.left + box.right) / 2 - 0.5) <= 0.12
        }
        let centered = Self.withoutStale(middle, age: age, skipped: stale)
        // Görev satırı altyazıyla aynı anda belirince ayrı blok olur (aralık ya da yazı boyu farkı): konuşan adı taşıyan
        // blok altyazıdır ("Lucia: …" görevin üstünde de dursa).
        // Aynı anda konuşan kişilerin alt alta duran ayrı blokları (`spokenTogether`) tek altyazıda, her biri kendi satırında.
        if let spoken = centered.indices.first(where: { Self.isSpoken(centered[$0]) }) {
            return Self.spokenTogether(from: spoken, centered, in: area)
        }
        if let lowest = centered.indices.max(by: { centered[$0].box!.bottom < centered[$1].box!.bottom }) {
            return Self.objectiveBelow(lowest, centered, in: area) ?? centered[lowest]
        }
        // Ortalanmış blok yoksa en alttaki en az üç sözcüklü blok. Bu oturumda altyazının okunduğu yükseklik biliniyorsa
        // ondan uzak, açıklama paragrafına benzeyen blok (`isDescription`) altyazı değildir (GitHub #1293: kayıt menüsünün
        // sola yaslı görev açıklaması altyazı sanılıp çevriliyordu). Windows ve Android aynı.
        return candidates.filter { block in
            guard block.text.split(whereSeparator: \.isWhitespace).count >= 3 else { return false }
            // Alanın yan kenarında kesilen açıklama paragrafı yükseklikten bağımsız atılır (`isCutDescription`, #1411).
            if Self.isCutDescription(block, in: area) {
                dropped?(block, Self.cutReason)
                return false
            }
            // Alanın sol kenarında sözcüğün ortasından kesilen yan panel yazısı da atılır (`isLeftCut`, #1735).
            if Self.isLeftCut(block, in: area) {
                dropped?(block, Self.leftCutReason)
                return false
            }
            guard !band.isEmpty, let box = block.box?.placed(in: area), !band.contains(box),
                  Self.isDescription(block, in: area) else { return true }
            dropped?(block, Self.offBandReason)
            return false
        }.max(by: { $0.box!.bottom < $1.box!.bottom }) ?? .empty
    }

    /// Satırların yerlerine göre blokları (aynı sütun, yakın satır aralığı, benzer yazı boyu: `belongs`), yukarıdan aşağı;
    /// her blok `lines` içindeki sıra numaralarıdır. Satırların hepsinin kutusu olmalı. `subtitleBlock` ve
    /// `SceneTextMemory.filter` aynı bölmeyi kullanır (Windows: Reading.Blocks, Android: Reading.blocks).
    static func blocks(_ lines: [TextLine], in area: TextBox) -> [[Int]] {
        var blocks: [[Int]] = []
        for index in lines.indices.sorted(by: { lines[$0].box!.top < lines[$1].box!.top }) {
            let line = lines[index]
            let box = line.box!.placed(in: area)
            if let at = blocks.lastIndex(where: { Self.belongs(box, line.text, to: $0.map { lines[$0] }, in: area) }) {
                blocks[at].append(index)
            } else {
                blocks.append([index])
            }
        }
        return blocks
    }

    static let offBandReason = "ortalanmamış, altyazının okunduğu yükseklikten uzak (menü açıklaması)"

    /// Menü açıklaması paragrafı: en az iki satır, satırların sol kenarı hizalı (yarım satır boyu), en az
    /// `descriptionWords` sözcük, konuşan adı yok ve son satır cümleyi bitirmiyor (panelde kesik paragraf). Önceden
    /// yükseklikten uzak her ortalanmamış blok atılıyordu (beta.103, iki kullanıcı: "bazı altyazıları kaçırıyor"): sola
    /// yaslı tek satır, konuşan adlı ya da noktalamalı iki satırlık altyazı da gidiyordu. Windows ve Android aynı.
    static func isDescription(_ block: Reading, in area: TextBox) -> Bool {
        guard block.lines.count >= 2, !isSpoken(block), wordCount(block.text) >= descriptionWords,
              let last = block.lines.last, !SubtitleStabilizer.endsSentence(last.text) else { return false }
        let boxes = block.lines.compactMap { $0.box?.placed(in: area) }
        guard boxes.count == block.lines.count, let first = boxes.first else { return false }
        let lefts = boxes.map(\.left)
        return lefts.max()! - lefts.min()! <= (first.bottom - first.top) / 2
    }

    /// Menü açıklaması sayılmak için en az sözcük (`isDescription`).
    static let descriptionWords = 8

    /// Ortalanmamış blok, okunan alanın sağ kenarında kesilmiş açıklama paragrafı mı: en az iki satır, sol kenarları hizalı
    /// (yarım satır boyu), en az `descriptionWords` sözcük, konuşan adı yok ve bir satırı alanın sağ kenarına (`cutEdge`)
    /// dayanıp cümleyi bitirmeden kesiliyor. Paragraf alanın dışına taşıyor: oyunun altyazısı değil, yanındaki panelin
    /// açıklamasıdır. Altyazının okunduğu yüksekliğe (`SubtitleBand`) bakılmaz; uzun yan konuşmalar o yüksekliği yukarı
    /// taşıyınca panel açıklaması (`isDescription`) yükseklikte sayılıyordu. Kullanıcı bildirimi (#1411, Mac beta.122,
    /// GTA 6, "Yalnızca oyun paketi"; alan x 0,14-0,86): Ayarlar › Görüntü'deki açıklama alanın sağ kenarında kesik
    /// ("Applies boosted colors on trails to ass / and colorblindness.", "The intensity of screen edge hit effec / …")
    /// okunuyor, pakette de bulunduğu için altyazı kutusunda çevriliyordu. Windows (Reading.IsCutDescription) ve Android
    /// (isCutDescription) aynı.
    static func isCutDescription(_ block: Reading, in area: TextBox) -> Bool {
        guard block.lines.count >= 2, !isSpoken(block), wordCount(block.text) >= descriptionWords,
              block.lines.allSatisfy({ $0.box != nil }) else { return false }
        let cut = block.lines.contains { line in
            line.box!.right >= 1 - cutEdge && !SceneText.looksSpoken(line.text)
        }
        guard cut else { return false }
        let boxes = block.lines.map { $0.box!.placed(in: area) }
        let lefts = boxes.map(\.left)
        return lefts.max()! - lefts.min()! <= (boxes[0].bottom - boxes[0].top) / 2
    }

    /// `isCutDescription`: satır kutusunun sağ kenarı okunan alanın sağ kenarına bu kadar yakınsa (alan genişliğine oranla)
    /// satır alanın kenarında kesilmiş sayılır.
    static let cutEdge = 0.02

    static let cutReason = "ortalanmamış, alanın kenarında kesik açıklama paragrafı (menü açıklaması)"

    /// Ortalanmamış blok, okunan alanın sol kenarında kesilmiş yan panel yazısı mı: konuşan adı yok, en üst satırı alanın
    /// sol kenarına (`cutEdge`) dayanıyor ve küçük harfle başlıyor (sözcüğün ya da cümlenin ortası). Alan ekranın sol
    /// kenarındaysa (karenin kenarı) kesik sayılmaz. Kullanıcı bildirimi (#1735, Windows beta.129, GTA 6 modifiye
    /// dükkânı): soldaki parça panelinin açıklaması alanın sol kenarında kesik okunuyordu ("p speed. Pair with
    /// transmission", "ull engine upgrades will", "nn paint job and interior, and", "shifts. Pair with full engine");
    /// menü sayılmadığı için her biri altyazı oldu, parçalar arasında gezindikçe aynı satırlar 4 dakikada 14 kez TV'ye
    /// gitti. Sola yaslı büyük harfle başlayan altyazı, kenara dayanmayan satır ve ortalanmış altyazı değişmez. Windows
    /// (Reading.IsLeftCut) ve Android (isLeftCut) aynı.
    static func isLeftCut(_ block: Reading, in area: TextBox) -> Bool {
        guard area.left >= cutEdge, !isSpoken(block), let first = block.lines.first, let box = first.box,
              box.left <= cutEdge, let initial = first.text.first(where: { !$0.isWhitespace }) else { return false }
        return initial.isLetter && initial.isLowercase
    }

    static let leftCutReason = "ortalanmamış, alanın sol kenarında kesik yazı (yan panel)"

    private static func isSpoken(_ block: Reading) -> Bool {
        SpeakerPrefix.split(block.lines[0].text) != nil
    }

    /// Ayrı konuşma blokları arasındaki en büyük boşluk (satır yüksekliğine oranla) — aynı anda konuşulduğu sayılır.
    static let togetherGap = 3.0

    /// Kalabalık sahnede birden çok kişi aynı anda konuşur (GTA 6 yan konuşmaları; X, beta.100): ekranda alt alta, her biri
    /// konuşan adıyla başlayan 2–3 ayrı blok durur. Önceden yalnız en üstteki seçiliyor, öbürleri atılıyor; sonraki karede
    /// başka blok seçilince TV'de çeviriler birbirinin yerine geçip yığılıyordu. Adla başlayan ilk bloğun altındaki, yine
    /// adla başlayan, aynı yazı boyundaki (1,25 kat) ve arası en çok `togetherGap` satır boyu olan bloklar yukarıdan aşağı
    /// tek altyazıda birleşir: her konuşan kendi satırında, adıyla (`SubtitleSegmenter` adda yeni parça açar). Arada adsız
    /// blok (görev satırı) varsa birleştirme orada durur. Windows (Reading.SpokenTogether) ve Android (spokenTogether) aynı.
    private static func spokenTogether(from index: Int, _ centered: [Reading], in area: TextBox) -> Reading {
        let ordered = centered.indices.sorted { centered[$0].box!.top < centered[$1].box!.top }
        guard let start = ordered.firstIndex(of: index) else { return centered[index] }
        var lines = centered[index].lines
        for other in ordered[(start + 1)...] {
            let block = centered[other]
            guard isSpoken(block), let upper = lines.last?.box?.placed(in: area),
                  let lower = block.lines[0].box?.placed(in: area) else { break }
            let own = lower.bottom - lower.top, previous = upper.bottom - upper.top
            guard own > 0, previous > 0, max(own, previous) <= 1.25 * min(own, previous),
                  lower.top >= upper.bottom - min(own, previous) * 0.25,
                  lower.top - upper.bottom <= max(own, previous) * togetherGap else { break }
            lines += block.lines
        }
        return lines.count == centered[index].lines.count ? centered[index] : Reading(lines: lines)
    }

    /// En alttaki blok, hemen üstündeki konuşmanın altına onunla aynı anda gelen görev satırı mı: tek satır ve üstündeki
    /// ortalanmış bloktan (arada en çok üç satır boyu) belirgin kısa (`StickyRows.joinedShare`). Öyleyse altyazı üstteki
    /// bloktur. Kullanıcı bildirimi (X, beta.69, GTA 6): "John'u takip et" konuşmayla birlikte belirince en alttaki blok
    /// olarak altyazı seçiliyor, konuşma hiç çevrilmiyordu. Görev ekranda kalınca sonraki konuşmalarda `StickyRows` onu
    /// ayırır (Windows ve Android ile aynı).
    private static func objectiveBelow(_ index: Int, _ centered: [Reading], in area: TextBox) -> Reading? {
        let lowest = centered[index]
        guard lowest.lines.count == 1, let lowestBox = lowest.box else { return nil }
        let box = lowestBox.placed(in: area)
        let height = box.bottom - box.top
        let above = centered.indices.filter { other in
            guard other != index, let placed = centered[other].box?.placed(in: area) else { return false }
            return placed.bottom <= box.top + height * 0.25 && box.top - placed.bottom <= height * 3
        }.map { centered[$0] }.max(by: { $0.box!.bottom < $1.box!.bottom })
        guard let above else { return nil }
        // Görev yazısı konuşmadan belirgin küçük yazıyla (`isSmallerObjective`): konuşma kısa olsa da ("Okay.") altyazı
        // üstteki bloktur; görev uzun diye konuşmayı yutmaz.
        if let upper = above.lines.last?.box?.placed(in: area),
           isSmallerObjective(lowest.text, height: height, below: upper.bottom - upper.top, under: above.lines.last!.text) { return above }
        // Konuşma cümleyi bitiremeyen sözcükle bitiyorsa (`endsMidSentence`) alttaki satır görev değil cümlenin devamıdır.
        if endsMidSentence(above.lines.last!.text), SpeakerPrefix.split(lowest.text) == nil {
            return Reading(lines: above.lines + lowest.lines)
        }
        return Double(letters(lowest.text)) <= StickyRows.joinedShare * Double(letters(above.text)) ? above : nil
    }

    /// Cümleyi bitiremeyen satır sonu sözcükleri (tanımlık, iyelik, bağlaç, ilgeç; `endsMidSentence`).
    static let danglingWords: Set<String> = [
        "the", "a", "an", "of", "my", "your", "our", "their", "its", "thy", "thine", "and", "or", "with", "from", "into",
    ]

    /// Satır cümleyi bitiremeyen küçük harfli sözcükle (`danglingWords`: "…the fate of the") bitiyor: altındaki satır, büyük
    /// harfle başlasa ve yazı boyu biraz farklı olsa da cümlenin devamıdır, görev satırı değil (`objectiveBelow`). Kullanıcı
    /// bildirimi (GitHub #1713, Dark Souls Remastered, mobil): iki satırlı altyazının yalnız üst satırı (".When thou ringeth
    /// the Bell of Awakening, the fate of the") çevrildi, cümle yarım kaldı; büyük harfle başlayan, üç sözcükten uzun ikinci
    /// satır devam sayılmayınca (`continues`) yazı boyu farkıyla ayrı blok olup üstteki konuşmadan kısa diye görev satırı
    /// gibi atılabiliyordu. Blok bölmesi (`blocks`) değişmez: telefon sohbeti gibi sahne yazısı bloklarına dokunulmaz.
    /// Windows (Reading.EndsMidSentence) ve Android (Reading.endsMidSentence) aynı.
    static func endsMidSentence(_ line: String) -> Bool {
        guard let last = line.split(whereSeparator: \.isWhitespace).last else { return false }
        return danglingWords.contains(String(last))
    }

    /// Konuşma satırı, altındaki görev/hedef satırının yazısından en az bu kat büyükse görev ayrı bloktur
    /// (`isSmallerObjective`). Satır kutusu harflere göre ölçülür: büyük harfle başlayan, kuyruksuz kısa satırın ("Go on.")
    /// kutusu en çok ~1,45 kat alçak çıkar; GTA 6 ve RDR2'nin görev yazısı konuşmanın yarısından da küçüktür (gerçek
    /// karelerde 2,2–3,6 kat).
    static let objectiveScale = 1.6

    /// `text` satırı, üstündeki konuşma satırının (yüksekliği `upper`) altında duran görev/hedef yazısı mı: konuşan adı
    /// taşımıyor, büyük harfle başlıyor ("Lose the cops", "Go to Brian's"), ikisi de küçük harf taşıyor (konuşma ve görev cümle
    /// düzeninde; BÜYÜK HARFLİ tabela/kitap kapağı satırları bölünmez, `SceneText` onları bütün atar) ve yazısı konuşmanınkinden en az
    /// `objectiveScale` kat küçük. Kullanıcı bildirimi (beta.100, GTA 6): görev yazısı farklı yazı tipinde, konturlu ve
    /// küçük olduğu halde kısa olduğu için (en çok üç sözcük) üstteki konuşmanın devamı sayılıp (`continues`) yazı boyu hiç
    /// karşılaştırılmıyor, "Come on Lose the cops" diye tek altyazı çevriliyordu. Küçük harfle başlayan devam satırı
    /// ("now.") bu kurala girmez (GitHub #715). Windows (Reading.IsSmallerObjective) ve Android (isSmallerObjective) aynı.
    static func isSmallerObjective(_ text: String, height: Double, below upper: Double, under spoken: String) -> Bool {
        guard height > 0, SpeakerPrefix.split(text) == nil, text.contains(where: \.isLowercase),
              spoken.contains(where: \.isLowercase),
              let first = text.first(where: \.isLetter), first.isUppercase else { return false }
        return upper >= objectiveScale * height
    }

    private static func letters(_ text: String) -> Int { text.filter(\.isLetter).count }

    /// Konuşmayla aynı bloğa düşen plaka/tabela satırları ayrı blok olur (sonra `SceneText` ya da `isActionLabel` ile
    /// atılır). Kullanıcı bildirimi (GitHub #1052, GTA 6, beta.84): plaka konuşmanın hemen üstünde durunca aynı bloğa
    /// katılıyor, "FLORIANA / Dunk: Yo. How you know that was me?" diye çevriliyor, plaka okundukça aynı replik yeniden
    /// işleniyordu. Ayrılan: konuşan adlı satırın üstündeki kısa büyük harfli satırlar (`SceneText.isSignLine`; konuşan
    /// adı yeni konuşmanın ilk satırıdır) ve küçük harfli konuşmanın altında, cümlenin devamı olmayan, rakam taşıyan kısa
    /// büyük harfli satır ("AKB 51"). Tümü büyük harfli altyazının devamı ("LUCIA: GET / DOWN!", "I'm with the / FBI.")
    /// ayrılmaz (Windows: Reading.WithoutSignLines, Android: Reading.withoutSignLines).
    /// Harfsiz sayı satırı (HUD sayacı, "88", "19") konuşan adlı satırın üstündeyse ya da bloğun başındaysa (yanındaki
    /// kısa büyük harfli satırlarla, altında küçük harfli konuşma varsa) da ayrılır (GitHub #1097: "88 / Lucia: …" tek
    /// altyazı çevriliyordu). Konuşmanın ortasındaki sayı cevabı ("Lucia: How many? / 19.") bölünmez.
    static func withoutSignLines(_ block: [TextLine]) -> [[TextLine]] {
        if let speaker = block.indices.dropFirst().first(where: { SpeakerPrefix.split(block[$0].text) != nil }),
           block[..<speaker].allSatisfy({ isHudLine($0.text) }) {
            return [Array(block[..<speaker])] + withoutSignLines(Array(block[speaker...]))
        }
        // Baştaki HUD satırları (en az biri harfsiz sayı: "14", "MANATEES / 10") büyük harfle başlayan, küçük harfli konuşmanın
        // üstünden ayrılır (GitHub #1097). Büyük harfli ürün satırı ("59 / PED T-SHIRT") bölünmez; `SceneText` onu bütün atar.
        let hud = block.prefix(while: { isHudLine($0.text) }).count
        if hud >= 1, hud < block.count, block[..<hud].contains(where: { SceneText.isNumber($0.text) }),
           let letter = block[hud].text.first(where: \.isLetter), letter.isUppercase,
           block[hud].text.contains(where: \.isLowercase) {
            return [Array(block[..<hud])] + withoutSignLines(Array(block[hud...]))
        }
        guard block.count >= 2, let first = block.first, SpeakerPrefix.split(first.text) != nil,
              first.text.contains(where: \.isLowercase),
              let cut = block.indices.dropFirst().first(where: { index in
                  let text = block[index].text
                  return SceneText.isSignLine(text) && text.contains(where: \.isNumber)
                      && !continues(block[index - 1].text, with: text)
              }) else { return [block] }
        return [Array(block[..<cut]), Array(block[cut...])]
    }

    /// Konuşan adlı satırın üstünde ayrılan satır: kısa büyük harfli tabela ya da harfsiz sayı (GitHub #1097).
    private static func isHudLine(_ text: String) -> Bool { SceneText.isSignLine(text) || SceneText.isNumber(text) }

    /// Ortalı blok bu kadar süredir hiç değişmediyse ve yanında ondan en az `StickyRows.youngerByMs` daha yeni (kırıntı
    /// olmayan) ortalı blok varsa altyazı sayılmaz. Kullanıcı bildirimi (GitHub #933, GTA 6): karakter TV izlerken haber
    /// programının alt bandı konuşma altyazısının altında duruyor, en alttaki ortalı blok olarak her karede bant seçiliyor,
    /// konuşma hiç çevrilmiyordu. Bant çoğu zaman "EXCLUSIVE: …", "BREAKING NEWS: …" diye başlıyor, konuşan adı sanılıp
    /// her zaman altyazı seçiliyordu. Tek ortalı blok (değişmeyen uzun cümle) seçilmeye devam eder. Konuşan adlı sabit
    /// blok yalnız yanındaki yeni blok en az üç sözcüklü bir cümleyse atlanır: kısa görev/HUD yazısı uzun konuşmayı
    /// geçmez (Windows: Reading.StaleMs, Android: Reading.STALE_MS).
    static let staleMs = 5000

    /// `centered` blokların sabit olanları (`staleMs`) çıkarılmış hali; satır yaşı bilinmiyorsa olduğu gibi kalır.
    private static func withoutStale(_ centered: [Reading], age: ((String) -> Int?)?,
                                     skipped: ((Reading) -> Void)?) -> [Reading] {
        guard let age, centered.count >= 2 else { return centered }
        let ages = centered.map { block in block.lines.compactMap { age($0.text) }.min() ?? 0 }
        let fresh = centered.indices.filter { ages[$0] < staleMs && !OcrNoise.isCrumb(centered[$0].text) }
        guard let youngest = fresh.map({ ages[$0] }).min() else { return centered }
        let sentence = fresh.filter { wordCount(centered[$0].text) >= 3 }.map { ages[$0] }.min()
        let stale = Set(centered.indices.filter { index in
            guard ages[index] >= staleMs else { return false }
            let rival = SpeakerPrefix.split(centered[index].lines[0].text) == nil ? youngest : sentence
            return rival.map { ages[index] - $0 >= StickyRows.youngerByMs } ?? false
        })
        guard !stale.isEmpty else { return centered }
        stale.sorted().forEach { skipped?(centered[$0]) }
        return centered.indices.filter { !stale.contains($0) }.map { centered[$0] }
    }

    /// Bloğun son satırının hemen altında ve yatayda onunla üst üste binen satır o bloğa aittir. Aradaki boşluk satır
    /// yüksekliğinin `lineGap` katından (devam satırında `continuationGap`) büyükse ya da yazı boyları 1,25 kattan çok farklıysa ayrı bloktur (altyazıya bitişik görev
    /// satırı ayrılır; Windows ile aynı). Yazı boyu yalnız iki satır da en az üç sözcükken karşılaştırılır ve alttaki satır
    /// üsttekinin devamıysa (`continues`) hiç karşılaştırılmaz: satır kutusu harflere göre ölçülür, "now." gibi kısa ve
    /// büyük harfsiz/kuyruksuz satırın kutusu daha alçak çıkıyor, cümlenin devamı ayrı blok sayılıp tek başına
    /// çevriliyordu (GitHub #715).
    private static func belongs(_ box: TextBox, _ text: String, to block: [TextLine], in area: TextBox) -> Bool {
        let last = block.last!.box!.placed(in: area)
        let own = box.bottom - box.top, previous = last.bottom - last.top
        let height = max(own, previous)
        // Konuşmanın altındaki küçük görev yazısı devam satırı sayılmaz (`isSmallerObjective`).
        if isSmallerObjective(text, height: own, below: previous, under: block.last!.text) { return false }
        let continuing = continues(block.last!.text, with: text)
        let wide = continuing && wordCount(block.last!.text) >= continuationMinWords
        guard box.top - last.bottom <= height * (wide ? continuationGap : lineGap), box.top >= last.top else { return false }
        let comparable = wordCount(text) >= 3 && wordCount(block.last!.text) >= 3 && !continuing
        guard !comparable || max(own, previous) <= 1.25 * min(own, previous) else { return false }
        let overlap = min(box.right, last.right) - max(box.left, last.left)
        let narrower = min(box.right - box.left, last.right - last.left)
        return overlap > 0 && overlap >= narrower * 0.5
    }

    /// Aynı bloğun satırları arasındaki en büyük boşluk (satır yüksekliğine oranla). GTA 6 gibi geniş satır aralıklı
    /// altyazılarda iki satırın arası 0,6'yı aşıyor; beta.67'deki 0,6 eşiği iki satırlı altyazıyı iki bloğa bölüyor, yalnız
    /// biri çevriliyordu (GitHub #822: "5-6 cümlede bir çeviri", çevirilerin bir kısmı cümlenin ikinci yarısı). beta.66'ya
    /// kadarki 0,8 geri geldi; görev satırı yazı boyu farkıyla ve `StickyRows` ile ayrılır.
    static let lineGap = 0.8
    /// Alttaki satır üsttekinin devamıysa (`continues`: cümle bitmemiş, küçük harfle sürüyor) daha geniş boşluk da aynı
    /// bloktur: yarım cümle tek başına altyazı değildir.
    static let continuationGap = 1.3
    /// `continuationGap` yalnız üstteki satır en az bu kadar sözcükken geçerlidir: altyazının sarılmış ilk satırı uzundur.
    /// Tek sözcüklük üst satır (GTA 6 telefon bildiriminde gönderenin adı "Cal", altında "Checked th…") geniş boşlukla
    /// alttakine katılınca üç sözcüklü blok olup altyazı seçiliyordu (gerçek kare gta6-n4-bildirim, beta.78'de gerileme).
    static let continuationMinWords = 3

    private static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// `next` satırı `upper`'ın devamı mı: üstteki cümle bitmemiş (nokta, ünlem, soru işaretiyle bitmiyor) ve alttaki
    /// küçük harfle başlıyor ya da üstteki virgül/tireyle bitiyor ya da alttaki en çok üç sözcük. Konuşan adlı alt satır
    /// ("Lucia: …") yeni konuşmadır, devam sayılmaz (Windows: Reading.Continues, Android: Reading.continues).
    static func continues(_ upper: String, with next: String) -> Bool {
        let top = upper.trimmingCharacters(in: .whitespacesAndNewlines)
        let below = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !top.isEmpty, !below.isEmpty, !SubtitleStabilizer.endsSentence(top) else { return false }
        guard SpeakerPrefix.split(below) == nil else { return false }
        if let first = below.first(where: \.isLetter), first.isLowercase { return true }
        return top.hasSuffix(",") || top.hasSuffix("-") || top.hasSuffix("—") || wordCount(below) <= 3
    }

    /// Alt alta kısa ve noktalamasız satırlar ("MAP", "HELP", "SOCIAL CLUB") menüdür, konuşma değil. Satırların yeri
    /// biliniyorsa sol ya da sağ kenarları hizalı olmalı (`menuEdge` içinde): ortalanmış kısa konuşma satırları ("No /
    /// Wait / Go on") menü sanılıp atılmasın. Konuşan adıyla başlayan satır menü değildir (Windows, Android ile aynı).
    var isMenu: Bool {
        guard lines.count >= 3, lines.allSatisfy({ line in
            line.text.split(whereSeparator: \.isWhitespace).count <= 3 && !SubtitleStabilizer.endsSentence(line.text)
                && SpeakerPrefix.split(line.text) == nil
        }) else { return false }
        let boxes = lines.compactMap(\.box)
        guard boxes.count == lines.count else { return true }
        func aligned(_ edges: [Double]) -> Bool { edges.max()! - edges.min()! <= Self.menuEdge }
        return aligned(boxes.map(\.left)) || aligned(boxes.map(\.right))
    }

    /// Menü satırlarının sol ya da sağ kenarı bu kadar içinde hizalı (okunan alana oranla).
    static let menuEdge = 0.012

    /// Menü listesi sayılıp atılan okumanın günlük nedeni.
    public static let listReason = "menü listesi (eşit aralıklı satırlar), altyazı değil"
    /// Liste satırlarının aralığı (üst kenardan üst kenara) satır yüksekliğinin en az bu katı: altyazının satırları
    /// bitişiktir (~1,2-1,4 kat), menü listesinin satırları arasında boşluk vardır.
    static let listPitch = 1.8
    /// Aralık bundan büyükse ayrı yazılardır (liste değil).
    static let listMaxPitch = 4.0
    /// Listede ardışık aralıklar en çok bu oranda farklı (eşit aralık).
    static let listSpread = 1.3

    /// Okuma menünün geçmiş listesi mi (GTA 6 duraklatma menüsü "Map Özeti": diyalog/yardım/görev geçmişi). Sinan Bey
    /// beta.100 (3380-3383): listenin "Staff Member: 'Sup?" gibi konuşan adlı satırlarından biri her karede altyazı sanılıp
    /// altta siyah kutuda gösteriliyor, özgünün üstüne biniyor, konuşan adı yüzünden menü durumu da bitiyordu (#1240).
    /// Liste: yatayda üst üste duran (aynı sütun), aralarında boşluk olan (`listPitch`..`listMaxPitch` satır boyu) ve eşit
    /// aralıklı (`listSpread`) en az üç satır; ya da konuşan adıyla başlayan, sol kenarları hizalı (`menuEdge`) iki satır.
    /// Oyun içi altyazının satırları bitişiktir, tek konuşma bir seferde görünür; gerçek kare setinde hiçbir altyazı
    /// karesi liste sayılmaz (Windows: Reading.IsHistoryList, Android: Reading.isHistoryList).
    public var isHistoryList: Bool {
        let rows = lines.filter { $0.box != nil && $0.text.contains(where: \.isLetter) }
            .sorted { $0.box!.top < $1.box!.top }
        guard rows.count >= 2 else { return false }
        let heights = rows.map { $0.box!.bottom - $0.box!.top }.sorted()
        let height = heights[heights.count / 2]
        guard height > 0 else { return false }
        func column(_ a: TextBox, _ b: TextBox) -> Bool {
            let overlap = min(a.right, b.right) - max(a.left, b.left)
            return overlap > 0 && overlap >= 0.5 * min(a.right - a.left, b.right - b.left)
        }
        for start in rows.indices {
            var run = [start]
            var first: Double?
            while let current = run.last,
                  let next = rows.indices.first(where: { $0 > current && column(rows[current].box!, rows[$0].box!) }) {
                let pitch = rows[next].box!.top - rows[current].box!.top
                guard pitch >= Self.listPitch * height, pitch <= Self.listMaxPitch * height else { break }
                if let first, max(pitch, first) > Self.listSpread * min(pitch, first) { break }
                first = first ?? pitch
                run.append(next)
            }
            if run.count >= 3, !Self.centeredSpeech(run.map { rows[$0].box! }) { return true }
            if run.count == 2, run.allSatisfy({ SpeakerPrefix.split(rows[$0].text) != nil }),
               abs(rows[run[0]].box!.left - rows[run[1]].box!.left) <= Self.menuEdge { return true }
        }
        return false
    }

    /// Satırlar ortaya hizalı ve boyları farklı mı (sol kenarları hizasız, ortaları hizalı): aynı anda konuşan kişilerin
    /// ayrı altyazı blokları böyle durur (X, beta.100, GTA 6 kalabalık sahne). Menünün geçmiş listesi sola yaslıdır; üç
    /// eşit aralıklı ortalı konuşma satırı liste sayılıp altyazının tamamı atılıyordu (Windows ve Android aynı).
    static func centeredSpeech(_ boxes: [TextBox]) -> Bool {
        let lefts = boxes.map(\.left), centers = boxes.map { ($0.left + $0.right) / 2 }
        return lefts.max()! - lefts.min()! > Self.menuEdge * 2 && centers.max()! - centers.min()! <= Self.menuEdge * 2
    }

    /// Tek başına okunan etkileşim/HUD etiketi (GTA 6: "SIT", "• ADD TO TRUNK").
    var isActionLabel: Bool { lines.count == 1 && ButtonPrompts.isActionLabel(lines[0].text) }

    /// Satır kutularını `area` içindeki oranlardan dış çerçevenin oranlarına taşır.
    public func placed(in area: TextBox) -> Reading {
        Reading(lines: lines.map { line in
            var moved = line
            moved.box = line.box?.placed(in: area)
            moved.words = line.words?.map { TextWord($0.text, box: $0.box.placed(in: area)) }
            moved.icons = line.icons?.map { IconSlot(box: $0.box.placed(in: area), text: $0.text, image: $0.image) }
            return moved
        })
    }

    /// Yazının içindeki kumanda simgeleri `ButtonIcons.marker` ile işaretlenmiş hali (bkz. `ButtonIcons.mark`).
    /// `monochrome`: yalnız renksiz simgeler (otomatik ekran yazısı; bkz. `ButtonIcons.markFree`).
    public func withButtonIcons(frame: CGImage? = nil, monochrome: Bool = false) -> Reading {
        let marked = ButtonIcons.joinHints(self).lines.map(ButtonIcons.mark)
        guard let frame else { return Reading(lines: marked) }
        return Reading(lines: marked.map { ButtonIcons.markFree($0, frame: frame, monochrome: monochrome) })
    }
}

/// Oyunların ekranda gösterdiği kumanda ipuçlarını tanır: "R2 Swing", "L1 + R1 Spartan Rage",
/// "△ Pick up", "Press ✕ to jump". Konuşma satırları dokunulmadan kalır.
public enum ButtonPrompts {
    /// Her zaman kumanda düğmesi olan simgeler ve adlar (yazı tanıma bazen köşeli parantezle okur).
    private static let buttons: Set<String> = [
        "R1", "R2", "R3", "L1", "L2", "L3", "OPTIONS", "TOUCHPAD",
        "✕", "×", "⨯", "✖", "○", "◯", "●", "□", "▢", "◻", "■", "△", "▲", "Δ", "⨂",
    ]
    /// Simge yazı tanımada harfe dönüşebilir; yalnız ipucu kalıbında düğme sayılır.
    private static let lookalikes: Set<String> = ["X", "O"]
    private static let verbs: Set<String> = ["press", "hold", "tap", "push", "use", "mash", "release"]
    private static let brackets = CharacterSet(charactersIn: "()[]{}<>「」")
    /// Yalnız ayraçtan oluşan sözcük okunmuş simgedir: □ "[]", ○ "()".
    private static let bracketIcons: [String: String] = ["[]": "□", "()": "○"]

    /// Tuş çubuğunun kendi başına tam bir istemi: tuş simgesiyle (kareden bulunmuş simge, tuş adı ya da işareti; "X"/"O"
    /// ardından büyük harfle başlayan eylem) başlayan ya da biten, büyük harfle başlayan, fiille başlamayan en çok üç
    /// sözcüklük parça ("◯ Back", "Select ✕", "O Back"). Aynı satırda yan yana iki böyle parça tek cümlenin parçaları
    /// değil, ayrı istemlerdir (beta.103: tuş çubuğu tek satıra birleşip tek kutuda çiziliyordu). Windows IsBarPiece,
    /// Android isBarPiece aynı.
    public static func isBarPiece(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return false }
        func icon(_ token: String) -> Bool {
            if token.unicodeScalars.first == ButtonIcons.markerScalar { return true }
            let bare = bracketIcons[token] ?? token.trimmingCharacters(in: brackets)
            return !bare.isEmpty && buttons.contains(bare.uppercased())
        }
        let words = tokens.filter { !icon($0) && $0.contains(where: \.isLetter) }
        // Eylem büyük harfle başlar, fiille başlamaz ("Press ✕" + "to jump" tek cümledir).
        guard !words.isEmpty, words.count <= 3, words[0].first?.isUppercase == true, !verbs.contains(words[0].lowercased()),
              !SubtitleStabilizer.endsSentence(text) else { return false }
        if icon(tokens[0]) || icon(tokens[tokens.count - 1]) { return true }
        return lookalikes.contains(tokens[0]) && tokens[1].first?.isUppercase == true
    }

    public static func isPrompt(_ line: String) -> Bool {
        let tokens = line
            .components(separatedBy: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "+/")))
            .map { bracketIcons[$0] ?? $0.trimmingCharacters(in: brackets) }
            .filter { !$0.isEmpty }
        guard let first = tokens.first else { return false }

        let isButton = { (token: String) in buttons.contains(token.uppercased()) }
        let words = tokens.filter { !isButton($0) && $0.contains(where: \.isLetter) }

        // "R2 Swing", "△ Pick up", "L1 R1 Spartan Rage"
        if isButton(first) { return words.count <= 5 }
        // "PHOTO MODE L1 + R1": düğme sonda, önünde kısa ve noktalamasız bir eylem adı.
        if let last = tokens.last, isButton(last), words.count <= 4, !SubtitleStabilizer.endsSentence(line) { return true }
        // "X Interact", "O Back": ardından kısa, büyük harfle başlayan, noktalamasız bir eylem gelir.
        if lookalikes.contains(first), tokens.count >= 2, tokens.count <= 4,
           tokens[1].first?.isUppercase == true, !SubtitleStabilizer.endsSentence(line) {
            return true
        }
        // "A Turn Off": △ "A" diye okunur (#1203). Artikel "A" ile karışmasın diye ardındaki bütün sözcükler büyük harfle
        // başlamalı ("A little help" konuşmadır); BÜYÜK HARFLİ satır ("A LIBERTY CITY MEMOIR" kitap adı) ipucu değildir.
        if first == "A", tokens.count >= 2, tokens.count <= 4, !SubtitleStabilizer.endsSentence(line),
           tokens.dropFirst().allSatisfy({ $0.first?.isUppercase == true }), line.contains(where: \.isLowercase) {
            return true
        }
        // "Press ✕ to jump", "Hold R2 to aim"
        if verbs.contains(first.lowercased()), tokens.count >= 2, tokens.count <= 10,
           isButton(tokens[1]) || lookalikes.contains(tokens[1]) {
            return true
        }
        return isIconPrompt(tokens, line: line) || isGlyphPrompt(line) || isGlyphBar(line) || isColonGlyphPrompt(line)
            || isColonActionPrompt(line)
    }

    /// Simgenin iki noktaya yapışık okunuşu: satır başında ya da boşluktan sonra en çok iki karakter (satır başında üç),
    /// ardından boşluksuz iki nokta ve büyük harf ("A:Rest", "):Marker", "L :Map", ":Zoom", "Ove :Back").
    private static let colonMark = try! NSRegularExpression(pattern:
        #"^[^\s:]{3}\s?:(?=\p{Lu})|(?:^|(?<=\s))(?:[^\s:]{1,2}\s?)?:(?=\p{Lu})"#)
    /// Eylemin ilk harfine yapışık okunan simge ("ATouch grace": Xbox Ⓐ).
    private static let gluedGlyph = try! NSRegularExpression(pattern: #"^[AXYB](?=\p{Lu}\p{Ll}{2,}(?:\s|$))"#)

    /// Elden Ring (#1677): "Ⓐ:Rest at site of grace" ipucunda tuş simgesi tek harf okunup iki noktaya ve eyleme yapışıyor
    /// ("A:Rest at site of grace", "O :Remove", "A:Open"), simge kimi zaman eylemin ilk harfine yapışıyor ("ATouch grace"),
    /// sağ alttaki tuş çubuğu da tek satırda birden çok "simge :Eylem" çifti okunuyordu ("):Marker :Sites of grace L :Map Menu
    /// :Zoom"); satırlar altyazı gibi çevrilip "A: Lütfun bulunduğu yerde dinlen", "Bir dokunuşun zarafeti" çıkıyordu. İpucu:
    /// iki noktadan hemen sonra (boşluksuz) büyük harf gelen simge izi satır başındaysa en çok altı sözcüklük eylem, satırda
    /// en az iki iz varsa tuş çubuğu ("itch display (mid) :Switch view (right) 9 Simple view J:Help"), tek iz satır ortasındaysa
    /// önünde küçük harfle başlayan kesik sözcük ("t view :Help"); ya da satır başında A/X/Y/B eylemin büyük harfine yapışık
    /// ("ARest at site of grace", "APick up item"), en çok altı sözcük. Cümle
    /// sonu noktalaması, soru/ünlem, tırnak taşıyan satır ve iki noktadan sonra boşluk bırakan konuşan adı ("O: Listen to
    /// me", "Daisy: Go on ahead.") ipucu değildir (Windows: ButtonPrompts.IsColonActionPrompt, Android: isColonActionPrompt).
    static func isColonActionPrompt(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(where: { "!?\"“”".contains($0) }) || SubtitleStabilizer.endsSentence(trimmed) { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        let marks = colonMark.matches(in: trimmed, range: range)
        let words = withoutColonGlyphs(trimmed).split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }
        // Tuş çubuğunun başında simgenin harf kırıntısı kalabilir ("ck O:Remove A:Switch view").
        if marks.count >= 2 { return !words.isEmpty && words.count <= 16 }
        guard let first = words.first, words.count <= 6 else { return false }
        let upper = first.first?.isUppercase == true
        // Tek iz satır başında değilse önündeki kesik sözcük küçük harfle başlar ("t view :Help", "t 9 :Detailed view").
        if let mark = marks.first { return mark.range.location == 0 ? upper : !upper }
        return upper && gluedGlyph.firstMatch(in: trimmed, range: range) != nil
            && !trimmed.contains(where: { ",;:".contains($0) })
    }

    /// Satırdan iki noktaya yapışık simge izleri ve eyleme yapışık simge harfi atılmış hali ("A:Rest at site of grace" →
    /// "Rest at site of grace", "ATouch grace" → "Touch grace", "):Marker :Zoom" → "Marker Zoom"); öğrenilen ipucunun
    /// simgesiz okunuşu bununla tanınır (`LearnedPrompts`). İz yoksa satır aynen döner (Windows: WithoutColonGlyphs).
    static func withoutColonGlyphs(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        var text = colonMark.stringByReplacingMatches(in: trimmed, range: range, withTemplate: " ")
        if text == trimmed { text = gluedGlyph.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "") }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let colonGlyph = try! NSRegularExpression(pattern:
        #"^[^\s:]\s*:\s*\p{Lu}[\p{Lu}'’\-]+(?:\s+\p{Lu}[\p{Lu}'’\-]*){0,5}$"#)

    /// Mortal Shell II (#1576, beta.121): "◯ : SPEAK WITH DAISY" ipucunda tuş simgesi tek karakter okunuyor ("O :SPEAK WITH
    /// DAISY", "e: SPEAK WITH BASIL", "e: LISTEN") ve satır altyazı gibi çevriliyordu. Tek karakterlik simge, iki nokta ve
    /// en çok altı BÜYÜK HARFLİ sözcük (cümle sonu noktalaması yok) tuş ipucudur. Konuşan adı en az iki harflidir, dokunulmaz
    /// (Windows: ButtonPrompts.IsColonGlyphPrompt, Android: isColonGlyphPrompt).
    static func isColonGlyphPrompt(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return colonGlyph.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
    }

    /// Lies of P (#1576, beta.117): tuş çubuğunda simgeler satırın ortasında da durur; yazı tanıma onları ayraçlı harf/rakam
    /// ("(U) Equip (O Unequip Rotate (e) Charactc", "Unequip IP] R2) Rotate RQ) Characte"), tuş adı ("Rotate R3 Character")
    /// ya da tek harf ("Back D U Next") okuyordu; `isGlyphPrompt` yalnız baştaki/sondaki kalıntıyı tanıdığı için çubuk
    /// altyazı gibi çevriliyordu. Simge sayılan parça: tuş adı, ayraçlı tek karakter ya da ayraçlı iki büyük harf/rakam
    /// ("(U)", "IP]", "R2)"), "A"/"I" dışındaki tek büyük harf ve "•" (bu ikisinden en az iki tane gerekir); tek rakam ve
    /// yalnız noktalama yok sayılır. Öbür bütün sözcükler büyük harfle başlıyor, simgeler arasındaki parça en çok üç, toplam
    /// en çok sekiz sözcükse ve satırda cümle sonu, konuşmacı adı, tırnak yoksa satır tuş çubuğudur. Ayraçlı simgeyle başlayıp
    /// fiille süren en çok beş sözcüklük satır da ipucudur ("(8) Press the button") (Windows: ButtonPrompts.IsGlyphBar,
    /// Android: isGlyphBar).
    static func isGlyphBar(_ line: String) -> Bool {
        if SubtitleStabilizer.endsSentence(line) { return false }
        let raw = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard raw.count >= 2 else { return false }
        var strong = 0, weak = 0, words = 0, run = 0
        var instruction = false
        for token in raw {
            let core = String(token.filter { $0.isLetter || $0.isNumber })
            if core.isEmpty {
                if token.contains("•") { weak += 1 }
                continue
            }
            let bracketed = token.contains(where: { "()[]{}<>「」".contains($0) })
            if buttons.contains(core.uppercased())
                || bracketed && (core.count == 1 || core.count == 2 && !core.contains(where: \.isLowercase)) {
                strong += 1
                run = 0
                continue
            }
            if core.count == 1, !bracketed, let c = core.first {
                if c.isNumber { continue }
                if c.isUppercase, c != "A", c != "I" {
                    weak += 1
                    run = 0
                    continue
                }
            }
            if token.contains(where: { "!?\"“”:".contains($0) }) { return false }
            if words == 0, strong > 0, weak == 0, verbs.contains(core.lowercased()) { instruction = true }
            if !instruction, token.first?.isUppercase != true { return false }
            words += 1
            run += 1
            if instruction ? words > 5 : (run > 3 || words > 8) { return false }
        }
        return words > 0 && (strong > 0 || weak >= 2)
    }

    /// Sözcük kumanda düğmesinin adı ya da simgesi mi ("R2", "✕", "(L1)").
    static func isButtonName(_ token: String) -> Bool {
        buttons.contains(token.trimmingCharacters(in: brackets).uppercased())
    }

    /// Tuş simgesinin yazı tanımada kalan tek karakterlik okunuşu: ayraçlı tek karakter ("(8)", "(8", "x)", "(A)"),
    /// ✕/○ benzeri ("X'", "8", "0", "o") ya da çubuk/yön tuşu harfi ("R Scroll", "L"). Artikel "A", "I" ve öteki tek
    /// rakamlar ("1 can do that": I okunuşu) kalıntı sayılmaz.
    static func isGlyphRemnant(_ token: String) -> Bool {
        let bracketed = token.contains(where: { "()[]{}<>「」".contains($0) })
        let core = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}<>「」'’‘`.,;"))
        if core.isEmpty { return bracketed }
        guard core.count == 1, let c = core.first else { return false }
        return bracketed || "08xXoORL".contains(c) || (c == "i" && token.count == 1)
    }

    /// Lies of P (#1576): "✕ Investigate" ipucundaki tuş "(8) Investigate", "X' Investigate", "i x) Investigate" diye
    /// okunuyor, satır altyazı gibi çevriliyor, TV'de tuşun yerinde rakam görünüyordu. Başında en çok iki ya da sonunda
    /// bir ayraçlı (`isGlyphRemnant`) kalıntı, ardından büyük harfle başlayan, fiille başlamayan en çok üç sözcük (ya da
    /// hepsi büyük harfle başlayan en çok altı sözcük: "0 Disagree Language Settings R Scroll") olan, cümle sonu
    /// noktalaması, konuşmacı adı ve tırnak taşımayan satır tuş ipucudur: çevrilmez, üstü örtülmez (Windows:
    /// ButtonPrompts.IsGlyphPrompt, Android: isGlyphPrompt).
    static func isGlyphPrompt(_ line: String) -> Bool {
        if line.contains(where: { "!?\"“”:".contains($0) }) || SubtitleStabilizer.endsSentence(line) { return false }
        let raw = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard raw.count >= 2 else { return false }
        var lead = 0
        while lead < min(2, raw.count - 1), isGlyphRemnant(raw[lead]) { lead += 1 }
        let trail = lead == 0 && raw.last!.contains(where: { "()[]".contains($0) }) && isGlyphRemnant(raw.last!) ? 1 : 0
        guard lead + trail > 0 else { return false }
        let words = raw[lead..<(raw.count - trail)].filter { $0.contains(where: \.isLetter) }
        guard let first = words.first, raw[lead].contains(where: \.isLetter), first.first?.isUppercase == true,
              !verbs.contains(first.lowercased()) else { return false }
        return words.count <= 3 || (words.count <= 6 && words.allSatisfy { $0.first?.isUppercase == true })
    }

    private static let connectors: Set<String> = ["and", "or"]
    /// Büyük harfle yazılmış kısa İngilizce sözcükler tuş kalıntısı sayılmaz ("HOLD ON TO IT").
    private static let shortWords: Set<String> = [
        "on", "up", "it", "in", "at", "out", "off", "me", "us", "him", "her", "my", "an", "the", "you", "its",
    ]
    /// "to"dan sonra eylem yerine bunlar gelirse konuşmadır ("Hold to your course").
    private static let objects: Set<String> = [
        "the", "a", "an", "my", "your", "his", "her", "our", "their", "me", "you", "him", "them", "us", "it", "this", "that",
    ]

    /// Tuş simgesinin yazı tanımadaki kalıntısı: harfsiz ("@", "•", "9"), tek karakter ("D", "i"; "a" hariç), tuş adı,
    /// "and"/"or" ya da büyük harf içeren en çok üç karakter ("LI", "RE", "Rd", "RB").
    private static func isIconRemnant(_ token: String) -> Bool {
        if !token.contains(where: \.isLetter) || buttons.contains(token.uppercased()) || lookalikes.contains(token)
            || connectors.contains(token.lowercased()) {
            return true
        }
        if token.count == 1 { return token != "a" }
        return token.count <= 3 && token.contains(where: \.isUppercase) && !shortWords.contains(token.lowercased())
    }

    /// GTA 6: "Press/Hold/Use ... to ..." ipucunda tuş simgesi resimdir; yazı tanıma onu ya hiç okumaz ("Press  to open
    /// the map") ya da harf/simge kalıntısı olarak okur ("Press @ to", "Hold I LI to", "Press [RB] to take cover").
    /// Çevrilince tuş kaybolur ve konuşma yerine ipucu görünür. Fiil ile "to" arasında en çok üç kalıntı olabilir;
    /// ünlem, soru, tırnak ya da konuşmacı adı (":") taşıyan satır ve "to"dan sonra eylem yerine nesne gelen satır
    /// ("Hold to your course") konuşma sayılır (Windows: ButtonPrompts.IsIconPrompt, Android: isIconPrompt, havuz:
    /// server/pool/src/prompts.js).
    static func isIconPrompt(_ tokens: [String], line: String) -> Bool {
        if line.contains(where: { "!?\"“”:".contains($0) }) { return false }
        let all = Array(tokens.drop(while: { !$0.contains(where: \.isLetter) }))
        guard all.count >= 3, verbs.contains(all[0].lowercased()),
              let to = all.indices.dropFirst().first(where: { all[$0].lowercased() == "to" }),
              to <= 4, all[1..<to].allSatisfy(isIconRemnant) else { return false }
        let rest = all[(to + 1)...].filter { $0.contains(where: \.isLetter) }
        guard let next = rest.first else { return false }
        return all.count - to - 1 <= 10 && !objects.contains(next.lowercased())
    }

    /// `isIconPrompt` kalıbındaki satırın yazı tanıma sözcüklerinde fiilin ve "to"nun sırası; aralarında en az bir tuş
    /// kalıntısı yoksa ya da kalıp tutmazsa nil. Aradaki kalıntılar ("I LI", "(9 0", "2 and R2") simgenin okunuşudur:
    /// `ButtonIcons.mark` onları kareden kesilecek simge yapar (Windows: ButtonPrompts.IconRemnantSpan).
    static func iconRemnantSpan(_ words: [String], line: String) -> (verb: Int, to: Int)? {
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "+/"))
        let tokens = line.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: brackets) }
            .filter { !$0.isEmpty }
        guard isIconPrompt(tokens, line: line),
              let verb = words.firstIndex(where: { $0.trimmingCharacters(in: brackets).contains(where: \.isLetter) }),
              verbs.contains(words[verb].trimmingCharacters(in: brackets).lowercased()) else { return nil }
        var to = verb + 2
        while to < words.count && to <= verb + 4 {
            if words[to].trimmingCharacters(in: brackets).lowercased() == "to" {
                let between = words[(verb + 1)..<to]
                    .flatMap { $0.components(separatedBy: separators) }
                    .map { $0.trimmingCharacters(in: brackets) }
                    .filter { !$0.isEmpty }
                return between.allSatisfy(isIconRemnant) ? (verb, to) : nil
            }
            to += 1
        }
        return nil
    }

    /// "and"/"or": iki tuş kalıntısının arasındaki bağlaç, simge değildir ("Release 2 and R2 to breathe out").
    static func isConnector(_ token: String) -> Bool { connectors.contains(token.lowercased()) }

    /// Etkileşim/HUD etiketi: en çok üç sözcük, hiç küçük harf yok (en az bir büyük harf var), cümle sonu noktalaması
    /// yok. GTA 6'nın etkileşim yazıları ("TAKE AMMO PACK (0/3)", "• ADD TO TRUNK", "TURN ON") ve ekipman yazıları
    /// ("BENCH PRESS") simgeleri harfe dönüşerek okunuyor, altyazı gibi çevriliyordu (#404). Konuşma altyazısı küçük
    /// harf içerir ya da noktalamayla biter ("Yes.", "OKAY.", "WHAT?"); büyük/küçük harfi olmayan yazılara
    /// (Japonca) dokunulmaz. Yalnız tek başına okunan satıra uygulanır: tümü büyük harfli altyazının sarılmış
    /// satırı ("I TOLD YOU" / "NOT TO GO THERE.") bozulmaz (Windows: ButtonPrompts.IsActionLabel, Android: isActionLabel).
    public static func isActionLabel(_ line: String) -> Bool {
        let words = line.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }
        return (1...3).contains(words.count) && line.contains(where: \.isUppercase)
            && !line.contains(where: \.isLowercase) && !SubtitleStabilizer.endsSentence(line)
    }
}
