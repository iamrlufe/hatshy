package kz.rlufe.hatshy

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.widget.LinearLayout
import android.widget.TextView
import kz.rlufe.hatshy.core.Suggester

/** Системная клавиатура «Хатшы»: казахская раскладка, подсказки, автокоррекция и диктовка с микрофона. */
class HatshyKeyboard : InputMethodService(), TypingHost {
    private lateinit var typing: Typing
    private lateinit var grid: KeyGridView
    private lateinit var suggestionViews: List<TextView>
    private lateinit var mic: TextView
    private lateinit var message: TextView
    private lateinit var root: LinearLayout
    private var dictation: Dictation? = null
    private var keyFeedback: KeyFeedback? = null
    private val main = Handler(Looper.getMainLooper())

    override val connection: InputConnection? get() = currentInputConnection
    override val editor: EditorInfo? get() = currentInputEditorInfo
    override var shift: ShiftState
        get() = if (::grid.isInitialized) grid.shift else ShiftState.OFF
        set(value) { if (::grid.isInitialized) grid.shift = value }

    private val isDark get() = Prefs.isDark(resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES)

    override fun onCreate() {
        super.onCreate()
        Prefs.init(this)
        typing = Typing(this, this)
    }

    override fun onCreateInputView(): View {
        val dark = isDark
        val background = if (dark) 0xFF142136.toInt() else 0xFFE4ECF8.toInt()
        val ink = if (dark) Color.WHITE else 0xFF11223E.toInt()
        root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(background); clipChildren = false; clipToPadding = false }
        val strip = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val d = resources.displayMetrics.density
        suggestionViews = List(3) { i ->
            TextView(this).apply {
                gravity = Gravity.CENTER
                textSize = 17f
                setTextColor(ink)
                maxLines = 1
                setOnClickListener { suggestionFor(i)?.let { s -> typing.choose(s) } }
            }.also { strip.addView(it, LinearLayout.LayoutParams(0, (48 * d).toInt(), 1f)) }
        }
        mic = TextView(this).apply {
            gravity = Gravity.CENTER
            this.background = android.graphics.drawable.GradientDrawable().apply {
                setColor(0xFFFF8A1F.toInt())
                cornerRadius = 16f * d
            }
            setTextColor(0xFF102447.toInt())
            foreground = Glyph(Glyph.Kind.MIC, 0xFF102447.toInt(), 0.22f)
            contentDescription = tr("Диктовать")
            setOnClickListener { toggleDictation() }
        }
        strip.addView(mic, LinearLayout.LayoutParams((48 * d).toInt(), (48 * d).toInt()).apply {
            marginEnd = (6 * d).toInt()
        })
        message = TextView(this).apply {
            textSize = 13f
            setTextColor(if (dark) 0xFFBBBBBB.toInt() else 0xFF444444.toInt())
            gravity = Gravity.CENTER
            visibility = View.GONE
            setOnClickListener { if (!Dictation.hasPermission(this@HatshyKeyboard)) openApp() }
        }
        grid = KeyGridView(this).apply {
            isDark = dark
            hasGlobe = true
            headroom = 52 * d
            language = typing.language
            onGlobeLong = { showKeyboardPicker() }
            onKey = { key, out -> typing.press(key, out) }
            feedbackHandler = { feedback(it) }
        }
        root.addView(strip, ViewGroup.LayoutParams.MATCH_PARENT, (52 * d).toInt())
        root.addView(message, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        root.addView(grid, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        // Окно рисуется под жестовой полосой: поднимаем клавиши над ней.
        root.setOnApplyWindowInsetsListener { v, insets ->
            val bottom = if (Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.navigationBars()).bottom
            } else {
                @Suppress("DEPRECATION") insets.systemWindowInsetBottom
            }
            // Значки «скрыть» и переключателя клавиатуры лежат на нижней кромке: оставляем им запас.
            v.setPadding(0, 0, 0, if (bottom > 0) bottom + (8 * resources.displayMetrics.density).toInt() else 0)
            insets
        }
        return root
    }

    private fun endSession() {
        val d = dictation
        dictation = null
        if (d?.isRecording == true) d.stop()
        if (::grid.isInitialized) {
            grid.cancelTouches()
            setMicIcon(false)
            showMessage(null)
        }
        if (::typing.isInitialized) typing.endInput()
    }

    override fun onStartInput(info: EditorInfo?, restarting: Boolean) {
        endSession()
        super.onStartInput(info, restarting)
    }

    override fun onFinishInput() {
        endSession()
        super.onFinishInput()
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (!::grid.isInitialized) return
        grid.isSymbols = false
        grid.language = typing.language
        grid.enterLabel = enterLabel(info)
        if (!restarting) grid.shift = ShiftState.OFF
        typing.refresh()
    }

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int, candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        // Курсор сдвинули пальцем: подсказки для нового места.
        if (::grid.isInitialized && dictation?.isRecording != true) typing.refresh()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        super.onFinishInputView(finishingInput)
        endSession()
    }

    override fun onDestroy() {
        keyFeedback?.release()
        keyFeedback = null
        endSession()
        if (::typing.isInitialized && Typing.current === typing) Typing.current = null
        super.onDestroy()
    }

    private fun enterLabel(info: EditorInfo?): String {
        if (info == null || info.imeOptions and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0) return "⏎"
        return when (info.imeOptions and EditorInfo.IME_MASK_ACTION) {
            EditorInfo.IME_ACTION_SEARCH -> "🔍"
            EditorInfo.IME_ACTION_SEND -> "➤"
            EditorInfo.IME_ACTION_GO -> "→"
            EditorInfo.IME_ACTION_NEXT -> "→|"
            EditorInfo.IME_ACTION_DONE -> "✓"
            else -> "⏎"
        }
    }

    // TypingHost

    override fun languageChanged(language: KeyLanguage) {
        if (::grid.isInitialized) grid.language = language
        typing.refresh()
    }

    override fun toggleSymbols() { grid.isSymbols = !grid.isSymbols }

    /** Долгое нажатие на глобус: окно выбора клавиатуры. */
    private fun showKeyboardPicker() {
        (getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).showInputMethodPicker()
    }

    override fun switchKeyboard() {
        if (Build.VERSION.SDK_INT < 28 || !switchToNextInputMethod(false)) {
            (getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).showInputMethodPicker()
        }
    }

    private fun setMicIcon(recording: Boolean) {
        val ink = 0xFF102447.toInt()
        mic.text = ""
        mic.contentDescription = if (recording) tr("Остановить запись") else tr("Диктовать")
        mic.foreground = Glyph(if (recording) Glyph.Kind.STOP else Glyph.Kind.MIC, ink, if (recording) 0.32f else 0.26f)
    }

    override fun sendEnter() {
        val info = currentInputEditorInfo
        val ic = currentInputConnection ?: return
        val action = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
        val noAction = (info?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_ENTER_ACTION != 0
        val multiline = (info?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
        if (!noAction && !multiline && action != EditorInfo.IME_ACTION_NONE && action != EditorInfo.IME_ACTION_UNSPECIFIED) {
            ic.performEditorAction(action)
        } else {
            ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
            ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
        }
    }

    override fun feedback(key: Key) {
        val f = keyFeedback ?: KeyFeedback(this).also { keyFeedback = it }
        f.tap(KeyFeedback.pitch(key), if (::grid.isInitialized) grid else null)
    }

    private fun suggestionFor(i: Int): Suggester.Suggestion? = typing.suggestions.getOrNull(i)

    override fun suggestionsChanged() {
        if (!::grid.isInitialized) return
        grid.likely = typing.likely
        for ((i, view) in suggestionViews.withIndex()) {
            val s = typing.suggestions.getOrNull(i)
            view.text = if (s is Suggester.Suggestion.Typed) (if (Prefs.language == Lang.EN) "“${s.text}”" else "«${s.text}»") else s?.text ?: ""
            val isFix = s != null && s.text == typing.correction
            view.setTextColor(when {
                isFix -> if (isDark) 0xFFA5C8FF.toInt() else 0xFF18468A.toInt()
                isDark -> Color.WHITE
                else -> 0xFF11223E.toInt()
            })
            view.setTypeface(null, if (isFix) Typeface.BOLD else Typeface.NORMAL)
            view.contentDescription = if (isFix) "${s?.text}. ${tr("Подставится по пробелу")}" else s?.text
        }
    }

    // Диктовка

    private fun showMessage(text: String?) {
        message.text = text ?: ""
        message.visibility = if (text.isNullOrEmpty()) View.GONE else View.VISIBLE
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun toggleDictation() {
        val current = dictation
        if (current != null) {
            if (current.isRecording) {
                current.stop()
                mic.foreground = null
                mic.text = "…"
            }
            return
        }
        if (!Dictation.hasPermission(this)) {
            showMessage(tr("Нужно разрешение на микрофон. Открой «Хатшы» и разреши его."))
            openApp()
            return
        }
        showMessage(null)
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(1, 0)?.toString() ?: ""
        val prefix = if (before.isNotEmpty() && !before.last().isWhitespace()) " " else ""
        lateinit var d: Dictation
        fun active() = dictation === d && currentInputConnection === ic
        d = Dictation(this,
            saveAudio = false,
            onLive = { _, full ->
                if (active() && full.isNotEmpty()) ic.setComposingText(prefix + full, 1)
            },
            onFinished = finished@{ phrase, _ ->
                if (dictation !== d) return@finished
                val sameField = active()
                dictation = null
                setMicIcon(false)
                if (!sameField) return@finished
                if (phrase.text.isEmpty()) {
                    ic.finishComposingText()
                    showMessage(tr("Речь не найдена."))
                } else if (!ic.commitText(prefix + phrase.text, 1)) {
                    showMessage(tr("Не удалось вставить текст. Повтори диктовку."))
                }
                typing.refresh()
            },
            onError = { text ->
                if (dictation === d) {
                    val sameField = active()
                    dictation = null
                    setMicIcon(false)
                    if (sameField) showMessage(text)
                }
            })
        dictation = d
        if (d.start()) setMicIcon(true)
    }
}
