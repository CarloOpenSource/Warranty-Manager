package com.warrantymanager.ch2026

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Scrollbares Homescreen-Widget mit den nächsten Garantie-Ablaufdaten.
 *
 * Die App schreibt alle kommenden Einträge (als fertige Zeilen aus der
 * Widget-Vorlage, optional mit App-Akzentfarbe) nach
 * files/reminder_widget.json. [ReminderWidgetService] stellt sie als
 * scrollbare Liste bereit; das Widget ist horizontal und vertikal
 * skalierbar.
 */
class ReminderWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
        appWidgetManager.notifyAppWidgetViewDataChanged(
            appWidgetIds, R.id.widget_list
        )
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, ReminderWidgetProvider::class.java)
            )
            for (id in ids) {
                manager.updateAppWidget(id, buildViews(context))
            }
            manager.notifyAppWidgetViewDataChanged(ids, R.id.widget_list)
        }
    }

    private fun buildViews(context: Context): RemoteViews {
        // Zwischen zwei identischen Layouts wechseln: Manche Launcher
        // wenden bei gleicher Layout-ID die alten RemoteViews erneut an
        // und ignorieren Farbänderungen. Die wechselnde Layout-ID
        // erzwingt einen Neuaufbau mit den aktuellen Werten.
        val prefs = context.getSharedPreferences(
            "reminder_widget_state", Context.MODE_PRIVATE
        )
        val flip = prefs.getInt("layout_flip", 0)
        prefs.edit().putInt("layout_flip", 1 - flip).apply()
        val layoutId = if (flip == 0) {
            R.layout.reminder_widget
        } else {
            R.layout.reminder_widget_alt
        }
        val views = RemoteViews(context.packageName, layoutId)
        val accent = ReminderWidgetEntries.readData(context).accentColor

        // Farben immer explizit setzen (auch die Standardwerte), damit
        // der Launcher beim erneuten Anwenden der RemoteViews den
        // vorherigen Farbzustand verlässlich überschreibt.
        // Eine vom Nutzer gewählte Deckkraft (< 255) wird respektiert,
        // voll deckende Farben behalten die leicht transparente Optik.
        val backgroundColor = if (accent != null) {
            if (Color.alpha(accent) == 255) {
                ReminderWidgetEntries.withAlpha(accent, 230)
            } else {
                accent
            }
        } else {
            ReminderWidgetEntries.DEFAULT_BACKGROUND
        }
        val titleColor = if (accent != null) {
            ReminderWidgetEntries.contrastColor(accent)
        } else {
            Color.WHITE
        }
        val emptyColor = if (accent != null) {
            ReminderWidgetEntries.withAlpha(
                ReminderWidgetEntries.contrastColor(accent), 179
            )
        } else {
            ReminderWidgetEntries.DEFAULT_EMPTY_TEXT
        }
        views.setInt(R.id.widget_root, "setBackgroundColor", backgroundColor)
        views.setTextColor(R.id.widget_title, titleColor)
        views.setTextColor(R.id.widget_empty, emptyColor)

        val openIntent = Intent(context, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            context,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        views.setOnClickPendingIntent(R.id.widget_title, pending)
        views.setOnClickPendingIntent(R.id.widget_empty, pending)
        views.setPendingIntentTemplate(R.id.widget_list, pending)

        val adapterIntent = Intent(context, ReminderWidgetService::class.java)
        views.setRemoteAdapter(R.id.widget_list, adapterIntent)
        views.setEmptyView(R.id.widget_list, R.id.widget_empty)
        return views
    }

    companion object {
        const val ACTION_REFRESH = "com.warrantymanager.ch2026.REFRESH_WIDGET"
    }
}

/** Liefert die Einträge für die scrollbare Widget-Liste. */
class ReminderWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(
        intent: Intent
    ): RemoteViewsService.RemoteViewsFactory =
        ReminderWidgetFactory(applicationContext)
}

private class ReminderWidgetFactory(
    private val context: Context
) : RemoteViewsService.RemoteViewsFactory {

    private var data = ReminderWidgetEntries.WidgetData(emptyList(), null)

    override fun onCreate() {
        reload()
    }

    override fun onDataSetChanged() {
        reload()
    }

    override fun onDestroy() {
        data = ReminderWidgetEntries.WidgetData(emptyList(), null)
    }

    override fun getCount(): Int = data.entries.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(
            context.packageName, R.layout.reminder_widget_item
        )
        views.setTextViewText(R.id.widget_item_text, data.entries[position])
        val accent = data.accentColor
        val itemColor = if (accent != null) {
            ReminderWidgetEntries.withAlpha(
                ReminderWidgetEntries.contrastColor(accent), 230
            )
        } else {
            ReminderWidgetEntries.DEFAULT_ITEM_TEXT
        }
        views.setTextColor(R.id.widget_item_text, itemColor)
        views.setOnClickFillInIntent(R.id.widget_item_root, Intent())
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = true

    private fun reload() {
        data = ReminderWidgetEntries.readData(context)
    }
}

private object ReminderWidgetEntries {

    data class WidgetData(
        val entries: List<String>,
        val accentColor: Int?
    )

    val DEFAULT_BACKGROUND: Int = Color.parseColor("#E61E1E1E")
    val DEFAULT_EMPTY_TEXT: Int = Color.parseColor("#B3FFFFFF")
    val DEFAULT_ITEM_TEXT: Int = Color.parseColor("#E6FFFFFF")

    fun readData(context: Context): WidgetData {
        return try {
            val file = File(context.filesDir, "reminder_widget.json")
            if (!file.exists()) return WidgetData(emptyList(), null)
            val raw = file.readText().trim()
            if (raw.startsWith("{")) {
                val obj = JSONObject(raw)
                val accent = if (obj.has("accent") && !obj.isNull("accent")) {
                    obj.optLong("accent", Long.MIN_VALUE)
                        .takeIf { it != Long.MIN_VALUE }
                        ?.toInt()
                } else {
                    null
                }
                WidgetData(readRows(obj.optJSONArray("rows")), accent)
            } else {
                WidgetData(readRows(JSONArray(raw)), null)
            }
        } catch (_: Exception) {
            WidgetData(emptyList(), null)
        }
    }

    private fun readRows(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        val result = mutableListOf<String>()
        for (i in 0 until array.length()) {
            when (val item = array.opt(i)) {
                is String -> if (item.isNotBlank()) result.add(item)
                is JSONObject -> Unit
            }
        }
        return result
    }

    fun withAlpha(color: Int, alpha: Int): Int =
        (color and 0x00FFFFFF) or (alpha.coerceIn(0, 255) shl 24)

    fun contrastColor(background: Int): Int {
        val r = Color.red(background) / 255.0
        val g = Color.green(background) / 255.0
        val b = Color.blue(background) / 255.0
        fun linear(channel: Double): Double =
            if (channel <= 0.03928) channel / 12.92
            else Math.pow((channel + 0.055) / 1.055, 2.4)
        val luminance =
            0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return if (luminance > 0.5) Color.BLACK else Color.WHITE
    }
}
