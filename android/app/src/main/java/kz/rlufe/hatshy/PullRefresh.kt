package kz.rlufe.hatshy

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ScrollView

/** Значок сверху: знак «Хатшы» прорисовывается по мере протягивания, рядом короткий статус. */
class PullIndicator(context: Context, private val ui: Ui) : View(context) {
    var progress = 0f
        set(value) { field = value.coerceIn(0f, 1f); invalidate() }
    var status = ""
        set(value) { field = value; invalidate() }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val trimmed = Path()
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

    override fun onDraw(canvas: Canvas) {
        val size = ui.dp(34).toFloat()
        val s = size / 108f
        val cx = width / 2f
        canvas.save()
        canvas.translate(cx - 54f * s - 26f * s + 26f * s, ui.dp(10).toFloat() - 30f * s)
        canvas.translate(26f * s * 0f, 0f)
        canvas.scale(s, s)
        // Знак занимает x 26..134, y 36..133 сетки: сдвигаем в центр.
        canvas.translate(-26f, 0f)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 11f
        paint.strokeCap = Paint.Cap.ROUND
        paint.strokeJoin = Paint.Join.ROUND
        paint.color = ui.accent
        trimmed.rewind()
        measure.getSegment(0f, measure.length * progress, trimmed, true)
        canvas.drawPath(trimmed, paint)
        paint.color = ui.flame
        paint.alpha = (255 * progress).toInt()
        canvas.drawPath(lines, paint)
        canvas.restore()
        if (status.isNotEmpty()) {
            paint.reset(); paint.isAntiAlias = true
            paint.color = ui.secondary
            paint.textSize = 13f * resources.displayMetrics.scaledDensity
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(status, cx, ui.dp(64).toFloat(), paint)
        }
    }
}

/** «Потяни вниз, чтобы обновить» для ScrollView: без библиотек. Пока экран не в самом верху, ничего не перехватывает. */
class PullRefreshLayout(
    context: Context, private val ui: Ui, private val scroll: ScrollView,
    private val onRefresh: (done: () -> Unit) -> Unit,
) : FrameLayout(context) {
    private val indicator = PullIndicator(context, ui)
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val threshold = ui.dp(80).toFloat()
    private val maxPull = ui.dp(140).toFloat()
    private val holdAt = ui.dp(76).toFloat()
    private var startY = 0f
    private var dragging = false
    private var refreshing = false
    private var armed = false
    private var pull = 0f

    init {
        addView(indicator, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ui.dp(84), Gravity.TOP))
        addView(scroll, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        indicator.alpha = 0f
    }

    override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { startY = e.y; dragging = false }
            MotionEvent.ACTION_MOVE -> if (!refreshing && !scroll.canScrollVertically(-1) && e.y - startY > slop) {
                dragging = true
                startY = e.y
            }
        }
        return dragging
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (!dragging) return false
        when (e.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                // Чем дальше тянешь, тем туже идёт.
                pull = ((e.y - startY) * 0.5f).coerceIn(0f, maxPull)
                show(pull)
                val nowArmed = pull >= threshold
                if (nowArmed && !armed) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                armed = nowArmed
                indicator.status = if (armed) tr("Отпусти, чтобы обновить") else ""
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                dragging = false
                if (e.actionMasked == MotionEvent.ACTION_UP && armed) startRefresh() else settle(0f)
                armed = false
            }
        }
        return true
    }

    private fun show(distance: Float) {
        scroll.translationY = distance
        indicator.alpha = (distance / (threshold * 0.6f)).coerceIn(0f, 1f)
        indicator.progress = distance / threshold
    }

    private fun startRefresh() {
        refreshing = true
        indicator.progress = 1f
        indicator.status = tr("Обновляю…")
        settle(holdAt)
        onRefresh {
            post {
                indicator.status = tr("Обновлено")
                performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                postDelayed({ refreshing = false; settle(0f) }, 700)
            }
        }
    }

    private fun settle(target: Float) {
        scroll.animate().translationY(target).setDuration(220).withEndAction {
            if (target == 0f) { indicator.alpha = 0f; indicator.status = ""; indicator.progress = 0f }
        }.start()
        if (target > 0f) indicator.animate().alpha(1f).setDuration(120).start()
        else indicator.animate().alpha(0f).setDuration(220).start()
    }
}
