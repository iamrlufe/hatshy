package kz.rlufe.hatshy

import android.text.InputType
import android.view.inputmethod.EditorInfo

/** Что клавиатура делает в этом поле. Порт Shared/FieldMode.swift. */
enum class FieldMode {
    /** Подсказки, исправление и запоминание слов. */
    FULL,
    /** Поле поиска: подсказки есть, но слово само не меняется и слова не запоминаются. */
    SUGGESTIONS_ONLY,
    /** Адреса, пароли, коды и поля, которые просят не исправлять. */
    OFF;

    companion object {
        fun of(info: EditorInfo?): FieldMode {
            info ?: return OFF
            val type = info.inputType
            val cls = type and InputType.TYPE_MASK_CLASS
            val variation = type and InputType.TYPE_MASK_VARIATION
            if (cls != InputType.TYPE_CLASS_TEXT) return OFF
            val sensitive = listOf(InputType.TYPE_TEXT_VARIATION_PASSWORD, InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
                InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD, InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
                InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, InputType.TYPE_TEXT_VARIATION_URI)
            if (variation in sensitive) return OFF
            if (type and InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS != 0) return OFF
            val action = info.imeOptions and EditorInfo.IME_MASK_ACTION
            if (action == EditorInfo.IME_ACTION_SEARCH) return SUGGESTIONS_ONLY
            return FULL
        }
    }
}
