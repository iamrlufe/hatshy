package kz.rlufe.hatshy

import android.view.View
import android.widget.ProgressBar
import android.widget.RadioButton
import android.widget.RadioGroup

/** Настройки: модель, язык, клавиатура, о приложении. */
class SettingsScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val app = activity.app
    private val updates = ArrayList<() -> Unit>()

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(16, 16)
        column.addView(ui.label(tr("Настройки"), 28f, ui.text, true))

        // Модель.
        column.addView(ui.label(tr("Модель"), 14f, ui.secondary, true))
        val modelBox = ui.column(0, 8)
        column.addView(ui.card(modelBox))
        updates += {
            modelBox.removeAllViews()
            for (kind in ModelKind.values()) {
                val installed = kind.isInstalled(activity)
                val supported = ModelKind.isSupported(kind, activity)
                val name = ui.label((if (kind == ModelKind.selected && installed) "● " else "○ ") + kind.title +
                    (if (kind == ModelKind.default) " · " + tr("Советуем") else ""), 17f, ui.text, true)
                modelBox.addView(name)
                modelBox.addView(ui.label(fileSize(kind.totalSize) + ". " + kind.summary, 13f, ui.secondary))
                if (!supported) modelBox.addView(ui.label(tr("Для 8 бит на этом телефоне не хватит памяти."), 13f, ui.danger))
                when {
                    app.models.downloading == kind -> {
                        modelBox.addView(ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply {
                            max = 1000; progress = (app.models.progress * 1000).toInt()
                        })
                        if (app.models.isWaitingForWifi) modelBox.addView(ui.label(tr("Жду Wi-Fi"), 13f, ui.secondary))
                        modelBox.addView(ui.button(tr("Остановить")) { app.models.cancel() })
                    }
                    installed -> {
                        if (kind != ModelKind.selected) modelBox.addView(ui.button(tr("Использовать")) { app.models.select(kind) })
                        modelBox.addView(ui.button(tr("Удалить модель %s", kind.title), destructive = true) {
                            confirm(tr("Удалить модель %s", kind.title), tr("Останется другая модель, диктовка продолжит работать.")) {
                                Engine.get(activity).unload(); app.models.delete(kind)
                            }
                        })
                    }
                    supported -> modelBox.addView(ui.button(tr("Скачать, %s", fileSize(kind.totalSize)), primary = kind == ModelKind.default) {
                        activity.startDownload(kind)
                    })
                }
            }
            app.models.error?.let { modelBox.addView(ui.label(it, 13f, ui.danger)) }
        }

        // Язык речи: нужен только лёгкой модели, остальные определяют язык сами.
        val speechBox = ui.column(0, 8)
        val speechTitle = ui.label(tr("Язык речи"), 14f, ui.secondary, true)
        column.addView(speechTitle)
        column.addView(ui.card(speechBox))
        updates += {
            val show = ModelKind.selected == ModelKind.LIGHT && ModelKind.LIGHT.isInstalled(activity)
            speechTitle.visibility = if (show) View.VISIBLE else View.GONE
            (speechBox.parent as View).visibility = if (show) View.VISIBLE else View.GONE
            speechBox.removeAllViews()
            if (show) {
                val radios = RadioGroup(activity)
                for (lang in SpeechLanguage.values()) radios.addView(RadioButton(activity).apply {
                    text = lang.title; setTextColor(ui.text); id = View.generateViewId()
                    isChecked = SpeechLanguage.selected == lang
                    setOnClickListener { SpeechLanguage.selected = lang }
                })
                speechBox.addView(radios)
                speechBox.addView(ui.label(tr("«Авто» определяет язык каждые несколько секунд, на паузах. Если смешиваешь казахский с русским в одной фразе, выбери «Казахский»."), 13f, ui.secondary))
            }
        }

        // Язык интерфейса.
        column.addView(ui.label(tr("Язык приложения"), 14f, ui.secondary, true))
        val group = RadioGroup(activity)
        for (lang in Lang.values()) {
            group.addView(RadioButton(activity).apply {
                text = lang.title
                setTextColor(ui.text)
                id = View.generateViewId()
                isChecked = Prefs.language == lang
                setOnClickListener { Prefs.language = lang; activity.recreateScreens() }
            })
        }
        column.addView(ui.card(group, ui.label(tr("Меняет язык приложения и клавиатуры. Язык распознавания речи и раскладка клавиатуры выбираются отдельно."), 13f, ui.secondary)))

        // Тема.
        column.addView(ui.label(tr("Тема"), 14f, ui.secondary, true))
        val themes = RadioGroup(activity)
        for ((code, title) in listOf("auto" to tr("Авто"), "light" to tr("Светлая"), "dark" to tr("Тёмная"))) {
            themes.addView(RadioButton(activity).apply {
                text = title
                setTextColor(ui.text)
                id = View.generateViewId()
                isChecked = (Prefs.string(Prefs.THEME) ?: "auto") == code
                setOnClickListener { Prefs.set(Prefs.THEME, code); activity.recreate() }
            })
        }
        column.addView(ui.card(themes, ui.label(tr("«Авто» — как в Android."), 13f, ui.secondary)))

        // Клавиатура.
        column.addView(ui.label(tr("Клавиатура"), 14f, ui.secondary, true))
        val state = ui.label("", 15f)
        updates += { state.text = if (activity.isKeyboardEnabled()) "✓ " + tr("Включена") else tr("Выключена") }
        column.addView(ui.card(
            state,
            ui.button(tr("Включить клавиатуру «Хатшы»")) { activity.openKeyboardSettings() },
            ui.button(tr("Выбрать клавиатуру")) { activity.pickKeyboard() },
            ui.toggle(tr("Автокоррекция"), Prefs.AUTOCORRECTION),
            ui.label(tr("Исправляет слово после пробела: «калай» → «қалай». Чтобы вернуть своё, сразу нажми «удалить»."), 13f, ui.secondary),
            ui.toggle(tr("Звук"), Prefs.SOUND),
            ui.toggle(tr("Виброотклик"), Prefs.HAPTIC),
            ui.label(tr("Клавиатура пишет с микрофона сама и ничего не отправляет в интернет."), 13f, ui.secondary),
            ui.label(tr("Клавиатура запоминает слова, которые ты печатаешь. Они хранятся только на этом телефоне."), 13f, ui.secondary),
            ui.button(tr("Забыть мои слова"), destructive = true) {
                confirm(tr("Забыть мои слова"), tr("Клавиатура забудет слова, которые запомнила, пока ты печатал. Вернуть их нельзя.")) {
                    Typing.forgetAll(activity); Ui.toast(activity, tr("Готово"))
                }
            }))

        // О приложении.
        column.addView(ui.label(tr("О приложении"), 14f, ui.secondary, true))
        column.addView(ui.card(
            ui.label(tr("Код приложения открыт, лицензия MIT."), 14f, ui.text),
            ui.button(tr("Исходный код на GitHub")) { activity.openLink("https://github.com/iamrlufe/hatshy") },
            ui.button(tr("Политика конфиденциальности")) { activity.push(TextScreen(activity, tr("Политика конфиденциальности"), privacyText(activity), markdown = true)) },
            ui.button(tr("Тексты лицензий")) { activity.push(LicensesScreen(activity)) },
            ui.label(tr("Последняя расшифровка") + ": " + (app.model.stats ?: "—"), 13f, ui.secondary),
            ui.button(tr("Отладка: отправить журнал")) { shareLog() },
            ui.label(tr("Подсказки собраны из списков HeliBoard (Leipzig Corpora Collection) и FrequencyWords (Hermit Dave, OpenSubtitles). Списки объединены и дополнены; итоговый словарь — CC BY-SA 4.0."), 12f, ui.secondary)))
        refresh()
        return ui.scroll(column)
    }

    private fun confirm(title: String, message: String, action: () -> Unit) {
        android.app.AlertDialog.Builder(activity).setTitle(title).setMessage(message)
            .setPositiveButton(tr("Удалить")) { _, _ -> action() }.setNegativeButton(tr("Отмена"), null).show()
    }

    override fun refresh() { updates.forEach { it() } }

    companion object {
        /** PRIVACY.md лежит одним файлом на трёх языках (казахский, русский, английский), разделы через «---». */
        fun privacyText(context: android.content.Context): String {
            val all = context.assets.open("PRIVACY.md").bufferedReader().use { it.readText() }
            val sections = all.split(Regex("\\n---\\n")).map { it.trim() }
            return (sections.getOrNull(Prefs.language.ordinal) ?: all).lines()
                .filterNot { it.startsWith("# ") || it.startsWith("[") && it.contains("](#") }.joinToString("\n").trim()
        }
    }

    /** Журнал работы приложения (загрузка модели, время расшифровок, ошибки): его читает только сам процесс. */
    private fun shareLog() {
        val text = try {
            val p = Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-t", "400", "-s", "HatshyLive:V", "AndroidRuntime:E", "System.err:W"))
            val out = p.inputStream.bufferedReader().readText()
            val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
            @Suppress("DEPRECATION")
            val code = if (android.os.Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
            "Хатшы ${info.versionName} ($code), Android ${android.os.Build.VERSION.RELEASE}, ${android.os.Build.MODEL}\n" +
                "Модель: ${ModelKind.selected.id}, язык речи: ${SpeechLanguage.selected.code}\n\n" + out
        } catch (e: Exception) { "Журнал недоступен: ${e.message}" }
        val send = android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, text)
        activity.startActivity(android.content.Intent.createChooser(send, tr("Отправить")))
    }
}
