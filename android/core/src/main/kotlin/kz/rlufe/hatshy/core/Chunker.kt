package kz.rlufe.hatshy.core

/** Копит звук и режет его по паузам на куски не длиннее предела. Порт App/Chunker.swift. */
class Chunker(private val limit: Int, var softLimit: Int = Int.MAX_VALUE) {
    private var buffer = FloatArray(0)
    private var size = 0
    private var start = 0
    private val pauses = ArrayList<Int>()

    val pending: FloatArray get() = buffer.copyOf(size)

    fun append(samples: FloatArray) {
        if (size + samples.size > buffer.size) buffer = buffer.copyOf(maxOf(buffer.size * 2, size + samples.size))
        System.arraycopy(samples, 0, buffer, size, samples.size)
        size += samples.size
    }

    /** Место паузы в отсчётах от начала записи. */
    fun addPause(position: Int) { pauses.add(position) }

    fun next(isFinal: Boolean): FloatArray? {
        val pause = pauses.lastOrNull { it > start && it <= start + minOf(limit, size) }?.let { it - start }
        val cut = when {
            pause != null && (pause >= softLimit || size > limit) -> pause
            size > limit -> limit
            isFinal && size > 0 -> size
            else -> return null
        }
        val chunk = buffer.copyOf(cut)
        System.arraycopy(buffer, cut, buffer, 0, size - cut)
        size -= cut
        start += cut
        pauses.removeAll { it <= start }
        return chunk
    }
}

/** Надёжными считаются только слова, которые совпали в двух расшифровках подряд. Порт Shared/LiveText.swift. */
class StableText {
    private var previous: List<String> = emptyList()

    fun update(text: String): String {
        val words = text.split(' ').filter { it.isNotEmpty() }
        val stable = previous.zip(words).takeWhile { it.first == it.second }.map { it.second }
        previous = words
        return stable.joinToString(" ")
    }

    fun reset() { previous = emptyList() }
}
