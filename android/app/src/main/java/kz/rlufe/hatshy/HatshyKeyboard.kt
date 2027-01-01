package kz.rlufe.hatshy

import android.inputmethodservice.InputMethodService
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout

/** Казахская раскладка как в iOS-версии (Keyboard/KeyGrid.swift). Диктовка и подсказки пока не подключены. */
class HatshyKeyboard : InputMethodService() {
    private val rows = listOf("әіңғүұқөһ", "йцукенгшщзх", "фывапролджэ", "ячсмитьбю")

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        fun row() = LinearLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        }.also { root.addView(it) }
        fun key(parent: LinearLayout, label: String, weight: Float = 1f, action: () -> Unit) {
            parent.addView(Button(this).apply {
                text = label; isAllCaps = false; setOnClickListener { action() }
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, weight))
        }
        for (letters in rows) {
            val r = row()
            letters.forEach { c -> key(r, c.toString()) { currentInputConnection?.commitText(c.toString(), 1) } }
        }
        val bottom = row()
        key(bottom, ",") { currentInputConnection?.commitText(",", 1) }
        key(bottom, "пробел", 5f) { currentInputConnection?.commitText(" ", 1) }
        key(bottom, ".") { currentInputConnection?.commitText(".", 1) }
        key(bottom, "⌫") { currentInputConnection?.deleteSurroundingText(1, 0) }
        root.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 600)
        return root
    }
}
