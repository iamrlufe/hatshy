package kz.rlufe.hatshy

import android.view.View

/** Длинный текст: политика конфиденциальности, лицензии. */
class TextScreen(activity: MainActivity, title: String, body: String, markdown: Boolean = false) : Screen {
    override val view: View = activity.ui.let { ui ->
        val column = ui.column(16, 12)
        column.addView(ui.pageTitle(title, 22f) { activity.back() })
        column.addView(ui.label(body, 14f, ui.text).apply {
            if (markdown) { text = Markdown.render(body, ui.voice); movementMethod = android.text.method.LinkMovementMethod.getInstance(); setLinkTextColor(ui.voice) }
            else setTextIsSelectable(true)
        })
        ui.scroll(column)
    }
}

/** Список лицензий: каждый файл из assets/Licenses открывается отдельно. */
class LicensesScreen(private val activity: MainActivity) : Screen {
    override val view: View = activity.ui.let { ui ->
        val column = ui.column(16, 12)
        column.addView(ui.pageTitle(tr("Тексты лицензий"), 22f) { activity.back() })
        for (name in (activity.assets.list("Licenses") ?: emptyArray()).sorted()) {
            val file = name.removeSuffix(".txt")
            // Имена файлов общие с iOS и русские; в английском интерфейсе подписи свои.
            val title = if (Prefs.language != Lang.EN) file else when (file) {
                "Хатшы" -> appName()
                "Словарь" -> "Dictionary"
                "ONNX Runtime, чужие компоненты" -> "ONNX Runtime, third-party components"
                else -> file
            }
            column.addView(ui.button(title) {
                val text = activity.assets.open("Licenses/$name").bufferedReader().use { it.readText() }
                activity.push(TextScreen(activity, title, text))
            })
        }
        ui.scroll(column)
    }
}

/** Минимальная разметка для политики: заголовки #, **жирный**, `код`, [ссылка](адрес), списки «- ». */
object Markdown {
    fun render(source: String, linkColor: Int): CharSequence {
        val out = android.text.SpannableStringBuilder()
        for (raw in source.lines()) {
            var line = raw
            var heading = 0
            while (line.startsWith("#")) { heading++; line = line.drop(1) }
            if (heading > 0) line = line.trim()
            if (line.startsWith("- ") || line.startsWith("* ")) line = "\u2022 " + line.drop(2)
            val start = out.length
            appendInline(out, line, linkColor)
            if (heading > 0 && out.length > start) {
                out.setSpan(android.text.style.StyleSpan(android.graphics.Typeface.BOLD), start, out.length, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                out.setSpan(android.text.style.RelativeSizeSpan(if (heading <= 2) 1.3f else 1.12f), start, out.length, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            out.append('\n')
        }
        return out
    }

    private val token = Regex("\\*\\*(.+?)\\*\\*|`([^`]+)`|\\[([^\\]]+)]\\(([^)]+)\\)")

    private fun appendInline(out: android.text.SpannableStringBuilder, line: String, linkColor: Int) {
        var at = 0
        for (m in token.findAll(line)) {
            out.append(line, at, m.range.first)
            val start = out.length
            when {
                m.groups[1] != null -> { out.append(m.groupValues[1]); out.setSpan(android.text.style.StyleSpan(android.graphics.Typeface.BOLD), start, out.length, 0) }
                m.groups[2] != null -> out.append(m.groupValues[2])
                else -> {
                    out.append(m.groupValues[3])
                    out.setSpan(android.text.style.URLSpan(m.groupValues[4]), start, out.length, 0)
                }
            }
            at = m.range.last + 1
        }
        out.append(line, at, line.length)
    }
}
