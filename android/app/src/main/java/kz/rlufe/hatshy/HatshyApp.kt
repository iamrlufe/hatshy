package kz.rlufe.hatshy

import android.app.Application
import android.content.ComponentCallbacks2

class HatshyApp : Application() {
    val models by lazy { ModelStore(this) }
    val records by lazy { Records(this) }
    val model by lazy { AppModel(this) }

    override fun onCreate() {
        super.onCreate()
        android.util.Log.i("HatshyPerf", "app.onCreate begin +${android.os.SystemClock.elapsedRealtime() - android.os.Process.getStartElapsedRealtime()}ms")
        Prefs.init(this)
        Support.installCrashHandler(this)
        // Большая модель открывается десятки секунд: грузим её заранее, чтобы слова появлялись сразу.
        Engine.get(this).warmUp()
        android.util.Log.i("HatshyPerf", "app.onCreate end +${android.os.SystemClock.elapsedRealtime() - android.os.Process.getStartElapsedRealtime()}ms")
    }

    /** Память нужна системе: модель перезагрузится при следующей диктовке. */
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_COMPLETE) Engine.get(this).unload()
    }
}
