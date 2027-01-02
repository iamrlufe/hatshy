package kz.rlufe.hatshy

import android.content.Context
import kz.rlufe.hatshy.core.TimedWord
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/** Запись: обычные файлы с одним именем, звук `.m4a`, текст `.txt` или оба. Порт App/Records.swift. */
data class Record(val name: String, val date: Long, val audio: File?, val text: File?) {
    /** Имя дано по дате, а не человеком. */
    val isAutoNamed: Boolean get() = Regex("""\d{4}-\d\d-\d\d \d\d\.\d\d( \d+)?""").matches(name)

    /** Как запись называется в ленте: имя, если его дал человек, иначе начало текста. */
    fun title(text: String): String {
        if (!isAutoNamed) return name
        val words = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (words.isEmpty()) return tr("Без текста")
        var title = ""
        for (word in words) {
            if (title.isNotEmpty() && title.length + word.length > 30) return "$title…"
            title += (if (title.isEmpty()) "" else " ") + word
            if (word.last() in ".!?") return if (word.last() == '.') title.dropLast(1) else title
        }
        return title
    }

    /** Текст под заголовком: то, что уже стоит в заголовке, не повторяем. */
    fun preview(text: String): String {
        val flat = text.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
        if (!isAutoNamed) return flat.take(200)
        val title = title(text)
        val shown = if (title.endsWith("…")) title.dropLast(1) else title
        if (!flat.startsWith(shown)) return flat.take(200)
        return flat.drop(shown.length).dropWhile { it == ' ' || it == '.' }.take(200)
    }
}

class Records(private val context: Context) {
    private val directory = File(context.getExternalFilesDir(null) ?: context.filesDir, "Записи")
    private val trash = File(context.cacheDir, "Удалённые записи")
    var items: List<Record> = emptyList()
        private set
    /** Тексты держим в памяти: по ним ищут, и они видны в ленте. */
    private val texts = HashMap<String, String>()
    /** Размер и время файла, с которыми прочитан текст: не читаем заново то, что не менялось. */
    private val stamps = HashMap<String, Long>()
    /** Удалённая запись несколько секунд ждёт, не передумает ли человек. */
    var deleted: Record? = null
        private set
    private val listeners = java.util.concurrent.CopyOnWriteArrayList<() -> Unit>()

    init {
        trash.deleteRecursively()
        reload()
    }

    fun listen(l: () -> Unit) { listeners.add(l) }
    fun unlisten(l: () -> Unit) { listeners.remove(l) }
    private fun changed() = listeners.toList().forEach { it() }

    /** Файлы могли поменять снаружи, поэтому список всегда строится по папке. */
    @Synchronized fun reload() {
        val found = HashMap<String, Record>()
        for (file in directory.listFiles() ?: emptyArray()) {
            if (file.extension !in listOf("m4a", "txt") || file.name.startsWith(".")) continue
            val name = file.nameWithoutExtension
            val old = found[name] ?: Record(name, file.lastModified(), null, null)
            val date = minOf(old.date, file.lastModified())
            found[name] = if (file.extension == "m4a") old.copy(date = date, audio = file) else old.copy(date = date, text = file)
        }
        texts.keys.retainAll(found.keys)
        stamps.keys.retainAll(found.keys)
        for ((name, r) in found) r.text?.let {
            val stamp = it.lastModified() * 31 + it.length()
            if (texts.containsKey(name) && stamps[name] == stamp) return@let
            texts[name] = try { it.readText() } catch (_: Exception) { "" }
            stamps[name] = stamp
        }
        // Запись без текстового файла (только звук) текста не имеет.
        texts.keys.retainAll(found.filterValues { it.text != null }.keys)
        items = found.values.sortedWith(compareByDescending<Record> { it.date }.thenByDescending { it.name })
        changed()
    }

    fun title(record: Record) = record.title(text(record))
    fun text(record: Record) = texts[record.name] ?: ""

    /** Текст карточки. При поиске место, где слово нашлось. */
    fun preview(record: Record, query: String): String {
        val text = text(record)
        val preview = record.preview(text)
        val q = query.trim()
        val flat = text.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
        val at = if (q.isEmpty()) -1 else flat.indexOf(q, ignoreCase = true)
        if (at < 0) return preview
        if (at <= 30) return flat.take(200)
        val start = flat.substring(at - 30, at).indexOf(' ').let { if (it < 0) at else at - 30 + it + 1 }
        return "…" + flat.substring(start).take(200)
    }

    /** Лента по дням, свежие сверху. */
    enum class Filter { ALL, AUDIO, TEXT }

    fun days(query: String, filter: Filter = Filter.ALL): List<Pair<Long, List<Record>>> =
        matching(query, filter).groupBy { startOfDay(it.date) }.toList().sortedByDescending { it.first }

    /** Все записи, подходящие под поиск и фильтр (не только показанные), свежие сверху. */
    fun matching(query: String, filter: Filter = Filter.ALL): List<Record> {
        val q = query.trim()
        return if (q.isEmpty() && filter == Filter.ALL) items else items.filter {
            val included = when (filter) {
                Filter.ALL -> true
                Filter.AUDIO -> it.audio != null
                Filter.TEXT -> it.audio == null && it.text != null
            }
            included && (q.isEmpty() || it.name.contains(q, true) || text(it).contains(q, true))
        }
    }

    private fun startOfDay(time: Long): Long = Calendar.getInstance().apply {
        timeInMillis = time; set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    /**
     * Сохраняет запись. [pcm] — сырой звук диктовки (будет сжат в AAC).
     * [name] пустой: запись назовётся по дате. Вызывать не из главного потока.
     */
    fun add(name: String = "", date: Long = System.currentTimeMillis(), text: String, pcm: File? = null,
            timing: List<TimedWord> = emptyList()): Record {
        directory.mkdirs()
        val temp = File(context.cacheDir, "${System.nanoTime()}.m4a")
        try {
            if (pcm != null) Recorder.compress(pcm, temp)
            synchronized(this) {
                val free = freeName(clean(name).ifEmpty { title(date) })
                if (text.isNotEmpty()) write(text, file(free, "txt"), date)
                if (pcm != null) {
                    val target = file(free, "m4a")
                    if (!temp.renameTo(target)) { temp.copyTo(target, true) }
                    target.setLastModified(date)
                    // Без времени слов запись остаётся полноценной, только текст не идёт за звуком.
                    if (timing.isNotEmpty()) {
                        val json = JSONArray()
                        for (w in timing) json.put(JSONObject().put("text", w.text).put("start", w.start))
                        timingFile(free).writeText(json.toString())
                    }
                }
                reload()
                return items.firstOrNull { it.name == free } ?: throw java.io.IOException(tr("Ошибка записи звука."))
            }
        } finally {
            temp.delete()
        }
    }

    /** Когда произнесено каждое слово. Пусто у записей без этой возможности. */
    fun timing(record: Record): List<TimedWord> = try {
        val json = JSONArray(timingFile(record.name).readText())
        (0 until json.length()).map { TimedWord(json.getJSONObject(it).getString("text"), json.getJSONObject(it).getDouble("start")) }
    } catch (_: Exception) { emptyList() }

    @Synchronized fun setText(text: String, record: Record): Record {
        // Правка сохраняется на каждую букву, поэтому всю папку заново не читаем.
        val target = file(record.name, "txt")
        write(text, target, record.date)
        texts[record.name] = text
        if (record.text != null) return record
        val updated = record.copy(text = target)
        items = items.map { if (it.name == record.name) updated else it }
        return updated
    }

    /** Возвращает переименованную запись: имя могло занять другая, тогда добавится номер. */
    @Synchronized fun rename(record: Record, newName: String): Record? {
        val cleaned = clean(newName)
        if (cleaned.isEmpty() || cleaned == record.name) return record
        val free = freeName(cleaned)
        for (ext in listOf("m4a", "txt")) file(record.name, ext).let { if (it.exists()) it.renameTo(file(free, ext)) }
        timingFile(record.name).let { if (it.exists()) it.renameTo(timingFile(free)) }
        reload()
        return items.firstOrNull { it.name == free }
    }

    /** Папка записей лежит на общем хранилище, а кэш во внутреннем: там rename не работает, поэтому копируем и стираем. */
    private fun move(from: File, to: File) {
        if (from.renameTo(to)) return
        from.copyTo(to, overwrite = true)
        from.delete()
    }

    /** Файлы уходят во временную папку: удаление можно отменить, пока не пришло новое. */
    @Synchronized fun delete(record: Record) {
        purge()
        trash.mkdirs()
        for (f in listOf(file(record.name, "m4a"), file(record.name, "txt"), timingFile(record.name))) {
            if (f.exists()) move(f, File(trash, f.name))
        }
        deleted = record
        reload()
    }

    @Synchronized fun undoDelete(): Boolean {
        val record = deleted ?: return false
        // За время ожидания под прежним именем уже могла появиться новая запись.
        val free = freeName(record.name)
        val sources = listOf(
            file(record.name, "txt") to file(free, "txt"),
            file(record.name, "m4a") to file(free, "m4a"),
            timingFile(record.name) to timingFile(free)
        ).map { (old, target) -> File(trash, old.name) to target }
        if (record.text != null && !sources[0].first.isFile) return false
        if (record.audio != null && !sources[1].first.isFile) return false
        val created = mutableListOf<File>()
        try {
            for ((source, target) in sources) {
                if (!source.isFile) continue
                if (!target.createNewFile()) throw java.io.IOException()
                created.add(target)
                source.inputStream().use { input -> target.outputStream().use { input.copyTo(it) } }
                target.setLastModified(record.date)
            }
        } catch (_: java.io.IOException) {
            created.forEach { it.delete() }
            return false
        }
        if (created.isEmpty()) return false
        purge()
        reload()
        return true
    }

    /** Окончательно стирает то, что ждало отмены. */
    @Synchronized fun purge() {
        trash.deleteRecursively()
        deleted = null
    }

    private fun file(name: String, ext: String) = File(directory, "$name.$ext")
    /** Точка в начале имени прячет файл. */
    private fun timingFile(name: String) = File(directory, ".$name.words")

    private fun write(text: String, f: File, date: Long) {
        // При нехватке места не обрезаем прежний текст.
        val tmp = File.createTempFile(".text-", ".tmp", directory)
        try {
            tmp.writeText(text)
            tmp.setLastModified(date)
            java.nio.file.Files.move(tmp.toPath(), f.toPath(), java.nio.file.StandardCopyOption.ATOMIC_MOVE,
                java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        } finally {
            tmp.delete()
        }
    }

    private fun freeName(wanted: String): String {
        val base = clean(wanted)
        fun isFree(n: String) = !timingFile(n).exists() && listOf("m4a", "txt").none { file(n, it).exists() }
        if (isFree(base)) return base
        return generateSequence(2) { it + 1 }.map { "$base $it" }.first { isFree(it) }
    }

    private fun clean(name: String): String =
        name.replace(Regex("""[/:\\\n]"""), "-").trim { it.isWhitespace() || it == '.' }.take(80)

    private fun title(date: Long): String = SimpleDateFormat("yyyy-MM-dd HH.mm", Locale.US).format(Date(date))
}
