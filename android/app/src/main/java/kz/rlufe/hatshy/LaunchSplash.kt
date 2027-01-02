package kz.rlufe.hatshy

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.view.MotionEvent
import android.view.View
import android.view.animation.LinearInterpolator
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Короткая заставка при холодном запуске для тех, кто первый запуск уже прошёл. Это оверлей на всё окно
 * поверх уже работающего приложения: экран под ней грузится как обычно, заставка его не задерживает.
 *
 * Как повторный запуск в iOS: знак с названием сразу на месте, 0,45 с пауза, потом за 1,2 с заставка
 * и волны уходят по диагонали вверх вправо и открывают приложение (всего 1,65 с).
 * Нажатие сразу переходит к последней части. Показывается один раз за запуск процесса и не показывается,
 * если анимации отключены в системе (см. [shouldPlay]).
 */
class LaunchSplash(context: Context, private val ui: Ui, private val onFinished: () -> Unit) : View(context) {
    private val mark = BrandMark()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val path = Path()
    private val region = Path()
    private val matrix = Matrix()
    private var time = 0f
    private var animator: ValueAnimator? = null
    private var finished = false
    private var warm = false

    // Сверху вниз: оранжевая и две синие волны идут следом за тёмной заставкой.
    // Те же цвета шлейфа, что в iOS (Launch.swift): синий, голубой, светло-оранжевый, оранжевый.
    private val colors = intArrayOf(0xFFFF8A1F.toInt(), 0xFFFFB26B.toInt(), 0xFF9CC2F2.toInt(), 0xFF4F8AE0.toInt(), 0xFF1F57B5.toInt())

    /**
     * Отсчёт начинается с первого кадра заставки, а не с создания окна: при холодном старте до него
     * может пройти больше секунды, и заставка иначе «съедалась» бы ещё до появления на экране.
     */
    private fun startAnimation() {
        if (finished || animator != null) return
        animator = ValueAnimator.ofFloat(0f, TOTAL.toFloat()).apply {
            duration = TOTAL
            interpolator = LinearInterpolator()
            addUpdateListener { time = it.animatedValue as Float; invalidate() }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: Animator) { finish() }
            })
            start()
        }
    }

    override fun onDetachedFromWindow() {
        animator?.removeAllListeners()
        animator?.cancel()
        animator = null
        finish()
        super.onDetachedFromWindow()
    }

    private fun finish() {
        if (finished) return
        finished = true
        time = TOTAL.toFloat()
        onFinished()
    }

    /** Нажатие пропускает заставку: сразу идёт последняя часть, волны открывают приложение. */
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN && time < OPEN_AT) animator?.currentPlayTime = OPEN_AT.toLong()
        return true
    }

    private fun smooth(x: Float) = x * x * (3 - 2 * x)
    private fun seg(a: Float, b: Float) = ((time - a) / (b - a)).coerceIn(0f, 1f)

    private fun drawSplash(canvas: Canvas, w: Float, h: Float) {
        paint.reset(); paint.isAntiAlias = true
        paint.color = BrandMark.NAVY
        canvas.drawRect(0f, 0f, w, h, paint)
        val k = mark.metrics(w)
        // Как «повторный запуск» в iOS: знак с названием уже на месте, сразу пауза и проход волн.
        canvas.save()
        canvas.translate((w - k.total) / 2, h / 2 - k.mh / 2)
        mark.draw(canvas, k, 1f, 1f)
        canvas.restore()
    }

    private fun lerp(a: Float, b: Float, t: Float) = a + (b - a) * t

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        if (w <= 0f || h <= 0f || finished) return
        if (!warm) {
            // Первый кадр только заливка: его ждёт запуск приложения (am start -W), тяжёлую отрисовку знака и волн откладываем на следующий.
            warm = true
            paint.reset(); paint.color = BrandMark.NAVY
            canvas.drawRect(0f, 0f, w, h, paint)
            postInvalidateOnAnimation()
            return
        }
        startAnimation()
        val open = seg(OPEN_AT, TOTAL.toFloat())
        // Волны и вырез рисуются с первого кадра (пока они целиком спрятаны под заставкой): иначе первая отрисовка
        // сложных контуров на слабом или эмулируемом GPU подвисает как раз в начале открытия и съедает его.

        // Края идут по диагонали (оси повёрнуты на -45°): первой уходит заставка, за ней три волны.
        val length = hypot(w, h)
        val amp = ui.dp(22).toFloat()
        val span = length + 4 * amp
        val left = w / 2 - length / 2 - 2 * amp
        val top = h / 2 - length / 2
        val bottom = h / 2 + length / 2
        matrix.setRotate(-45f, w / 2, h / 2)
        val p = smooth(open)
        fun region(q: Float, phase: Float) {
            val edge = left + q * span
            region.reset()
            region.moveTo(left + span + 3 * amp, top)
            val steps = 28
            for (i in 0..steps) {
                val y = top + (bottom - top) * i / steps
                region.lineTo(edge + amp * sin(y / ui.dp(60).toFloat() + phase).toFloat(), y)
            }
            region.lineTo(left + span + 3 * amp, bottom)
            region.close()
            region.transform(matrix)
        }
        // Волны: рисуем от самой отстающей (оранжевой), поверх идут всё более передние.
        for (i in colors.indices) {
            val q = (p * 1.4f - (colors.size - i) * 0.1f).coerceIn(0f, 1f)
            if (q >= 1f) continue
            region(q, i.toFloat())
            paint.reset(); paint.isAntiAlias = true; paint.style = Paint.Style.FILL; paint.color = colors[i]
            canvas.drawPath(region, paint)
        }
        val q = (p * 1.4f).coerceIn(0f, 1f)
        if (q < 1f) {
            region(q, 3f)
            canvas.save()
            canvas.clipPath(region)
            drawSplash(canvas, w, h)
            canvas.restore()
        }
    }

    companion object {
        const val TOTAL = 1650L
        private const val OPEN_AT = 450f

        /** Один раз за запуск процесса: повторное создание окна (поворот, смена темы) заставку не повторяет. */
        private var decided = false

        /** Первый вопрос за процесс решает навсегда; ответ «да» только при холодном старте без первого запуска и с включёнными анимациями. */
        fun shouldPlay(context: Context, coldStart: Boolean, firstRunDone: Boolean): Boolean {
            if (decided) return false
            decided = true
            return coldStart && firstRunDone && IntroView.animationsOn(context)
        }
    }
}
