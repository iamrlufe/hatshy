package kz.rlufe.hatshy

import android.content.Context
import android.content.SharedPreferences
import java.util.Locale

/** Настройки приложения и клавиатуры. Клавиатура живёт в том же процессе, поэтому хранилище одно. */
object Prefs {
    const val AUTOCORRECTION = "autocorrection"
    const val SOUND = "keySound"
    const val HAPTIC = "keyHaptic"
    const val HAPTIC_STRENGTH = "keyHapticStrength"
    const val HAPTIC_MODE = "keyHapticMode"
    const val KEY_LANGUAGE = "keyboardLanguage"
    const val MODEL = "modelKind"
    const val SPEECH = "speechLanguage"
    const val LANGUAGE = "interfaceLanguage"
    const val THEME = "theme"
    const val WELCOME = "didWelcome"
    const val SHOW_PRIVACY = "didPrivacy"

    private lateinit var prefs: SharedPreferences

    fun init(context: Context) {
        if (!::prefs.isInitialized) prefs = context.applicationContext.getSharedPreferences("hatshy", Context.MODE_PRIVATE)
    }

    fun isOn(key: String): Boolean = prefs.getBoolean(key, true)
    fun set(key: String, value: Boolean) = prefs.edit().putBoolean(key, value).apply()
    fun string(key: String): String? = prefs.getString(key, null)
    fun set(key: String, value: String) = prefs.edit().putString(key, value).apply()
    fun flag(key: String): Boolean = prefs.getBoolean(key, false)

    /** Сила вибрации клавиш: «weak», «medium» (по умолчанию) или «strong». */
    fun hapticStrength(): String = string(HAPTIC_STRENGTH).takeIf { it == "weak" || it == "strong" } ?: "medium"

    /** Способ вибрации: 0 — авто, 1–8 — номер шага проверки (выбирается вручную, если авто на этом телефоне не ощущается). */
    fun hapticMode(): Int = string(HAPTIC_MODE)?.toIntOrNull()?.takeIf { it in 0..8 } ?: 0

    /** Тема: «auto» — как в системе, иначе «light» или «dark». */
    fun isDark(systemDark: Boolean) = when (string(THEME)) { "light" -> false; "dark" -> true; else -> systemDark }

    /** Язык интерфейса: выбор пользователя, иначе язык телефона из трёх, иначе казахский. */
    var language: Lang
        get() = string(LANGUAGE)?.let { code -> Lang.values().firstOrNull { it.code == code } } ?: Lang.system()
        set(value) = set(LANGUAGE, value.code)
}

enum class Lang(val code: String, val title: String) {
    KK("kk", "Қазақша"), RU("ru", "Русский"), EN("en", "English");

    val locale: Locale get() = Locale(code)

    companion object {
        fun system(preferred: List<String> = preferredCodes()): Lang {
            for (c in preferred) Lang.values().firstOrNull { it.code == c }?.let { return it }
            return KK
        }

        private fun preferredCodes(): List<String> {
            val list = android.content.res.Resources.getSystem().configuration.locales
            return (0 until list.size()).map { list[it].language }
        }
    }
}

/** Строка на языке интерфейса; ключ — русский текст, как в iOS-версии. */
fun tr(key: String, vararg args: Any?): String {
    val index = Prefs.language.ordinal
    val text = GeneratedStrings.table[key]?.get(index) ?: Extra.table[key]?.get(index) ?: key
    return if (args.isEmpty()) text else String.format(Prefs.language.locale, text, *args)
}

/** Название приложения на языке интерфейса: по-английски Hatshy, иначе «Хатшы». */
fun appName(): String = if (Prefs.language == Lang.EN) "Hatshy" else "Хатшы"

/** Размер файла с единицами на языке интерфейса: «463 МБ», «463 MB». */
fun fileSize(bytes: Long): String {
    val unit = when (Prefs.language) { Lang.EN -> arrayOf("B", "KB", "MB", "GB"); else -> arrayOf("Б", "КБ", "МБ", "ГБ") }
    var value = bytes.toDouble()
    var i = 0
    while (value >= 1000 && i < unit.lastIndex) { value /= 1000; i++ }
    return String.format(Prefs.language.locale, if (i >= 2) "%.0f %s" else "%.0f %s", value, unit[i])
}
