package kz.rlufe.hatshy.core

import java.io.File
import java.nio.channels.FileChannel
import kotlin.test.*

/** Те же проверки, что в Tests/DiktovkaTests.swift (Chunker, StableText, TimedWords, Suggester). */
class CoreTest {
    private val words = File("../../Keyboard/words.bin")
    private fun index(): WordIndex = FileChannel.open(words.toPath()).use {
        WordIndex.open(it.map(FileChannel.MapMode.READ_ONLY, 0, it.size()))!!
    }

    @Test fun chunksAreCutAtPausesAndLoseNothing() {
        val samples = FloatArray(25) { it.toFloat() }
        val chunker = Chunker(10)
        val chunks = ArrayList<FloatArray>()
        for (i in samples.indices) {
            chunker.append(floatArrayOf(samples[i]))
            if (i == 3 || i == 7) chunker.addPause(i)
            while (true) chunker.next(false)?.let { chunks.add(it) } ?: break
        }
        while (true) chunker.next(true)?.let { chunks.add(it) } ?: break
        assertEquals(listOf(7, 10, 8), chunks.map { it.size })
        assertContentEquals(samples, chunks.flatMap { it.toList() }.toFloatArray())
    }

    @Test fun liveChunksEndAtPauseAfterSoftLimit() {
        val c = Chunker(10, 4)
        c.append(FloatArray(7) { it.toFloat() })
        c.addPause(2)
        assertNull(c.next(false))
        c.addPause(5)
        assertContentEquals(floatArrayOf(0f, 1f, 2f, 3f, 4f), c.next(false))
        assertContentEquals(floatArrayOf(5f, 6f), c.next(true))
    }

    @Test fun stableText() {
        val t = StableText()
        assertEquals("", t.update("Завтра в де"))
        assertEquals("Завтра в", t.update("Завтра в девять ут"))
        assertEquals("Завтра в девять", t.update("Завтра в девять утра"))
    }

    @Test fun readAlong() {
        val timing = listOf("Завтра", "встреча", "в", "офисе").zip(listOf(0.0, 1.0, 2.0, 3.0)).map { TimedWord(it.first, it.second) }
        val c = ReadAlong("Завтра большая встреча офисе", timing)
        assertEquals(listOf(0.0, 0.0, 1.0, 3.0), c.starts)
        assertEquals(2, c.index(1.5))
        assertEquals(3, c.index(9.0))
        assertTrue(ReadAlong("совсем не то", timing).lines.isEmpty())
        assertTrue(ReadAlong("Завтра", emptyList()).lines.isEmpty())
    }

    @Test fun longTranscriptKeepsTimingAfterLocalEdits() {
        val timing = List(12_000) { TimedWord("word$it", it.toDouble()) }
        val text = timing.joinToString(" ") { it.text }
        assertEquals(11_999.0, ReadAlong(text, timing).starts.last())
        val edited = ReadAlong(text.replace("word6000 ", "extra words "), timing)
        assertEquals(12_001, edited.starts.size)
        assertEquals(listOf(5999.0, 5999.0, 5999.0, 6001.0), edited.starts.subList(5999, 6003))
    }

    @Test fun largeRewriteCanBeReadWithoutTiming() {
        val timing = List(12_000) { TimedWord("word$it", it.toDouble()) }
        val text = "new " + timing.drop(1).dropLast(1).joinToString(" ") { it.text } + " end"
        assertTrue(ReadAlong(text, timing).starts.isEmpty())
    }

    @Test fun phraseFromPieces() {
        val p = Phrase.from("Сәлем, әлем", listOf("▁Сә", "лем", ",", "▁ә", "лем"), listOf(0.2f, 0.4f, 0.5f, 0.9f, 1.1f))
        assertEquals(listOf(TimedWord("Сәлем,", 0.2f.toDouble()), TimedWord("әлем", 0.9f.toDouble())), p.words)
        assertTrue(Phrase.from("другое", listOf("▁а"), listOf(0f)).words.isEmpty())
    }

    @Test fun dictionaryLoads() { assertTrue(index().count > 1000) }

    @Test fun suggestionsCorrect() {
        val idx = index()
        for ((typed, expected) in listOf("рахм" to "рахмет", "кешиксениз" to "кешіксеңіз", "калайсын" to "қалайсың", "жок" to "жоқ",
            "привт" to "привет", "Жумыс" to "Жұмыс", "телефн" to "телефон", "БУГИН" to "БҮГІН"))
            assertTrue(Suggester.Suggestion.Word(expected) in Suggester(idx).suggestions("сөз $typed"), "$typed -> $expected")
        assertEquals(Suggester.Suggestion.Typed("кешиксениз"), Suggester(idx).suggestions("кешиксениз").first())
        assertTrue(Suggester.Suggestion.Typed("қалай") !in Suggester(idx).suggestions("қалай"))
        assertTrue(Suggester.Suggestion.Word("кешіксеңіз") in Suggester(idx).suggestions("мен кешикс", "ениз, деп"))
    }

    @Test fun autocorrects() {
        val idx = index()
        for ((typed, expected) in listOf("калай" to "қалай", "Калай" to "Қалай", "жок" to "жоқ", "жаксы" to "жақсы", "толган" to "толған",
            "привт" to "привет", "бінге" to "бірге", "қазет" to "қажет"))
            assertEquals(expected, Suggester(idx).correction(typed), typed)
        for (text in listOf("қалай", "мен", "бала", "магазин", "хорошо", "сіз Калай", "ЖОК", "құжаттарың", "айтшы", "к", "телеграм", "мен телеграм"))
            assertNull(Suggester(idx).correction(text), text)
    }

    @Test fun previousWordBreaksTie() {
        val idx = index()
        assertNull(Suggester(idx).correction("жаым"))
        assertEquals("жарым", Suggester(idx).correction("бір жаым"))
        assertNull(Suggester(idx).correction("бір, жаым"))
        assertNull(Suggester(idx).correction("бір жарым"))
    }

    @Test fun keptAndLearned() {
        val idx = index()
        val s = Suggester(idx)
        s.keep("калай")
        assertNull(s.correction("калай"))
        s.forget()
        assertEquals("қалай", s.correction("калай"))
        val s2 = Suggester(idx)
        s2.learn("Хатшыбек"); s2.learn("хатшыбек")
        assertTrue(Suggester.Suggestion.Word("хатшыбек") !in s2.suggestions("хатшыб"))
        s2.learn("хатшыбек")
        assertTrue(Suggester.Suggestion.Word("хатшыбек") in s2.suggestions("хатшыб"))
        s2.forget()
        s2.learn("пароль123")
        assertEquals(Suggester.Memory(), s2.memory)
    }

    @Test fun russianContextKeepsRussianWord() {
        val s = Suggester(index())
        assertEquals("көп", s.correction("коп"))
        s.learn("сегодня")
        assertNull(s.correction("коп"))
    }

    @Test fun brokenDictionaryRejected() {
        val b = java.nio.ByteBuffer.wrap("HKW1\u0001\u0000\u0000\u0000\u0001\u0000\u0000\u0000".toByteArray())
        assertNull(WordIndex.open(b))
    }

    private fun t(l: Float, tp: Float, r: Float, b: Float, c: Char?) = KeyPicker.Target(l, tp, r, b, c)

    @Test fun likelyLetterWinsOnlyNearBorder() {
        val picker = KeyPicker(listOf(t(0f, 0f, 36f, 52f, 'к'), t(36f, 0f, 72f, 52f, 'е'), t(0f, 52f, 72f, 104f, null)))
        val likely = mapOf('к' to 0.9, 'е' to 0.01)
        assertEquals(0, picker.pick(39f, 26f, likely))
        assertEquals(1, picker.pick(54f, 26f, likely))
        assertEquals(1, picker.pick(39f, 26f, emptyMap()))
        assertEquals(2, picker.pick(10f, 54f, likely))
        assertFalse(picker.hasLeft(0, 45f, 26f))
        assertTrue(picker.hasLeft(0, 54f, 26f))
    }

    @Test fun fingerLandsLowSoLettersAreLifted() {
        val rows = KeyPicker(listOf(t(0f, 0f, 36f, 52f, 'к'), t(0f, 52f, 36f, 104f, 'а'), t(0f, 104f, 36f, 156f, null)))
        assertEquals(0, rows.pick(18f, 54f, emptyMap()))
        assertEquals(1, rows.pick(18f, 56f, emptyMap()))
        assertEquals(2, rows.pick(18f, 105f, emptyMap()))
        assertEquals(0, rows.pick(18f, 1f, emptyMap()))
    }
}
