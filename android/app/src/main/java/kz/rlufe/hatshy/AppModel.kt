package kz.rlufe.hatshy

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import kz.rlufe.hatshy.core.Phrase
import kz.rlufe.hatshy.core.TimedWord
import java.io.File

/** Состояние приложения: запись, расшифровка файла, результат. Порт App/AppModel.swift без ожидания микрофона. */
class AppModel(private val app: HatshyApp) {
    sealed class State {
        object Idle : State()
        data class Recording(val since: Long) : State()
        /** [finishing]: запись с микрофона остановлена и дописываются последние слова; у файла этого этапа нет. */
        data class Transcribing(val progress: Double, val finishing: Boolean = false) : State()
    }

    var state: State = State.Idle
        private set
    var live = ""
        private set
    var error: String? = null
    var stats: String? = null
        private set
    /** Только что готовая запись: экран открывает её сразу. */
    var opened: Record? = null
    var hasSavedRecording = false
        private set

    private val main = Handler(Looper.getMainLooper())
    private val listeners = ArrayList<() -> Unit>()
    private var dictation: Dictation? = null
    val level: Float get() = dictation?.level ?: 0f

    init { refreshSaved() }

    fun listen(l: () -> Unit) { listeners.add(l) }
    fun unlisten(l: () -> Unit) { listeners.remove(l) }
    private fun changed() = main.post { listeners.toList().forEach { it() } }

    private fun refreshSaved() { hasSavedRecording = Recorder.pcmFiles(app).isNotEmpty() }

    fun toggleRecording() {
        if (state is State.Recording) stopRecording() else startRecording()
    }

    private fun startRecording() {
        if (state != State.Idle) return
        error = null
        live = ""
        val d = Dictation(app,
            onLive = { _, full -> if (full.isNotEmpty()) { live = full; changed() } },
            onFinished = { phrase, pcm -> save(phrase, checkNotNull(pcm)) },
            onError = { text -> error = text; state = State.Idle; RecordingService.stop(app); refreshSaved(); changed() })
        if (!d.start()) { changed(); return }
        dictation = d
        RecordingService.start(app, microphone = true)
        state = State.Recording(System.currentTimeMillis())
        changed()
    }

    private fun stopRecording() {
        if (state !is State.Recording) return
        state = State.Transcribing(0.0, finishing = true)
        dictation?.stop()
        changed()
    }

    private fun save(phrase: Phrase, pcm: File) {
        Thread {
            var message: String? = null
            try {
                val date = pcm.nameWithoutExtension.toLongOrNull() ?: System.currentTimeMillis()
                val record = app.records.add(date = date, text = phrase.text, pcm = pcm, timing = phrase.words)
                pcm.delete()
                main.post { opened = record }
                if (phrase.text.isEmpty()) message = tr("Речь не найдена. Звук сохранён в «Записях».")
            } catch (e: Exception) {
                message = tr("Не удалось сохранить запись: %s Звук не потерян: нажми «Расшифровать сохранённую запись».", e.message ?: "")
            }
            main.post {
                live = phrase.text
                error = message
                state = State.Idle
                dictation = null
                RecordingService.stop(app)
                refreshSaved()
                changed()
            }
        }.start()
    }

    /** Файл из «Файлов»: расшифровывается кусок за куском. */
    fun transcribe(uri: Uri) {
        if (state != State.Idle) { error = tr("Дождись конца текущей работы и открой файл ещё раз."); changed(); return }
        if (!ModelKind.selected.isInstalled(app)) { error = tr("Сначала скачай модель, потом открой файл ещё раз."); changed(); return }
        run(null, uri) { AudioDecoder.open(app, uri) }
    }

    /** Имя файла с расширением: у выбора из «Загрузок» путь выглядит как «msf:123», поэтому спрашиваем имя у провайдера. */
    fun fileName(uri: Uri): String {
        val fromProvider = try {
            app.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        } catch (e: Exception) { null }
        val raw = fromProvider ?: uri.lastPathSegment?.substringAfterLast('/') ?: ""
        return raw
    }

    /** Звук, оставшийся от прерванной записи (приложение закрыли посреди неё). */
    fun transcribeSaved() {
        val pcm = Recorder.pcmFiles(app).firstOrNull() ?: return
        if (state != State.Idle) return
        run(pcm) { Recorder.openPcm(pcm) }
    }

    private fun run(pcm: File?, uri: Uri? = null, open: () -> AudioDecoder.Source) {
        error = null
        live = ""
        state = State.Transcribing(0.0)
        RecordingService.start(app, microphone = false)
        changed()
        Thread {
            var message: String? = null
            val started = System.nanoTime()
            try {
                val source = open()
                val words = ArrayList<TimedWord>()
                val text = StringBuilder()
                val result = Engine.get(app).transcribeFile(source, onChunk = { phrase, progress ->
                    words += phrase.words
                    if (phrase.text.isNotEmpty()) { if (text.isNotEmpty()) text.append(' '); text.append(phrase.text) }
                    main.post { live = text.toString(); state = State.Transcribing(progress); changed() }
                })
                val fresh = result.phrase.text
                if (pcm != null) {
                    val date = pcm.nameWithoutExtension.toLongOrNull() ?: System.currentTimeMillis()
                    val record = app.records.add(date = date, text = fresh, pcm = pcm, timing = result.phrase.words)
                    pcm.delete()
                    main.post { opened = record }
                } else if (fresh.isNotEmpty()) {
                    val title = uri?.let { fileName(it).substringBeforeLast('.') }.orEmpty()
                    val record = app.records.add(name = title, text = fresh)
                    main.post { opened = record }
                }
                if (fresh.isEmpty()) message = if (pcm != null) tr("Речь не найдена. Звук сохранён в «Записях».") else tr("Речь не найдена.")
                val decoding = (System.nanoTime() - started) / 1e9
                stats = String.format(java.util.Locale.US, "%.0f с / %.1f с (×%.1f)", result.seconds, decoding, result.seconds / maxOf(decoding, 0.01))
            } catch (e: Throwable) {
                message = tr("Не удалось расшифровать: %s", (e as? TranscribeException)?.message ?: e.message ?: "")
            }
            main.post {
                error = message
                state = State.Idle
                RecordingService.stop(app)
                refreshSaved()
                changed()
            }
        }.start()
    }
}
