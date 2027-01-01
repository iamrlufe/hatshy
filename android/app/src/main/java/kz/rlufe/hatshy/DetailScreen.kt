package kz.rlufe.hatshy

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.SpannableString
import android.text.Spanned
import android.text.TextWatcher
import android.text.style.BackgroundColorSpan
import android.text.style.ForegroundColorSpan
import android.view.MotionEvent
import android.view.View
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import kz.rlufe.hatshy.core.ReadAlong

/** Одна запись: звук с подсветкой слов, текст, правка, переименование, удаление. */
class DetailScreen(private val activity: MainActivity, private var record: Record) : Screen {
    private val ui = activity.ui
    private val records = activity.app.records
    private var text = records.text(record)
    private var readAlong = ReadAlong(text, records.timing(record))
    private val handler = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var speed = 1f
    private var isEditing = false
    private lateinit var body: TextView
    private lateinit var editor: EditText
    private lateinit var play: TextView
    private lateinit var seek: SeekBar
    private lateinit var title: TextView
    private var lastWord = -1
    private val ticker = object : Runnable {
        override fun run() { tick(); handler.postDelayed(this, 100) }
    }

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(16, 12)
        title = ui.label(records.title(record), 22f, ui.text, true)
        column.addView(title)

        record.audio?.let { file ->
            val mp = MediaPlayer().apply { setDataSource(file.absolutePath); prepare() }
            player = mp
            play = ui.label("", 28f, ui.voice).apply { minWidth = ui.dp(48); minHeight = ui.dp(48); foreground = Glyph(Glyph.Kind.PLAY, ui.voice, 0.28f); contentDescription = tr("Слушать") }
            play.setOnClickListener { toggle() }
            seek = SeekBar(activity).apply {
                max = mp.duration
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(s: SeekBar?, p: Int, fromUser: Boolean) { if (fromUser) mp.seekTo(p) }
                    override fun onStartTrackingTouch(s: SeekBar?) {}
                    override fun onStopTrackingTouch(s: SeekBar?) {}
                })
            }
            val rate = ui.label("1×", 16f, ui.voice).apply {
                setOnClickListener {
                    speed = when (speed) { 1f -> 1.5f; 1.5f -> 2f; 2f -> 0.75f; else -> 1f }
                    text = "${if (speed % 1 == 0f) speed.toInt().toString() else speed}×"
                    if (mp.isPlaying) mp.playbackParams = PlaybackParams().setSpeed(speed)
                }
            }
            mp.setOnCompletionListener { play.foreground = Glyph(Glyph.Kind.PLAY, ui.voice, 0.28f); handler.removeCallbacks(ticker) }
            val row = ui.row(8).apply { addView(play); addView(seek, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)); addView(rate) }
            column.addView(ui.card(row))
        }

        body = TextView(activity).apply {
            setTextColor(ui.text)
            textSize = 18f
            setLineSpacing(0f, 1.2f)
            // Нажатие на слово переводит звук к нему.
            setOnTouchListener { v, e ->
                if (e.action == MotionEvent.ACTION_UP && player != null && readAlong.starts.isNotEmpty()) {
                    val offset = (v as TextView).getOffsetForPosition(e.x, e.y)
                    wordAt(offset)?.let { i -> player?.seekTo((readAlong.starts[i] * 1000).toInt()); lastWord = -1; tick() }
                }
                false
            }
        }
        editor = ui.field("", single = false).apply {
            setText(text)
            visibility = View.GONE
            minLines = 6
            gravity = android.view.Gravity.TOP
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun afterTextChanged(s: Editable?) { this@DetailScreen.text = s?.toString() ?: ""; records.setText(this@DetailScreen.text, record) }
            })
        }
        showText()
        column.addView(body)
        column.addView(editor)

        val actions = ui.flow(8)
        lateinit var edit: android.widget.Button
        edit = ui.button(tr("Править текст")) {
            isEditing = !isEditing
            if (!isEditing) { readAlong = ReadAlong(text, records.timing(record)); showText() }
            editor.visibility = if (isEditing) View.VISIBLE else View.GONE
            body.visibility = if (isEditing) View.GONE else View.VISIBLE
            edit.text = if (isEditing) tr("Готово") else tr("Править текст")
        }
        actions.addView(edit)
        actions.addView(ui.button(tr("Скопировать")) {
            (activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Хатшы", text))
            Ui.toast(activity, tr("Скопировано"))
        })
        actions.addView(ui.button(tr("Отправить")) { share() })
        actions.addView(ui.button(tr("Переименовать")) { rename() })
        actions.addView(ui.button(tr("Удалить"), destructive = true) { player?.release(); player = null; records.delete(record); activity.back() })
        column.addView(actions)
        return ui.scroll(column)
    }

    private fun wordAt(offset: Int): Int? {
        var i = 0
        for (m in Regex("\\S+").findAll(text)) { if (offset in m.range.first..m.range.last + 1) return i; i++ }
        return null
    }

    private fun showText() {
        body.text = text
        lastWord = -1
    }

    private fun toggle() {
        val mp = player ?: return
        if (mp.isPlaying) { mp.pause(); play.foreground = Glyph(Glyph.Kind.PLAY, ui.voice, 0.28f); handler.removeCallbacks(ticker) }
        else {
            mp.playbackParams = PlaybackParams().setSpeed(speed)
            mp.start(); play.foreground = Glyph(Glyph.Kind.PAUSE, ui.voice, 0.28f); handler.post(ticker)
        }
    }

    /** Подсветка слова, которое звучит сейчас. */
    private fun tick() {
        val mp = player ?: return
        seek.progress = mp.currentPosition
        if (isEditing || readAlong.starts.isEmpty()) return
        val index = readAlong.index(mp.currentPosition / 1000.0) ?: return
        if (index == lastWord) return
        lastWord = index
        val span = SpannableString(text)
        var i = 0
        for (m in Regex("\\S+").findAll(text)) {
            if (i == index) {
                span.setSpan(BackgroundColorSpan(ui.flame), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                span.setSpan(ForegroundColorSpan(ui.onFlame), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                break
            }
            i++
        }
        body.text = span
    }

    private fun share() {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        activity.startActivity(Intent.createChooser(send, tr("Отправить")))
    }

    private fun rename() {
        val input = ui.field(tr("Название")).apply { setText(record.name) }
        android.app.AlertDialog.Builder(activity)
            .setTitle(tr("Переименовать"))
            .setView(input)
            .setPositiveButton(tr("Сохранить")) { _, _ ->
                records.rename(record, input.text.toString())?.let { record = it; title.text = records.title(it) }
            }
            .setNegativeButton(tr("Отмена"), null)
            .show()
    }

    override fun onDestroy() {
        handler.removeCallbacks(ticker)
        player?.release()
        player = null
    }
}
