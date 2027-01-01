package kz.rlufe.hatshy

import android.app.DownloadManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Handler
import android.os.Looper
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Какую модель качать и слушать. Те же файлы и хэши, что в App/ModelStore.swift. */
enum class ModelKind(val id: String, val directory: String, val size: Long) {
    // В этом порядке они стоят в настройках.
    LIGHT("light", "Model-light", 76_000_000L), FOUR("4bit", "Model", 463_000_000L), EIGHT("8bit", "Model-8bit", 793_000_000L);

    val title: String get() = when (this) { LIGHT -> tr("«Лёгкая»"); FOUR -> tr("4 бита"); EIGHT -> tr("8 бит") }
    val summary: String get() = when (this) {
        LIGHT -> tr("Самая быстрая. Ошибается чаще, в казахских суммах теряет нули.")
        FOUR -> tr("Точная, понимает смешанную речь.")
        EIGHT -> tr("Точность как у 4 бит, памяти нужно вдвое больше.")
    }

    val files: List<ModelFile>
        get() = if (this == LIGHT) listOf(
            ModelFile(this, "kk-ky.tzf", 42_249_763L, "8cebf29c2f128fbbeed46a93681f47303dc80d0418a723671ba56fe2c2da1f06", 37_766_871L),
            ModelFile(this, "en-ru-uk.tzf", 38_257_705L, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", 33_400_935L),
            ModelFile(this, "tinylid.bin", 4_443_098L, "3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79", 3_878_012L),
            ModelFile(this, "silero_vad.onnx", 2_204_103L, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", 1_936_861L))
        else listOf(
            if (this == FOUR) ModelFile(this, "encoder.int8.onnx", 447_808_990L, "5a8b89cf463ebafe9738ae9dbc238f80418ee36b9e47264e67ba8fb0ce634732")
            else ModelFile(this, "encoder.int8.onnx", 778_007_002L, "585ae4b58d7b6b3a9da7c6752f67202b34cbf404135cfa07df824de23b392b48"),
            ModelFile(this, "decoder.onnx", 8_442_691L, "b8485b15e2fa8b77b7d025549ca2a800bc7feacf4fb6dcc364ada2aa34e95a83"),
            ModelFile(this, "joiner.onnx", 6_895_177L, "1f395c76684655825f62a5f0e08d1edb1c6066333b0f64b730958f3b682506fc"),
            ModelFile(this, "tokens.txt", 40_401L, "0d6873073f5ba056dcd2ecd57654f27ff84c2474c7b399b6d39a9dfecdf533f1"))

    val totalSize: Long get() = files.sumOf { it.downloadSize }
    fun dir(context: Context) = File(context.filesDir, directory)
    fun isInstalled(context: Context) = files.all { it.isInstalled(context) }

    companion object {
        /** 8 бит занимают до 1,9 ГБ памяти: на телефоне с 8 ГБ и меньше система закроет приложение. */
        fun isSupported(kind: ModelKind, context: Context): Boolean {
            if (kind != EIGHT) return true
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
            val info = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
            return info.totalMem > 7_000_000_000L
        }

        /** На слабом телефоне (меньше 5 ГБ памяти) советуем лёгкую. */
        val default: ModelKind get() = if (isWeakPhone) LIGHT else FOUR
        var isWeakPhone = false

        var selected: ModelKind
            get() = Prefs.string(Prefs.MODEL)?.let { id -> values().firstOrNull { it.id == id } } ?: default
            set(value) = Prefs.set(Prefs.MODEL, value.id)
    }
}

class ModelFile(val kind: ModelKind, val name: String, val size: Long, val sha256: String, val packedSize: Long? = null) {
    companion object {
        const val REVISION = "6cfedca231c21dc475c9aaa9c9fc7f7a4225dbfa"
        const val LIGHT_REVISION = "8861b1d97b20b176688589a829a02cd4acd23f2d"
    }

    /** Лёгкая модель лежит на сервере в gzip: скачивается меньше, после проверки распаковывается. */
    val downloadSize: Long get() = packedSize ?: size
    val url: String get() = if (packedSize != null) "https://huggingface.co/iamrlufe/tinyasr-kk-ru-en/resolve/$LIGHT_REVISION/$name.gz"
        else "https://huggingface.co/iamrlufe/GigaAM-Multilingual-v2-sherpa-onnx/resolve/$REVISION/${kind.id}/$name"
    fun local(context: Context) = File(kind.dir(context), name)
    fun isInstalled(context: Context) = local(context).let { it.exists() && it.length() == size }

    fun sha256Of(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { s -> val b = ByteArray(1 shl 20); while (true) { val n = s.read(b); if (n < 0) break; md.update(b, 0, n) } }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}

/**
 * Качает модель через системный DownloadManager: он докачивает после обрыва и работает, когда приложение закрыто.
 * Качаем только после нажатия «Скачать». Готовый файл проверяется по SHA-256 и только потом кладётся на место.
 */
class ModelStore(context: Context) {
    private val app = context.applicationContext
    private val manager = app.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val listeners = ArrayList<() -> Unit>()
    private val ids = HashMap<String, Long>()

    var downloading: ModelKind? = null
        private set
    var progress = 0.0
        private set
    var error: String? = null
        private set
    @Volatile private var checking = false
    private var allowCellular = false

    /** Загрузка идёт, но телефон на мобильной сети, а мобильную сеть не разрешили. */
    val isWaitingForWifi: Boolean get() = downloading != null && !allowCellular && isOnMetered()

    val selected: ModelKind get() = ModelKind.selected
    val isReady: Boolean get() = selected.isInstalled(app)

    fun listen(l: () -> Unit) { listeners.add(l) }
    fun unlisten(l: () -> Unit) { listeners.remove(l) }
    private fun changed() = main.post { listeners.toList().forEach { it() } }

    fun select(kind: ModelKind) { if (kind.isInstalled(app)) { ModelKind.selected = kind; changed() } }

    fun download(kind: ModelKind, allowCellular: Boolean) {
        if (downloading != null) return
        error = null
        this.allowCellular = allowCellular
        val free = app.filesDir.usableSpace
        val need = kind.files.filter { !it.isInstalled(app) }.sumOf { it.size + it.downloadSize } + 100_000_000L
        if (free < need) { error = tr("Не хватает места: нужно ещё %s.", fileSize(need - free)); changed(); return }
        downloading = kind
        if (ModelKind.values().none { it.isInstalled(app) }) ModelKind.selected = kind
        kind.files.filter { !it.isInstalled(app) }.forEach { file ->
            val request = DownloadManager.Request(Uri.parse(file.url))
                .setTitle("Хатшы: ${file.name}")
                .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
                .setAllowedOverMetered(allowCellular)
                .setDestinationInExternalFilesDir(app, null, "download/${kind.id}/${file.name}")
            ids[file.name] = manager.enqueue(request)
        }
        changed()
        poll()
    }

    /** Останавливает загрузку; скачанные целиком файлы остаются. */
    fun cancel() {
        ids.values.forEach { manager.remove(it) }
        ids.clear()
        downloading = null
        progress = 0.0
        changed()
    }

    fun delete(kind: ModelKind) {
        kind.dir(app).deleteRecursively()
        if (selected == kind) ModelKind.values().firstOrNull { it.isInstalled(app) }?.let { ModelKind.selected = it }
        changed()
    }

    /** Вызывать при открытии приложения: подхватывает загрузку, начатую раньше. */
    fun resume() {
        if (downloading != null) return
        val cursor = manager.query(DownloadManager.Query().setFilterByStatus(
            DownloadManager.STATUS_RUNNING or DownloadManager.STATUS_PENDING or DownloadManager.STATUS_PAUSED)) ?: return
        cursor.use {
            val title = it.getColumnIndex(DownloadManager.COLUMN_TITLE)
            val id = it.getColumnIndex(DownloadManager.COLUMN_ID)
            while (it.moveToNext()) {
                val t = it.getString(title) ?: continue
                if (!t.startsWith("Хатшы: ")) continue
                val name = t.removePrefix("Хатшы: ")
                ModelKind.values().firstOrNull { kind -> kind.files.any { f -> f.name == name && !f.isInstalled(app) } }?.let { kind ->
                    downloading = kind
                    ids[name] = it.getLong(id)
                }
            }
        }
        if (downloading != null) poll()
    }

    private fun poll() {
        val kind = downloading ?: return
        var done = 0L
        var failed: String? = null
        var waiting = true
        for (file in kind.files) {
            if (file.isInstalled(app)) { done += file.downloadSize; continue }
            val id = ids[file.name] ?: continue
            val cursor = manager.query(DownloadManager.Query().setFilterById(id)) ?: continue
            cursor.use {
                if (!it.moveToFirst()) return@use
                val status = it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
                val bytes = it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR))
                when (status) {
                    DownloadManager.STATUS_SUCCESSFUL -> { done += file.downloadSize; install(file) }
                    DownloadManager.STATUS_FAILED -> {
                        val reason = it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))
                        failed = if (reason in 400..599) tr("Сервер ответил ошибкой %d. Попробуй позже.", reason)
                        else tr("Нет интернета или сервер не отвечает. Загрузка продолжится с того же места.")
                    }
                    else -> { done += bytes; waiting = false }
                }
            }
        }
        progress = done.toDouble() / kind.totalSize
        if (failed != null) { error = failed; ids.values.forEach { manager.remove(it) }; ids.clear(); downloading = null; changed(); return }
        if (kind.isInstalled(app)) {
            ModelKind.selected = kind
            downloading = null
            ids.clear()
            changed()
            return
        }
        changed()
        main.postDelayed({ poll() }, if (waiting) 1000 else 500)
    }

    /** Проверка суммы идёт не на главном потоке: encoder весит сотни мегабайт. */
    private fun install(file: ModelFile) {
        if (file.isInstalled(app) || checking) return
        checking = true
        worker.execute {
            try {
                val from = File(app.getExternalFilesDir(null), "download/${file.kind.id}/${file.name}")
                // Сумма у лёгких файлов считается по скачанному архиву, как на iOS.
                if (!from.exists() || file.sha256Of(from) != file.sha256) {
                    from.delete()
                    error = tr("Файл %s скачался с ошибкой. Попробуй ещё раз.", file.name)
                    downloading = null
                    ids.clear()
                } else {
                    file.kind.dir(app).mkdirs()
                    val target = file.local(app)
                    target.delete()
                    if (file.packedSize != null) {
                        val part = File(target.parentFile, file.name + ".part")
                        java.util.zip.GZIPInputStream(from.inputStream().buffered(1 shl 16)).use { i -> part.outputStream().use { o -> i.copyTo(o, 1 shl 16) } }
                        part.renameTo(target)
                        from.delete()
                    } else if (!from.renameTo(target)) { from.copyTo(target, overwrite = true); from.delete() }
                }
            } finally {
                checking = false
                changed()
            }
        }
    }

    fun isOnMetered(): Boolean {
        val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }
}
