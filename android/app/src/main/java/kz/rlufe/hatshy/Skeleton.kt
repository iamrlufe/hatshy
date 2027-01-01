package kz.rlufe.hatshy

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import android.view.animation.LinearInterpolator

/**
 * Заглушка на месте текста, пока идёт расшифровка: три серые строки, по ним слева направо бежит блик.
 * Если анимации отключены в системе, строки стоят без движения. Блик работает, только пока заглушку видно.
 */
class SkeletonView(context: Context, private val ui: Ui) : View(context) {
    private val base = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ui.secondary; alpha = 46 }
    private val shine = Paint(Paint.ANTI_ALIAS_FLAG)
    private val matrix = Matrix()
    private var gradient: LinearGradient? = null
    private var phase = 0f
    private var animator: ValueAnimator? = null
    private val rect = RectF()
    private val widths = floatArrayOf(1f, 0.92f, 0.6f)

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        setMeasuredDimension(getDefaultSize(0, widthSpec), ui.dp(widths.size * 28))
    }

    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        if (isVisible && IntroView.animationsOn(context)) start() else stop()
    }

    private fun start() {
        if (animator != null) return
        animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1300
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener { phase = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    private fun stop() { animator?.cancel(); animator = null }

    override fun onDetachedFromWindow() { stop(); super.onDetachedFromWindow() }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val band = w * 0.45f
        if (gradient == null || gradient!!.let { false }) {
            val edge = Color.argb(0, Color.red(ui.text), Color.green(ui.text), Color.blue(ui.text))
            val mid = Color.argb(70, Color.red(ui.text), Color.green(ui.text), Color.blue(ui.text))
            gradient = LinearGradient(0f, 0f, band, 0f, intArrayOf(edge, mid, edge), null, Shader.TileMode.CLAMP)
            shine.shader = gradient
        }
        matrix.setTranslate(phase * (w + band) - band, 0f)
        gradient!!.setLocalMatrix(matrix)
        val lineHeight = ui.dp(28).toFloat()
        val bar = ui.dp(16).toFloat()
        for ((i, fraction) in widths.withIndex()) {
            val top = i * lineHeight + (lineHeight - bar) / 2
            rect.set(0f, top, w * fraction, top + bar)
            canvas.drawRoundRect(rect, bar / 2, bar / 2, base)
            if (animator != null) canvas.drawRoundRect(rect, bar / 2, bar / 2, shine)
        }
    }
}
