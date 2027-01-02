package kz.rlufe.hatshy

import android.graphics.Typeface
import android.text.Editable
import android.text.SpannableString
import android.text.Spanned
import android.text.TextWatcher
import android.text.style.BackgroundColorSpan
import android.text.style.ForegroundColorSpan
import android.view.MotionEvent
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import java.text.DateFormat
import java.util.Date

/** Лента записей по дням со строкой поиска. */
class FeedScreen(private val activity: MainActivity) : Screen {
    private val ui = activity.ui
    private val records = activity.app.records
    private val list = ui.column(0, 8)
    private val search = ui.field(tr("Поиск по тексту")).apply {
        background = ui.rounded(ui.tint, 28)
        minimumHeight = ui.dp(54)
        compoundDrawablePadding = ui.dp(10)
        val icon = Glyph(Glyph.Kind.SEARCH, ui.secondary, 0.08f)
        icon.setBounds(0, 0, ui.dp(24), ui.dp(24))
        setCompoundDrawablesRelative(icon, null, null, null)
    }
    private var query = ""
    private var filter = Records.Filter.ALL
    private val durations = java.util.concurrent.ConcurrentHashMap<String, Int>()
    private val pending = java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<String, Boolean>())
    private val worker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private val searchRun = Runnable { limit = PAGE; refresh() }
    private var destroyed = false
    private lateinit var scroll: android.widget.ScrollView
    /** Сколько записей показывать: сначала порция, дальше по мере прокрутки. */
    private var limit = PAGE
    private var matches: List<Record> = emptyList()
    private var rendered = 0
    private var lastDay = Long.MIN_VALUE
    private var loggedAll = false
    /** Пока true, обновление ленты пропускается: карточку убирают вручную. */
    private var quiet = false
    private var undoBanner: View? = null
    private val metaViews = HashMap<String, TextView>()
    private val calendar = java.util.Calendar.getInstance()
    private var dayFormat = DateFormat.getDateInstance(DateFormat.LONG, Prefs.language.locale)
    private var timeFormat = DateFormat.getTimeInstance(DateFormat.SHORT, Prefs.language.locale)

    /**
     * Длительность звука записи. Считается в фоне по одной и запоминается: на главном потоке
     * MediaMetadataRetriever для десятков записей подвешивал ленту. Пока не посчитана, вернёт null;
     * когда посчитается, подпись этой карточки обновится на месте, лента не перестраивается
     * (иначе она прыгала бы под пальцем).
     */
    private fun duration(record: Record): Int? {
        val audio = record.audio ?: return null
        durations[record.name]?.let { return it.takeIf { d -> d > 0 } }
        if (pending.add(record.name)) {
            try {
                worker.execute {
                    val ms = try {
                        android.media.MediaMetadataRetriever().let { r ->
                            try { r.setDataSource(audio.absolutePath); r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toInt() ?: 0 } finally { r.release() }
                        }
                    } catch (e: Exception) { 0 }
                    durations[record.name] = ms
                    pending.remove(record.name)
                    handler.post { if (!destroyed) metaViews[record.name]?.let { bindMeta(it, record) } }
                }
            } catch (_: java.util.concurrent.RejectedExecutionException) { pending.remove(record.name) }
        }
        return null
    }

    override fun onDestroy() {
        destroyed = true
        handler.removeCallbacksAndMessages(null)
        worker.shutdownNow()
    }

    /** Свайп карточки влево удаляет запись; кнопка «Вернуть» отменяет. */
    private fun swipeToDelete(card: View, record: Record) {
        var downX = 0f; var downY = 0f; var swiping = false
        val slop = ui.dp(12); val threshold = ui.dp(96)
        card.setOnTouchListener { v, e ->
            when (e.action) {
                MotionEvent.ACTION_DOWN -> { downX = e.rawX; downY = e.rawY; swiping = false }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX; val dy = e.rawY - downY
                    if (!swiping && dx < -slop && Math.abs(dx) > Math.abs(dy) * 1.5f) { swiping = true; v.parent?.requestDisallowInterceptTouchEvent(true); v.cancelPendingInputEvents(); v.isPressed = false }
                    if (swiping) { v.translationX = minOf(0f, dx); v.alpha = 1f - minOf(0.6f, Math.abs(dx) / (v.width * 1.2f)) }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (swiping) {
                        val done = e.action == MotionEvent.ACTION_UP && e.rawX - downX < -threshold
                        v.animate().translationX(if (done) -v.width.toFloat() else 0f).alpha(if (done) 0f else 1f).setDuration(150)
                            .withEndAction { if (done) deleteCard(v, record) }.start()
                        swiping = false
                        return@setOnTouchListener true
                    }
                }
            }
            swiping
        }
    }

    /**
     * Удаление убирает только эту карточку (и опустевший заголовок дня), а не перестраивает всю ленту:
     * при сотнях показанных записей перестройка занимала секунды, и лента прыгала.
     */
    private fun deleteCard(card: View, record: Record) {
        val anchors = if (scroll.scrollY > 0) visibleCards() else emptyList()
        quiet = true
        try { records.delete(record) } finally { quiet = false }
        val at = list.indexOfChild(card)
        if (at < 0) { refresh(); return }
        list.removeViewAt(at)
        val before = list.getChildAt(at - 1)
        val after = list.getChildAt(at)
        if (before?.tag is Long && (after == null || after.tag is Long)) list.removeView(before)
        matches = matches.filter { it.name != record.name }
        metaViews.remove(record.name)
        rendered = maxOf(0, rendered - 1)
        if ((undoBanner?.let { list.indexOfChild(it) } ?: -1) < 0) undoBanner = null
        if (undoBanner == null) {
            undoBanner = ui.button(tr("Запись удалена. Вернуть")) {
                if (!records.undoDelete()) Ui.toast(activity, tr("Не удалось вернуть запись."))
            }.also { list.addView(it, 0) }
        }
        if (matches.isEmpty()) refresh() else {
            if (anchors.isNotEmpty()) restorePosition(anchors)
            handler.postDelayed({ loadMoreIfNear() }, 32)
        }
    }

    private fun mmss(ms: Int) = String.format("%d:%02d", ms / 60000, ms / 1000 % 60)

    /** Подсказка про клавиатуру, как на iOS: пока клавиатура не включена и подсказку не скрыли. */
    private fun keyboardHint(): View? {
        if (activity.isKeyboardEnabled() || Prefs.flag(HINT_HIDDEN)) return null
        val title = ui.label(tr("Диктуй прямо в WhatsApp"), 17f, ui.text, true)
        val close = ui.label("✕", 18f, ui.secondary).apply {
            gravity = android.view.Gravity.CENTER; minWidth = ui.dp(48); minHeight = ui.dp(48); contentDescription = tr("Скрыть подсказку")
            setOnClickListener { Prefs.set(HINT_HIDDEN, true); refresh() }
        }
        val head = ui.row(8).apply { addView(title, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)); addView(close) }
        return ui.card(head,
            ui.label(tr("Включи клавиатуру «Хатшы» в настройках Android: она диктует прямо в чатах."), 14f, ui.secondary),
            ui.button(tr("Включить клавиатуру"), primary = true) { activity.openKeyboardSettings() })
    }

    override val view: View = build()

    private fun build(): View {
        val column = ui.column(16, 12)
        column.addView(ui.row().apply {
            addView(ui.label(tr("Записи"), 30f, ui.text, true), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            addView(android.widget.ImageView(activity).apply {
                contentDescription = tr("Расшифровать файл")
                foreground = Glyph(Glyph.Kind.FOLDER, ui.accent, 0.24f)
                background = ui.actionSurface(ui.surface)
                setOnClickListener { activity.pickAudio() }
            }, ui.dp(48), ui.dp(48))
        })
        column.addView(search)
        val filters = ui.flow(6)
        val chips = listOf(
            Records.Filter.ALL to tr("Все"),
            Records.Filter.AUDIO to tr("Со звуком"),
            Records.Filter.TEXT to tr("Только текст")
        ).associate { (choice, title) ->
            val chip = ui.button(title) { }
            chip.minWidth = 0
            chip.minimumWidth = 0
            chip.setPadding(ui.dp(12), ui.dp(6), ui.dp(12), ui.dp(6))
            filters.addView(chip)
            choice to chip
        }
        fun select(choice: Records.Filter) {
            filter = choice
            for ((key, chip) in chips) {
                chip.isSelected = key == choice
                chip.setTextColor(if (chip.isSelected) ui.onAccent else ui.accent)
                chip.background = ui.actionSurface(if (chip.isSelected) ui.accent else ui.surface, 16)
            }
        }
        for ((key, chip) in chips) chip.setOnClickListener { select(key); refresh() }
        select(filter)
        column.addView(filters)
        column.addView(list)
        search.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) {
                query = s?.toString() ?: ""
                // Не перестраиваем ленту на каждую букву.
                handler.removeCallbacks(searchRun); handler.postDelayed(searchRun, 200)
            }
        })
        refresh()
        // Потянуть вниз: перечитать записи с телефона (с сервера обновлять нечего).
        scroll = ui.scroll(column)
        scroll.setOnScrollChangeListener { _, _, _, _, _ -> loadMoreIfNear() }
        return PullRefreshLayout(activity, ui, scroll) { done ->
            // Экран мог уже закрыться (пул остановлен): тогда тянуть нечего, иначе вылет RejectedExecutionException.
            try {
                worker.execute {
                    records.reload()
                    handler.post { if (!destroyed) done() }
                }
            } catch (_: java.util.concurrent.RejectedExecutionException) { done() }
        }
    }

    override fun refresh() {
        if (quiet) return
        val began = System.nanoTime()
        dayFormat = DateFormat.getDateInstance(DateFormat.LONG, Prefs.language.locale)
        timeFormat = DateFormat.getTimeInstance(DateFormat.SHORT, Prefs.language.locale)
        // Запоминаем, какие карточки сейчас на экране, чтобы после перестройки лента осталась на месте.
        val anchors = if (::scroll.isInitialized && scroll.scrollY > 0) visibleCards() else emptyList()
        list.removeAllViews()
        metaViews.clear()
        undoBanner = records.deleted?.let { ui.button(tr("Запись удалена. Вернуть")) {
            if (!records.undoDelete()) Ui.toast(activity, tr("Не удалось вернуть запись."))
        }.also { list.addView(it) } }
        if (query.isEmpty() && filter == Records.Filter.ALL) keyboardHint()?.let { list.addView(it) }
        matches = records.matching(query, filter)
        if (matches.isEmpty()) {
            list.addView(ui.label(if (query.isBlank()) tr("Записей пока нет") else tr("Ничего не найдено"), 16f, ui.secondary))
            if (query.isBlank() && filter == Records.Filter.ALL) list.addView(ui.label(tr("Нажми на микрофон и говори. Здесь сохранятся звук и текст."), 14f, ui.secondary))
        }
        rendered = 0
        lastDay = Long.MIN_VALUE
        loggedAll = false
        append(maxOf(limit, PAGE))
        if (anchors.isNotEmpty()) restorePosition(anchors)
        android.util.Log.i("HatshyPerf", "feed refresh: $rendered of ${matches.size} records, ${list.childCount} views in ${(System.nanoTime() - began) / 1_000_000}ms")
        handler.postDelayed({ loadMoreIfNear() }, 32)
    }

    private fun startOfDay(time: Long): Long = calendar.run {
        timeInMillis = time; set(java.util.Calendar.HOUR_OF_DAY, 0); set(java.util.Calendar.MINUTE, 0); set(java.util.Calendar.SECOND, 0); set(java.util.Calendar.MILLISECOND, 0)
        timeInMillis
    }

    /** Добавляет в конец ленты ещё [count] карточек; заголовок дня ставится, только когда день сменился (в том числе на стыке порций). */
    private fun append(count: Int) {
        val end = minOf(matches.size, rendered + count)
        for (i in rendered until end) {
            val record = matches[i]
            val day = startOfDay(record.date)
            if (day != lastDay) {
                list.addView(ui.label(dayFormat.format(Date(day)), 14f, ui.secondary, true).apply { tag = day })
                lastDay = day
            }
            list.addView(card(record))
        }
        val before = rendered
        rendered = end
        if (end > before) limit = maxOf(limit, end)
    }

    /** Когда до конца показанного остаётся меньше двух экранов, добавляет следующую порцию. */
    private fun loadMoreIfNear() {
        if (destroyed || !::scroll.isInitialized) return
        val content = scroll.getChildAt(0) ?: return
        if (scroll.height == 0) return
        if (rendered < matches.size && content.height - (scroll.scrollY + scroll.height) < scroll.height * 2) {
            val began = System.nanoTime()
            val from = rendered
            // Небольшими кусками, по одному на кадр: 30 карточек сразу на слабом телефоне дают заметный рывок.
            append(CHUNK)
            android.util.Log.i("HatshyPerf", "feed more: $from..$rendered of ${matches.size} in ${(System.nanoTime() - began) / 1_000_000}ms")
            handler.postDelayed({ loadMoreIfNear() }, 32)
        } else if (rendered >= matches.size && !loggedAll) {
            loggedAll = true
            val heads = (0 until list.childCount).mapNotNull { list.getChildAt(it).tag as? Long }
            android.util.Log.i("HatshyPerf", "feed all shown: $rendered records, ${heads.size} day headers, ${heads.toSet().size} distinct")
        }
    }

    private fun visibleCards(): List<Pair<String, Int>> {
        val out = ArrayList<Pair<String, Int>>()
        val top = scroll.scrollY
        for (i in 0 until list.childCount) {
            val v = list.getChildAt(i)
            val name = v.tag as? String ?: continue
            if (v.bottom > top) { out.add(name to v.top - top); if (out.size >= 4) break }
        }
        return out
    }

    private fun restorePosition(anchors: List<Pair<String, Int>>) {
        val observer = scroll.viewTreeObserver
        observer.addOnGlobalLayoutListener(object : android.view.ViewTreeObserver.OnGlobalLayoutListener {
            override fun onGlobalLayout() {
                if (observer.isAlive) observer.removeOnGlobalLayoutListener(this)
                for ((name, offset) in anchors) {
                    val v = (0 until list.childCount).map { list.getChildAt(it) }.firstOrNull { it.tag == name } ?: continue
                    scroll.scrollTo(0, maxOf(0, v.top - offset))
                    return
                }
            }
        })
    }

    private fun bindMeta(meta: TextView, record: Record) {
        val time = timeFormat.format(Date(record.date))
        if (record.audio != null) {
            // Однотонный значок звука вместо эмодзи: цвет берётся у текста.
            val size = (14 * activity.resources.displayMetrics.scaledDensity).toInt()
            val icon = Glyph(Glyph.Kind.SPEAKER, ui.secondary, 0.05f).apply { setBounds(0, 0, size, size) }
            val span = android.text.SpannableString("$time  \u200B")
            span.setSpan(android.text.style.ImageSpan(icon, android.text.style.ImageSpan.ALIGN_BASELINE), span.length - 1, span.length, 0)
            meta.text = duration(record)?.let { android.text.SpannableStringBuilder(span).append(" ").append(mmss(it)) } ?: span
        } else meta.text = time
    }

    private fun card(record: Record): View {
        val title = ui.label(records.title(record), 17f, ui.text, true)
        val preview = TextView(activity).apply {
            setTextColor(ui.secondary)
            textSize = 16f
            maxLines = 3
            text = highlight(records.preview(record, query), query)
        }
        val meta = ui.label("", 12f, ui.secondary)
        metaViews[record.name] = meta
        bindMeta(meta, record)
        val recordText = records.text(record)
        val bottom = ui.row(8).apply {
            addView(meta, android.widget.LinearLayout.LayoutParams(0, android.widget.LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            if (recordText.isNotEmpty()) addView(ui.label(tr("Скопировать"), 14f, ui.accent).apply {
                minimumHeight = ui.dp(48)
                gravity = android.view.Gravity.CENTER_VERTICAL
                setPadding(ui.dp(12), ui.dp(8), 0, ui.dp(8))
                setOnClickListener {
                    (activity.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                        .setPrimaryClip(android.content.ClipData.newPlainText(appName(), recordText))
                    Ui.toast(activity, tr("Скопировано"))
                }
            })
        }
        return ui.card(title, preview, bottom).apply { tag = record.name; setOnClickListener { activity.openRecord(record) }; swipeToDelete(this, record) }
    }

    /** Найденное выделено. */
    private fun highlight(text: String, q: String): CharSequence {
        val span = SpannableString(text)
        val needle = q.trim()
        if (needle.isEmpty()) return span
        var at = text.indexOf(needle, 0, ignoreCase = true)
        while (at >= 0) {
            span.setSpan(BackgroundColorSpan(ui.flame), at, at + needle.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            span.setSpan(ForegroundColorSpan(ui.onFlame), at, at + needle.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            at = text.indexOf(needle, at + needle.length, ignoreCase = true)
        }
        return span
    }

    private companion object { const val HINT_HIDDEN = "keyboardHintHidden"; const val PAGE = 30; const val CHUNK = 10 }
}
