package kz.rlufe.hatshy

import android.view.View

/** Длинный текст: политика конфиденциальности, лицензии. */
class TextScreen(activity: MainActivity, title: String, body: String) : Screen {
    override val view: View = activity.ui.let { ui ->
        val column = ui.column(16, 12)
        column.addView(ui.label(title, 22f, ui.text, true))
        column.addView(ui.label(body, 14f, ui.text).apply { setTextIsSelectable(true) })
        ui.scroll(column)
    }
}

/** Список лицензий: каждый файл из assets/Licenses открывается отдельно. */
class LicensesScreen(private val activity: MainActivity) : Screen {
    override val view: View = activity.ui.let { ui ->
        val column = ui.column(16, 12)
        column.addView(ui.label(tr("Тексты лицензий"), 22f, ui.text, true))
        for (name in (activity.assets.list("Licenses") ?: emptyArray()).sorted()) {
            val title = name.removeSuffix(".txt")
            column.addView(ui.button(title) {
                val text = activity.assets.open("Licenses/$name").bufferedReader().use { it.readText() }
                activity.push(TextScreen(activity, title, text))
            })
        }
        ui.scroll(column)
    }
}
