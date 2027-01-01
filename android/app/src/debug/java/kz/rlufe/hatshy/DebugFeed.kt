package kz.rlufe.hatshy

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import java.io.File

/**
 * Только для отладочной сборки: подаёт файл в живой путь как с микрофона, в реальном темпе, и пишет в лог,
 * когда появляется каждое слово. adb shell am broadcast -a kz.rlufe.hatshy.DEBUG_FEED -n kz.rlufe.hatshy/.DebugFeed
 *   --es file files/en.wav --es model light|four|eight --es lang auto|kk|ru|en
 */
class DebugFeed : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val file = File(app.filesDir.parentFile, intent.getStringExtra("file") ?: return)
        val model = when (intent.getStringExtra("model")) { "light" -> ModelKind.LIGHT; "eight" -> ModelKind.EIGHT; else -> ModelKind.FOUR }
        val lang = SpeechLanguage.values().firstOrNull { it.code == intent.getStringExtra("lang") } ?: SpeechLanguage.AUTO
        val pending = goAsync()
        Thread {
            try { run(app, file, model, lang, intent) } catch (e: Throwable) { Log.e("HatshyFeed", "fail", e) } finally { pending.finish() }
        }.start()
    }

    private fun run(app: Context, file: File, model: ModelKind, lang: SpeechLanguage, intent: Intent) {
        ModelKind.selected = model
        SpeechLanguage.selected = lang
        val source = AudioDecoder.open(app, Uri.fromFile(file))
        val all = ArrayList<FloatArray>()
        source.read { all.add(it); true }
        val samples = FloatArray(all.sumOf { it.size }).also { out -> var p = 0; all.forEach { System.arraycopy(it, 0, out, p, it.size); p += it.size } }
        Log.i("HatshyFeed", "start model=$model lang=$lang seconds=${samples.size / 16000.0}")
        val t0 = System.nanoTime()
        fun t() = "%.1f".format((System.nanoTime() - t0) / 1e9)
        var last = ""
        val live = Engine.get(app).Live { _, full ->
            if (intent.getBooleanExtra("show", false)) (app as HatshyApp).model.let { m ->
                m.javaClass.getDeclaredField("live").apply { isAccessible = true }.set(m, full)
                m.javaClass.getDeclaredMethod("changed").apply { isAccessible = true }.invoke(m)
            }
            if (full != last) { last = full; Log.i("HatshyFeed", "t=${t()}s words=${full.split(' ').size} text=${full.takeLast(60)}") }
        }
        live.start()
        val step = 1600
        var i = 0
        val begin = System.nanoTime()
        while (i < samples.size) {
            live.feed(samples.copyOfRange(i, minOf(i + step, samples.size)))
            i += step
            val wait = (i / 16000.0 * 1e9).toLong() - (System.nanoTime() - begin)
            if (wait > 0) Thread.sleep(wait / 1_000_000)
        }
        Log.i("HatshyFeed", "fed-all t=${t()}s")
        val phrase = live.finish()
        Log.i("HatshyFeed", "final t=${t()}s words=${phrase.text.split(' ').size} text=${phrase.text.takeLast(80)}")
    }
}
