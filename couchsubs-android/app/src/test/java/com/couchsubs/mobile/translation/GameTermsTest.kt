// SPDX-License-Identifier: AGPL-3.0-only
package com.couchsubs.mobile.translation

import com.couchsubs.mobile.core.SubtitleSegmenter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Oyun terimleri örnek seti (Mac/iPhone: GameTermsTests, Windows: GameTermsTests; aynı satırlar). Ortak sözlük
 * (core/Sources/CouchSubsCore/Resources/glossary-en-tr.json) depodaki yerinden okunur. Gerçek ML Kit çağrılmaz.
 */
class GameTermsTest {
    private val builtIn: Glossary = Glossary.parse(File(System.getProperty("couchsubs.glossary")!!).readText(Charsets.UTF_8))

    private fun translate(sentence: String, engine: (String) -> String): String =
        FreeTranslation.translate(sentence, null, builtIn, { SubtitleSegmenter.normalizeCase(it, builtIn.capitalWords) }, engine)

    @Test
    fun calloutsUseTheirTurkishLine() {
        val samples = listOf(
            "Toss a smoke!" to "Sis bombası at!",
            "Reloading!" to "Şarjör değiştiriyorum!",
            "RELOADING!" to "Şarjör değiştiriyorum!",
            "Frag out!" to "Bomba atıyorum!",
            "Cover me, I’m reloading!" to "Şarjör değiştiriyorum, koru beni!",
            "Man down!" to "Yaralı var!",
            "Get down!" to "Yere yat!",
            "Move up." to "İlerleyin.",
            "- Contact!" to "Düşman var!",
        )
        for ((english, turkish) in samples) {
            val calls = mutableListOf<String>()
            assertEquals(english, turkish, translate(english) { calls.add(it); "?" })
            assertEquals(english, emptyList<String>(), calls)
        }
    }

    @Test
    fun slangAndWeaponTermsInLongerLines() {
        val samples = listOf(
            listOf("Toss a smoke and move up.", "Throw a Zarmon and move up.", "Bir Zarmon at ve ilerle.", "Bir sis bombası at ve ilerle."),
            listOf("THROW A FLASHBANG IN THERE!", "Throw a Zarmon in there!", "Oraya bir Zarmon at!", "Oraya bir flaş bombası at!"),
            listOf("Pop smoke, we're leaving.", "Throw a Zarmon, we're leaving.", "Bir Zarmon at, gidiyoruz.", "Bir sis bombası at, gidiyoruz."),
            listOf("Hostiles on the bridge.", "Enemies on the bridge.", "Köprüde düşmanlar.", "Köprüde düşmanlar."),
            listOf("Grab the medkit before you go.", "Grab the Zarmon before you go.", "Gitmeden Zarmon'u al.", "Gitmeden ilk yardım çantasını al."),
        )
        for ((english, sent, engineSays, turkish) in samples) {
            val calls = mutableListOf<String>()
            val result = translate(english) { calls.add(it); engineSays }
            assertEquals(english, sent, calls.first())
            assertEquals(english, turkish, result)
        }
    }

    /** RDR2 (#1406): ad cümleye karışınca "Dutch" "Hollandaca" diye çevriliyordu; baş harfi büyük ad korunur. */
    @Test
    fun redDeadNamesAreKeptOnlyAsWritten() {
        assertEquals(listOf("Dutch"), builtIn.find("Dutch You sound suspicious.").map { it.english })
        assertEquals(listOf("Hosea", "Arthur"), builtIn.find("Hosea, Arthur is back.").map { it.english })
        assertEquals(emptyList<String>(), builtIn.find("The bill is in dutch.").map { it.english })
    }

    @Test
    fun ordinarySentencesAreUnchanged() {
        for (english in listOf("I smell smoke.", "Turn on your flashlight.", "Where is the grenade launcher?", "I'm covering you.")) {
            val calls = mutableListOf<String>()
            translate(english) { calls.add(it); it }
            assertEquals(english, listOf(english), calls)
        }
    }

    @Test
    fun userGlossaryCanAddLinesAndPhrases() {
        val user = Glossary.parse("""{ "phrases": { "nerf": "weaken" }, "lines": { "GG!": "İyi oyundu" } }""")
        val merged = Glossary.merge(listOf(builtIn, user))
        assertEquals("İyi oyundu", merged.line("gg"))
        assertEquals("Weaken the boss", merged.plain("Nerf the boss"))
        assertNotEquals(builtIn.fingerprint, merged.fingerprint)
        assertTrue(merged.rewrites("They nerf it."))
        assertFalse(merged.rewrites("Nerfed."))
        // Bozuk düzenli ifade alınmaz.
        assertEquals("( a", Glossary.parse("""{ "phrases": { "(": "x" } }""").plain("( a"))
        // Boş eşleşebilen anahtar ("x*") metne dokunmaz; diğerleri yazılmaya devam eder (Windows: EmptyMatchingPhraseIsIgnored).
        val empty = Glossary.parse("""{ "phrases": { "x*": "y", "take point": "lead the way" } }""")
        assertEquals("Need assistance? Please let a member of staff know.",
            empty.plain("Need assistance? Please let a member of staff know."))
        assertEquals("You Lead the way now.", empty.plain("You Take point now."))
    }

    @Test
    fun cacheKeyFollowsLinesAndPhrases() {
        assertTrue(FreeTranslation.cacheKey("Reloading!", null, builtIn).startsWith(builtIn.fingerprint))
        assertTrue(FreeTranslation.cacheKey("Toss a smoke and go.", null, builtIn).startsWith(builtIn.fingerprint))
        assertEquals("I smell it.", FreeTranslation.cacheKey("I smell it.", null, builtIn))
    }

    /** Dinlenme noktası başlıkları (#1713): tam satır motora gitmeden hazır Türkçesini alır; cümle içindeki ad DeepL'e etiketli gider. */
    @Test
    fun restPointBannersUseTheirTurkishLine() {
        val samples = listOf(
            "BONFIRE LIT" to "KAMP ATEŞİ YAKILDI",
            "PRIMAL BONFIRE LIT" to "İLKEL KAMP ATEŞİ YAKILDI",
            "SCULPTOR'S IDOL FOUND" to "HEYKELTIRAŞIN PUTU BULUNDU",
            "SCULPTOR’S IDOL FOUND" to "HEYKELTIRAŞIN PUTU BULUNDU",
            "STARGAZER ACTIVATED" to "YILDIZ GÖZCÜSÜ ETKİNLEŞTİRİLDİ",
        )
        for ((english, turkish) in samples) {
            val calls = mutableListOf<String>()
            assertEquals(english, turkish, translate(english) { calls.add(it); "?" })
            assertEquals(english, emptyList<String>(), calls)
        }
        assertEquals("lütuf noktası", builtIn.turkish("Site of Grace"))
        assertEquals("Rest at the <x>kamp ateşi</x>.", DeepLMarkup.wrap("Rest at the bonfire.", builtIn))
        assertEquals("Rest at the <x>Heykeltıraşın Putu</x>.", DeepLMarkup.wrap("Rest at the Sculptor's Idol.", builtIn))
        assertEquals("Return to the <x>Yıldız Gözcüsü</x>.", DeepLMarkup.wrap("Return to the Stargazer.", builtIn))
        assertEquals("<x>lütuf noktası</x>", DeepLMarkup.wrap("SITE OF GRACE", builtIn))
        assertEquals(null, DeepLMarkup.wrap("The room was lit.", builtIn))
        // "Hey" ünlemi çevrilmez: DeepL "Hey, you hear that?" satırını "Selam, duydun mu?" yapıyordu (#1735 g1255).
        assertEquals("<x>Hey</x>, you hear that?", DeepLMarkup.wrap("Hey, you hear that?", builtIn))
        assertEquals(null, DeepLMarkup.wrap("They said hey to everyone.", builtIn))
    }

    /** Mac/iPhone ve Windows'la aynı iz: üç platformun önbellek anahtarları aynı kalır. */
    @Test
    fun fingerprintMatchesTheOtherPlatforms() {
        assertEquals(EXPECTED_FINGERPRINT, builtIn.fingerprint)
    }

    private companion object {
        const val EXPECTED_FINGERPRINT = "g98710c9a"
    }
}
