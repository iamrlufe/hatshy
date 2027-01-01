package kz.rlufe.hatshy

import android.content.Context
import android.text.InputType
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import kz.rlufe.hatshy.core.Suggester
import kz.rlufe.hatshy.core.WordIndex
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.channels.FileChannel

sealed class Key {
    /** [alternate] вводится долгим нажатием. */
    data class Text(val text: String, val alternate: String? = null) : Key()
    object Shift : Key()
    object Delete : Key()
    object Page : Key()
    object Globe : Key()
    object Space : Key()
    object Enter : Key()
}

enum class ShiftState { OFF, ON, LOCKED }

/** Клавиатура для [Typing]: состояния, которые набор читает и меняет. */
interface TypingHost {
    val connection: InputConnection?
    val editor: EditorInfo?
    var shift: ShiftState
    fun toggleSymbols()
    fun switchKeyboard()
    fun sendEnter()
    fun feedback(key: Key)
    fun suggestionsChanged()
}

/** Набор: вводит нажатое, следит за заглавными и показывает подсказки. Порт Keyboard/Typing.swift. */
class Typing(private val context: Context, private val host: TypingHost) {
    var suggestions: List<Suggester.Suggestion> = emptyList()
        private set
    /** Слово, которое подставится само по пробелу: в подсказках оно выделено. */
    var correction: String? = null
        private set
    var likely: Map<Char, Double> = emptyMap()
        private set

    init { current = this }

    private val file = File(context.filesDir, "learned.json")
    private val suggester: Suggester? = loadIndex()?.let { Suggester(it, loadMemory()) }
    /** Пробел после подсказки поставили мы: перед знаком препинания его нужно убрать. */
    private var hasAutoSpace = false
    /** Последнее исправление, пока его можно отменить: что стояло и что стоит теперь вместе со знаком. */
    private var undo: Pair<String, String>? = null
    private var lastSpace = 0L
    private var unsaved = 0

    private fun loadIndex(): WordIndex? {
        // Словарь лежит в ассетах сжатым видом нельзя отобразить в память: копируем один раз в файл.
        val f = File(context.filesDir, "words.bin")
        if (!f.exists() || f.length() == 0L) context.assets.open("words.bin").use { i -> f.outputStream().use { i.copyTo(it) } }
        return FileChannel.open(f.toPath()).use { WordIndex.open(it.map(FileChannel.MapMode.READ_ONLY, 0, it.size())) }
    }

    private fun loadMemory(): Suggester.Memory {
        val memory = Suggester.Memory()
        try {
            val json = JSONObject(file.readText())
            val counts = json.getJSONObject("counts")
            for (k in counts.keys()) memory.counts[k] = counts.getInt(k)
            val kept = json.getJSONArray("kept")
            for (i in 0 until kept.length()) memory.kept.add(kept.getString(i))
        } catch (_: Exception) {}
        return memory
    }

    private val ic get() = host.connection
    private val before: String get() = ic?.getTextBeforeCursor(60, 0)?.toString() ?: ""
    private val after: String get() = ic?.getTextAfterCursor(60, 0)?.toString() ?: ""
    private val mode get() = FieldMode.of(host.editor)
    /** Исправлять и запоминать слова можно только в обычном тексте. */
    private val isPlainText get() = mode == FieldMode.FULL

    private val canLearn get() = isPlainText &&
        ((host.editor?.imeOptions ?: 0) and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING) == 0

    fun endInput() {
        save()
        undo = null
        hasAutoSpace = false
        lastSpace = 0L
        correction = null
        suggestions = emptyList()
        likely = emptyMap()
    }

    private fun deleteBack(n: Int) { if (n > 0) ic?.deleteSurroundingText(n, 0) }

    fun press(key: Key, text: String) {
        val connection = ic ?: return
        val undo = undo
        this.undo = null
        when (key) {
            is Key.Text -> {
                val isPunctuation = text.length == 1 && text[0] in ".,!?:;)»…"
                if (isPunctuation && hasAutoSpace && before.lastOrNull() == ' ') deleteBack(1)
                if (text.all { Suggester.isLetter(it) }) connection.commitText(text, 1) else finishWord(text)
                hasAutoSpace = false
                if (host.shift == ShiftState.ON) host.shift = ShiftState.OFF
            }
            Key.Space -> {
                val old = before
                // Два пробела подряд: точка.
                if (old.lastOrNull() == ' ' && old.dropLast(1).lastOrNull()?.isLetter() == true && System.currentTimeMillis() - lastSpace < 500) {
                    deleteBack(1)
                    connection.commitText(". ", 1)
                } else finishWord(" ")
                lastSpace = System.currentTimeMillis()
                hasAutoSpace = false
            }
            Key.Enter -> { finishWord(""); host.sendEnter(); hasAutoSpace = false }
            Key.Delete -> {
                if (undo != null && before.endsWith(undo.second)) {
                    deleteBack(undo.second.length)
                    connection.commitText(undo.first, 1)
                    keep(undo.first)
                } else {
                    val selected = connection.getSelectedText(0)
                    if (selected.isNullOrEmpty()) {
                        // Удаляем целый символ, а не половину суррогатной пары.
                        connection.deleteSurroundingTextInCodePoints(1, 0)
                    } else connection.commitText("", 1)
                }
                hasAutoSpace = false
            }
            Key.Page -> host.toggleSymbols()
            Key.Globe -> host.switchKeyboard()
            Key.Shift -> {}
        }
        refresh()
    }

    /** Заменяет слово под курсором выбранным. */
    fun choose(suggestion: Suggester.Suggestion) {
        val connection = ic ?: return
        host.feedback(Key.Space)
        val after = after
        val head = Suggester.lastWord(before)
        val tail = Suggester.firstWord(after)
        if (head + tail != suggestion.text) {
            connection.beginBatchEdit()
            if (tail.isNotEmpty()) connection.deleteSurroundingText(0, tail.length)
            deleteBack(head.length)
            connection.commitText(suggestion.text, 1)
            connection.endBatchEdit()
        }
        // Правка в середине текста: там пробел или знак уже стоит.
        if (after.drop(tail.length).isEmpty()) {
            connection.commitText(" ", 1)
            hasAutoSpace = true
        }
        undo = null
        if (suggestion is Suggester.Suggestion.Typed) keep(suggestion.text) else learn(suggestion.text, true)
        if (host.shift == ShiftState.ON) host.shift = ShiftState.OFF
        refresh()
    }

    /** Подсказки, исправление, заглавная в начале предложения. Вызывать при смене поля и после каждого ввода. */
    fun refresh() {
        val before = before
        val after = after
        correction = findCorrection(before, after)
        val mode = mode
        // В поиске только дополнения набираемого слова: подсказки для начала предложения там ни к чему.
        val hasWord = (Suggester.lastWord(before) + Suggester.firstWord(after)).isNotEmpty()
        suggestions = if (mode == FieldMode.FULL || (mode == FieldMode.SUGGESTIONS_ONLY && hasWord))
            suggester?.suggestions(before, after, correction) ?: emptyList() else emptyList()
        likely = if (mode == FieldMode.OFF) emptyMap() else suggester?.nextLetters(before) ?: emptyMap()
        if (host.shift != ShiftState.LOCKED) {
            val type = host.editor?.inputType ?: 0
            when {
                type and InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS != 0 -> host.shift = ShiftState.ON
                type and InputType.TYPE_TEXT_FLAG_CAP_WORDS != 0 -> host.shift = if (before.lastOrNull()?.isWhitespace() != false) ShiftState.ON else ShiftState.OFF
                type and InputType.TYPE_TEXT_FLAG_CAP_SENTENCES != 0 -> host.shift = if (Suggester.startsSentence(before)) ShiftState.ON else ShiftState.OFF
            }
        }
        host.suggestionsChanged()
    }

    private fun findCorrection(before: String, after: String): String? {
        // Правка в середине слова: пользователь занят им сам.
        if (!isPlainText || !Prefs.isOn(Prefs.AUTOCORRECTION) || after.firstOrNull()?.let { Suggester.isLetter(it) } == true) return null
        return suggester?.correction(before)
    }

    /** Слово дописано: исправляет его, если нужно, и ставит пробел или знак. */
    private fun finishWord(separator: String) {
        val connection = ic ?: return
        val before = before
        val word = Suggester.lastWord(before)
        val fixed = findCorrection(before, after)
        if (fixed != null) {
            deleteBack(word.length)
            connection.commitText(fixed + separator, 1)
            undo = word to fixed + separator
            learn(fixed, false)
        } else {
            learn(word, false)
            if (separator.isNotEmpty()) connection.commitText(separator, 1)
        }
    }

    private fun keep(word: String) {
        if (!canLearn) return
        suggester?.keep(word)
        unsaved++
    }

    private fun learn(word: String, isChosen: Boolean) {
        if (!canLearn) return
        suggester?.learn(word, isChosen)
        unsaved++
        if (unsaved >= 20) save()
    }

    fun save() {
        val s = suggester ?: return
        if (unsaved == 0) return
        try {
            val json = JSONObject()
            json.put("counts", JSONObject(s.memory.counts as Map<*, *>))
            json.put("kept", JSONArray(s.memory.kept.toList()))
            val tmp = File(context.filesDir, "learned.json.tmp")
            tmp.writeText(json.toString())
            if (tmp.renameTo(file)) unsaved = 0
        } catch (_: Exception) {}
    }

    /** «Забыть мои слова» в настройках. */
    fun forget() {
        suggester?.forget()
        unsaved = 1
        save()
    }

    companion object {
        /** Набор запущенной клавиатуры, если она есть: у приложения и клавиатуры один процесс. */
        var current: Typing? = null

        /** «Забыть мои слова»: и в памяти клавиатуры, и в файле. */
        fun forgetAll(context: Context) {
            current?.forget()
            File(context.filesDir, "learned.json").delete()
        }
    }

    @Suppress("unused") private fun keyEvent(code: Int) = KeyEvent(KeyEvent.ACTION_DOWN, code)
}
