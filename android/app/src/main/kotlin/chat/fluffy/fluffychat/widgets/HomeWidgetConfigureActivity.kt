package chat.fluffy.fluffychat.widgets

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckedTextView
import android.widget.ListView
import android.widget.TextView
import androidx.compose.ui.graphics.toArgb
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.datastore.preferences.core.Preferences
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.state.getAppWidgetState
import androidx.glance.appwidget.state.updateAppWidgetState
import androidx.glance.unit.ColorProvider
import chat.fluffy.fluffychat.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Die Einstellungen eines Widgets, vom Launcher beim Ablegen oder über
 * „Einstellungen“ geöffnet. Was es zu wählen gibt, sagt [HomeWidget.options].
 */
class HomeWidgetConfigureActivity : Activity() {
    private val scope = MainScope()
    private var appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID

    /** In der Reihenfolge des Antippens; null, bis der Zustand geladen ist. */
    private var chosen: MutableList<String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        appWidgetId = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
        // Gilt, solange nicht gespeichert ist, auch für „Zurück“.
        answer(RESULT_CANCELED)
        val widget = HomeWidgets.widget(this, appWidgetId) ?: return finish()
        scope.launch {
            val snapshot = withContext(Dispatchers.IO) {
                HomeWidgetStore(this@HomeWidgetConfigureActivity).load()
            }
            val texts = snapshot.localized(this@HomeWidgetConfigureActivity)
            val options = widget.options(texts, snapshot) ?: return@launch finish()
            val known = options.items.mapTo(mutableSetOf()) { it.id }
            val before = savedInstanceState?.getStringArrayList(CHOSEN) ?: saved(widget)
            chosen = before.filterTo(mutableListOf()) { it in known }
            show(widget, options, snapshot, texts)
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        chosen?.let { outState.putStringArrayList(CHOSEN, ArrayList(it)) }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private suspend fun saved(widget: HomeWidget<*>): List<String> {
        val id = GlanceAppWidgetManager(this).getGlanceIdBy(appWidgetId)
        return widget.getAppWidgetState<Preferences>(this, id).choice
    }

    private fun show(
        widget: HomeWidget<*>,
        options: HomeWidgetOptions,
        snapshot: HomeWidgetSnapshot,
        texts: Context,
    ) {
        val chosen = chosen ?: return
        val colors = HomeWidgetColors(snapshot)
        val onSurface = colors.onSurface.argb()
        setContentView(R.layout.home_widget_configure)
        val root = findViewById<View>(R.id.home_widget_configure)
        root.setBackgroundColor(colors.background.argb())
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        findViewById<TextView>(R.id.home_widget_configure_title).apply {
            text = texts.getString(options.title)
            setTextColor(onSurface)
        }
        findViewById<TextView>(R.id.home_widget_configure_hint).apply {
            // Ohne Einträge steht hier, warum: abgemeldet oder Namen ausgeblendet.
            text = when {
                options.items.isNotEmpty() -> texts.getString(options.hint)
                snapshot.loggedIn -> snapshot.emptyText(texts.getString(options.hint))
                else -> snapshot.strings["loggedOut"]
                    ?: texts.getString(R.string.home_widget_logged_out)
            }
            setTextColor(colors.onSurfaceVariant.argb())
        }

        val multiple = options.max > 1
        val list = findViewById<ListView>(R.id.home_widget_configure_list)
        val marks = ColorStateList(
            arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
            intArrayOf(colors.primary.argb(), colors.onSurfaceVariant.argb()),
        )
        list.choiceMode =
            if (multiple) ListView.CHOICE_MODE_MULTIPLE else ListView.CHOICE_MODE_SINGLE
        list.adapter = object : ArrayAdapter<String>(
            this,
            if (multiple) {
                android.R.layout.simple_list_item_multiple_choice
            } else {
                android.R.layout.simple_list_item_single_choice
            },
            options.items.map { it.title },
        ) {
            override fun getView(position: Int, convertView: View?, parent: ViewGroup): View =
                super.getView(position, convertView, parent).also {
                    (it as CheckedTextView).setTextColor(onSurface)
                    it.checkMarkTintList = marks
                }
        }
        val shown = if (multiple) chosen else listOf(chosen.firstOrNull() ?: options.default)
        options.items.forEachIndexed { index, item ->
            if (item.id in shown) list.setItemChecked(index, true)
        }

        list.setOnItemClickListener { _, _, position, _ ->
            val id = options.items[position].id
            when {
                !multiple -> save(widget, listOf(id))
                !list.isItemChecked(position) -> chosen.remove(id)
                chosen.size < options.max -> chosen.add(id)
                else -> list.setItemChecked(position, false)
            }
        }
        findViewById<Button>(R.id.home_widget_configure_done).apply {
            // Auch ohne Einträge: Vor Android 12 legt der Launcher das Widget erst
            // nach einem OK ab. Die alte Auswahl bleibt dann, wie sie ist.
            val isEmpty = options.items.isEmpty()
            visibility = if (multiple || isEmpty) View.VISIBLE else View.GONE
            text = texts.getString(R.string.home_widget_configure_done)
            backgroundTintList = ColorStateList.valueOf(colors.primary.argb())
            setTextColor(colors.onPrimary.argb())
            setOnClickListener { if (isEmpty) done() else save(widget, chosen.toList()) }
        }
    }

    private fun save(widget: HomeWidget<*>, ids: List<String>) {
        // Inzwischen vom Homescreen genommen.
        HomeWidgets.widget(this, appWidgetId) ?: return finish()
        scope.launch {
            val context = this@HomeWidgetConfigureActivity
            val id = GlanceAppWidgetManager(context).getGlanceIdBy(appWidgetId)
            updateAppWidgetState(context, id) { it.choose(ids) }
            widget.update(context, id)
            done()
        }
    }

    private fun done() {
        answer(RESULT_OK)
        finish()
    }

    private fun answer(result: Int) = setResult(
        result,
        Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId),
    )

    private fun ColorProvider.argb() = getColor(this@HomeWidgetConfigureActivity).toArgb()

    private companion object {
        const val CHOSEN = "chosen"
    }
}
