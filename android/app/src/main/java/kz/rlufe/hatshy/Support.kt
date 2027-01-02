package kz.rlufe.hatshy

import android.app.Activity
import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter

/**
 * Сообщение о проблеме: письмо разработчику, которое человек видит целиком и отправляет сам.
 * В письмо попадают версия, телефон, выбранная модель, сведения о последнем сбое и служебный журнал.
 * Записи, расшифровки и набранный текст в него не входят.
 */
object Support {
    const val ADDRESS = "rlufte@gmail.com"
    private const val CRASH_FILE = "last_crash.txt"
    private const val MAX_CRASH = 6000
    private const val LOG_LINES = 150

    /** Запоминает причину сбоя в файл и передаёт управление системе. Вызывать один раз при старте. */
    fun installCrashHandler(context: Context) {
        val dir = context.applicationContext.filesDir
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                File(dir, CRASH_FILE).writeText(describe(thread, error).take(MAX_CRASH))
            } catch (_: Throwable) {}
            previous?.uncaughtException(thread, error)
        }
    }

    /** Без текста сообщений исключений: в них иногда бывает то, что человек писал или диктовал. */
    private fun describe(thread: Thread, error: Throwable): String {
        val out = StringBuilder()
        out.append(java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss Z", java.util.Locale.US).format(java.util.Date()))
            .append(", поток ").append(thread.name).append('\n')
        var e: Throwable? = error
        var depth = 0
        while (e != null && depth < 4) {
            out.append(if (depth == 0) "" else "Причина: ").append(e.javaClass.name).append('\n')
            for (frame in e.stackTrace.take(25)) out.append("  at ").append(frame).append('\n')
            e = e.cause
            depth++
        }
        return out.toString()
    }

    /** Отчёт составлен: прежний сбой больше не «последний», строка в настройках исчезает. */
    private fun clearCrash(context: Context) { File(context.filesDir, CRASH_FILE).delete() }

    private val telegramPackages = listOf("org.telegram.messenger", "org.telegram.messenger.web", "org.thunderdog.challegram")

    fun hasTelegram(context: Context): Boolean = telegramPackages.any {
        try { context.packageManager.getPackageInfo(it, 0); true } catch (_: Exception) { false }
    }

    fun lastCrash(context: Context): String? =
        File(context.filesDir, CRASH_FILE).takeIf { it.isFile }?.readText()?.takeIf { it.isNotBlank() }

    private fun packageInfo(context: Context) = context.packageManager.getPackageInfo(context.packageName, 0)

    fun versionName(context: Context): String = packageInfo(context).versionName ?: "?"

    @Suppress("DEPRECATION")
    fun versionCode(context: Context): Long = packageInfo(context).let {
        if (android.os.Build.VERSION.SDK_INT >= 28) it.longVersionCode else it.versionCode.toLong()
    }

    /** «0.7 (сборка 7)» для экрана настроек. */
    fun versionLine(context: Context): String = tr("Версия") + " " + versionName(context) + " (" + tr("сборка") + " " + versionCode(context) + ")"

    private fun megabytes(bytes: Long) = "${bytes / 1_048_576} МБ"

    /** Telegram разработчика (без @). Если не открылся, кнопка идёт запасным путём, через почту. */
    const val TELEGRAM_USER = "thexrow"

    private val safeMessages = listOf(
        Regex("""warm-up \S+ took=\d+ms"""),
        Regex("""model ready after \d+ms, queue=\d+"""),
        Regex("""partial audio=[\d.]+s took=\d+ms queue=\d+"""),
        Regex("""(warm-up|live|partial) failed"""),
        Regex("""\s*at [\w.$<>/]+\([\w.]*:?\d*\)"""),
    )
    private val exceptionLine = Regex("""^(Caused by: )?([\w.$]+(Exception|Error|Throwable))(: .*)?$""")

    /**
     * Из системного журнала в отчёт идёт только белый список: время, длительности, числа и названия классов.
     * Тексты сообщений исключений отбрасываются (в них могут оказаться пути и введённый текст).
     */
    fun safeLine(raw: String): String? {
        val time = raw.take(18).trim()
        val message = raw.substringAfter(": ", "").trimEnd()
        if (message.isEmpty()) return null
        if (safeMessages.any { it.matches(message) }) return "$time $message"
        exceptionLine.matchEntire(message)?.let { return "$time ${it.groupValues[1]}${it.groupValues[2]}" }
        return null
    }

    /** [limit] — предел длины: сообщение Telegram до 4096 знаков. */
    fun report(context: Context, limit: Int = 3500): String {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val log = try {
            val p = Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-t", "400", "-s", "HatshyLive:V", "AndroidRuntime:E"))
            p.inputStream.bufferedReader().readLines().mapNotNull { safeLine(it) }.takeLast(LOG_LINES).joinToString("\n")
        } catch (e: Exception) { "журнал недоступен: ${e.javaClass.simpleName}" }
        val crash = lastCrash(context)
        val head = buildString {
            append("Хатшы ${versionName(context)} (сборка ${versionCode(context)})\n")
            append("Телефон: ${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}, Android ${android.os.Build.VERSION.RELEASE} (API ${android.os.Build.VERSION.SDK_INT})\n")
            append("Модель: ${ModelKind.selected.id}, язык речи: ${SpeechLanguage.selected.code}, язык приложения: ${Prefs.language.name}\n")
            append("Память: всего ${megabytes(memory.totalMem)}, свободно ${megabytes(memory.availMem)}; ")
            append("на диске свободно ${megabytes(context.filesDir.usableSpace)}\n")
            append(try { KeyFeedback(context).also { it.release() }.diagnostics() } catch (e: Exception) { "Звук и вибрация: сведения недоступны (${e.javaClass.simpleName})" }).append('\n')
            append(IntroView.animationsLine(context)).append('\n')
            append("\nЧто случилось: \n")
        }
        val tail = buildString {
            append("\n— служебные сведения, записей и текста в них нет —\n")
            if (crash != null) append("\nПоследний сбой:\n").append(crash.take(1500)).append('\n')
            append("\nЖурнал:\n").append(log).append('\n')
        }
        return head + tail.take((limit - head.length).coerceAtLeast(0))
    }

    /**
     * Открывает чат Telegram с разработчиком. Полные сведения всегда кладутся в буфер обмена:
     * Telegram может проигнорировать ?text= в личном чате. Человек отправляет сообщение сам.
     * Без Telegram (или пока не указан адрес) открывается почта, а если и её нет — показывается адрес.
     */
    fun send(activity: Activity) {
        val full = report(activity)
        val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(ClipData.newPlainText(appName(), full))
        clearCrash(activity)
        if (TELEGRAM_USER.isNotBlank() && hasTelegram(activity)) {
            val short = report(activity, 1200)
            val uri = Uri.parse("https://t.me/$TELEGRAM_USER?text=${Uri.encode(short)}")
            try {
                activity.startActivity(Intent(Intent.ACTION_VIEW, uri))
                Ui.toast(activity, tr("Сведения скопированы. Если текста нет в чате, вставь его."))
                return
            } catch (_: Exception) {}
        }
        askMail(activity, full)
    }

    private fun askMail(activity: Activity, body: String) {
        val subject = "Хатшы ${versionName(activity)} (${versionCode(activity)}): проблема"
        android.app.AlertDialog.Builder(activity)
            .setTitle(tr("Сообщить о проблеме"))
            .setMessage(tr("Telegram не найден. Сведения скопированы в буфер обмена, отправь их разработчику на почту: %s.", ADDRESS))
            .setPositiveButton(tr("Написать на почту")) { _, _ ->
                val uri = Uri.parse("mailto:$ADDRESS?subject=${Uri.encode(subject)}&body=${Uri.encode(body.take(1800))}")
                try { activity.startActivity(Intent(Intent.ACTION_SENDTO, uri)) }
                catch (_: Exception) { Ui.toast(activity, tr("Нет почтового приложения")) }
            }
            .setNegativeButton(tr("Закрыть"), null)
            .show()
    }
}
