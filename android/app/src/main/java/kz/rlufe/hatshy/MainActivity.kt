package kz.rlufe.hatshy

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.window.OnBackInvokedDispatcher
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/** Приложение: три вкладки (главная, записи, настройки) и экран записи поверх них. */
class MainActivity : Activity() {
    val app get() = application as HatshyApp
    lateinit var ui: Ui
    private lateinit var content: FrameLayout
    private lateinit var tabs: LinearLayout
    private var tab = 0
    private val tabLabels = ArrayList<TextView>()
    private val tabIcons = ArrayList<android.widget.ImageView>()
    private val stack = ArrayList<Screen>()
    private var root: Screen? = null
    private val modelListener: () -> Unit = {
        current()?.refresh()
        updateTabs()
    }
    private val modelStoreListener: () -> Unit = { current()?.refresh() }
    private val recordsListener: () -> Unit = {
        runOnUiThread { if (!isDestroyed) current()?.refresh() }
    }
    private val pendingListener: () -> Unit = { openPending() }

    private var welcome: WelcomeScreen? = null

    private fun current(): Screen? = stack.lastOrNull() ?: welcome ?: root

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        perf("activity.onCreate begin")
        tab = savedInstanceState?.getInt("tab") ?: 0
        Prefs.init(this)
        ModelKind.isWeakPhone = (getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager)
            .let { am -> android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }.totalMem < 5_000_000_000L }
        perf("before ui")
        ui = Ui(this)
        window.statusBarColor = ui.background
        window.navigationBarColor = ui.background
        if (!ui.isDark) {
            // Светлая тема: тёмные значки в строке состояния и на панели навигации.
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        }
        perf("before build")
        build()
        perf("after build")
        app.model.listen(modelListener)
        app.models.listen(modelStoreListener)
        app.records.listen(recordsListener)
        app.model.listen(pendingListener)
        // Кто уже пользуется приложением (модель стоит), первый запуск не видит.
        if (!Prefs.flag(Prefs.WELCOME) && !Prefs.flag("firstRunStarted") && Prefs.flag(Prefs.SHOW_PRIVACY) && app.models.isReady) Prefs.set(Prefs.WELCOME, true)
        if (!Prefs.flag(Prefs.SHOW_PRIVACY)) showPrivacy() else showFirstRun()
        // Холодный старт у того, кто первый запуск уже прошёл: короткая заставка поверх окна (поворот и возврат из фона её не повторяют).
        if (LaunchSplash.shouldPlay(this, savedInstanceState == null, Prefs.flag(Prefs.WELCOME))) startLaunchSplash()
        perf("activity.onCreate end")
        window.decorView.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean { perf("first predraw"); window.decorView.viewTreeObserver.removeOnPreDrawListener(this); return true }
        })
    }

    /** Заставка холодного старта на всё окно, в том числе под строкой состояния и нижней панелью; по окончании всё возвращается как было. */
    private fun startLaunchSplash() {
        val decor = window.decorView as ViewGroup
        @Suppress("DEPRECATION") val flags = decor.systemUiVisibility
        val statusColor = window.statusBarColor
        val navColor = window.navigationBarColor
        window.statusBarColor = BrandMark.NAVY
        window.navigationBarColor = BrandMark.NAVY
        // Фон заставки тёмный: светлые значки в строке состояния и на панели, даже в светлой теме.
        @Suppress("DEPRECATION")
        decor.systemUiVisibility = flags and (View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR).inv()
        var splash: LaunchSplash? = null
        splash = LaunchSplash(this, ui) {
            if (!isDestroyed) {
                window.statusBarColor = statusColor
                window.navigationBarColor = navColor
                @Suppress("DEPRECATION")
                decor.systemUiVisibility = flags
            }
            val v = splash
            if (v != null) decor.post { decor.removeView(v) }
        }
        decor.addView(splash, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    private fun perf(what: String) = android.util.Log.i("HatshyPerf", "$what +${android.os.SystemClock.elapsedRealtime() - android.os.Process.getStartElapsedRealtime()}ms")

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putInt("tab", tab)
    }

    private lateinit var rootFrame: LinearLayout
    private var imeShown = false
    private var topInset = 0
    private val statusScrim = android.graphics.drawable.ColorDrawable()
    private var scrimOn = false

    /** Цвет строки состояния. С Android 15 statusBarColor не работает, поэтому красим полосу сверху сами. */
    private fun setStatusColor(color: Int?) {
        window.statusBarColor = color ?: ui.background
        if (color != null && !scrimOn) { rootFrame.overlay.add(statusScrim); scrimOn = true }
        if (color == null && scrimOn) { rootFrame.overlay.remove(statusScrim); scrimOn = false }
        if (color != null) { statusScrim.color = color; statusScrim.setBounds(0, 0, rootFrame.width, topInset); rootFrame.invalidate() }
    }

    private fun build() {
        val frame = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(ui.background) }
        rootFrame = frame
        frame.addOnLayoutChangeListener { v, l, _, r, _, _, _, _, _ -> if (scrimOn) { statusScrim.setBounds(0, 0, r - l, topInset); v.invalidate() } }
        content = FrameLayout(this)
        tabs = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setBackgroundColor(ui.navSurface) }
        val names = listOf(tr("Главная"), tr("Записи"), tr("Настройки"))
        val kinds = listOf(Glyph.Kind.HOME, Glyph.Kind.WAVE, Glyph.Kind.SLIDERS)
        tabLabels.clear(); tabIcons.clear()
        for ((i, n) in names.withIndex()) {
            val icon = android.widget.ImageView(this).apply {
                setImageDrawable(Glyph(kinds[i], ui.secondary, 0.1f))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }
            // Размер у всех трёх подписей общий: его подбирает fitTabLabels под самую длинную.
            val label = TextView(this).apply {
                text = n
                gravity = Gravity.CENTER
                textSize = 13f
                maxLines = 1
                setPadding(ui.dp(4), ui.dp(2), ui.dp(4), 0)
            }
            tabLabels += label; tabIcons += icon
            tabs.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                minimumHeight = ui.dp(76)
                setPadding(0, ui.dp(6), 0, ui.dp(6))
                contentDescription = n
                setOnClickListener { selectTab(i) }
                addView(FrameLayout(this@MainActivity).apply {
                    addView(icon, FrameLayout.LayoutParams(ui.dp(27), ui.dp(27), Gravity.CENTER))
                }, LinearLayout.LayoutParams(ui.dp(66), ui.dp(34)))
                addView(label, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        tabs.addOnLayoutChangeListener { _, l, _, r, _, ol, _, or, _ -> if (r - l != or - ol) fitTabLabels() }
        frame.addView(content, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        frame.addView(tabs, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        // С Android 15 окно рисуется под системными панелями: отступ снизу под жестовую полосу и клавиатуру задаём сами.
        frame.setOnApplyWindowInsetsListener { v, insets ->
            val bottom = if (Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.navigationBars() or WindowInsets.Type.ime()).bottom
            } else {
                @Suppress("DEPRECATION") insets.systemWindowInsetBottom
            }
            val top = if (Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.statusBars() or WindowInsets.Type.displayCutout()).top
            } else {
                @Suppress("DEPRECATION") insets.systemWindowInsetTop
            }
            v.setPadding(0, top, 0, bottom)
            topInset = top
            if (scrimOn) statusScrim.setBounds(0, 0, v.width, top)
            // Пока открыта клавиатура, вкладки не нужны: они съедают место над ней.
            imeShown = Build.VERSION.SDK_INT >= 30 && insets.isVisible(WindowInsets.Type.ime())
            updateTabs()
            insets
        }
        setContentView(frame)
        // С targetSdk 33+ кнопка «назад» приходит сюда, а onBackPressed уже не вызывается.
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT) {
                if (stack.isNotEmpty()) back() else finish()
            }
        }
        selectTab(tab)
    }

    /** Язык интерфейса сменился: экраны собираются заново. */
    fun recreateScreens() {
        stack.forEach { it.onDestroy() }
        stack.clear()
        root?.onDestroy()
        build()
    }

    /** Узкий экран или крупный шрифт: одинаковый для всех подписей размер, по самой длинной, чтобы они стояли ровно и не обрезались. */
    private fun fitTabLabels() {
        val views = tabLabels
        if (views.isEmpty()) return
        val slot = tabs.width / views.size - ui.dp(8)
        if (slot <= 0) return
        var size = 13f
        val paint = android.text.TextPaint(views[0].paint).apply { typeface = android.graphics.Typeface.DEFAULT_BOLD }
        while (size > 8f) {
            paint.textSize = size * resources.displayMetrics.scaledDensity
            if (views.all { paint.measureText(it.text.toString()) <= slot }) break
            size -= 0.5f
        }
        for (v in views) if (v.textSize != size * resources.displayMetrics.scaledDensity) v.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, size)
    }

    private fun updateTabs() {
        val inSession = current() is RecordScreen && app.model.state != AppModel.State.Idle
        tabs.visibility = if (imeShown || welcome != null || inSession) View.GONE else View.VISIBLE
    }

    private fun selectTab(i: Int) {
        tab = i
        stack.forEach { it.onDestroy() }
        stack.clear()
        root?.onDestroy()
        root = when (i) { 0 -> RecordScreen(this); 1 -> FeedScreen(this); else -> SettingsScreen(this) }
        show(root!!)
        paintTabs()
        updateTabs()
    }

    private fun paintTabs() {
        for (k in tabLabels.indices) {
            val color = if (k == tab) ui.accent else ui.secondary
            tabs.getChildAt(k).isSelected = k == tab
            (tabIcons[k].parent as View).background = if (k == tab) ui.rounded(ui.selected, 17) else null
            tabLabels[k].setTypeface(null, if (k == tab) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL)
            tabLabels[k].setTextColor(color)
            (tabIcons[k].drawable as? Glyph)?.color = color
            tabIcons[k].invalidate()
        }
    }

    private fun show(screen: Screen) {
        // Волны перехода (если идут) остаются поверх, меняется только экран под ними.
        for (i in content.childCount - 1 downTo 0) if (content.getChildAt(i) !is WaveTransition) content.removeViewAt(i)
        content.addView(screen.view, 0, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    private var waving = false

    /** Смена экрана под волнами; без анимаций или если волны уже идут, меняется сразу. */
    private fun transition(swap: () -> Unit) {
        if (waving || content.width == 0 || !IntroView.animationsOn(this)) { swap(); return }
        waving = true
        content.addView(WaveTransition(this, ui, swap) { waving = false; (0 until content.childCount).map { content.getChildAt(it) }.filterIsInstance<WaveTransition>().forEach { content.removeView(it) } },
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    fun push(screen: Screen) { stack.add(screen); transition { show(screen) } }

    fun back() {
        if (stack.isEmpty()) return
        stack.removeAt(stack.size - 1).onDestroy()
        val target = current()!!
        transition { show(target); target.refresh() }
    }

    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onBackPressed() { if (stack.isNotEmpty()) back() else super.onBackPressed() }

    fun openRecord(record: Record) = push(DetailScreen(this, record))
    fun openArchive() = selectTab(1)
    fun openSettings() = selectTab(2)
    fun openKeyboard() {
        when {
            !isKeyboardEnabled() -> openKeyboardSettings()
            !isKeyboardCurrent() -> pickKeyboard()
            else -> push(KeyboardSettingsScreen(this))
        }
    }

    private fun openPending() {
        val record = app.model.opened ?: return
        app.model.opened = null
        selectTab(1)
        openRecord(record)
    }

    override fun onResume() {
        super.onResume()
        app.models.resume()
        app.records.reload()
        current()?.refresh()
    }

    override fun onDestroy() {
        app.model.unlisten(modelListener)
        app.model.unlisten(pendingListener)
        app.models.unlisten(modelStoreListener)
        app.records.unlisten(recordsListener)
        stack.forEach { it.onDestroy() }
        root?.onDestroy()
        super.onDestroy()
    }

    // Действия

    fun toggleRecording() {
        if (!Dictation.hasPermission(this)) { requestMicrophone(); return }
        app.model.toggleRecording()
    }

    fun requestMicrophone() {
        val permissions = if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS)
        else arrayOf(Manifest.permission.RECORD_AUDIO)
        requestPermissions(permissions, 1)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        current()?.refresh()
    }

    fun startDownload(kind: ModelKind) {
        if (app.models.isOnMetered()) {
            AlertDialog.Builder(this).setTitle(tr("Скачать по мобильной сети"))
                .setMessage(fileSize(kind.totalSize))
                .setPositiveButton(tr("Скачать")) { _, _ -> app.models.download(kind, true) }
                .setNegativeButton(tr("Отмена")) { _, _ -> }
                .show()
        } else app.models.download(kind, false)
    }

    fun pickAudio() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "video/*"))
        startActivityForResult(intent, 2)
    }

    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 2 && resultCode == RESULT_OK) data?.data?.let { confirmImport(it) }
    }

    private fun confirmImport(uri: Uri) {
        val fileName = ui.label(uri.lastPathSegment?.substringAfterLast('/').orEmpty(), 17f, ui.text, true)
        val sheet = android.app.Dialog(this)
        val panel = ui.column(22, 18).apply {
            background = ui.rounded(ui.background, 28)
            addView(ui.label(tr("Расшифровать файл"), 22f, ui.text, true))
            addView(ui.card(fileName))
            addView(ui.label(tr("Распознавание на устройстве. В записях сохранится только текст."), 15f, ui.secondary))
            addView(ui.button(tr("Расшифровать"), primary = true) {
                sheet.dismiss()
                if (tab != 0) selectTab(0)
                app.model.transcribe(uri)
            })
            addView(ui.button(tr("Отмена")) { sheet.dismiss() })
        }
        sheet.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        sheet.setContentView(ui.scroll(panel).apply {
            setBackgroundColor(android.graphics.Color.TRANSPARENT)
            isFillViewport = false
        })
        sheet.setCanceledOnTouchOutside(true)
        sheet.window?.apply {
            setBackgroundDrawable(android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT))
            setGravity(Gravity.BOTTOM)
        }
        sheet.show()
        sheet.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        // Облачный провайдер может отвечать медленно, меню не ждёт имени.
        Thread {
            val name = app.model.fileName(uri)
            runOnUiThread {
                if (sheet.isShowing && !isDestroyed && name.isNotBlank()) fileName.text = name
            }
        }.start()
    }

    fun isKeyboardEnabled(): Boolean {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        return imm.enabledInputMethodList.any { it.packageName == packageName }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // После системного выбора клавиатуры Activity не всегда получает onResume.
        if (hasFocus && stack.isEmpty()) { welcome?.refresh(); (root as? SettingsScreen)?.refresh() }
    }

    fun isKeyboardCurrent(): Boolean =
        Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)?.startsWith("$packageName/") == true

    fun openKeyboardSettings() = startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
    fun pickKeyboard() = (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).showInputMethodPicker()
    fun openLink(url: String) = startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))

    /** Первый запуск тремя шагами поверх вкладок, пока не нажато «Начать». */
    private fun showFirstRun() {
        if (Prefs.flag(Prefs.WELCOME)) { welcome = null; updateTabs(); return }
        Prefs.set("firstRunStarted", true)
        tabs.visibility = View.GONE
        // Строка состояния в цвет шапки с волнами, пока показан первый запуск.
        setStatusColor(0xFF12397F.toInt())
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = window.decorView.systemUiVisibility and View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
        val screen = WelcomeScreen(this) {
            setStatusColor(null)
            if (!ui.isDark) {
                @Suppress("DEPRECATION")
                window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            }
            Prefs.set(Prefs.WELCOME, true)
            welcome?.onDestroy(); welcome = null
            updateTabs()
            selectTab(0)
        }
        welcome = screen
        show(screen)
    }

    private fun showPrivacy() {
        AlertDialog.Builder(this)
            .setTitle(tr("Конфиденциальность"))
            .setMessage(tr("На казахском, русском и английском. Речь распознаётся на самом телефоне и никуда не отправляется."))
            .setPositiveButton(tr("Начать")) { _, _ -> Prefs.set(Prefs.SHOW_PRIVACY, true); showFirstRun() }
            .setNeutralButton(tr("Политика конфиденциальности")) { _, _ ->
                Prefs.set(Prefs.SHOW_PRIVACY, true)
                showFirstRun()
                push(TextScreen(this, tr("Политика конфиденциальности"), SettingsScreen.privacyText(this), markdown = true))
            }
            .setCancelable(false)
            .show()
    }
}
