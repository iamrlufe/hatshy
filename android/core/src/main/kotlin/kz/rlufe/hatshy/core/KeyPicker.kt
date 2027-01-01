package kz.rlufe.hatshy.core

import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max

/**
 * Решает, какую клавишу хотели нажать. В середине клавиши всегда её саму, а у границы учитывает,
 * какая буква вероятнее в этом слове. Порт Shared/KeyPicker.swift; размеры в dp, [density] переводит их в пиксели.
 */
class KeyPicker(private val targets: List<Target>, private val density: Float = 1f) {
    class Target(val left: Float, val top: Float, val right: Float, val bottom: Float, val letter: Char?) {
        val width get() = right - left
        val height get() = bottom - top
        val midX get() = (left + right) / 2
        val midY get() = (top + bottom) / 2
    }

    /** Палец обычно попадает ниже центра клавиши, поэтому касание букв считаем чуть выше (значение iOS: 3 pt). */
    val lift get() = 3f * density

    fun pick(rawX: Float, rawY: Float, likely: Map<Char, Double>): Int? {
        val touched = targets.indices.minByOrNull { gap(rawX, rawY, it) } ?: return null
        val y = if (targets[touched].letter == null) rawY else rawY - lift
        val nearest = targets.indices.minByOrNull { gap(rawX, y, it) } ?: return null
        val t = targets[nearest]
        val insideCore = rawX >= t.left + t.width * 0.25f && rawX <= t.right - t.width * 0.25f &&
            y >= t.top + t.height * 0.25f && y <= t.bottom - t.height * 0.25f
        if (t.letter == null || likely.isEmpty() || insideCore) return nearest
        val near = targets.indices.filter { targets[it].letter != null && gap(rawX, y, it) <= 9 * density }
        return near.maxByOrNull { score(rawX, y, it, likely) } ?: nearest
    }

    /** Палец съехал при отпускании или его намеренно перевели на другую клавишу? */
    fun hasLeft(index: Int, x: Float, y: Float) = gap(x, y, index) > 14 * density

    private fun gap(x: Float, y: Float, index: Int): Float {
        val t = targets[index]
        return hypot(max(max(t.left - x, x - t.right), 0f), max(max(t.top - y, y - t.bottom), 0f))
    }

    private fun score(x: Float, y: Float, index: Int, likely: Map<Char, Double>): Double {
        val t = targets[index]
        val dx = (x - t.midX) / (9 * density)
        val dy = (y - t.midY) / (11 * density)
        return -(dx * dx + dy * dy).toDouble() / 2 + 0.7 * ln(max(likely[t.letter!!] ?: 0.0, 0.004))
    }
}
