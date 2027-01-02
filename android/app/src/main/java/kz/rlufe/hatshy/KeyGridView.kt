package kz.rlufe.hatshy

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import kz.rlufe.hatshy.core.KeyPicker

/**
 * Клавиши. Касания разбираются здесь, а не в кнопках: при быстром наборе двумя пальцами следующая клавиша
 * нажимается раньше, чем отпущена предыдущая. Порт Keyboard/KeyGrid.swift.
 */
class KeyGridView(context: Context) : View(context) {
    private class KeyCell(val key: Key, val width: Float) {
        val frame = RectF()
        var capWidth: Float? = null
        var isPressed = false
        var isAlternate = false
        /** Долгое нажатие уже сработало: при отпускании обычное нажатие не нужно. */
        var isLongDone = false
    }

    var onKey: (Key, String) -> Unit = { _, _ -> }
    var shift = ShiftState.OFF
        set(value) { if (field != value) { field = value; invalidate() } }
    var isSymbols = false
        set(value) { if (field != value) { field = value; rebuild() } }
    /** Раскладка букв: казахская или английская. */
    var language = KeyLanguage.KAZAKH
        set(value) { if (field != value) { field = value; rebuild() } }
    /** Долгое нажатие на глобус: выбор другой клавиатуры. */
    var onGlobeLong: () -> Unit = {}
    var hasGlobe = true
        set(value) { if (field != value) { field = value; rebuild() } }
    /** Подпись клавиши ввода: «Найти», «Отправить» и так далее. */
    var enterLabel = "⏎"
        set(value) { if (field != value) { field = value; invalidate() } }
    /** Вероятность следующей буквы: помогает при касании на границе клавиш. */
    var likely: Map<Char, Double> = emptyMap()
    var isDark = false
        set(value) { if (field != value) { field = value; invalidate() } }

    private val density = resources.displayMetrics.density
    private var rows: List<List<KeyCell>> = emptyList()
    private var picker = KeyPicker(emptyList(), density)
    private val presses = HashMap<Int, KeyCell>()
    private val order = ArrayList<Int>()
    private val handler = Handler(Looper.getMainLooper())
    private var lastShiftTap = 0L
    private var holdRunnable: Runnable? = null
    private var repeatRunnable: Runnable? = null
    private val topInset = 8 * density

    /** Сколько места над сеткой можно занять увеличенной буквой (полоса подсказок над клавишами). */
    var headroom = 0f
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private var popup: Pair<String, KeyCell>? = null

    init { rebuild() }

    private fun keys(letters: String, alternates: Map<Char, String> = emptyMap()): List<Key> = letters.map { Key.Text(it.toString(), alternates[it]) }

    private fun layout(): List<List<Key>> {
        val globe = if (hasGlobe) listOf(Key.Globe) else emptyList()
        val isEnglish = language == KeyLanguage.ENGLISH
        // В английском апостроф (don't, I'm) на своей клавише.
        val apostrophe = if (isEnglish && !isSymbols) listOf<Key>(Key.Text("'", "\"")) else emptyList()
        val bottom = listOf<Key>(Key.Page) + globe + apostrophe + listOf(Key.Text(",", "!"), Key.Space, Key.Text(".", "?"), Key.Enter)
        if (isSymbols) return listOf(
            keys("1234567890"),
            if (isEnglish) keys("-/:;()$&@\"", mapOf('-' to "—", '/' to "\\", '(' to "<", ')' to ">", '$' to "₸", '&' to "|", '"' to "„"))
            else keys("-/:;()₸&@\"", mapOf('-' to "—", '/' to "\\", '(' to "<", ')' to ">", '₸' to "$", '&' to "|", '"' to "„")),
            keys("[]{}#%^*+=", mapOf('#' to "~", '*' to "•", '=' to "≈")),
            (if (isEnglish) keys("?!'£_«»…", mapOf('£' to "€", '\'' to "`")) else keys("?!'№_«»…", mapOf('№' to "€", '\'' to "`"))) + listOf(Key.Delete),
            bottom)
        if (isEnglish) return listOf(
            keys("qwertyuiop"),
            keys("asdfghjkl"),
            listOf<Key>(Key.Shift) + keys("zxcvbnm") + listOf(Key.Delete),
            bottom)
        return listOf(
            keys("әіңғүұқөһ"),
            keys("йцукенгшщзх", mapOf('е' to "ё")),
            keys("фывапролджэ"),
            listOf<Key>(Key.Shift) + keys("ячсмитьбю", mapOf('ь' to "ъ")) + listOf(Key.Delete),
            bottom)
    }

    /** Сколько обычных клавиш в самом длинном ряду букв. */
    private val letterUnits get() = if (language == KeyLanguage.ENGLISH) 10 else 11

    private fun width(key: Key) = when (key) {
        Key.Shift, Key.Delete -> if (language == KeyLanguage.ENGLISH && !isSymbols) 1.5f else 1f
        is Key.Text -> 1f
        Key.Page -> if (language == KeyLanguage.ENGLISH && !isSymbols) 1.5f else 1.3f
        Key.Globe -> if (language == KeyLanguage.ENGLISH && !isSymbols) 1.1f else 1.3f
        Key.Space -> if (language == KeyLanguage.ENGLISH && !isSymbols) 4.0f else 4.6f
        Key.Enter -> if (language == KeyLanguage.ENGLISH && !isSymbols) 1.8f else 2f
    }

    private fun rebuild() {
        cancelTouches()
        rows = layout().map { row -> row.map { KeyCell(it, width(it)) } }
        // Размер окна не менялся, поэтому onSizeChanged не вызовется: рамки клавиш считаем здесь.
        layoutKeys()
        requestLayout()
        invalidate()
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthSpec), (topInset + 5 * 50 * density).toInt())
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) = layoutKeys()

    private fun layoutKeys() {
        if (rows.isEmpty() || width == 0) return
        val rowHeight = (height - topInset) / rows.size
        // Ширина обычной клавиши по самому длинному ряду, чтобы буквы стояли ровно.
        val side = 3 * density
        val unit = (width - 2 * side) / letterUnits
        for ((index, row) in rows.withIndex()) {
            val total = row.sumOf { it.width.toDouble() }.toFloat()
            val isStretched = isSymbols || row.any { it.key !is Key.Text } && index == rows.size - 1 || total < letterUnits - 0.01f
            val w = if (isStretched) (width - 2 * side) / total else unit
            // Короткий ряд букв (казахский): зона нажатия на всю ячейку, а видимая клавиша как у остальных.
            val isShortLetters = isStretched && !isSymbols && row.all { it.key is Key.Text }
            var x = side
            for (cell in row) {
                cell.capWidth = if (isShortLetters) cell.width * unit else null
                cell.frame.set(x, topInset + index * rowHeight, x + cell.width * w, topInset + (index + 1) * rowHeight)
                x += cell.width * w
            }
        }
        picker = KeyPicker(rows.flatten().map { c ->
            val k = c.key
            val letter = (k as? Key.Text)?.text?.firstOrNull()?.takeIf { it.isLetter() }
            KeyPicker.Target(c.frame.left, c.frame.top, c.frame.right, c.frame.bottom, letter)
        }, density)
    }

    // Рисование

    private fun light() = if (isDark) 0xFF334762.toInt() else 0xFFFFFFFF.toInt()
    private fun dark() = if (isDark) 0xFF21314A.toInt() else 0xFFCDDCF5.toInt()
    private fun label() = if (isDark) 0xFFFFFFFF.toInt() else 0xFF11223E.toInt()

    private fun output(cell: KeyCell): String {
        val k = cell.key as? Key.Text ?: return ""
        val value = if (cell.isAlternate) k.alternate ?: k.text else k.text
        return if (shift == ShiftState.OFF) value else value.uppercase()
    }

    private fun caption(cell: KeyCell): String = when (cell.key) {
        is Key.Text -> output(cell)
        Key.Shift -> if (shift == ShiftState.LOCKED) "⇪" else "⇧"
        Key.Delete -> "⌫"
        Key.Globe -> "🌐"
        Key.Page -> if (!isSymbols) "123" else if (language == KeyLanguage.ENGLISH) "ABC" else "АӘБ"
        Key.Space -> if (language == KeyLanguage.ENGLISH) "English" else "Қазақша"
        Key.Enter -> enterLabel
    }

    override fun onDraw(canvas: Canvas) {
        for (cell in rows.flatten()) {
            val f = cell.frame
            var cap = RectF(f.left + 2.5f * density, f.top + 4 * density, f.right - 2.5f * density, f.bottom - 4 * density)
            cell.capWidth?.let { cw -> if (cw - 5 * density < cap.width()) cap = RectF(f.centerX() - (cw - 5 * density) / 2, cap.top, f.centerX() + (cw - 5 * density) / 2, cap.bottom) }
            val isLight = when (cell.key) { is Key.Text, Key.Space -> true; Key.Shift -> shift != ShiftState.OFF; else -> false }
            paint.color = if (isLight != cell.isPressed) light() else dark()
            canvas.drawRoundRect(cap, 10 * density, 10 * density, paint)
            text.color = label()
            val k = cell.key
            text.textSize = (if (k is Key.Text) 23f else if (k is Key.Space || k is Key.Page) 16f else 20f) * density
            text.typeface = Typeface.DEFAULT
            val y = cap.centerY() - (text.descent() + text.ascent()) / 2
            if (k == Key.Globe) Glyph.draw(canvas, cap, Glyph.Kind.GLOBE, label(), inset = 0.28f)
            else if (k == Key.Enter && enterLabel == "🔍") Glyph.draw(canvas, cap, Glyph.Kind.SEARCH, label(), inset = 0.3f)
            else if (k == Key.Enter && enterLabel == "➤") Glyph.draw(canvas, cap, Glyph.Kind.SEND, label(), inset = 0.3f)
            else {
                // Подпись не шире клавиши: на узком экране «123» и «English» уменьшаются.
                val caption = caption(cell)
                if (k !is Key.Text) while (text.textSize > 10 * density && text.measureText(caption) > cap.width() - 6 * density) text.textSize -= density
                canvas.drawText(caption, cap.centerX(), cap.centerY() - (text.descent() + text.ascent()) / 2, text)
            }
            if (k is Key.Text && k.alternate != null) {
                text.textSize = 10 * density
                text.color = if (isDark) 0xFFBBBBBB.toInt() else 0xFF666666.toInt()
                canvas.drawText(k.alternate, cap.right - 8 * density, cap.top + 11 * density, text)
            }
        }
        popup?.let { (label, cell) ->
            val w = maxOf(cell.frame.width() + 28 * density, 56 * density)
            val h = minOf(54 * density, cell.frame.top + headroom - density).coerceAtLeast(20 * density)
            val left = (cell.frame.centerX() - w / 2).coerceIn(2 * density, width - w - 2 * density)
            val box = RectF(left, cell.frame.top - h, left + w, cell.frame.top)
            paint.color = light()
            paint.setShadowLayer(4 * density, 0f, density, 0x4D000000)
            canvas.drawRoundRect(box, 12 * density, 12 * density, paint)
            paint.clearShadowLayer()
            text.color = label()
            text.textSize = 34 * density
            canvas.drawText(label, box.centerX(), box.centerY() - (text.descent() + text.ascent()) / 2, text)
        }
    }

    // Касания

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                val i = e.actionIndex
                down(e.getPointerId(i), e.getX(i), e.getY(i))
            }
            MotionEvent.ACTION_MOVE -> for (i in 0 until e.pointerCount) move(e.getPointerId(i), e.getX(i), e.getY(i))
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> finish(e.getPointerId(e.actionIndex))
            MotionEvent.ACTION_CANCEL -> cancelTouches()
        }
        return true
    }

    private fun cellAt(x: Float, y: Float, likely: Map<Char, Double>): KeyCell? = picker.pick(x, y, likely)?.let { rows.flatten()[it] }

    private fun down(id: Int, x: Float, y: Float) {
        for (earlier in order.toList()) finish(earlier)
        val cell = cellAt(x, y, likely) ?: return
        feedback(cell.key)
        when (cell.key) {
            Key.Shift -> tapShift()
            Key.Delete -> { press(id, cell); commit(cell); startRepeating(cell) }
            else -> press(id, cell)
        }
    }

    private fun move(id: Int, x: Float, y: Float) {
        val old = presses[id] ?: return
        if (old.key !is Key.Text) return
        val index = rows.flatten().indexOf(old)
        if (!picker.hasLeft(index, x, y)) return
        val new = cellAt(x, y, emptyMap()) ?: return
        if (new === old || new.key !is Key.Text) return
        old.isPressed = false
        press(id, new)
    }

    private fun press(id: Int, cell: KeyCell) {
        if (presses.put(id, cell) == null) order.add(id)
        cell.isPressed = true
        holdRunnable?.let { handler.removeCallbacks(it) }
        if (cell.key == Key.Globe) {
            holdRunnable = Runnable {
                if (presses[id] === cell) { cell.isLongDone = true; feedback(Key.Globe); onGlobeLong(); invalidate() }
            }.also { handler.postDelayed(it, 450) }
        }
        val k = cell.key as? Key.Text
        if (k != null) {
            popup = output(cell) to cell
            val alt = k.alternate
            if (alt != null) {
                holdRunnable = Runnable {
                    if (presses[id] === cell) { cell.isAlternate = true; popup = alt to cell; invalidate() }
                }.also { handler.postDelayed(it, 500) }
            }
        }
        invalidate()
    }

    private fun finish(id: Int) {
        order.remove(id)
        val cell = presses.remove(id) ?: return
        if (cell.key != Key.Delete && !cell.isLongDone) commit(cell)
        release(cell)
    }

    private fun release(cell: KeyCell) {
        cell.isPressed = false
        cell.isAlternate = false
        cell.isLongDone = false
        holdRunnable?.let { handler.removeCallbacks(it) }
        repeatRunnable?.let { handler.removeCallbacks(it) }
        popup = null
        invalidate()
    }

    fun cancelTouches() {
        presses.values.toList().forEach { release(it) }
        presses.clear()
        order.clear()
    }

    private fun commit(cell: KeyCell) {
        if (cell.key == Key.Shift) return tapShift()
        onKey(cell.key, output(cell))
    }

    private fun tapShift() {
        val now = System.currentTimeMillis()
        val isDouble = now - lastShiftTap < 350
        lastShiftTap = now
        shift = if (isDouble) ShiftState.LOCKED else if (shift == ShiftState.OFF) ShiftState.ON else ShiftState.OFF
    }

    private fun startRepeating(cell: KeyCell) {
        repeatRunnable?.let { handler.removeCallbacks(it) }
        val tick = object : Runnable {
            override fun run() {
                feedback(cell.key)
                commit(cell)
                handler.postDelayed(this, 90)
            }
        }
        repeatRunnable = tick
        handler.postDelayed(tick, 450)
    }

    var feedbackHandler: (Key) -> Unit = {}
    private fun feedback(key: Key) = feedbackHandler(key)
}
