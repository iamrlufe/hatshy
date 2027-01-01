package kz.rlufe.hatshy.core

import java.io.File
import java.nio.channels.FileChannel
import kotlin.test.*

/** Английский словарь words-en.bin: подсказки и автозамена. */
class EnglishTest {
    private val file = File("../../Keyboard/words-en.bin")
    private fun index(): WordIndex = FileChannel.open(file.toPath()).use {
        WordIndex.open(it.map(FileChannel.MapMode.READ_ONLY, 0, it.size()), Alphabet.LATIN)!!
    }
    private fun suggester() = Suggester(index(), isEnglish = true)

    @Test fun dictionaryIsSmallAndCleanAndHasCommonWords() {
        assertTrue(file.length() < 5_000_000)
        val idx = index()
        for (w in listOf("hello", "the", "you", "telegram", "whatsapp", "don't", "i'm", "it's", "okay")) assertNotNull(idx.find(w), w)
        for (w in listOf("fuck", "shit", "dont", "im", "helo", "teh")) assertNull(idx.find(w), w)
        assertEquals("I'm", idx.word(idx.find("i'm")!!))
    }

    @Test fun completesPrefixes() {
        val s = suggester().suggestions("I want to say hel")
        assertTrue(Suggester.Suggestion.Word("help") in s || Suggester.Suggestion.Word("hello") in s, s.toString())
        assertTrue(Suggester.Suggestion.Word("hello") in suggester().suggestions("hel") || Suggester.Suggestion.Word("help") in suggester().suggestions("hel"))
    }

    @Test fun fixesTyposAfterWord() {
        val s = suggester()
        assertEquals("hello", s.correction("Say helo"))
        assertEquals("the", s.correction("I know teh"))
        assertEquals("don't", s.correction("I dont"))
        assertEquals("I'm", s.correction("well im"))
        assertEquals("I'm", s.correction("i'm"))
        assertEquals("I", s.correction("yes i"))
        assertEquals("Don't", s.correction("Dont"))
    }

    @Test fun leavesCorrectWordsAlone() {
        val s = suggester()
        for (t in listOf("Hello, how are you? I know the", "I'm", "it's", "you", "thanks", "Telegram", "well", "its", "Hello")) {
            assertNull(s.correction(t), t)
        }
    }

    @Test fun keepsUnknownWordsTheUserInsistsOn() {
        val s = suggester()
        s.keep("teh")
        assertNull(s.correction("teh"))
    }

    @Test fun apostropheIsPartOfWord() {
        assertEquals("don'", Suggester.lastWord("say don'", true))
        assertEquals("hello", Suggester.lastWord("'hello", true))
        assertEquals("", Suggester.lastWord("it's ", true))
        assertTrue(Suggester.Suggestion.Word("don't") in suggester().suggestions("I don'"))
    }

    @Test fun nextLettersWorkForLatin() {
        val letters = suggester().nextLetters("th")
        assertTrue(letters.getValue('e') > 0.2)
    }
}
