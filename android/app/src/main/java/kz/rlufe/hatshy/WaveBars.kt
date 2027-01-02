package kz.rlufe.hatshy

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.MotionEvent
import android.view.View

/** Звук записи столбиками, как на iOS: прослушанное оранжевое, остальное голубое; касание и движение пальца перематывают. */
class WaveBars(context: Context, private val played: Int, private val rest: Int, private val onSeek: (Double) -> Unit) : View(context) {
    var levels = FloatArray(44)
        set(value) { field = value; invalidate() }
    var progress = 0.0
        set(value) { field = value.coerceIn(0.0, 1.0); invalidate() }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()

    override fun onDraw(canvas: Canvas) {
        val count = levels.size
        val step = width.toFloat() / count
        val barWidth = maxOf(resources.displayMetrics.density * 2, step * 0.55f)
        for (i in 0 until count) {
            val h = maxOf(barWidth, height * levels[i])
            val x = (i + 0.5f) * step
            rect.set(x - barWidth / 2, (height - h) / 2, x + barWidth / 2, (height + h) / 2)
            paint.color = if ((i + 0.5) / count <= progress) played else rest
            canvas.drawRoundRect(rect, barWidth / 2, barWidth / 2, paint)
        }
        paint.color = android.graphics.Color.WHITE
        paint.strokeWidth = 2 * resources.displayMetrics.density
        val playhead = progress.toFloat() * width
        canvas.drawLine(playhead, 0f, playhead, height.toFloat(), paint)
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.action) {
            MotionEvent.ACTION_DOWN -> parent?.requestDisallowInterceptTouchEvent(true)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> parent?.requestDisallowInterceptTouchEvent(false)
        }
        if (e.action == MotionEvent.ACTION_DOWN || e.action == MotionEvent.ACTION_MOVE || e.action == MotionEvent.ACTION_UP) {
            val at = (e.x / width).toDouble().coerceIn(0.0, 1.0)
            progress = at
            onSeek(at)
        }
        return true
    }
}
