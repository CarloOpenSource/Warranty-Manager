package com.warrantymanager.ch2026

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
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
 * Widget-Vorlage) nach files/reminder_widget.json. [ReminderWidgetService]
 * stellt sie als scrollbare Liste bereit; das Widget ist horizontal und
 * vertikal skalierbar.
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
        val views = RemoteViews(context.packageName, R.layout.reminder_widget)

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

    private var entries: List<String> = emptyList()

    override fun onCreate() {
        reload()
    }

    override fun onDataSetChanged() {
        reload()
    }

    override fun onDestroy() {
        entries = emptyList()
    }

    override fun getCount(): Int = entries.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(
            context.packageName, R.layout.reminder_widget_item
        )
        views.setTextViewText(R.id.widget_item_text, entries[position])
        views.setOnClickFillInIntent(R.id.widget_item_root, Intent())
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = true

    private fun reload() {
        entries = ReminderWidgetEntries.read(context)
    }
}

private object ReminderWidgetEntries {

    fun read(context: Context): List<String> {
        return try {
            val file = File(context.filesDir, "reminder_widget.json")
            if (!file.exists()) return emptyList()
            val array = JSONArray(file.readText())
            val result = mutableListOf<String>()
            for (i in 0 until array.length()) {
                when (val item = array.opt(i)) {
                    is String -> if (item.isNotBlank()) result.add(item)
                    is JSONObject -> {
                        // Älteres Format {name, expiry} – defensiv unterstützen.
                        val name = item.optString("name")
                        val expiry = parseDate(item.optString("expiry")) ?: continue
                        val days = daysUntil(expiry)
                        val suffix = when {
                            days < 0 -> context.getString(R.string.widget_expired)
                            days == 0 -> context.getString(R.string.widget_today)
                            else -> context.resources.getQuantityString(
                                R.plurals.widget_in_days, days, days
                            )
                        }
                        result.add(
                            if (name.isBlank()) suffix else "$name – $suffix"
                        )
                    }
                }
            }
            result
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun parseDate(value: String?): Date? {
        if (value.isNullOrBlank()) return null
        return try {
            SimpleDateFormat("dd.MM.yyyy", Locale.GERMANY).parse(value)
        } catch (_: Exception) {
            null
        }
    }

    private fun daysUntil(expiry: Date): Int {
        val today = Calendar.getInstance()
        val target = Calendar.getInstance().apply { time = expiry }
        return (dayNumber(target) - dayNumber(today)).toInt()
    }

    /**
     * Kalendertage ohne Uhrzeit/DST-Einfluss (Howard Hinnants
     * days_from_civil). Eine Millisekunden-Differenz wäre über die
     * Sommerzeitumstellung um eine Stunde versetzt.
     */
    private fun dayNumber(calendar: Calendar): Long {
        val year0 = calendar.get(Calendar.YEAR)
        val month = calendar.get(Calendar.MONTH) + 1
        val day = calendar.get(Calendar.DAY_OF_MONTH)
        val year = if (month <= 2) year0 - 1 else year0
        val era = Math.floorDiv(year, 400)
        val yearOfEra = year - era * 400
        val monthPrime = (month + 9) % 12
        val dayOfYear = (153 * monthPrime + 2) / 5 + day - 1
        val dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146097L + dayOfEra
    }
}
