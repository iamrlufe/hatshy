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
import android.net.Uri
import android.widget.ScrollView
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
    private lateinit var bars: WaveBars
    private lateinit var clock: TextView
    private var scroll: ScrollView? = null
    private lateinit var title: TextView
    private var lastWord = -1
    private val ticker = object : Runnable {
        override fun run() { tick(); handler.postDelayed(this, 100) }
    }

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(16, 12)
        val titleRow = ui.pageTitle(records.title(record), 22f) { activity.back() }
        title = titleRow.tag as TextView
        column.addView(titleRow)

        record.audio?.let { file ->
            val mp = MediaPlayer().apply { setDataSource(file.absolutePath); prepare() }
            player = mp
            play = ui.label("", 28f, ui.voice).apply { minWidth = ui.dp(48); minHeight = ui.dp(48); foreground = Glyph(Glyph.Kind.PLAY, ui.voice, 0.28f); contentDescription = tr("Слушать") }
            play.setOnClickListener { toggle() }
            bars = WaveBars(activity, ui.voice, ui.secondary and 0x00ffffff or 0x47000000) { at -> mp.seekTo((at * mp.duration).toInt()); lastWord = -1; tick() }
            clock = ui.label(clockText(mp.duration), 13f, ui.secondary)
            // Громкость по частям записи считается в фоне: запись может быть длинной.
            record.audio?.let { audio -> Thread { levels(audio, mp.duration / 1000.0)?.let { l -> handler.post { bars.levels = l } } }.start() }
            val rate = ui.label("1×", 16f, ui.voice).apply {
                setOnClickListener {
                    speed = when (speed) { 1f -> 1.5f; 1.5f -> 2f; 2f -> 0.75f; else -> 1f }
                    text = "${if (speed % 1 == 0f) speed.toInt().toString() else speed}×"
                    if (mp.isPlaying) mp.playbackParams = PlaybackParams().setSpeed(speed)
                }
            }
            mp.setOnCompletionListener { play.foreground = Glyph(Glyph.Kind.PLAY, ui.voice, 0.28f); handler.removeCallbacks(ticker) }
            val row = ui.row(8).apply { addView(play); addView(bars, LinearLayout.LayoutParams(0, ui.dp(36), 1f)); addView(clock); addView(rate) }
            column.addView(ui.card(row))
        }

        body = TextView(activity).apply {
            setTextColor(ui.text)
            textSize = 18f
            setLineSpacing(0f, 1.2f)
            // Нажатие на слово переводит звук к нему и запускает воспроизведение, как на iOS.
            var touchX = 0f
            var touchY = 0f
            setOnTouchListener { _, e -> touchX = e.x; touchY = e.y; false }
            setOnClickListener { v ->
                if (player != null && readAlong.starts.isNotEmpty()) {
                    val offset = (v as TextView).getOffsetForPosition(touchX, touchY)
                    wordAt(offset)?.let { i ->
                        player?.seekTo((readAlong.starts[i] * 1000).toInt()); lastWord = -1
                        if (player?.isPlaying == false) toggle()
                        tick()
                    }
                }
            }
        }
        editor = ui.field("", single = false).apply {
            setText(this@DetailScreen.text)
            visibility = View.GONE
            minLines = 6
            gravity = android.view.Gravity.TOP
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    this@DetailScreen.text = s?.toString() ?: ""
                    try {
                        record = records.setText(this@DetailScreen.text, record)
                    } catch (e: java.io.IOException) {
                        Ui.toast(activity, tr("Не удалось сохранить текст. Скопируй его перед выходом."))
                    }
                }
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
            (activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText(appName(), text))
            Ui.toast(activity, tr("Скопировано"))
        })
        actions.addView(ui.button(tr("Отправить")) { share() })
        actions.addView(ui.button(tr("Переименовать")) { rename() })
        actions.addView(ui.button(tr("Удалить"), destructive = true) { player?.release(); player = null; records.delete(record); activity.back() })
        column.addView(actions)
        return ui.scroll(column).also { scroll = it as? ScrollView }
    }

    private fun clockText(ms: Int) = String.format("%d:%02d", ms / 60000, ms / 1000 % 60)

    /** Громкость 44 равных частей записи от 0 до 1, самая громкая равна 1 (как Player.levels на iOS). */
    private fun levels(file: java.io.File, fallbackSeconds: Double): FloatArray? = try {
        val source = AudioDecoder.open(activity, Uri.fromFile(file))
        val total = ((if (source.seconds > 0) source.seconds else fallbackSeconds) * SAMPLE_RATE).toLong().coerceAtLeast(1)
        val count = 44
        val sums = FloatArray(count)
        val parts = LongArray(count)
        var position = 0L
        source.read { samples ->
            for (x in samples) { val bin = (position * count / total).toInt().coerceIn(0, count - 1); sums[bin] += x * x; parts[bin]++; position++ }
            true
        }
        val loud = FloatArray(count) { if (parts[it] > 0) Math.sqrt((sums[it] / parts[it]).toDouble()).toFloat() else 0f }
        val top = loud.max()
        if (top > 0) FloatArray(count) { loud[it] / top } else loud
    } catch (e: Throwable) { null }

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
        if (mp.duration > 0) bars.progress = mp.currentPosition.toDouble() / mp.duration
        clock.text = clockText(if (mp.currentPosition > 0) mp.currentPosition else mp.duration)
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
        // Слово, которое звучит, держим на виду.
        body.layout?.let { layout ->
            val offset = Regex("\\S+").findAll(text).drop(index).firstOrNull()?.range?.first ?: return@let
            val y = body.top + layout.getLineTop(layout.getLineForOffset(offset))
            scroll?.let { sv -> if (y < sv.scrollY || y > sv.scrollY + sv.height - ui.dp(80)) sv.smoothScrollTo(0, maxOf(0, y - sv.height / 3)) }
        }
    }

    /** Как на iOS: текст, текст файлом, звук, звук и текст. */
    private fun share() {
        val options = ArrayList<Pair<String, () -> Intent>>()
        fun uri(f: java.io.File) = Uri.parse("content://kz.rlufe.hatshy.share/records/" + Uri.encode(f.name))
        fun files(type: String, list: List<java.io.File>): Intent {
            val uris = ArrayList(list.map { uri(it) })
            return (if (uris.size == 1) Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
                    else Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris))
                .setType(type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).also { i ->
                    i.clipData = ClipData.newRawUri("", uris[0]).also { c -> uris.drop(1).forEach { u -> c.addItem(ClipData.Item(u)) } }
                }
        }
        if (text.isNotEmpty()) options += tr("Текст") to { Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text) }
        record.text?.let { f -> options += tr("Текст файлом") to { files("text/plain", listOf(f)) } }
        record.audio?.let { f -> options += tr("Звук") to { files("audio/*", listOf(f)) } }
        if (record.audio != null && record.text != null) options += tr("Звук и текст") to { files("*/*", listOfNotNull(record.audio, record.text)) }
        if (options.isEmpty()) return
        android.app.AlertDialog.Builder(activity)
            .setTitle(tr("Отправить"))
            .setItems(options.map { it.first }.toTypedArray()) { _, i ->
                activity.startActivity(Intent.createChooser(options[i].second(), tr("Отправить")))
            }
            .setNegativeButton(tr("Отмена"), null)
            .show()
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
