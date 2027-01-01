package kz.rlufe.hatshy

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.Shader
import android.graphics.Typeface
import android.provider.Settings
import android.view.MotionEvent
import android.view.View
import android.view.animation.LinearInterpolator
import kotlin.math.PI
import kotlin.math.sin

/**
 * Заставка первого запуска, нарисованная кодом, без файлов анимации.
 * 0,3–0,9 с знак «Хатшы» прорисовывается, до 1,3 с сдвигается влево и по буквам открывается название.
 * 1,7–3,3 с по диагонали из левого нижнего угла поднимаются слои-волны, знак с названием уменьшается
 * и уезжает в левый угол, снизу поднимается панель с волнистым краем. Потом остаётся только шапка
 * (верх экрана с волнами); всё, что ниже, принадлежит экрану под ней.
 * Проигрывается один раз за запуск приложения и не проигрывается, если анимации отключены в системе.
 */
class IntroView(context: Context, private val ui: Ui, private val onProgress: (Float) -> Unit) : View(context) {
    private val total = 3600f
    private var progress = if (willPlay(context)) 0f else 1f
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val path = Path()
    private val trimmed = Path()
    private val header = headerHeight(context)
    private var animator: ValueAnimator? = null

    // Знак в сетке значка приложения (ic_launcher_foreground): волна и две линии, штрих 11.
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

    private val navy = 0xFF12397F.toInt()
    private val flame = 0xFFFF8A1F.toInt()
    private val layerColors = intArrayOf(0xFF0B2559.toInt(), 0xFF1A4A9C.toInt(), 0xFF2F6BC7.toInt(), 0xFF5A93DD.toInt(), flame, 0xFFFFC489.toInt())

    private fun smooth(x: Float) = x * x * (3 - 2 * x)
    private fun lerp(a: Float, b: Float, t: Float) = a + (b - a) * t

    private fun eLin(): Float = ((progress * total - 1700f) / 1600f).coerceIn(0f, 1f)

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (progress >= 1f) { onProgress(1f); return }
        played = true
        animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = total.toLong()
            interpolator = LinearInterpolator()
            addUpdateListener { progress = it.animatedValue as Float; onProgress(eLin()); invalidate() }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: Animator) { progress = 1f; onProgress(1f); invalidate() }
            })
            start()
        }
    }

    override fun onDetachedFromWindow() {
        animator?.removeAllListeners()
        animator?.cancel()
        animator = null
        // Если окно закрыли посреди заставки, не показываем её снова.
        if (progress < 1f) { progress = 1f; onProgress(1f) }
        super.onDetachedFromWindow()
    }

    /** Пока идёт заставка, нажатия не пропускаем на экран под ней. */
    override fun onTouchEvent(event: MotionEvent): Boolean = progress < 1f

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val t = progress * total
        fun seg(a: Float, b: Float) = ((t - a) / (b - a)).coerceIn(0f, 1f)
        val e = eLin()
        val done = progress >= 1f

        canvas.save()
        // Когда заставка закончилась, рисуем только шапку: ниже неё видно экран.
        canvas.clipRect(0f, 0f, w, if (done) header + ui.dp(16) else h)
        paint.reset(); paint.isAntiAlias = true
        paint.color = navy
        canvas.drawRect(0f, 0f, w, h, paint)

        // Слои-волны поднимаются один за другим по диагонали и выпрямляются.
        for (i in layerColors.indices) {
            val lp = smooth(((e - i * 0.07f) / (1f - 0.07f * 5f)).coerceIn(0f, 1f))
            if (lp <= 0f) continue
            val yi = header * (0.16f + 0.12f * i)
            val rise = 1f - lp
            val amp = ui.dp(14) * (1f + rise * 1.5f)
            path.reset()
            val n = 24
            for (k in 0..n) {
                val x = w * k / n
                val y = yi + amp * sin(2.0 * PI * (x / w * 1.3f + i * 0.37f)).toFloat() +
                    rise * (h - yi + amp) + rise * h * 0.35f * (x / w)
                if (k == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            path.lineTo(w, h + ui.dp(60)); path.lineTo(0f, h + ui.dp(60)); path.close()
            // Две нижние полосы в конце тают.
            val melt = if (i >= 4) 1f - smooth(((e - 0.8f) / 0.2f).coerceIn(0f, 1f)) else 1f
            paint.style = Paint.Style.FILL
            paint.color = Color.argb((255 * melt).toInt(), Color.red(layerColors[i]), Color.green(layerColors[i]), Color.blue(layerColors[i]))
            canvas.drawPath(path, paint)
        }

        // Панель снизу с волнистым верхним краем, цвет как у экрана под заставкой.
        val pe = smooth(((e - 0.3f) / 0.7f).coerceIn(0f, 1f))
        if (pe > 0f) {
            val base = lerp(h + ui.dp(40), header, pe)
            val amp = ui.dp(10) * (1f - 0.4f * pe)
            path.reset()
            val n = 24
            for (k in 0..n) {
                val x = w * k / n
                val y = base + amp * sin(2.0 * PI * (x / w + 0.2f)).toFloat()
                if (k == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            path.lineTo(w, h + ui.dp(60)); path.lineTo(0f, h + ui.dp(60)); path.close()
            paint.style = Paint.Style.FILL
            paint.color = ui.background
            canvas.drawPath(path, paint)
        }

        drawLogo(canvas, w, h, ::seg, e)
        canvas.restore()
    }

    private fun drawLogo(canvas: Canvas, w: Float, h: Float, seg: (Float, Float) -> Float, e: Float) {
        val m = w * 0.30f
        val s = m / 119f
        val mh = 108f * s
        paint.reset(); paint.isAntiAlias = true
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = mh * 0.6f
        val textWidth = paint.measureText(appName())
        val gap = mh * 0.25f
        val total = m + gap + textWidth

        val drawP = smooth(seg(300f, 900f))
        val shiftP = smooth(seg(900f, 1300f))
        val reveal = seg(1000f, 1300f)
        val moveP = smooth((e / 0.8f).coerceIn(0f, 1f))
        val scaleEnd = (ui.dp(34) / mh).coerceAtMost(1f)
        val lx = lerp(lerp((w - m) / 2, (w - total) / 2, shiftP), ui.dp(20).toFloat(), moveP)
        val ly = lerp(h / 2 - mh / 2, ui.dp(18).toFloat(), moveP)
        val sc = lerp(1f, scaleEnd, moveP)

        canvas.save()
        canvas.translate(lx, ly)
        canvas.scale(sc, sc)
        if (drawP > 0f) {
            canvas.save()
            canvas.translate((5.5f - 26f) * s, (5.5f - 36f) * s)
            canvas.scale(s, s)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 11f
            paint.strokeCap = Paint.Cap.ROUND
            paint.strokeJoin = Paint.Join.ROUND
            paint.shader = LinearGradient(26f, 0f, 134f, 0f, Color.WHITE, flame, Shader.TileMode.CLAMP)
            trimmed.rewind()
            measure.getSegment(0f, measure.length * drawP, trimmed, true)
            canvas.drawPath(trimmed, paint)
            paint.shader = null
            paint.color = flame
            paint.alpha = (255 * drawP).toInt()
            canvas.drawPath(lines, paint)
            canvas.restore()
        }
        if (reveal > 0f) {
            paint.reset(); paint.isAntiAlias = true
            paint.typeface = Typeface.DEFAULT_BOLD
            paint.textSize = mh * 0.6f
            paint.color = Color.WHITE
            paint.alpha = (255 * reveal).toInt()
            canvas.save()
            canvas.clipRect(m + gap - 2f, -mh, m + gap + textWidth * reveal + 2f, mh * 2)
            canvas.drawText(appName(), m + gap, mh * 0.5f + paint.textSize * 0.35f, paint)
            canvas.restore()
        }
        canvas.restore()
    }

    companion object {
        /** Уже показывали в этом запуске (поворот экрана или смена темы не повторяют заставку). */
        private var played = false

        fun animationsOn(context: Context) =
            Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) > 0f

        fun willPlay(context: Context) = !played && animationsOn(context)

        /** Высота шапки с волнами: шестая часть экрана, от 120 до 190 dp, чтобы шаги под ней помещались. */
        fun headerHeight(context: Context): Float {
            val dm = context.resources.displayMetrics
            return (dm.heightPixels * 0.17f).coerceIn(120f * dm.density, 190f * dm.density)
        }

        /** С какой высоты начинается содержимое под шапкой. */
        fun contentTop(context: Context): Int = (headerHeight(context) + 16f * context.resources.displayMetrics.density).toInt()
    }
}
