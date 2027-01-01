package kz.rlufe.hatshy

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

/** Держит приложение живым, пока идёт запись: с Android 14 микрофон в фоне доступен только службе переднего плана. */
class RecordingService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Prefs.init(this)
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(NotificationChannel("record", appName(), NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val microphone = intent?.getBooleanExtra(MICROPHONE, false) == true
        val notification = Notification.Builder(this, "record")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(if (microphone) tr("Идёт запись") else tr("Расшифровываю…"))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            val type = if (microphone) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            startForeground(1, notification, type)
        } else {
            startForeground(1, notification)
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf(startId)
    }

    companion object {
        private const val MICROPHONE = "microphone"
        fun start(context: Context, microphone: Boolean) {
            context.startForegroundService(Intent(context, RecordingService::class.java).putExtra(MICROPHONE, microphone))
        }
        fun stop(context: Context) { context.stopService(Intent(context, RecordingService::class.java)) }
    }
}
