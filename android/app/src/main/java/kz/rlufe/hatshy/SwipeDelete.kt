package kz.rlufe.hatshy

import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup

/** Красная полоса с подписью «Удалить», которая открывается на месте сдвинутой карточки. */
private class SwipeReveal(private val ui: Ui, private val label: String) : Drawable() {
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ui.danger }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFFFFFFFF.toInt(); textSize = ui.dp(16).toFloat() * ui.context.resources.configuration.fontScale.coerceAtMost(1.3f)
        typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER
    }
    private val rect = RectF()

    override fun draw(canvas: Canvas) {
        val b = bounds
        if (b.width() <= 0) return
        val r = ui.dp(22).toFloat()
        // Левый край скруглён, правый прижат к краю карточки.
        rect.set(b.left.toFloat(), b.top.toFloat(), b.right.toFloat() + r, b.bottom.toFloat())
        canvas.save(); canvas.clipRect(b)
        canvas.drawRoundRect(rect, r, r, fill)
        canvas.restore()
        val textWidth = ink.measureText(label)
        val room = b.width() - ui.dp(24)
        if (room >= textWidth) {
            val x = b.right - ui.dp(20) - textWidth / 2f
            val y = (b.top + b.bottom) / 2f - (ink.descent() + ink.ascent()) / 2f
            canvas.drawText(label, x, y, ink)
        }
    }

    override fun setAlpha(alpha: Int) {}
    override fun setColorFilter(filter: ColorFilter?) {}
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}

/**
 * Свайп карточки влево: под ней открывается красная полоса «Удалить». Если сдвинуть достаточно далеко и отпустить,
 * карточка уходит и вызывается [onDelete]; иначе возвращается на место. Короткое нажатие остаётся обычным.
 */
fun Ui.swipeToDelete(card: View, onDelete: (View) -> Unit) {
    var downX = 0f; var downY = 0f; var swiping = false
    var reveal: SwipeReveal? = null
    val slop = dp(12); val threshold = dp(96)
    fun place(v: View) {
        val r = reveal ?: return
        val tx = minOf(0f, v.translationX)
        r.setBounds((v.right + tx).toInt(), v.top, v.right, v.bottom)
    }
    fun drop(v: View) {
        reveal?.let { (v.parent as? ViewGroup)?.overlay?.remove(it) }
        reveal = null
    }
    card.setOnTouchListener { v, e ->
        when (e.action) {
            MotionEvent.ACTION_DOWN -> { downX = e.rawX; downY = e.rawY; swiping = false }
            MotionEvent.ACTION_MOVE -> {
                val dx = e.rawX - downX; val dy = e.rawY - downY
                if (!swiping && dx < -slop && Math.abs(dx) > Math.abs(dy) * 1.5f) {
                    swiping = true
                    v.parent?.requestDisallowInterceptTouchEvent(true); v.cancelPendingInputEvents(); v.isPressed = false
                    val r = SwipeReveal(this, tr("Удалить")); reveal = r
                    (v.parent as? ViewGroup)?.overlay?.add(r)
                }
                if (swiping) { v.translationX = minOf(0f, dx); place(v) }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (swiping) {
                    val done = e.action == MotionEvent.ACTION_UP && e.rawX - downX < -threshold
                    v.animate().translationX(if (done) -v.width.toFloat() else 0f).setDuration(150)
                        .setUpdateListener { place(v) }
                        .withEndAction { drop(v); if (done) onDelete(v) else v.translationX = 0f }.start()
                    swiping = false
                    return@setOnTouchListener true
                }
            }
        }
        swiping
    }
}
