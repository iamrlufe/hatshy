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

    /** [pitch]: 1 — обычная клавиша, ниже — пробел и удаление, выше — ввод. */
    fun tap(pitch: Float = 1f) {
        if (Prefs.isOn(Prefs.SOUND) && ready && audio.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            pool?.play(clip, 1f, 1f, 1, 0, pitch)
        }
        if (Prefs.isOn(Prefs.HAPTIC) && audio.ringerMode != AudioManager.RINGER_MODE_SILENT) vibrate()
    }

    private fun vibrate() {
        val v = vibrator ?: return
        if (!v.hasVibrator()) return
        // Без атрибутов (и с предустановленным «тиком») система помечает вибрацию как TOUCH и глушит её, когда выключен
        // системный «Отклик при касании» (проверено в эмуляторе Android 16: ignored_for_settings). Назначение MEDIA
        // этим переключателем не управляется, так что решают только переключатели «Хатшы».
        val effect = VibrationEffect.createOneShot(12, VibrationEffect.DEFAULT_AMPLITUDE)
        if (Build.VERSION.SDK_INT >= 33) {
            v.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_MEDIA))
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(effect, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
        }
    }

    fun release() {
        pool?.release()
        pool = null
        ready = false
    }

    companion object {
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
