package kz.rlufe.hatshy

import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.drawable.Drawable

/** Однотонные значки вместо цветных эмодзи. Рисуются по размеру области и берут цвет темы. */
class Glyph(val kind: Kind, var color: Int, private val inset: Float = 0.18f) : Drawable() {
    enum class Kind { MIC, GLOBE, PLAY, PAUSE, STOP, SPEAKER, SEARCH, SEND, LIST, SLIDERS }

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun draw(canvas: Canvas) = draw(canvas, bounds, kind, color, paint, inset)

    override fun setAlpha(alpha: Int) { paint.alpha = alpha }
    override fun setColorFilter(filter: ColorFilter?) { paint.colorFilter = filter }
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT

    companion object {
        /** Рисует значок в прямоугольнике [area] (квадрат по меньшей стороне). */
        fun draw(canvas: Canvas, area: android.graphics.Rect, kind: Kind, color: Int, paint: Paint = Paint(Paint.ANTI_ALIAS_FLAG), inset: Float = 0f) {
            draw(canvas, RectF(area), kind, color, paint, inset)
        }

        fun draw(canvas: Canvas, area: RectF, kind: Kind, color: Int, paint: Paint = Paint(Paint.ANTI_ALIAS_FLAG), inset: Float = 0f) {
            val side = minOf(area.width(), area.height()) * (1 - 2 * inset)
            val left = area.centerX() - side / 2
            val top = area.centerY() - side / 2
            fun x(v: Float) = left + v * side
            fun y(v: Float) = top + v * side
            val alpha = paint.alpha
            paint.color = color
            paint.alpha = alpha
            val stroke = side * 0.085f
            when (kind) {
                Kind.MIC -> {
                    paint.style = Paint.Style.FILL
                    canvas.drawRoundRect(RectF(x(0.34f), y(0.02f), x(0.66f), y(0.58f)), side * 0.16f, side * 0.16f, paint)
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke
                    paint.strokeCap = Paint.Cap.ROUND
                    canvas.drawArc(RectF(x(0.2f), y(0.3f), x(0.8f), y(0.8f)), 0f, 180f, false, paint)
                    canvas.drawLine(x(0.5f), y(0.8f), x(0.5f), y(0.97f), paint)
                    canvas.drawLine(x(0.34f), y(0.97f), x(0.66f), y(0.97f), paint)
                }
                Kind.GLOBE -> {
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke * 0.8f
                    paint.strokeCap = Paint.Cap.ROUND
                    canvas.drawCircle(x(0.5f), y(0.5f), side * 0.47f, paint)
                    canvas.drawOval(RectF(x(0.27f), y(0.03f), x(0.73f), y(0.97f)), paint)
                    canvas.drawLine(x(0.03f), y(0.5f), x(0.97f), y(0.5f), paint)
                    val north = Path().apply { moveTo(x(0.09f), y(0.28f)); quadTo(x(0.5f), y(0.36f), x(0.91f), y(0.28f)) }
                    val south = Path().apply { moveTo(x(0.09f), y(0.72f)); quadTo(x(0.5f), y(0.64f), x(0.91f), y(0.72f)) }
                    canvas.drawPath(north, paint)
                    canvas.drawPath(south, paint)
                }
                Kind.PLAY -> {
                    paint.style = Paint.Style.FILL
                    val p = Path().apply { moveTo(x(0.22f), y(0.08f)); lineTo(x(0.92f), y(0.5f)); lineTo(x(0.22f), y(0.92f)); close() }
                    canvas.drawPath(p, paint)
                }
                Kind.PAUSE -> {
                    paint.style = Paint.Style.FILL
                    canvas.drawRoundRect(RectF(x(0.18f), y(0.1f), x(0.42f), y(0.9f)), side * 0.05f, side * 0.05f, paint)
                    canvas.drawRoundRect(RectF(x(0.58f), y(0.1f), x(0.82f), y(0.9f)), side * 0.05f, side * 0.05f, paint)
                }
                Kind.SPEAKER -> {
                    paint.style = Paint.Style.FILL
                    val cone = Path().apply {
                        moveTo(x(0.05f), y(0.38f)); lineTo(x(0.25f), y(0.38f)); lineTo(x(0.5f), y(0.15f))
                        lineTo(x(0.5f), y(0.85f)); lineTo(x(0.25f), y(0.62f)); lineTo(x(0.05f), y(0.62f)); close()
                    }
                    canvas.drawPath(cone, paint)
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke
                    paint.strokeCap = Paint.Cap.ROUND
                    canvas.drawArc(RectF(x(0.42f), y(0.33f), x(0.76f), y(0.67f)), -50f, 100f, false, paint)
                    canvas.drawArc(RectF(x(0.36f), y(0.15f), x(0.92f), y(0.85f)), -50f, 100f, false, paint)
                }
                Kind.SEARCH -> {
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke * 1.2f
                    paint.strokeCap = Paint.Cap.ROUND
                    canvas.drawCircle(x(0.42f), y(0.42f), side * 0.32f, paint)
                    canvas.drawLine(x(0.66f), y(0.66f), x(0.94f), y(0.94f), paint)
                }
                Kind.SEND -> {
                    paint.style = Paint.Style.FILL
                    val plane = Path().apply { moveTo(x(0.05f), y(0.08f)); lineTo(x(0.97f), y(0.5f)); lineTo(x(0.05f), y(0.92f)); lineTo(x(0.22f), y(0.5f)); close() }
                    canvas.drawPath(plane, paint)
                }
                Kind.LIST -> {
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke * 1.1f
                    paint.strokeCap = Paint.Cap.ROUND
                    for (row in listOf(0.2f, 0.5f, 0.8f)) {
                        canvas.drawLine(x(0.08f), y(row), x(0.16f), y(row), paint)
                        canvas.drawLine(x(0.34f), y(row), x(0.94f), y(row), paint)
                    }
                }
                Kind.SLIDERS -> {
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = stroke * 1.1f
                    paint.strokeCap = Paint.Cap.ROUND
                    for ((row, knob) in listOf(0.2f to 0.68f, 0.5f to 0.32f, 0.8f to 0.62f)) {
                        paint.style = Paint.Style.STROKE
                        canvas.drawLine(x(0.06f), y(row), x(0.94f), y(row), paint)
                        paint.style = Paint.Style.FILL
                        canvas.drawCircle(x(knob), y(row), side * 0.12f, paint)
                    }
                }
                Kind.STOP -> {
                    paint.style = Paint.Style.FILL
                    canvas.drawRoundRect(RectF(x(0.12f), y(0.12f), x(0.88f), y(0.88f)), side * 0.14f, side * 0.14f, paint)
                }
            }
        }
    }
}
