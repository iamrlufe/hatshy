package kz.rlufe.hatshy

import android.view.View
import android.widget.ProgressBar
import android.widget.ScrollView

/** Страница настроек: заголовок (со стрелкой назад на подэкранах) и содержимое. */
private fun page(ui: Ui, title: String, back: (() -> Unit)?, vararg views: View): ScrollView {
    val column = ui.column(16, 16)
    column.addView(ui.pageTitle(title, if (back == null) 28f else 24f, back))
    views.forEach { column.addView(it) }
    return ui.scroll(column)
}

private fun note(ui: Ui, text: String) = ui.label(text, 13f, ui.secondary).apply { setPadding(ui.dp(4), 0, ui.dp(4), 0) }

private fun confirm(activity: MainActivity, title: String, message: String, action: () -> Unit) {
    android.app.AlertDialog.Builder(activity).setTitle(title).setMessage(message)
        .setPositiveButton(tr("Удалить")) { _, _ -> action() }.setNegativeButton(tr("Отмена"), null).show()
}

/** Настройки: короткий список, каждый пункт открывает свой экран. */
class SettingsScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val app = activity.app
    private val updates = ArrayList<() -> Unit>()

    override val view: View = build()

    private fun themeTitle(code: String) = when (code) { "light" -> tr("Светлая"); "dark" -> tr("Тёмная"); else -> tr("Авто") }

    private fun build(): View {
        val modelValue = ui.label("", 16f, android.graphics.Color.WHITE)
        val modelRow = ui.column(18, 12).apply {
            background = ui.actionSurface(0xFF163E76.toInt(), 24)
            val icon = Glyph(Glyph.Kind.WAVE, ui.flame, 0.06f).apply { setBounds(0, 0, ui.dp(26), ui.dp(26)) }
            addView(ui.label(tr("Модель распознавания"), 18f, android.graphics.Color.WHITE, true).apply {
                setCompoundDrawablesRelative(icon, null, null, null)
                compoundDrawablePadding = ui.dp(10)
            })
            addView(modelValue)
            setOnClickListener { activity.push(ModelScreen(activity)) }
        }
        val speechRow = ui.listRow(tr("Язык речи")) {
            activity.push(ChoiceScreen(activity, tr("Язык речи"),
                SpeechLanguage.values().map { it.code to it.title }, { SpeechLanguage.selected.code },
                tr("«Авто» определяет язык каждые несколько секунд, на паузах. Если смешиваешь казахский с русским в одной фразе, выбери «Казахский»."),
            ) { code -> SpeechLanguage.values().first { it.code == code }.let { SpeechLanguage.selected = it } })
        }
        val languageRow = ui.listRow(tr("Язык приложения")) {
            activity.push(ChoiceScreen(activity, tr("Язык приложения"),
                Lang.values().map { it.code to it.title }, { Prefs.language.code },
                tr("Меняет язык приложения и клавиатуры. Язык распознавания речи и раскладка клавиатуры выбираются отдельно."),
            ) { code -> Prefs.language = Lang.values().first { it.code == code }; activity.recreateScreens() })
        }
        val themeRow = ui.listRow(tr("Тема")) {
            activity.push(ChoiceScreen(activity, tr("Тема"),
                listOf("auto", "light", "dark").map { it to themeTitle(it) }, { Prefs.string(Prefs.THEME) ?: "auto" },
                tr("«Авто» — как в Android."),
            ) { code -> Prefs.set(Prefs.THEME, code); activity.recreate() })
        }
        updates += {
            modelValue.text = when {
                app.models.downloading != null -> "${(app.models.progress * 100).toInt()}%"
                ModelKind.selected.isInstalled(activity) -> ModelKind.selected.title + " · " + fileSize(ModelKind.selected.totalSize) + " · " + tr("Без интернета")
                else -> tr("Модель не скачана")
            }
            // Язык речи нужен только лёгкой модели, остальные определяют язык сами.
            speechRow.view.visibility =
                if (ModelKind.selected == ModelKind.LIGHT && ModelKind.LIGHT.isInstalled(activity)) View.VISIBLE else View.GONE
            speechRow.value.text = SpeechLanguage.selected.title
            languageRow.value.text = Prefs.language.title
            themeRow.value.text = themeTitle(Prefs.string(Prefs.THEME) ?: "auto")
        }

        // Клавиатура: одна кнопка на нужный сейчас шаг.
        val keyboardState = ui.label("", 15f)
        val keyboardButton = ui.button("", primary = true) {
            if (!activity.isKeyboardEnabled()) activity.openKeyboardSettings() else activity.pickKeyboard()
        }
        updates += {
            val enabled = activity.isKeyboardEnabled()
            keyboardState.text = if (enabled) "✓ " + tr("Включена") else tr("Выключена")
            keyboardButton.text = if (!enabled) tr("Включить клавиатуру «Хатшы»") else tr("Выбрать клавиатуру")
            keyboardButton.visibility = if (enabled && activity.isKeyboardCurrent()) View.GONE else View.VISIBLE
        }

        val keyboardSettings = ui.listRow(tr("Настройки клавиатуры")) { activity.push(KeyboardSettingsScreen(activity)) }
        val about = ui.listRow(tr("О приложении"), Support.versionName(activity)) { activity.push(AboutScreen(activity)) }

        val root = page(ui, tr("Настройки"), null,
            modelRow, ui.group(speechRow.view, languageRow.view, themeRow.view),
            ui.card(ui.label(tr("Клавиатура «Хатшы»"), 17f, ui.text, true), keyboardState, keyboardButton),
            ui.group(keyboardSettings.view, about.view))
        refresh()
        return root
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
}

/** Выбор одного из вариантов: галочка у текущего, нажатие применяет сразу. */
class ChoiceScreen(
    activity: MainActivity, title: String, private val options: List<Pair<String, String>>,
    private val selected: () -> String, footer: String?, private val onPick: (String) -> Unit,
) : Screen {
    private val ui = activity.ui
    private val marks = ArrayList<android.widget.TextView>()

    override val view: View = run {
        val rows = options.map { (code, name) ->
            val row = ui.listRow(name, chevron = false) { onPick(code); refresh() }
            marks += row.value
            row.view
        }
        val views = ArrayList<View>().apply { add(ui.group(*rows.toTypedArray())); footer?.let { add(note(ui, it)) } }
        page(ui, title, { activity.back() }, *views.toTypedArray())
    }.also { refresh() }

    override fun refresh() {
        for ((i, mark) in marks.withIndex()) {
            mark.text = if (options[i].first == selected()) "✓" else ""
            mark.setTextColor(ui.voice)
        }
    }
}

/** Модели распознавания: выбрать, скачать, удалить. */
class ModelScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val app = activity.app
    private val box = ui.column(0, 8)
    override val view: View = page(ui, tr("Модель распознавания"), { activity.back() }, ui.card(box)).also { refresh() }

    override fun refresh() {
        box.removeAllViews()
        for (kind in ModelKind.values()) {
            val installed = kind.isInstalled(activity)
            val supported = ModelKind.isSupported(kind, activity)
            val using = kind == ModelKind.selected && installed
            box.addView(ui.label(kind.title + (if (kind == ModelKind.default) " · " + tr("Советуем") else ""), 17f, ui.text, true))
            box.addView(ui.label(fileSize(kind.totalSize) + ". " + kind.summary, 13f, ui.secondary))
            if (using) box.addView(ui.label("✓ " + tr("Используется"), 14f, ui.voice, true))
            if (!supported) box.addView(ui.label(tr("Для 8 бит на этом телефоне не хватит памяти."), 13f, ui.danger))
            when {
                app.models.downloading == kind -> {
                    box.addView(ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply {
                        max = 1000; progress = (app.models.progress * 1000).toInt()
                    })
                    if (app.models.isWaitingForWifi) box.addView(ui.label(tr("Жду Wi-Fi"), 13f, ui.secondary))
                    box.addView(ui.button(tr("Остановить")) { app.models.cancel() })
                }
                installed -> {
                    if (!using) box.addView(ui.button(tr("Использовать")) { app.models.select(kind) })
                    box.addView(ui.button(tr("Удалить модель %s", kind.title), destructive = true) {
                        confirm(activity, tr("Удалить модель %s", kind.title), tr("Останется другая модель, диктовка продолжит работать.")) {
                            Engine.get(activity).unload(); app.models.delete(kind)
                        }
                    })
                }
                supported -> box.addView(ui.button(tr("Скачать, %s", fileSize(kind.totalSize)), primary = kind == ModelKind.default) {
                    activity.startDownload(kind)
                })
            }
            if (kind != ModelKind.values().last()) box.addView(View(activity).apply {
                setBackgroundColor(if (ui.isDark) 0xFF38383A.toInt() else 0xFFE5E5EA.toInt())
                layoutParams = android.widget.LinearLayout.LayoutParams(android.view.ViewGroup.LayoutParams.MATCH_PARENT, 1)
            })
        }
        app.models.error?.let { box.addView(ui.label(it, 13f, ui.danger)) }
    }
}

/** Настройки клавиатуры: ввод и запомненные слова. */
class KeyboardSettingsScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val demo = KeyFeedback(activity)
    private val status = ui.label("", 13f, ui.secondary).apply { visibility = View.GONE }
    override fun onDestroy() { demo.release() }

    private fun strengthTitle(code: String) = when (code) { "weak" -> tr("Слабая"); "strong" -> tr("Сильная"); else -> tr("Средняя") }
    private val strengthRow = ui.listRow(tr("Сила вибрации"), strengthTitle(Prefs.hapticStrength())) {
        activity.push(ChoiceScreen(activity, tr("Сила вибрации"),
            listOf("weak", "medium", "strong").map { it to strengthTitle(it) }, { Prefs.hapticStrength() }, null,
        ) { code -> Prefs.set(Prefs.HAPTIC_STRENGTH, code); demo.vibrate() })
    }

    private fun modeTitle(code: String) = if (code == "0") tr("Авто") else code
    private val modeRow = ui.listRow(tr("Способ вибрации"), modeTitle(Prefs.hapticMode().toString())) {
        val steps = listOf("30 мс, медиа", "30 мс, касание", "30 мс, будильник", "80 мс, без атрибутов", "80 мс, будильник",
            "эффект «щелчок»", "отклик клавиатуры", "волна 100+100 мс")
        val options = listOf("0" to tr("Авто")) + steps.mapIndexed { i, s -> "${i + 1}" to "${i + 1}: " + tr(s) }
        activity.push(ChoiceScreen(activity, tr("Способ вибрации"), options, { Prefs.hapticMode().toString() }, null,
        ) { code -> Prefs.set(Prefs.HAPTIC_MODE, code); demo.vibrate() })
    }

    private val testButton: View = ui.button(tr("Проверить вибрацию")) { test(status) }

    private fun test(button: View) {
        status.text = tr("Шаг %d: %s", 1, "…")
        status.visibility = View.VISIBLE
        demo.probe(button, { line -> status.text = line }) { lines ->
            val off = if (Prefs.isOn(Prefs.HAPTIC)) "" else tr("Переключатель «Вибрация при нажатии» выключен: на клавишах вибрации пока нет.") + "\n"
            status.text = if (lines.isEmpty()) tr("На этом устройстве нет вибромотора.")
            else off + lines.joinToString("\n") + "\n" + tr("Какие шаги ты почувствовал? Напиши мне номера.")
        }
    }

    override fun refresh() { strengthRow.value.text = strengthTitle(Prefs.hapticStrength()); modeRow.value.text = modeTitle(Prefs.hapticMode().toString()) }

    override val view: View = page(ui, tr("Настройки клавиатуры"), { activity.back() },
        ui.card(
            ui.toggle(tr("Звук при нажатии"), Prefs.SOUND) { if (it) demo.tap() },
            ui.toggle(tr("Вибрация при нажатии"), Prefs.HAPTIC) { if (it) demo.tap() }),
        ui.group(strengthRow.view, modeRow.view),
        ui.card(testButton, status),
        ui.card(
            ui.toggle(tr("Автокоррекция"), Prefs.AUTOCORRECTION),
            ui.label(tr("Исправляет слово после пробела: «калай» → «қалай», «teh» → «the». Чтобы вернуть своё, сразу нажми «удалить»."), 13f, ui.secondary)),
        ui.card(
            ui.label(tr("Клавиатура запоминает слова, которые ты печатаешь. Они хранятся только на этом телефоне."), 13f, ui.secondary),
            ui.button(tr("Забыть мои слова"), destructive = true) {
                confirm(activity, tr("Забыть мои слова"), tr("Клавиатура забудет слова, которые запомнила, пока ты печатал. Вернуть их нельзя.")) {
                    Typing.forgetAll(activity); Ui.toast(activity, tr("Готово"))
                }
            }),
        note(ui, tr("Клавиатура пишет с микрофона сама и ничего не отправляет в интернет.")))
}

/** О приложении: версия, сообщение о проблеме, ссылки, источники. */
class AboutScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val crashLabel = ui.label("", 13f, ui.secondary)

    override val view: View = page(ui, tr("О приложении"), { activity.back() },
        ui.card(
            ui.label(Support.versionLine(activity), 15f, ui.text, true),
            ui.label(tr("Последняя расшифровка") + ": " + (activity.app.model.stats ?: "—"), 13f, ui.secondary),
            crashLabel,
            ui.button(tr("Сообщить о проблеме")) { Support.send(activity); refresh() },
            ui.label(tr("Откроется чат с разработчиком, а сведения (версия, телефон, модель, журнал) уже скопированы. Записей и текста в них нет. Отправляешь ты сам."), 12f, ui.secondary)),
        ui.group(
            ui.listRow(tr("Политика конфиденциальности")) { activity.push(TextScreen(activity, tr("Политика конфиденциальности"), SettingsScreen.privacyText(activity), markdown = true)) }.view,
            ui.listRow(tr("Тексты лицензий")) { activity.push(LicensesScreen(activity)) }.view,
            ui.listRow(tr("Исходный код на GitHub"), chevron = false) { activity.openLink("https://github.com/iamrlufe/hatshy") }.view),
        note(ui, tr("Код приложения открыт, лицензия MIT.")),
        note(ui, tr("Подсказки собраны из списков HeliBoard (Leipzig Corpora Collection) и FrequencyWords (Hermit Dave, OpenSubtitles). Списки объединены и дополнены; итоговый словарь — CC BY-SA 4.0."))
    ).also { refresh() }

    override fun refresh() {
        val crash = Support.lastCrash(activity)
        crashLabel.text = if (crash == null) "" else tr("Был сбой приложения: он попадёт в сообщение.")
        crashLabel.visibility = if (crash == null) View.GONE else View.VISIBLE
    }
}
