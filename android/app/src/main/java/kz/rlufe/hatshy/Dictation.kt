package kz.rlufe.hatshy

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import kz.rlufe.hatshy.core.Phrase
import java.io.File

/**
 * Одна диктовка: микрофон, запись на диск и расшифровка на ходу. Общая для приложения и клавиатуры.
 * Все обратные вызовы приходят в главном потоке.
 */
class Dictation(
    private val context: Context,
    private val onLive: (stable: String, full: String) -> Unit,
    private val onFinished: (phrase: Phrase, pcm: File?) -> Unit,
    private val onError: (String) -> Unit,
    private val saveAudio: Boolean = true,
) {
    private val main = Handler(Looper.getMainLooper())
    private var recorder: Recorder? = null
    private var live: Engine.Live? = null
    private var file: File? = null
    var startedAt = 0L
        private set
    var isRecording = false
        private set
    val level: Float get() = recorder?.level ?: 0f

    companion object {
        fun hasPermission(context: Context) =
            context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }

    /** Возвращает false и сообщает об ошибке, если начать нельзя. */
    fun start(): Boolean {
        if (isRecording) return false
        if (!hasPermission(context)) { onError(tr("Нужно разрешение на микрофон. Открой «Хатшы» и разреши его.")); return false }
        if (!ModelKind.selected.isInstalled(context)) { onError(tr("Сначала скачай модель в «Хатшы».")); return false }
        val engine = Engine.get(context)
        val session = engine.Live(onTrouble = { main.post { if (isRecording) stop() } }) { stable, full -> main.post { onLive(stable, full) } }
        val pcm = if (saveAudio) File(Recorder.recordingsDir(context), "${System.currentTimeMillis()}.pcm") else null
        val r = Recorder(pcm, onFailure = { main.post { if (isRecording) stop() } }) { session.feed(it) }
        try {
            r.start()
        } catch (e: TranscribeException) {
            onError(e.message ?: tr("Не удалось распознать речь."))
            return false
        }
        session.start()
        recorder = r
        live = session
        file = pcm
        startedAt = System.currentTimeMillis()
        isRecording = true
        return true
    }

    /** Заканчивает запись; результат придёт в [onFinished], а при сбое распознавания звук остаётся на диске. */
    fun stop() {
        val r = recorder ?: return
        val session = live ?: return
        val pcm = file
        isRecording = false
        recorder = null
        live = null
        Thread {
            r.stop()
            try {
                val phrase = session.finish()
                if (r.failed) throw TranscribeException(tr("Ошибка записи звука."))
                main.post { onFinished(phrase, pcm) }
            } catch (e: Throwable) {
                val message = (e as? TranscribeException)?.message ?: tr("Не удалось распознать речь.")
                val recoverable = pcm != null && pcm.length() > 0L
                if (!recoverable) pcm?.delete()
                main.post { onError(if (recoverable) tr("%s Повтори расшифровку сохранённой записи.", message) else message) }
            }
        }.start()
    }
}
