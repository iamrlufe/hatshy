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
        manager.createNotificationChannel(NotificationChannel("record", "Хатшы", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(this, "record")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(tr("Идёт запись"))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        return START_NOT_STICKY
    }

    companion object {
        fun start(context: Context) { context.startForegroundService(Intent(context, RecordingService::class.java)) }
        fun stop(context: Context) { context.stopService(Intent(context, RecordingService::class.java)) }
    }
}
