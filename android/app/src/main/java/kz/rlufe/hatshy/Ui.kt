package kz.rlufe.hatshy

import android.app.Activity
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.RippleDrawable
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.*

/** Небольшие помощники для экранов без библиотек: цвета, кнопки, карточки. */
class Ui(val context: Context) {
    val density = context.resources.displayMetrics.density
    val isDark = Prefs.isDark(context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES)

    val background = if (isDark) 0xFF101722.toInt() else 0xFFF7F9FF.toInt()
    val surface = if (isDark) 0xFF1D2A3C.toInt() else Color.WHITE
    val text = if (isDark) 0xFFF6F8FF.toInt() else 0xFF11223E.toInt()
    val secondary = if (isDark) 0xFFB2C0D3.toInt() else 0xFF50627C.toInt()
    val accent = if (isDark) 0xFFA5C8FF.toInt() else 0xFF18468A.toInt()
    val onAccent = if (isDark) 0xFF102447.toInt() else Color.WHITE
    val tint = if (isDark) 0xFF253D61.toInt() else 0xFFE4EEFE.toInt()
    val navSurface = if (isDark) 0xFF152135.toInt() else 0xFFEFF3FC.toInt()
    val selected = if (isDark) tint else 0xFFD2E4FF.toInt()
    val rule = if (isDark) 0xFF35435A.toInt() else 0xFFDBE2EF.toInt()
    /** Оранжевый с иконки и тёмный знак на нём, одинаковые в обеих темах. */
    val flame = 0xFFFF8A1F.toInt()
    val onFlame = 0xFF0F1217.toInt()
    /** Оранжевый для текста: в светлой теме темнее, чтобы читался. */
    val voice = if (isDark) 0xFFFF8A1F.toInt() else 0xFFB35000.toInt()
    val danger = if (isDark) 0xFFFF6B5E.toInt() else 0xFFC62828.toInt()

    fun dp(v: Number) = (v.toFloat() * density).toInt()

    fun rounded(color: Int, radius: Int = 16) = GradientDrawable().apply { setColor(color); cornerRadius = dp(radius).toFloat() }

    fun actionSurface(color: Int, radius: Int = 16) = RippleDrawable(
        ColorStateList.valueOf(if (isDark) 0x28FFFFFF else 0x22102A50),
        rounded(color, radius), rounded(Color.WHITE, radius)
    )

    fun label(text: String, size: Float = 16f, color: Int = this.text, bold: Boolean = false): TextView = TextView(context).apply {
        this.text = text
        setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
        setTextColor(color)
        if (bold) setTypeface(null, Typeface.BOLD)
    }

    fun button(text: String, primary: Boolean = false, destructive: Boolean = false, onClick: () -> Unit): Button = Button(context).apply {
        this.text = text
        isAllCaps = false
        stateListAnimator = null
        elevation = 0f
        setTypeface(null, Typeface.NORMAL)
        setTextColor(if (primary) onAccent else if (destructive) danger else accent)
        background = actionSurface(if (primary) accent else surface)
        setPadding(dp(16), dp(10), dp(16), dp(10))
        minHeight = dp(48)
        minimumHeight = dp(48)
        setOnClickListener { onClick() }
    }

    fun column(padding: Int = 16, gap: Int = 12): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(padding), dp(padding), dp(padding), dp(padding))
        showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
        dividerDrawable = GradientDrawable().apply { setSize(1, dp(gap)); setColor(Color.TRANSPARENT) }
    }

    fun row(gap: Int = 8): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
        dividerDrawable = GradientDrawable().apply { setSize(dp(gap), 1); setColor(Color.TRANSPARENT) }
    }

    fun flow(gap: Int = 8): Flow = Flow(context, dp(gap))

    fun card(vararg children: View): LinearLayout = column(16, 8).apply {
        background = rounded(surface, 22)
        children.forEach { addView(it) }
    }


    /** Заголовок страницы; со стрелкой назад, если [onBack] задан. */
    fun pageTitle(title: String, size: Float = 28f, onBack: (() -> Unit)? = null): View {
        val row = row(0)
        if (onBack != null) row.addView(label("‹", 34f, voice).apply {
            gravity = Gravity.CENTER
            minWidth = dp(44); minHeight = dp(48)
            contentDescription = tr("Назад")
            setOnClickListener { onBack() }
        })
        val titleView = label(title, size, text, true)
        row.tag = titleView
        row.addView(titleView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        return row
    }

    /** Строка списка настроек: название слева, значение и «›» справа. */
    class ListRow(val view: LinearLayout, val value: TextView)

    fun listRow(title: String, value: String = "", chevron: Boolean = true, onClick: () -> Unit): ListRow {
        val valueView = label(value, 15f, secondary).apply {
            maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
            maxWidth = dp(150)
        }
        val big = context.resources.configuration.fontScale > 1.3f
        val chevronView = if (chevron) label("›", 22f, secondary) else null
        val row = LinearLayout(context).apply {
            orientation = if (big) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
            gravity = if (big) Gravity.START else Gravity.CENTER_VERTICAL
            minimumHeight = dp(52)
            setPadding(dp(16), dp(12), dp(16), dp(12))
            setOnClickListener { onClick() }
            if (big) {
                // Крупный шрифт: название на всю ширину, значение и «›» строкой ниже, слова не рвутся по слогам.
                addView(label(title, 16f), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                valueView.maxWidth = Int.MAX_VALUE
                val second = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL or Gravity.END }
                second.addView(valueView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                chevronView?.let { second.addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(8) }) }
                addView(second, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            } else {
                addView(label(title, 16f), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(valueView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(8) })
                chevronView?.let { addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(8) }) }
            }
        }
        return ListRow(row, valueView)
    }

    /** Группа строк в одной карточке с тонкими разделителями. */
    fun group(vararg rows: View): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        background = rounded(surface, 22)
        showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
        dividerDrawable = GradientDrawable().apply { setSize(1, 1); setColor(rule) }
        rows.forEach { addView(it) }
    }

    fun toggle(title: String, key: String, onChange: (Boolean) -> Unit = {}): Switch = Switch(context).apply {
        text = title
        setTextColor(this@Ui.text)
        isChecked = Prefs.isOn(key)
        setOnCheckedChangeListener { _, on -> Prefs.set(key, on); onChange(on) }
    }

    fun scroll(content: View): ScrollView = ScrollView(context).apply { addView(content); isFillViewport = true; setBackgroundColor(this@Ui.background) }

    fun field(hint: String, single: Boolean = true): EditText = EditText(context).apply {
        this.hint = hint
        setTextColor(this@Ui.text)
        setHintTextColor(secondary)
        inputType = if (single) InputType.TYPE_CLASS_TEXT else InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        background = rounded(surface, 12)
        setPadding(dp(14), dp(10), dp(14), dp(10))
    }

    fun match(view: View, height: Int = ViewGroup.LayoutParams.WRAP_CONTENT) { view.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, height) }

    companion object {
        fun toast(activity: Activity, text: String) = Toast.makeText(activity, text, Toast.LENGTH_SHORT).show()
    }
}
