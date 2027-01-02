package kz.rlufe.hatshy

import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/** Первый запуск, как на iOS: модель, микрофон и клавиатура тремя шагами на одном экране. */
class WelcomeScreen(private val activity: MainActivity, private val onFinish: () -> Unit) : Screen {
    private val app = activity.app
    private val ui = activity.ui
    private var choice = ModelKind.selected.takeIf { ModelKind.isSupported(it, activity) } ?: ModelKind.default
    private val steps = ui.column(0, 12)
    private val start = ui.button(tr("Начать"), primary = true) { onFinish() }

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(20, 16)
        column.addView(ui.label(tr("Говори, а «Хатшы» запишет"), 24f, ui.text, true))
        column.addView(ui.label(tr("На казахском, русском и английском. Речь распознаётся на самом телефоне и никуда не отправляется."), 15f, ui.secondary))
        column.addView(steps)
        val frame = FrameLayout(activity)
        frame.addView(ui.scroll(column), FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        val bar = ui.column(16, 0).apply { setBackgroundColor(ui.background); addView(start, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)) }
        val root = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        // Сверху место под шапку с волнами: её рисует заставка.
        root.addView(View(activity), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, IntroView.contentTop(activity)))
        root.addView(frame, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        refresh()
        // Поверх: заставка, потом она остаётся шапкой; пока идёт, содержимое проявляется в конце.
        root.alpha = if (IntroView.willPlay(activity)) 0f else 1f
        val screen = FrameLayout(activity)
        screen.addView(root, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        screen.addView(IntroView(activity, ui) { p -> root.alpha = ((p - 0.55f) / 0.45f).coerceIn(0f, 1f) },
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        return screen
    }

    override fun refresh() {
        val ready = app.models.isReady
        start.isEnabled = ready
        start.alpha = if (ready) 1f else 0.4f
        steps.removeAllViews()
        steps.addView(step(1, tr("Выбери и скачай модель"), ready,
            tr("Нужна один раз, дальше всё работает без интернета. Потом модель можно поменять в настройках.")) { body -> modelStep(body) })
        val mic = Dictation.hasPermission(activity)
        steps.addView(step(2, tr("Разреши микрофон"), mic, tr("Чтобы записывать твою речь.")) { body ->
            body.addView(ui.button(tr("Разрешить")) { activity.requestMicrophone() })
        })
        val enabled = activity.isKeyboardEnabled()
        val current = enabled && activity.isKeyboardCurrent()
        steps.addView(step(3, tr("Включи клавиатуру"), current,
            if (enabled) tr("Клавиатура включена. Осталось выбрать её текущей: так она появится в чатах. Можно и позже.")
            else tr("Чтобы диктовать прямо в чатах. Открой настройки, включи «Хатшы», потом выбери её текущей клавиатурой. Можно и позже.")) { body ->
            if (!enabled) body.addView(ui.button(tr("Открыть настройки Android")) { activity.openKeyboardSettings() })
            else body.addView(ui.button(tr("Выбрать клавиатуру")) { activity.pickKeyboard() })
        })
    }

    private fun modelStep(body: LinearLayout) {
        val downloading = app.models.downloading
        if (downloading != null) {
            body.addView(ui.label(downloading.title + ", " + fileSize(downloading.totalSize), 15f, ui.text, true))
            body.addView(ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000; progress = (app.models.progress * 1000).toInt()
            })
            if (app.models.isWaitingForWifi) body.addView(ui.label(tr("Жду Wi-Fi"), 13f, ui.secondary))
            body.addView(ui.button(tr("Остановить")) { app.models.cancel() })
            return
        }
        for (kind in ModelKind.values()) {
            if (!ModelKind.isSupported(kind, activity)) continue
            val mark = if (choice == kind) "● " else "○ "
            val title = mark + kind.title + (if (kind == ModelKind.default) " · " + tr("Советуем") else "")
            val row = ui.column(0, 2).apply {
                addView(ui.label(title, 16f, ui.text, true))
                addView(ui.label(fileSize(kind.totalSize) + ". " + kind.summary, 13f, ui.secondary))
                isSelected = choice == kind
                background = ui.actionSurface(if (isSelected) ui.tint else ui.background, 16)
                setPadding(ui.dp(12), ui.dp(12), ui.dp(12), ui.dp(12))
                minimumHeight = ui.dp(64)
                setOnClickListener { choice = kind; refresh() }
            }
            body.addView(row)
        }
        app.models.error?.let { body.addView(ui.label(it, 13f, ui.danger)) }
        body.addView(ui.button(tr("Скачать, %s", fileSize(choice.totalSize)), primary = true) { activity.startDownload(choice) })
    }

    private fun step(number: Int, title: String, done: Boolean, text: String, actions: (LinearLayout) -> Unit): View {
        val mark = TextView(activity).apply {
            this.text = if (done) "✓" else number.toString()
            textSize = 20f
            gravity = Gravity.CENTER
            setTypeface(null, android.graphics.Typeface.BOLD)
            setTextColor(if (done) 0xFF2E9E4F.toInt() else ui.voice)
            contentDescription = if (done) tr("Готово") else tr("Шаг %d", number)
        }
        val body = ui.column(0, 8)
        body.addView(ui.label(title, 17f, ui.text, true))
        if (!done) {
            body.addView(ui.label(text, 14f, ui.secondary))
            actions(body)
        }
        val row = LinearLayout(activity).apply { orientation = LinearLayout.HORIZONTAL }
        row.addView(mark, LinearLayout.LayoutParams(ui.dp(32), ViewGroup.LayoutParams.WRAP_CONTENT))
        row.addView(body, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        return ui.card(row)
    }
}
