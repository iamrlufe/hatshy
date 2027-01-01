package kz.rlufe.hatshy

import android.view.View

/** Экран приложения: одно представление и обновление при изменении модели. */
interface Screen {
    val view: View
    /** Вызывается при изменении состояния приложения, модели, записей или разрешений. */
    fun refresh() {}
    fun onDestroy() {}
}
