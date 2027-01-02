package kz.rlufe.hatshy

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.HapticFeedbackConstants
import android.view.View
import java.io.File
import java.io.RandomAccessFile
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * Звук и вибрация при нажатии клавиш. Решают только переключатели «Хатшы» ([Prefs.SOUND], [Prefs.HAPTIC]):
 * системные «Звуки нажатия» и «Отклик при касании» не учитываются, поэтому клавиатура не молчит, если они выключены.
 * Настройки читаются при каждом нажатии, перезапуск клавиатуры не нужен.
 */
class KeyFeedback(context: Context) {
    private val app = context.applicationContext
    private val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
        (app.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION") app.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
    }
    private var pool: SoundPool? = null
    private var clip = 0
    private var ready = false

    init {
        try {
            val file = clickFile(app.cacheDir)
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
            val p = SoundPool.Builder().setMaxStreams(4).setAudioAttributes(attributes).build()
            p.setOnLoadCompleteListener { _, _, status -> ready = status == 0 }
            clip = p.load(file.absolutePath, 1)
            pool = p
        } catch (_: Exception) {}
    }

    /** [pitch]: 1 — обычная клавиша, ниже — пробел и удаление, выше — ввод. [view]: запасной путь для вибрации, если основной не сработал. */
    fun tap(pitch: Float = 1f, view: View? = null) {
        if (Prefs.isOn(Prefs.SOUND) && ready && audio.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            pool?.play(clip, 1f, 1f, 1, 0, pitch)
        }
        if (Prefs.isOn(Prefs.HAPTIC) && audio.ringerMode != AudioManager.RINGER_MODE_SILENT) vibrate(view)
    }

    /** Итог одной вибрации: для строки состояния на экране настроек. */
    class Report(val sent: Boolean, val noMotor: Boolean, val detail: String)

    /** Только публичные ключи: скрытые (например media_vibration_intensity) с Android 12 читать нельзя, будет SecurityException. */
    private fun sys(name: String): Int = try {
        android.provider.Settings.System.getInt(app.contentResolver, name, -1)
    } catch (_: Exception) { -1 }

    /** Системный «Отклик при касании» включён (если не удалось прочитать — считаем, что включён). */
    private fun touchFeedbackOn(): Boolean = sys(android.provider.Settings.System.HAPTIC_FEEDBACK_ENABLED) != 0

    /**
     * Выбор назначения для автоматического способа. Проверено в эмуляторе Android 16 (dumpsys vibrator_manager), ни одно
     * назначение не переживает все системные переключатели:
     *  - TOUCH глушится выключенным «Откликом при касании» (ignored_for_settings), но не глушится режимом «Не беспокоить»,
     *    энергосбережением и настройкой «Вибрация мультимедиа»;
     *  - MEDIA глушится выключенной «Вибрацией мультимедиа» и «Не беспокоить» (ignored_app_ops), но не «Откликом при касании»;
     *  - ALARM нужен только для будильников и глушится полной тишиной, поэтому для клавиш не используется.
     * Поэтому: отклик при касании включён — TOUCH (логичное назначение для клавиатуры); выключен — MEDIA (решает переключатель
     * «Хатшы»). Настройки интенсивности (скрытые ключи) приложению читать нельзя, так что их выключенное состояние не видно:
     * тогда остаётся ручной «Способ вибрации» (например, 7, системный отклик клавиатуры в обход настроек).
     */
    private fun route(): Int = if (touchFeedbackOn()) ROUTE_TOUCH else ROUTE_MEDIA

    private fun ms(): Long = when (Prefs.hapticStrength()) { "weak" -> 15L; "strong" -> 50L; else -> 30L }

    private fun effectId() = when (Prefs.hapticStrength()) {
        "weak" -> VibrationEffect.EFFECT_TICK
        "strong" -> VibrationEffect.EFFECT_HEAVY_CLICK
        else -> VibrationEffect.EFFECT_CLICK
    }

    private fun effectSupported(v: Vibrator) =
        Build.VERSION.SDK_INT >= 29 && v.areAllEffectsSupported(effectId()) == Vibrator.VIBRATION_EFFECT_SUPPORT_YES

    private fun pulse(v: Vibrator, ms: Long): VibrationEffect =
        VibrationEffect.createOneShot(ms, if (v.hasAmplitudeControl()) 255 else VibrationEffect.DEFAULT_AMPLITUDE)

    /**
     * Одна вибрация текущей силы ([Prefs.hapticStrength]): слабая 15 мс, средняя 30 мс, сильная 50 мс.
     * Короткие 12 мс у многих телефонов не ощущаются: мотору с эксцентриком нужно 20–40 мс, чтобы раскрутиться.
     * Порядок, за одно нажатие вибрирует только один способ: встроенный эффект (слабая — «тик», средняя — «щелчок»,
     * сильная — «тяжёлый щелчок»), если мотор его умеет; иначе обычный импульс (на полную амплитуду, если мотор ею
     * управляет); если система бросила исключение — устаревший vibrate(long); если и он упал — системный отклик
     * клавиатуры у [view] в обход «Отклика при касании». Что было вызвано, запоминается в [last] для отчёта о проблеме.
     */
    fun vibrate(view: View? = null): Report {
        val v = vibrator
        if (v == null || !v.hasVibrator()) {
            last = "нет вибромотора; " + if (fallback(view)) "отклик клавиатуры вызван" else "отклик клавиатуры недоступен"
            return Report(sent = false, noMotor = true, detail = "")
        }
        val mode = Prefs.hapticMode()
        if (mode in 1..STEPS) {
            return try {
                val label = step(mode, v, view)
                last = "способ $mode ($label), исключений нет"
                Report(true, false, label)
            } catch (e: Exception) {
                last = "способ $mode, исключение ${e.javaClass.simpleName}"
                Report(false, false, "")
            }
        }
        val n = ms()
        val route = route()
        val usage = if (route == ROUTE_TOUCH) VibrationAttributes.USAGE_TOUCH else VibrationAttributes.USAGE_MEDIA
        val usageName = if (route == ROUTE_TOUCH) "TOUCH" else "MEDIA"
        try {
            if (effectSupported(v)) {
                play(v, VibrationEffect.createPredefined(effectId()), usage)
                last = "встроенный эффект ${Prefs.hapticStrength()}, $usageName, исключений нет"
                return Report(true, false, tr("встроенный эффект"))
            }
            // Мотор с управлением амплитудой: длительность и амплитуда по силе. Без него: обычный импульс не короче 20 мс.
            val amp = when (Prefs.hapticStrength()) { "weak" -> 130; "strong" -> 255; else -> 200 }
            val effect = if (v.hasAmplitudeControl()) VibrationEffect.createOneShot(n, amp)
                else VibrationEffect.createOneShot(maxOf(n, 20L), VibrationEffect.DEFAULT_AMPLITUDE)
            play(v, effect, usage)
            last = "импульс $n мс, амплитуда ${if (v.hasAmplitudeControl()) amp.toString() else "по умолчанию"}, $usageName, исключений нет"
            return Report(true, false, tr("%d мс", n))
        } catch (e: Exception) {
            val first = e.javaClass.simpleName
            try {
                @Suppress("DEPRECATION") v.vibrate(n)
                last = "исключение $first, затем vibrate(long) $n мс без исключений"
                return Report(true, false, tr("%d мс", n))
            } catch (e2: Exception) {
                last = "исключения $first и ${e2.javaClass.simpleName}; отклик клавиатуры " + if (fallback(view)) "вызван" else "недоступен"
                return Report(false, false, "")
            }
        }
    }

    /** Шаг проверки [n] (1–8). Возвращает короткую подпись; ошибки системы выбрасывает наружу. */
    private fun step(n: Int, v: Vibrator, view: View?): String = when (n) {
        1 -> { play(v, pulse(v, 30), VibrationAttributes.USAGE_MEDIA); tr("30 мс, медиа") }
        2 -> { play(v, pulse(v, 30), VibrationAttributes.USAGE_TOUCH); tr("30 мс, касание") }
        3 -> { play(v, pulse(v, 30), VibrationAttributes.USAGE_ALARM); tr("30 мс, будильник") }
        4 -> { v.vibrate(VibrationEffect.createOneShot(80, VibrationEffect.DEFAULT_AMPLITUDE)); tr("80 мс, без атрибутов") }
        5 -> { play(v, pulse(v, 80), VibrationAttributes.USAGE_ALARM); tr("80 мс, будильник") }
        6 -> {
            if (Build.VERSION.SDK_INT >= 29) v.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK))
            else v.vibrate(VibrationEffect.createOneShot(30, VibrationEffect.DEFAULT_AMPLITUDE))
            tr("эффект «щелчок»")
        }
        7 -> { fallback(view); tr("отклик клавиатуры") }
        else -> { v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 100, 50, 100), -1)); tr("волна 100+100 мс") }
    }

    /**
     * Проверка на экране настроек: восемь способов подряд с паузой 1 с, чтобы по ощущениям найти тот, что работает на этом телефоне.
     * [shown] получает номер и подпись шага в момент вызова, [done] — итоговый список.
     */
    fun probe(view: View, shown: (String) -> Unit, done: (List<String>) -> Unit) {
        val v = vibrator
        if (v == null || !v.hasVibrator()) { Prefs.set(PROBE, "запускалась, нет вибромотора"); done(emptyList()); return }
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        val lines = ArrayList<String>()
        val log = StringBuilder()
        fun run(i: Int) {
            if (i > STEPS) { Prefs.set(PROBE, "запускалась, вызваны: ${log.toString().trimEnd(';', ' ')}"); done(lines); return }
            try {
                val label = step(i, v, view)
                lines += tr("Шаг %d: %s", i, label); log.append("$i ok; ")
            } catch (e: Exception) {
                lines += tr("Шаг %d: %s", i, "—"); log.append("$i ${e.javaClass.simpleName}; ")
            }
            shown(lines.last())
            handler.postDelayed({ run(i + 1) }, 1000)
        }
        run(1)
    }

    private fun play(v: Vibrator, effect: VibrationEffect, override: Int? = null) {
        // Назначение (usage) решает, какие системные переключатели могут заглушить вибрацию: см. [route].
        val usage = override ?: VibrationAttributes.USAGE_MEDIA
        if (Build.VERSION.SDK_INT >= 33) {
            v.vibrate(effect, VibrationAttributes.createForUsage(usage))
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(effect, AudioAttributes.Builder().setUsage(legacyUsage(usage)).build())
        }
    }

    private fun legacyUsage(usage: Int) = when (usage) {
        VibrationAttributes.USAGE_TOUCH -> AudioAttributes.USAGE_ASSISTANCE_SONIFICATION
        VibrationAttributes.USAGE_ALARM -> AudioAttributes.USAGE_ALARM
        else -> AudioAttributes.USAGE_MEDIA
    }

    /** Сведения о звуке и вибрации для отчёта о проблеме: только числа и названия, без личных данных. */
    fun diagnostics(): String {
        val v = vibrator
        val power = app.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        return "Звук и вибрация: звук=${if (Prefs.isOn(Prefs.SOUND)) "вкл" else "выкл"}, вибрация=${if (Prefs.isOn(Prefs.HAPTIC)) "вкл" else "выкл"}, " +
            "сила=${Prefs.hapticStrength()}, способ=${Prefs.hapticMode()}, ringerMode=${audio.ringerMode}, hasVibrator=${v?.hasVibrator()}, " +
            "hasAmplitudeControl=${v?.hasAmplitudeControl()}, эффект поддержан=${v != null && effectSupported(v)}, " +
            "энергосбережение=${power.isPowerSaveMode}, системный отклик=${sys(android.provider.Settings.System.HAPTIC_FEEDBACK_ENABLED)}, " +
            "системные звуки=${sys(android.provider.Settings.System.SOUND_EFFECTS_ENABLED)}, usage=${if (route() == ROUTE_TOUCH) "TOUCH" else "MEDIA"}; " +
            "${Build.MANUFACTURER}/${Build.BRAND}/${Build.MODEL}, API ${Build.VERSION.SDK_INT}; проверка: ${Prefs.string(PROBE) ?: "не запускалась"}; последняя вибрация: $last"
    }

    /** Запасной путь: системный отклик клавиатуры, в обход переключателя «Отклик при касании» (флаг устарел, но работает). */
    private fun fallback(view: View?): Boolean = try {
        @Suppress("DEPRECATION")
        view != null && view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP, HapticFeedbackConstants.FLAG_IGNORE_GLOBAL_SETTING).let { true }
    } catch (_: Exception) { false }

    fun release() {
        pool?.release()
        pool = null
        ready = false
    }

    companion object {
        /** Что вызывалось при последней вибрации (для отчёта о проблеме). */
        const val STEPS = 8
        private const val PROBE = "keyHapticProbe"
        private const val ROUTE_TOUCH = 0
        private const val ROUTE_MEDIA = 1

        @Volatile var last = "ещё не было"

        fun pitch(key: Key): Float = when (key) { Key.Delete -> 0.85f; Key.Space -> 0.75f; Key.Enter -> 1.2f; else -> 1f }

        /** Короткий щелчок: WAV 22 мс, 22050 Гц моно, затухающий синус 1600 Гц, в начале немного шума. Пишется один раз. */
        private fun clickFile(dir: File): File {
            val file = File(dir, "click.wav")
            if (file.exists() && file.length() > 44) return file
            val rate = 22050
            val n = rate * 22 / 1000
            val random = java.util.Random(7)
            val pcm = ShortArray(n) { i ->
                val t = i.toDouble() / rate
                var s = sin(2 * PI * 1600 * t) * exp(-t * 220)
                if (i < 40) s += (random.nextDouble() * 2 - 1) * 0.35 * (1 - i / 40.0)
                (s.coerceIn(-1.0, 1.0) * 0.8 * Short.MAX_VALUE).toInt().toShort()
            }
            RandomAccessFile(file, "rw").use { f ->
                f.setLength(0)
                val data = n * 2
                fun i32(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte(), (v shr 16).toByte(), (v shr 24).toByte())
                fun i16(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte())
                f.write("RIFF".toByteArray()); f.write(i32(36 + data)); f.write("WAVEfmt ".toByteArray())
                f.write(i32(16)); f.write(i16(1)); f.write(i16(1)); f.write(i32(rate)); f.write(i32(rate * 2)); f.write(i16(2)); f.write(i16(16))
                f.write("data".toByteArray()); f.write(i32(data))
                for (s in pcm) f.write(i16(s.toInt()))
            }
            return file
        }
    }
}
