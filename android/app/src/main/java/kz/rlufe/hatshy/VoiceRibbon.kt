package kz.rlufe.hatshy

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.view.View

/** Фирменная волна за микрофоном. Во время записи её заменяет измеренный уровень сигнала. */
class VoiceRibbon(private val ui: Ui) : View(ui.context) {
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val lines = List(28) { i ->
        val t = i / 27f
        Path().apply {
            moveTo(-12f, -11 + 24 * t)
            cubicTo(21f, -12 + 25 * t, 30 + 5 * t, 47 - 68 * t, 57 + 15 * t, 18 - 47 * t)
            cubicTo(89 + 7 * t, -15 - 103 * t, 109 - 6 * t, -81 + 145 * t, 128 + 19 * t, -5 + 33 * t)
            cubicTo(158f, 85 - 86 * t, 173f, -39 + 30 * t, 195f, 0f)
        }
    }

    override fun onDraw(canvas: Canvas) {
        for (side in 0..1) {
            canvas.save()
            canvas.translate(if (side == 0) 0f else width.toFloat(), height / 2f)
            canvas.scale(width / (if (side == 0) 390f else -390f), height / 126f)
            stroke.color = if (side == 0) ui.accent else ui.flame
            lines.forEachIndexed { i, path ->
                stroke.alpha = 36 + 7 * i
                stroke.strokeWidth = 0.65f + i * 0.018f
                canvas.drawPath(path, stroke)
            }
            canvas.restore()
        }
    }
}
