package kz.rlufe.hatshy

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.Shader
import android.graphics.Typeface

/**
 * Знак «Хатшы» (волна и две линии, сетка значка приложения) с названием справа. Общий для заставки
 * первого запуска ([IntroView]) и короткой заставки холодного старта ([LaunchSplash]).
 */
class BrandMark {
    /** Размеры знака и названия для ширины экрана [w]: m — сторона знака, s — масштаб сетки, mh — высота. */
    class Metrics(val m: Float, val s: Float, val mh: Float, val gap: Float, val textWidth: Float) {
        val total get() = m + gap + textWidth
    }

    private val wave = Path().apply {
        moveTo(26f, 64f)
        cubicTo(34f, 64f, 31f, 36f, 39f, 36f)
        cubicTo(48f, 36f, 46f, 90f, 55f, 90f)
        cubicTo(64f, 90f, 62f, 46f, 70f, 46f)
        cubicTo(78f, 46f, 76f, 64f, 87f, 64f)
        lineTo(134f, 64f)
    }
    private val lines = Path().apply { moveTo(26f, 113f); lineTo(134f, 113f); moveTo(26f, 133f); lineTo(86f, 133f) }
    private val measure = PathMeasure(wave, false)
    private val trimmed = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    fun metrics(w: Float): Metrics {
        val m = w * 0.30f
        val s = m / 119f
        val mh = 108f * s
        paint.reset(); paint.isAntiAlias = true
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = mh * 0.6f
        return Metrics(m, s, mh, mh * 0.25f, paint.measureText(appName()))
    }

    /** Рисует от точки (0, 0): знак прорисован на [drawP] (0..1), название открыто на [reveal] (0..1). */
    fun draw(canvas: Canvas, k: Metrics, drawP: Float, reveal: Float) {
        if (drawP > 0f) {
            canvas.save()
            canvas.translate((5.5f - 26f) * k.s, (5.5f - 36f) * k.s)
            canvas.scale(k.s, k.s)
            paint.reset(); paint.isAntiAlias = true
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 11f
            paint.strokeCap = Paint.Cap.ROUND
            paint.strokeJoin = Paint.Join.ROUND
            paint.shader = LinearGradient(26f, 0f, 134f, 0f, Color.WHITE, FLAME, Shader.TileMode.CLAMP)
            trimmed.rewind()
            measure.getSegment(0f, measure.length * drawP, trimmed, true)
            canvas.drawPath(trimmed, paint)
            paint.shader = null
            paint.color = FLAME
            paint.alpha = (255 * drawP).toInt()
            canvas.drawPath(lines, paint)
            canvas.restore()
        }
        if (reveal > 0f) {
            paint.reset(); paint.isAntiAlias = true
            paint.typeface = Typeface.DEFAULT_BOLD
            paint.textSize = k.mh * 0.6f
            paint.color = Color.WHITE
            paint.alpha = (255 * reveal).toInt()
            canvas.save()
            canvas.clipRect(k.m + k.gap - 2f, -k.mh, k.m + k.gap + k.textWidth * reveal + 2f, k.mh * 2)
            canvas.drawText(appName(), k.m + k.gap, k.mh * 0.5f + paint.textSize * 0.35f, paint)
            canvas.restore()
        }
    }

    companion object {
        const val NAVY = 0xFF12397F.toInt()
        const val FLAME = 0xFFFF8A1F.toInt()
    }
}
