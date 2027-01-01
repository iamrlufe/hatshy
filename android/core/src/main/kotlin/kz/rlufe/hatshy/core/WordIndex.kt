package kz.rlufe.hatshy.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.pow

/** Словарь клавиатуры: слова по алфавиту в файле words.bin (собирает Tools/build_words.py). Порт Shared/WordIndex.swift. */
/** Буквы словаря и всё, что от них зависит: похожие буквы и соседние клавиши. */
class Alphabet private constructor(
    val letters: String,
    lookalikeSource: Map<Char, String>,
    rows: List<Triple<String, Double, Double>>
) {
    val codes: Map<Char, Int> = letters.withIndex().associate { (i, c) -> c to i + 1 }

    private fun table(source: Map<Char, String>): Array<IntArray> {
        val result = Array(letters.length + 1) { IntArray(0) }
        for ((key, values) in source) result[codes.getValue(key)] = values.mapNotNull { codes[it] }.toIntArray()
        return result
    }

    /** Буква другого алфавита вместо своей: так пишут, когда нужной раскладки нет под рукой. */
    val lookalikes = table(lookalikeSource)

    private class Key(val letter: Char, val row: Int, val x: Double)

    /** Соседи по клавиатуре: в том же ряду и в рядах выше и ниже (положение клавиш как в KeyGrid). */
    val neighbours: Array<IntArray> = run {
        val keys = rows.withIndex().flatMap { (row, line) ->
            line.first.withIndex().map { (i, c) -> Key(c, row, (i + line.third) * line.second) }
        }
        val result = LinkedHashMap<Char, StringBuilder>()
        for (key in keys) for (other in keys) {
            if (other.letter == key.letter) continue
            val isNear = if (other.row == key.row) abs(other.x - key.x) < 1.3
            else abs(other.row - key.row) == 1 && abs(other.x - key.x) < 1
            if (isNear) result.getOrPut(key.letter) { StringBuilder() }.append(other.letter)
        }
        table(result.mapValues { it.value.toString() })
    }

    companion object {
        /** Казахский и русский: words.bin. */
        val CYRILLIC = Alphabet("-аәбвгғдеёжзийкқлмнңоөпрстуұүфхһцчшщъыіьэюя",
            mapOf('а' to "ә", 'г' to "ғ", 'и' to "і", 'е' to "ё", 'к' to "қ", 'н' to "ң", 'о' to "ө",
                'у' to "үұ", 'х' to "һқ", 'ы' to "і", 'ү' to "ұ", 'ұ' to "ү", 'і' to "и", 'ә' to "а", 'ө' to "о", 'қ' to "к", 'ғ' to "г", 'ң' to "н"),
            listOf(Triple("әіңғүұқөһ", 11.0 / 9, 0.5), Triple("йцукенгшщзх", 1.0, 0.5),
                Triple("фывапролджэ", 1.0, 0.5), Triple("ячсмитьбю", 1.0, 1.5)))

        /** Английский: words-en.bin. Апостроф нужен для don't, I'm. */
        val LATIN = Alphabet("-'abcdefghijklmnopqrstuvwxyz", emptyMap(),
            listOf(Triple("qwertyuiop", 1.0, 0.5), Triple("asdfghjkl", 1.0, 0.75), Triple("zxcvbnm", 1.0, 1.25)))
    }
}

/** Словарь клавиатуры: слова по алфавиту в файле words.bin (собирает Tools/build_words.py). Порт Shared/WordIndex.swift. */
class WordIndex private constructor(private val data: ByteBuffer, private val alphabet: Alphabet) {
    companion object {
        const val KAZAKH = 1
        const val RUSSIAN = 2

        /** Цена замены на далёкую клавишу. */
        const val FAR_KEY_COST = 65

        private val weights = DoubleArray(256) { 2.0.pow(it / 18.0) }

        fun open(buffer: ByteBuffer, alphabet: Alphabet = Alphabet.CYRILLIC): WordIndex? {
            val b = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
            if (b.limit() < 16) return null
            val index = WordIndex(b, alphabet)
            return if (index.valid) index else null
        }
    }

    private val codes get() = alphabet.codes
    private val lookalikes get() = alphabet.lookalikes
    private val neighbours get() = alphabet.neighbours
    private val ALPHABET get() = alphabet.letters

    fun encode(word: String): IntArray? {
        val low = word.lowercase()
        val out = IntArray(low.length)
        for ((i, c) in low.withIndex()) out[i] = codes[c] ?: return null
        return if (out.size == word.length) out else null
    }

    class Match(val index: Int, var score: Int, val hasTypo: Boolean = false, val cost: Int = 0)

    val count: Int
    private val nextsAt: Int
    private val scoresAt: Int
    private val flagsAt: Int
    private val lettersAt: Int
    private val rareAt: Int
    private val valid: Boolean

    init {
        count = data.getInt(4)
        val letters = data.getInt(8)
        val rare = data.getInt(12)
        nextsAt = 16 + 4 * (count + 1)
        scoresAt = nextsAt + 12 * count
        flagsAt = scoresAt + count
        lettersAt = flagsAt + count
        rareAt = lettersAt + letters
        valid = data.get(0) == 'H'.code.toByte() && data.get(1) == 'K'.code.toByte() && data.get(2) == 'W'.code.toByte() &&
            data.get(3) == '2'.code.toByte() && rare > 0 && data.limit() == rareAt + rare
    }

    private fun u8(at: Int) = data.get(at).toInt() and 0xff
    private fun u32(at: Int) = data.getInt(at).toLong() and 0xffffffffL

    // Слова

    fun word(index: Int): String {
        val range = letters(index)
        val sb = StringBuilder()
        for (i in range) sb.append(ALPHABET[u8(i) - 1])
        var w = sb.toString()
        if (u8(flagsAt + index) and 4 != 0) w = w.take(1).uppercase() + w.drop(1)
        return w
    }

    /** Слово пишется с заглавной (имена, I'm). */
    fun isName(index: Int): Boolean = u8(flagsAt + index) and 4 != 0

    fun languages(index: Int): Int = u8(flagsAt + index) and 3

    fun find(word: String): Int? {
        val typed = encode(word) ?: return null
        var range = 0 until count
        for ((depth, code) in typed.withIndex()) {
            range = narrow(range, depth, code)
            if (range.isEmpty()) return null
        }
        return if (length(range.first) == typed.size) range.first else null
    }

    fun frequency(index: Int): Int = u8(scoresAt + index)

    /** Правильное, но редкое слово: в подсказках его нет, исправлять его нельзя. */
    fun isRare(word: String): Boolean {
        val typed = encode(word) ?: return false
        var hash = -0x340d631b7bdddcdbL // 0xCBF29CE484222325
        for (c in typed) hash = (hash xor c.toLong()) * 0x100000001B3L
        val h = hash.toULong()
        val first = h and 0xFFFFFFFFuL
        val step = (h shr 32) or 1uL
        val bits = ((data.limit() - rareAt).toULong()) * 8uL
        return (0uL until 6uL).all {
            val bit = ((first + it * step) % bits).toInt()
            u8(rareAt + (bit shr 3)) and (1 shl (bit and 7)) != 0
        }
    }

    /** Слова, которые чаще всего идут следом. */
    fun next(index: Int): List<Int> =
        (0 until 3).map { u32(nextsAt + 12 * index + 4 * it) }.filter { it < count }.map { it.toInt() }

    /** С какой вероятностью после набранного идёт каждая буква. Пусто, если таких слов нет. */
    fun nextLetters(prefix: String): Map<Char, Double> {
        val typed = encode(prefix) ?: return emptyMap()
        var range = 0 until count
        for ((depth, code) in typed.withIndex()) range = narrow(range, depth, code)
        val sums = DoubleArray(ALPHABET.length + 1)
        for (index in range) {
            sums[letter(index, typed.size)] += weights[u8(scoresAt + index)] * (if (languages(index) and KAZAKH != 0) 4 else 1)
        }
        sums[0] = 0.0
        val total = sums.sum()
        if (total <= 0) return emptyMap()
        return ALPHABET.withIndex().associate { (i, c) -> c to sums[i + 1] / total }
    }

    // Подсказки

    fun matches(word: String, prefer: Int, isWhole: Boolean = false, allowsTypo: Boolean = true, limit: Int = 6): List<Match> {
        val typed = encode(word) ?: return emptyList()
        if (typed.isEmpty()) return emptyList()
        val search = Search(typed, prefer, isWhole, allowsTypo && typed.size >= 3, limit)
        walk(search, 0 until count, 0, 0, 0, false)
        return search.best
    }

    private class Search(val typed: IntArray, val prefer: Int, val isWhole: Boolean, val allowsTypo: Boolean, val limit: Int) {
        val best = ArrayList<Match>()

        fun add(index: Int, score: Int, hasTypo: Boolean, cost: Int) {
            val old = best.indexOfFirst { it.index == index }
            if (old >= 0) {
                if (best[old].score >= score) return
                best.removeAt(old)
            } else if (best.size == limit) {
                if (best[limit - 1].score >= score) return
                best.removeAt(best.size - 1)
            }
            val at = best.indexOfFirst { it.score < score }.let { if (it < 0) best.size else it }
            best.add(at, Match(index, score, hasTypo, cost))
        }
    }

    private fun walk(search: Search, range: IntRange, depth: Int, at: Int, cost: Int, hasTypo: Boolean) {
        if (range.isEmpty()) return
        val typed = search.typed
        if (at >= typed.size) return collect(search, range, depth, cost, hasTypo)
        val code = typed[at]
        walk(search, narrow(range, depth, code), depth + 1, at + 1, cost, hasTypo)
        for (other in lookalikes[code]) walk(search, narrow(range, depth, other), depth + 1, at + 1, cost + 9, hasTypo)
        if (hasTypo || !search.allowsTypo) return
        val near = neighbours[code]
        for (other in 1..ALPHABET.length) {
            if (other == code) continue
            val next = narrow(range, depth, other)
            if (next.isEmpty()) continue
            walk(search, next, depth + 1, at + 1, cost + (if (other in near) 45 else FAR_KEY_COST), true)
            walk(search, next, depth + 1, at, cost + 50, true)
        }
        walk(search, range, depth, at + 1, cost + 55, true)
        if (at + 1 < typed.size && typed[at + 1] != code) {
            val swapped = narrow(narrow(range, depth, typed[at + 1]), depth + 1, code)
            walk(search, swapped, depth + 2, at + 2, cost + 45, true)
        }
    }

    private fun collect(search: Search, range: IntRange, depth: Int, cost: Int, hasTypo: Boolean) {
        for (index in range) {
            val rest = length(index) - depth
            if (cost == 0 && rest == 0) continue
            if (search.isWhole && rest > 0) continue
            var score = u8(scoresAt + index) - cost - (if (rest == 0) 0 else 12 + 2 * minOf(rest, 8))
            if (languages(index) and search.prefer != 0) score += 40
            if (search.best.size < search.limit || score > search.best[search.limit - 1].score) search.add(index, score, hasTypo, cost)
        }
    }

    // Файл

    private fun offset(index: Int) = u32(16 + 4 * index).toInt()
    private fun letters(index: Int): IntRange = lettersAt + offset(index) until lettersAt + offset(index + 1)
    private fun length(index: Int) = offset(index + 1) - offset(index)

    /** 0, если слово короче: такие стоят раньше. */
    private fun letter(index: Int, depth: Int): Int {
        val start = lettersAt + offset(index)
        return if (depth < length(index)) u8(start + depth) else 0
    }

    private fun narrow(range: IntRange, depth: Int, code: Int): IntRange {
        if (range.isEmpty()) return range
        val end = range.last + 1
        fun lower(target: Int): Int {
            var low = range.first
            var high = end
            while (low < high) {
                val middle = (low + high) / 2
                if (letter(middle, depth) < target) low = middle + 1 else high = middle
            }
            return low
        }
        val start = lower(code)
        return if (start < end && letter(start, depth) == code) start until lower(code + 1) else start until start
    }
}
