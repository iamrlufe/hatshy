package kz.rlufe.hatshy.core

/** Подсказки над клавиатурой: словарь плюс слова самого пользователя. Порт Shared/Suggester.swift. */
class Suggester(private val index: WordIndex, memory: Memory = Memory(), val isEnglish: Boolean = false) {
    sealed class Suggestion {
        abstract val text: String
        /** Набранного слова нет в словаре: можно оставить как есть и запомнить. */
        data class Typed(override val text: String) : Suggestion()
        data class Word(override val text: String) : Suggestion()
    }

    /** Что клавиатура запомнила о словах пользователя. */
    data class Memory(val counts: MutableMap<String, Int> = mutableMapOf(), val kept: MutableSet<String> = mutableSetOf())

    var memory: Memory = memory
        private set
    private val learned get() = memory.counts
    /** Язык последних слов: на нём подсказываем охотнее. */
    private var language = WordIndex.KAZAKH

    /** На что заменить дописанное слово. null, если оно верное или уверенности мало. */
    fun correction(before: String): String? {
        val word = lastWord(before, isEnglish)
        val low = word.lowercase()
        if (isEnglish) englishCorrection(before, word, low)?.let { return it.ifEmpty { null } }
        if (low.length < 2 || low.contains('-') || low in memory.kept) return null
        if (isEnglish && low.endsWith('\'')) return null
        if (word.drop(1).any { it.isUpperCase() }) return null
        if (word.firstOrNull()?.isUpperCase() == true && !startsSentence(before.dropLast(word.length))) return null
        val isKazakh = low.any { it in KAZAKH_LETTERS }
        val known = index.find(low)
        val isRare = index.isRare(low)
        if (isKazakh && (known != null || isRare)) return null
        val prefer = if (isKazakh) WordIndex.KAZAKH else language
        index.matches(low, prefer, isWhole = true, allowsTypo = false, limit = 1).firstOrNull()?.let { match ->
            val frequency = index.frequency(match.index)
            if (known != null) {
                val margin = if (index.languages(known) and WordIndex.KAZAKH != 0 && index.frequency(known) >= 60) 80 else 45
                if (prefer != WordIndex.KAZAKH || frequency - index.frequency(known) < margin) return null
            } else if (frequency < (if (isRare) 110 else 30)) {
                return null
            }
            return matchCase(index.word(match.index), word)
        }
        if (low.length < (if (isEnglish) 3 else 4) || known != null || isRare || (learned[low] ?: 0) >= 3) return null
        val followers = previousWord(before, word, isEnglish)?.let { index.find(it) }?.let { index.next(it) } ?: emptyList()
        val best = index.matches(low, prefer, isWhole = true, limit = 4)
            .map { it to it.score + (if (it.index in followers) CONTEXT_BONUS else 0) }
            .sortedByDescending { it.second }
        val (match, score) = best.firstOrNull() ?: return null
        if (index.frequency(match.index) < (if (match.cost >= WordIndex.FAR_KEY_COST) 130 else 85)) return null
        if (best.size >= 2 && score - best[1].second < 25) return null
        return matchCase(index.word(match.index), word)
    }

    /** Пользователь оставил слово как есть: больше его не исправляем. */
    fun keep(word: String) {
        memory.kept.add(word.lowercase())
        learn(word, isChosen = true)
    }

    fun suggestions(before: String, after: String = "", correction: String? = null): List<Suggestion> {
        val word = lastWord(before, isEnglish) + firstWord(after, isEnglish)
        if (word.isEmpty()) return nextWords(before)
        val low = word.lowercase()
        val prefer = if (low.any { it in KAZAKH_LETTERS }) WordIndex.KAZAKH else language
        val scores = HashMap<String, Int>()
        for (m in index.matches(low, prefer)) { val w = index.word(m.index); scores[w] = maxOf(scores[w] ?: Int.MIN_VALUE, m.score) }
        for ((own, count) in learned) {
            if (own != low && own.startsWith(low) && isTrusted(own, count)) {
                val shown = index.find(own)?.let { index.word(it) } ?: own
                scores[shown] = maxOf(scores[shown] ?: Int.MIN_VALUE, 190 + minOf(count, 20) * 3)
            }
        }
        val best = scores.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            .map { Suggestion.Word(matchCase(it.key, word)) }
        val isKnown = correction == null && (index.find(low) != null || isTrusted(low, learned[low] ?: 0))
        val fix = correction?.let { listOf(Suggestion.Word(it)) } ?: emptyList()
        val typed = if (isKnown || word.length < 2) emptyList() else listOf(Suggestion.Typed(word))
        return (typed + fix + best.filter { it !in fix }).take(3)
    }

    private val firstLetters by lazy { index.nextLetters("") }

    fun nextLetters(before: String): Map<Char, Double> {
        val word = lastWord(before, isEnglish)
        return if (word.isEmpty()) firstLetters else index.nextLetters(word)
    }

    private fun nextWords(before: String): List<Suggestion> {
        if (startsSentence(before)) return (if (isEnglish) listOf("Hello", "Thanks", "I") else listOf("Сәлем", "Қалайсың", "Рахмет")).map { Suggestion.Word(it) }
        if (before.lastOrNull() != ' ') return emptyList()
        val previous = lastWord(before.dropLast(1), isEnglish)
        return (index.find(previous)?.let { index.next(it) } ?: emptyList()).map { Suggestion.Word(index.word(it)) }
    }

    /** Слово дописано. Случайная опечатка не должна стать подсказкой, поэтому незнакомое нужно набрать трижды. */
    fun learn(word: String, isChosen: Boolean = false) {
        val low = word.lowercase()
        if (low.length !in 2..30 || !low.all { isLetter(it, isEnglish) }) return
        index.find(low)?.let {
            val languages = index.languages(it)
            if (languages == WordIndex.KAZAKH || languages == WordIndex.RUSSIAN) language = languages
        }
        learned[low] = (learned[low] ?: 0) + (if (isChosen) 3 else 1)
        if (learned.size > 3000) memory = memory.copy(counts = learned.filter { it.value > 1 }.toMutableMap())
        if (learned.size > 3000) memory = memory.copy(counts = learned.entries.sortedByDescending { it.value }.take(2000)
            .associate { it.key to it.value }.toMutableMap())
    }

    fun forget() { memory = Memory() }

    /**
     * Английские особенности. null — обычный разбор, пустая строка — исправлять нечего,
     * иначе готовая замена: «i» → «I», «dont» → «don't», «im» → «I'm», «i'm» → «I'm».
     */
    private fun englishCorrection(before: String, word: String, low: String): String? {
        if (low in memory.kept || word.drop(1).any { it.isUpperCase() }) return null
        if (low == "i") return if (word == "i") "I" else ""
        val contraction = CONTRACTIONS[low]
        if (contraction != null) {
            if (word.firstOrNull()?.isUpperCase() == true && !startsSentence(before.dropLast(word.length))) return ""
            return matchCase(contraction, word)
        }
        // Имена и «I'm», записанные в словаре с заглавной: «i'm» → «I'm».
        if (word == low) index.find(low)?.let { if (index.isName(it)) return index.word(it) }
        return null
    }

    private fun isTrusted(word: String, count: Int) = count >= 3 || (count > 0 && index.find(word) != null)

    companion object {
        const val KAZAKH_LETTERS = "әіңғүұқөһ"
        private const val CONTEXT_BONUS = 30

        /** Что пишут без апострофа, хотя он нужен. */
        private val CONTRACTIONS = mapOf("im" to "I'm", "dont" to "don't", "cant" to "can't", "ive" to "I've", "isnt" to "isn't",
            "arent" to "aren't", "wasnt" to "wasn't", "werent" to "weren't", "didnt" to "didn't", "doesnt" to "doesn't",
            "couldnt" to "couldn't", "wouldnt" to "wouldn't", "shouldnt" to "shouldn't", "hasnt" to "hasn't", "havent" to "haven't",
            "hadnt" to "hadn't", "youre" to "you're", "thats" to "that's", "whats" to "what's", "theyre" to "they're",
            "hes" to "he's", "shes" to "she's", "wont" to "won't", "youve" to "you've", "youll" to "you'll", "theyll" to "they'll",
            "weve" to "we've", "theres" to "there's", "heres" to "here's", "whos" to "who's")

        /** [apostrophe]: в английском апостроф входит в слово (don't). */
        fun isLetter(c: Char, apostrophe: Boolean = false) = c.isLetter() || c == '-' || (apostrophe && c == '\'')

        /** Апостроф в начале слова — это кавычка, а не часть слова. */
        fun lastWord(text: String, apostrophe: Boolean = false): String {
            val word = text.takeLastWhile { isLetter(it, apostrophe) }
            return if (apostrophe) word.trimStart('\'') else word
        }
        fun firstWord(text: String, apostrophe: Boolean = false) = text.takeWhile { isLetter(it, apostrophe) }

        /** Слово перед word в конце before. Только через пробел: знак препинания обрывает связь слов. */
        fun previousWord(before: String, word: String, apostrophe: Boolean = false): String? {
            val head = before.dropLast(word.length)
            if (head.lastOrNull() != ' ') return null
            return lastWord(head.dropLast(1), apostrophe).ifEmpty { null }
        }

        fun startsSentence(before: String): Boolean {
            val trimmed = before.trim { it == ' ' || it == '\t' }
            val last = trimmed.lastOrNull() ?: return true
            return last == '\n' || last == '\r' || (last in ".!?…" && before.lastOrNull()?.isWhitespace() == true)
        }

        fun matchCase(word: String, typed: String): String {
            if (typed.length > 1 && typed == typed.uppercase() && typed != typed.lowercase()) return word.uppercase()
            if (typed.firstOrNull()?.isUpperCase() == true) return word.take(1).uppercase() + word.drop(1)
            return word
        }
    }
}
