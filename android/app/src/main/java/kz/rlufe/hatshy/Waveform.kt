package kz.rlufe.hatshy

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.View

/** Громкость голоса за последние секунды. */
class Waveform(context: Context, private val color: Int) : View(context) {
    private val levels = FloatArray(32)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = this@Waveform.color; strokeCap = Paint.Cap.ROUND }

    fun push(level: Float) {
        System.arraycopy(levels, 1, levels, 0, levels.size - 1)
        levels[levels.size - 1] = level
        invalidate()
    }

    fun clear() { levels.fill(0f); invalidate() }

    override fun onDraw(canvas: Canvas) {
        val step = width.toFloat() / levels.size
        paint.strokeWidth = step * 0.5f
        for ((i, v) in levels.withIndex()) {
            val h = maxOf(height * 0.08f, height * v)
            val x = step * (i + 0.5f)
            canvas.drawLine(x, (height - h) / 2, x, (height + h) / 2, paint)
        }
    }
}
