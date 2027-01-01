package kz.rlufe.hatshy

import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/** Главный экран: микрофон, текст на ходу и список того, что ещё нужно сделать (модель, микрофон, клавиатура). */
class RecordScreen(private val activity: MainActivity) : Screen {
    private val app = activity.app
    private val ui = activity.ui
    private val model = app.model
    private val updates = ArrayList<() -> Unit>()
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() { updateTimer(); handler.postDelayed(this, 80) }
    }
    private lateinit var waveform: Waveform
    private lateinit var timer: TextView
    private lateinit var status: TextView

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(20, 16)
        column.addView(ui.label(appName(), 28f, ui.text, true))
        column.addView(ui.label(tr("Говори: на казахском, русском или английском."), 15f, ui.secondary))

        // Что осталось сделать.
        val todo = ui.column(0, 8)
        column.addView(todo)
        val modelRow = ui.label("", 15f).also { it.setOnClickListener { activity.openSettings() } }
        val modelButton = ui.button(tr("Скачать модель"), primary = true) {
            ModelKind.selected.let { kind -> activity.startDownload(kind) }
        }
        val progress = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply { max = 1000 }
        val micButton = ui.button(tr("Разрешить микрофон")) { activity.requestMicrophone() }
        val keyboardButton = ui.button(tr("Включить клавиатуру «Хатшы»")) { activity.openKeyboardSettings() }
        val card = ui.card(modelRow, progress, modelButton, micButton, keyboardButton)
        todo.addView(card)
        updates += {
            val ready = ModelKind.selected.isInstalled(activity)
            val downloading = app.models.downloading != null
            modelRow.text = when {
                ready -> "✓ " + tr("Модель готова")
                downloading -> (if (app.models.isWaitingForWifi) tr("Жду Wi-Fi") else tr("Загрузка модели…")) + " " + (app.models.progress * 100).toInt() + "%"
                else -> tr("Модель не скачана") + ": " + fileSize(ModelKind.selected.totalSize)
            }
            progress.visibility = if (downloading) View.VISIBLE else View.GONE
            progress.progress = (app.models.progress * 1000).toInt()
            modelButton.visibility = if (ready || downloading) View.GONE else View.VISIBLE
            micButton.visibility = if (Dictation.hasPermission(activity)) View.GONE else View.VISIBLE
            keyboardButton.visibility = if (activity.isKeyboardEnabled()) View.GONE else View.VISIBLE
            card.visibility = if (ready && micButton.visibility == View.GONE && keyboardButton.visibility == View.GONE) View.GONE else View.VISIBLE
        }

        // Запись.
        timer = ui.label("", 22f, ui.voice, true).apply { gravity = Gravity.CENTER }
        waveform = Waveform(activity, ui.flame)
        val live = ui.label("", 18f).apply { setTextIsSelectable(true) }
        val skeleton = SkeletonView(activity, ui)
        var liveShown = false
        status = ui.label("", 15f, ui.secondary).apply { gravity = Gravity.CENTER }
        val mic = TextView(activity).apply {
            gravity = Gravity.CENTER
            foreground = Glyph(Glyph.Kind.MIC, ui.onFlame, 0.3f)
            background = ui.rounded(ui.flame, 60)
            setOnClickListener { activity.toggleRecording() }
        }
        val micBox = LinearLayout(activity).apply { gravity = Gravity.CENTER; addView(mic, LinearLayout.LayoutParams(ui.dp(120), ui.dp(120))) }
        val file = ui.button(tr("Расшифровать файл…")) { activity.pickAudio() }
        val saved = ui.button(tr("Расшифровать сохранённую запись")) { model.transcribeSaved() }
        val spinner = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply { max = 1000 }
        column.addView(micBox)
        column.addView(timer, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        column.addView(waveform, ViewGroup.LayoutParams.MATCH_PARENT, ui.dp(56))
        column.addView(status, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        column.addView(spinner)
        column.addView(skeleton, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        column.addView(live)
        column.addView(file)
        column.addView(saved)
        updates += {
            val s = model.state
            (mic.foreground as? Glyph)?.let { g -> if (g.kind != (if (s is AppModel.State.Recording) Glyph.Kind.STOP else Glyph.Kind.MIC)) mic.foreground = Glyph(if (s is AppModel.State.Recording) Glyph.Kind.STOP else Glyph.Kind.MIC, ui.onFlame, 0.3f) }
            mic.isEnabled = s !is AppModel.State.Transcribing
            mic.alpha = if (mic.isEnabled) 1f else 0.4f
            mic.contentDescription = if (s is AppModel.State.Recording) tr("Остановить запись") else tr("Начать запись")
            status.text = when (s) {
                is AppModel.State.Transcribing -> if (s.finishing && s.progress <= 0) tr("Дописываю последние слова…") else tr("Расшифровываю…")
                else -> ""
            }
            spinner.visibility = if (s is AppModel.State.Transcribing && s.progress > 0) View.VISIBLE else View.GONE
            spinner.progress = ((s as? AppModel.State.Transcribing)?.progress?.times(1000))?.toInt() ?: 0
            live.text = model.live
            // Пока идёт расшифровка и слов ещё нет, на их месте серые строки; текст потом проявляется.
            skeleton.visibility = if (s is AppModel.State.Transcribing && model.live.isEmpty()) View.VISIBLE else View.GONE
            val hasText = model.live.isNotEmpty()
            if (hasText && !liveShown) { live.alpha = 0f; live.animate().alpha(1f).setDuration(250).start() }
            liveShown = hasText
            file.visibility = if (s == AppModel.State.Idle) View.VISIBLE else View.GONE
            saved.visibility = if (s == AppModel.State.Idle && model.hasSavedRecording) View.VISIBLE else View.GONE
            if (s is AppModel.State.Recording) { handler.removeCallbacks(tick); handler.post(tick) } else { handler.removeCallbacks(tick); timer.text = ""; waveform.clear() }
        }
        val error = ui.label("", 15f, ui.danger)
        column.addView(error)
        updates += {
            val message = model.error ?: app.models.error
            error.text = message.orEmpty()
            error.visibility = if (message.isNullOrBlank()) View.GONE else View.VISIBLE
        }
        val stats = ui.label("", 12f, ui.secondary)
        column.addView(stats)
        updates += { stats.text = model.stats ?: "" }
        refresh()
        return ui.scroll(column)
    }

    private fun updateTimer() {
        val s = model.state as? AppModel.State.Recording ?: return
        val seconds = (System.currentTimeMillis() - s.since) / 1000
        timer.text = String.format("%d:%02d", seconds / 60, seconds % 60)
        waveform.push(model.level)
        // Пока модель не в памяти, слов нет: говорим об этом, иначе кажется, что ничего не работает.
        if (model.live.isEmpty()) status.text = if (Engine.get(activity).isLoaded) tr("Слушаю…") else tr("Загружаю модель…")
    }

    override fun refresh() { updates.forEach { it() } }
    override fun onDestroy() { handler.removeCallbacks(tick) }
}
