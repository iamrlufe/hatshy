package kz.rlufe.hatshy.core

/** Слово и время, когда его произнесли, в секундах от начала записи. */
data class TimedWord(val text: String, val start: Double)

/** Расшифровка куска: текст и время его слов. */
class Phrase(val text: String = "", val words: List<TimedWord> = emptyList()) {
    companion object {
        /** Модель отдаёт время кусочков слов; слово ищем по числу букв до него. Не сошлось: лучше без подсветки. */
        fun from(text: String, tokens: List<String>, times: List<Float>): Phrase {
            val letterTimes = ArrayList<Double>()
            for ((token, time) in tokens.zip(times)) {
                repeat(token.count { !it.isWhitespace() && it != '▁' }) { letterTimes.add(time.toDouble()) }
            }
            val words = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
            if (letterTimes.size != words.sumOf { it.length }) return Phrase(text)
            var letter = 0
            val out = words.map { w -> TimedWord(w, letterTimes[letter]).also { letter += w.length } }
            return Phrase(text, out)
        }
    }

    fun shifted(offset: Double) = words.map { TimedWord(it.text, it.start + offset) }
}

/** Текст для чтения вслед за звуком. Правки не мешают: новые слова берут время соседних. */
class ReadAlong(text: String = "", timing: List<TimedWord> = emptyList()) {
    class Line(val id: Int, val words: List<TimedWord>)

    val lines = ArrayList<Line>()
    val starts = ArrayList<Double>()

    init {
        val words = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (words.isNotEmpty() && timing.isNotEmpty()) build(words, timing)
    }

    private fun build(words: List<String>, timing: List<TimedWord>) {
        val old = timing.map { it.text }
        // Наибольшая общая подпоследовательность: слова в ней сохраняют время, остальные — новые.
        val n = old.size
        val m = words.size
        val matchOf = IntArray(m) { -1 }
        // Почти всегда текст совпадает со звуком целиком или меняется в одном месте.
        var left = 0
        while (left < minOf(n, m) && old[left] == words[left]) {
            matchOf[left] = left
            left++
        }
        var endOld = n
        var endNew = m
        while (endOld > left && endNew > left && old[endOld - 1] == words[endNew - 1]) {
            endOld--
            endNew--
            matchOf[endNew] = endOld
        }
        val rows = endOld - left
        val cols = endNew - left
        if (rows > 0 && cols > 0) {
            // При обширной правке оставляем текст и плеер без неточной подсветки.
            val stride = cols + 1
            if ((rows + 1L) * stride > 1_000_000L) return
            val lcs = IntArray((rows + 1) * stride)
            for (i in rows - 1 downTo 0) for (j in cols - 1 downTo 0) {
                val p = i * stride + j
                lcs[p] = if (old[left + i] == words[left + j]) lcs[p + stride + 1] + 1
                         else maxOf(lcs[p + stride], lcs[p + 1])
            }
            var i = 0
            var j = 0
            while (i < rows && j < cols) {
                val p = i * stride + j
                if (old[left + i] == words[left + j]) {
                    matchOf[left + j] = left + i
                    i++
                    j++
                } else if (lcs[p + stride] >= lcs[p + 1]) i++ else j++
            }
        }
        if (matchOf.all { it < 0 }) return
        var time = 0.0
        var line = ArrayList<TimedWord>()
        fun flush() {
            if (line.isEmpty()) return
            lines.add(Line(starts.size - line.size, line))
            line = ArrayList()
        }
        for ((k, word) in words.withIndex()) {
            if (matchOf[k] >= 0) time = timing[matchOf[k]].start
            starts.add(time)
            line.add(TimedWord(word, time))
            if (line.size >= 40 || (line.size >= 8 && word.last() in ".!?…")) flush()
        }
        flush()
    }

    /** Номер слова, которое звучит сейчас. */
    fun index(time: Double): Int? {
        var low = 0
        var high = starts.size
        while (low < high) {
            val middle = (low + high) / 2
            if (starts[middle] <= time) low = middle + 1 else high = middle
        }
        return if (low == 0) null else low - 1
    }
}
