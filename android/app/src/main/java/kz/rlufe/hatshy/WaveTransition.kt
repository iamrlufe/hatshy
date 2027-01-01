package kz.rlufe.hatshy

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.view.MotionEvent
import android.view.View
import android.view.animation.LinearInterpolator
import kotlin.math.PI
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Переход между экранами: три волны проходят по диагонали снизу слева вверх вправо и закрывают экран,
 * в этот момент содержимое меняется ([onCovered]), потом волны уходят дальше и открывают новый экран.
 * Если анимации отключены, вид не создаётся, содержимое меняется сразу (см. MainActivity.transition).
 */
class WaveTransition(context: Context, private val ui: Ui, private val onCovered: () -> Unit, private val onFinished: () -> Unit) : View(context) {
    private val colors = intArrayOf(0xFFFF8A1F.toInt(), 0xFF1A4A9C.toInt(), 0xFF0B2559.toInt())
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val path = Path()
    private var progress = 0f
    private var covered = false

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 460
            interpolator = LinearInterpolator()
            addUpdateListener {
                progress = it.animatedValue as Float
                if (progress >= 0.5f && !covered) { covered = true; onCovered() }
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: Animator) { if (!covered) { covered = true; onCovered() }; onFinished() }
            })
            start()
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean = true

    private fun smooth(x: Float) = x * x * (3 - 2 * x)

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        if (w <= 0f) return
        val length = hypot(w, h)
        val amp = ui.dp(22).toFloat()
        val span = length + 4 * amp
        val left = w / 2 - length / 2 - 2 * amp
        canvas.save()
        canvas.rotate(-45f, w / 2, h / 2)
        val closing = progress < 0.5f
        val p = smooth(if (closing) progress * 2 else (progress - 0.5f) * 2)
        for (i in colors.indices) {
            // Закрывая, первой идёт оранжевая, следом синие; открывая, уходят в обратном порядке.
            val q = if (closing) (p * 1.2f - i * 0.1f).coerceIn(0f, 1f) else (p * 1.2f - (2 - i) * 0.1f).coerceIn(0f, 1f)
            if (closing && q <= 0f) continue
            val edge = left + q * span
            path.reset()
            val top = h / 2 - length / 2; val bottom = h / 2 + length / 2
            val steps = 28
            if (closing) {
                path.moveTo(left - amp, top)
                for (k in 0..steps) {
                    val y = top + (bottom - top) * k / steps
                    path.lineTo(edge + amp * sin(y / ui.dp(60).toFloat() + i).toFloat(), y)
                }
                path.lineTo(left - amp, bottom)
            } else {
                path.moveTo(left + span + amp, top)
                for (k in 0..steps) {
                    val y = top + (bottom - top) * k / steps
                    path.lineTo(edge + amp * sin(y / ui.dp(60).toFloat() + i).toFloat(), y)
                }
                path.lineTo(left + span + amp, bottom)
            }
            path.close()
            paint.color = colors[i]
            canvas.drawPath(path, paint)
        }
        canvas.restore()
    }
}
