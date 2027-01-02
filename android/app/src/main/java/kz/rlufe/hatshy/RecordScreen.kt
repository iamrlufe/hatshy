package kz.rlufe.hatshy

import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import java.text.DateFormat
import java.util.Date

/** На главной можно сразу начать запись, открыть файл или вернуться к недавнему разговору. */
class RecordScreen(private val activity: MainActivity) : Screen {
    private val app = activity.app
    private val ui = activity.ui
    private val model = app.model
    private val handler = Handler(Looper.getMainLooper())
    private val updates = ArrayList<() -> Unit>()
    private val recent = ui.column(0, 8)
    private val error = ui.label("", 15f, ui.danger)
    private val stats = ui.label("", 12f, ui.secondary)
    private val waveform = Waveform(activity, ui.flame)
    private val timer = ui.label("", 52f, Color.WHITE, true).apply {
        gravity = Gravity.CENTER
        setSingleLine()
        setHorizontallyScrolling(false)
        setAutoSizeTextTypeUniformWithConfiguration(20, 56, 2, android.util.TypedValue.COMPLEX_UNIT_SP)
    }
    private val status = ui.label("", 16f, 0xFFBDCEE5.toInt()).apply { gravity = Gravity.CENTER }
    private val live = ui.label("", 21f, Color.WHITE).apply {
        setTextIsSelectable(true)
        setLineSpacing(0f, 1.22f)
    }
    private val skeleton = SkeletonView(activity, ui)
    private val spinner = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply { max = 1000 }
    private val stop = ui.button(tr("Готово")) {
        if (model.state is AppModel.State.Recording) activity.toggleRecording()
    }.apply {
        contentDescription = tr("Остановить запись")
        background = ui.actionSurface(ui.flame, 22)
        setTextColor(ui.onFlame)
        val symbol = Glyph(Glyph.Kind.STOP, ui.onFlame).apply { setBounds(0, 0, ui.dp(26), ui.dp(26)) }
        setCompoundDrawablesRelative(symbol, null, null, null)
        compoundDrawablePadding = ui.dp(10)
        minWidth = ui.dp(166)
        minHeight = ui.dp(58)
    }
    private val tick = object : Runnable {
        override fun run() {
            val recording = model.state as? AppModel.State.Recording ?: return
            val seconds = ((System.currentTimeMillis() - recording.since) / 1000).coerceAtLeast(0)
            val time = String.format(Prefs.language.locale, "%02d:%02d", seconds / 60, seconds % 60)
            if (timer.text != time) timer.text = time
            waveform.push(model.level)
            if (model.live.isEmpty()) status.text = if (Engine.get(activity).isLoaded) tr("Слушаю…") else tr("Загружаю модель…")
            handler.postDelayed(this, 80)
        }
    }

    private val home = buildHome()
    private val session = buildSession()
    override val view = FrameLayout(activity).apply {
        addView(home, MATCH_PARENT, MATCH_PARENT)
        addView(session, MATCH_PARENT, MATCH_PARENT)
    }

    init { refresh() }

    private fun buildHome(): View {
        val page = ui.column(0, 15)
        page.setPadding(0, ui.dp(14), 0, ui.dp(20))
        val inset = ui.dp(20)
        val header = ui.row(10).apply {
            setPadding(inset, 0, inset, 0)
            addView(PullIndicator(activity, ui).apply { progress = 1f }, ui.dp(40), ui.dp(52))
            addView(ui.label(appName(), 25f, ui.text, true), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(ImageView(activity).apply {
                background = ui.actionSurface(ui.surface)
                foreground = Glyph(Glyph.Kind.KEYBOARD, ui.text, 0.24f)
                contentDescription = tr("Клавиатура")
                setOnClickListener { activity.openKeyboard() }
            }, ui.dp(48), ui.dp(48))
        }
        page.addView(header)
        val action = ImageView(activity).apply {
            background = ui.actionSurface(ui.flame, 36)
            foreground = Glyph(Glyph.Kind.MIC, ui.onFlame, 0.28f)
            elevation = ui.dp(5).toFloat()
            contentDescription = tr("Начать запись")
            setOnClickListener { if (model.state == AppModel.State.Idle) activity.toggleRecording() }
        }
        page.addView(FrameLayout(activity).apply {
            addView(VoiceRibbon(ui), MATCH_PARENT, MATCH_PARENT)
            addView(action, FrameLayout.LayoutParams(ui.dp(112), ui.dp(112), Gravity.CENTER))
        }, MATCH_PARENT, ui.dp(148))
        val body = ui.column(0, 14).apply { setPadding(inset, 0, inset, 0) }
        page.addView(body)
        body.addView(ui.label(tr("Начать запись"), 25f, ui.text, true).apply {
            gravity = Gravity.CENTER
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            setOnClickListener { action.performClick() }
        })
        val offline = ui.label(tr("Без интернета"), 14f, ui.secondary).apply { gravity = Gravity.CENTER }
        body.addView(offline)
        val file = ui.button(tr("Расшифровать файл")) { activity.pickAudio() }.apply {
            background = ui.actionSurface(ui.tint)
            val symbol = Glyph(Glyph.Kind.FOLDER, ui.accent, 0.08f).apply { setBounds(0, 0, ui.dp(24), ui.dp(24)) }
            setCompoundDrawablesRelative(symbol, null, null, null)
            compoundDrawablePadding = ui.dp(10)
        }
        body.addView(file, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
        val saved = ui.button(tr("Расшифровать сохранённую запись")) { model.transcribeSaved() }
        body.addView(saved)
        body.addView(error)
        val modelRow = ui.label("", 15f).apply { setOnClickListener { activity.openSettings() } }
        val download = ui.button(tr("Скачать модель"), primary = true) { activity.startDownload(ModelKind.selected) }
        val progress = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply { max = 1000 }
        val permit = ui.button(tr("Разрешить микрофон")) { activity.requestMicrophone() }
        val keyboard = ui.button(tr("Включить клавиатуру «Хатшы»")) { activity.openKeyboardSettings() }
        val card = ui.card(modelRow, progress, download, permit, keyboard)
        body.addView(card)
        updates += {
            val ready = app.models.isReady
            val downloading = app.models.downloading != null
            action.isEnabled = ready
            action.alpha = if (ready) 1f else 0.45f
            offline.visibility = if (ready) View.VISIBLE else View.GONE
            file.visibility = offline.visibility
            saved.visibility = if (ready && model.hasSavedRecording) View.VISIBLE else View.GONE
            modelRow.text = when {
                ready -> tr("Модель готова")
                downloading -> (if (app.models.isWaitingForWifi) tr("Жду Wi-Fi") else tr("Загрузка модели…")) + " " + (app.models.progress * 100).toInt() + "%"
                else -> tr("Модель не скачана") + " · " + fileSize(ModelKind.selected.totalSize)
            }
            progress.visibility = if (downloading) View.VISIBLE else View.GONE
            progress.progress = (app.models.progress * 1000).toInt()
            download.visibility = if (ready || downloading) View.GONE else View.VISIBLE
            permit.visibility = if (Dictation.hasPermission(activity)) View.GONE else View.VISIBLE
            keyboard.visibility = if (activity.isKeyboardEnabled()) View.GONE else View.VISIBLE
            card.visibility = if (ready && permit.visibility == View.GONE && keyboard.visibility == View.GONE) View.GONE else View.VISIBLE
        }

        body.addView(ui.row().apply {
            addView(ui.label(tr("Недавние"), 22f, ui.text, true), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(ui.button(tr("Все")) { activity.openArchive() }.apply {
                contentDescription = tr("Все записи")
                background = ui.actionSurface(Color.TRANSPARENT)
            }, WRAP_CONTENT, WRAP_CONTENT)
        })
        body.addView(recent)
        body.addView(stats)
        return ui.scroll(page)
    }

    private fun showRecent() {
        recent.removeAllViews()
        val records = app.records
        records.deleted?.let {
            recent.addView(ui.button(tr("Запись удалена. Вернуть")) {
                if (!records.undoDelete()) Ui.toast(activity, tr("Не удалось вернуть запись."))
            })
        }
        if (records.items.isEmpty()) {
            recent.addView(ui.card(ui.label(tr("Нажми на микрофон и говори. Здесь сохранятся звук и текст."), 15f, ui.secondary)))
        }
        val dates = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, Prefs.language.locale)
        for (record in records.items.take(3)) {
            val item = ui.row(12).apply {
                setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                background = ui.actionSurface(ui.surface, 22)
                minimumHeight = ui.dp(74)
                setOnClickListener { activity.openRecord(record) }
            }
            item.addView(ImageView(activity).apply {
                foreground = Glyph(if (record.audio != null) Glyph.Kind.WAVE else Glyph.Kind.LIST, ui.accent, 0.24f)
                background = ui.rounded(ui.tint, 15)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, ui.dp(44), ui.dp(44))
            item.addView(ui.column(0, 4).apply {
                addView(ui.label(records.title(record), 16f, ui.text, true).apply {
                    maxLines = 2
                    ellipsize = android.text.TextUtils.TruncateAt.END
                })
                addView(ui.label(dates.format(Date(record.date)), 13f, ui.secondary))
            }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            ui.swipeToDelete(item) { records.delete(record); showRecent() }
            recent.addView(item)
        }
    }

    /** Кнопка остановки всегда снаружи прокрутки, в том числе при крупном шрифте. */
    private fun buildSession(): View {
        val column = ui.column(22, 18)
        val recording = ui.label(tr("Идёт запись"), 16f, Color.WHITE, true).apply { gravity = Gravity.CENTER }
        column.addView(recording)
        column.addView(timer)
        column.addView(waveform, MATCH_PARENT, ui.dp(100))
        column.addView(status)
        column.addView(spinner)
        column.addView(ui.label(tr("Расшифровка"), 16f, 0xFFA5C8FF.toInt(), true))
        column.addView(skeleton)
        column.addView(live)
        val pane = ui.scroll(column).apply { setBackgroundColor(Color.TRANSPARENT) }
        updates += {
            val state = model.state
            val active = state is AppModel.State.Recording
            val transcribing = state as? AppModel.State.Transcribing
            val visible = if (active) View.VISIBLE else View.GONE
            recording.visibility = visible
            waveform.visibility = visible
            timer.visibility = visible
            stop.visibility = visible
            spinner.visibility = if (transcribing != null && transcribing.progress > 0) View.VISIBLE else View.GONE
            spinner.progress = ((transcribing?.progress ?: 0.0) * 1000).toInt()
            skeleton.visibility = if (transcribing != null && model.live.isEmpty()) View.VISIBLE else View.GONE
            status.visibility = if (transcribing != null || model.live.isEmpty()) View.VISIBLE else View.GONE
            if (transcribing != null) {
                status.text = if (transcribing.finishing && transcribing.progress <= 0) tr("Дописываю последние слова…")
                              else tr("Расшифровываю…")
            }
            if (live.text.toString() != model.live) {
                val follow = !pane.canScrollVertically(1) && !live.hasSelection()
                live.text = model.live
                if (follow && model.live.isNotEmpty()) pane.post { pane.scrollTo(0, column.height) }
            }
        }
        return ui.column(0, 0).apply {
            setBackgroundColor(0xFF0B1628.toInt())
            addView(pane, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
            addView(stop, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                setMargins(0, ui.dp(10), 0, ui.dp(16))
            })
        }
    }

    override fun refresh() {
        val idle = model.state == AppModel.State.Idle
        home.visibility = if (idle) View.VISIBLE else View.GONE
        session.visibility = if (idle) View.GONE else View.VISIBLE
        handler.removeCallbacks(tick)
        if (model.state is AppModel.State.Recording) handler.post(tick)
        else { timer.text = ""; waveform.clear() }
        updates.forEach { it() }
        if (!idle) return
        val message = model.error ?: app.models.error
        error.text = message.orEmpty()
        error.visibility = if (message.isNullOrBlank()) View.GONE else View.VISIBLE
        stats.text = model.stats.orEmpty()
        stats.visibility = if (model.stats.isNullOrBlank()) View.GONE else View.VISIBLE
        showRecent()
    }

    override fun onDestroy() { handler.removeCallbacks(tick) }
}
