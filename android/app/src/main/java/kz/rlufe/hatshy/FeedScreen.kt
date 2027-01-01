package kz.rlufe.hatshy

import android.graphics.Typeface
import android.text.Editable
import android.text.SpannableString
import android.text.Spanned
import android.text.TextWatcher
import android.text.style.BackgroundColorSpan
import android.text.style.ForegroundColorSpan
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import java.text.DateFormat
import java.util.Date

/** Лента записей по дням со строкой поиска. */
class FeedScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val records = activity.app.records
    private val list = ui.column(0, 8)
    private val search = ui.field(tr("Поиск"))
    private var query = ""

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(16, 12)
        column.addView(ui.label(tr("Записи"), 28f, ui.text, true))
        column.addView(search)
        column.addView(list)
        search.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) { query = s?.toString() ?: ""; refresh() }
        })
        refresh()
        return ui.scroll(column)
    }

    override fun refresh() {
        list.removeAllViews()
        val days = records.days(query)
        if (days.isEmpty()) {
            list.addView(ui.label(if (query.isEmpty()) tr("Записей пока нет") else tr("Ничего не найдено"), 16f, ui.secondary))
            list.addView(ui.label(tr("Нажми на микрофон и говори. Здесь сохранятся звук и текст."), 14f, ui.secondary))
        }
        val dayFormat = DateFormat.getDateInstance(DateFormat.LONG, Prefs.language.locale)
        val timeFormat = DateFormat.getTimeInstance(DateFormat.SHORT, Prefs.language.locale)
        for ((day, items) in days) {
            list.addView(ui.label(dayFormat.format(Date(day)), 14f, ui.secondary, true))
            for (record in items) {
                val title = ui.label(records.title(record), 17f, ui.text, true)
                val preview = TextView(activity).apply {
                    setTextColor(ui.secondary)
                    textSize = 14f
                    maxLines = 3
                    text = highlight(records.preview(record, query), query)
                }
                val meta = ui.label("", 12f, ui.secondary)
                val time = timeFormat.format(Date(record.date))
                if (record.audio != null) {
                    // Однотонный значок звука вместо эмодзи: цвет берётся у текста.
                    val size = (14 * activity.resources.displayMetrics.scaledDensity).toInt()
                    val icon = Glyph(Glyph.Kind.SPEAKER, ui.secondary, 0.05f).apply { setBounds(0, 0, size, size) }
                    val span = android.text.SpannableString("$time  \u200B")
                    span.setSpan(android.text.style.ImageSpan(icon, android.text.style.ImageSpan.ALIGN_BASELINE), span.length - 1, span.length, 0)
                    meta.text = span
                } else meta.text = time
                val recordText = records.text(record)
                val bottom = ui.row(8).apply {
                    addView(meta, android.widget.LinearLayout.LayoutParams(0, android.widget.LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
                    if (recordText.isNotEmpty()) addView(ui.label(tr("Скопировать"), 13f, ui.voice).apply {
                        setPadding(ui.dp(12), ui.dp(8), 0, ui.dp(8))
                        setOnClickListener {
                            (activity.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                                .setPrimaryClip(android.content.ClipData.newPlainText("Хатшы", recordText))
                            Ui.toast(activity, tr("Скопировано"))
                        }
                    })
                }
                list.addView(ui.card(title, preview, bottom).apply { setOnClickListener { activity.openRecord(record) } })
            }
        }
        if (records.deleted != null) {
            list.addView(ui.button(tr("Запись удалена. Вернуть")) { records.undoDelete() })
        }
    }

    /** Найденное выделено. */
    private fun highlight(text: String, q: String): CharSequence {
        val span = SpannableString(text)
        val needle = q.trim()
        if (needle.isEmpty()) return span
        var at = text.indexOf(needle, 0, ignoreCase = true)
        while (at >= 0) {
            span.setSpan(BackgroundColorSpan(ui.flame), at, at + needle.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            span.setSpan(ForegroundColorSpan(ui.onFlame), at, at + needle.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            at = text.indexOf(needle, at + needle.length, ignoreCase = true)
        }
        return span
    }
}
