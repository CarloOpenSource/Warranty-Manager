package com.warrantymanager.ch2026

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Homescreen-Widget mit den nächsten Garantie-Ablaufdaten.
 *
 * Die App schreibt die Liste nach files/reminder_widget.json und stösst
 * über [ACTION_REFRESH] eine Aktualisierung an.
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
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, ReminderWidgetProvider::class.java)
            )
            for (id in ids) manager.updateAppWidget(id, buildViews(context))
        }
    }

    private fun buildViews(context: Context): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.reminder_widget)
        val entries = readEntries(context)

        val openIntent = Intent(context, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            context,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        views.setOnClickPendingIntent(R.id.widget_root, pending)

        val ids = intArrayOf(
            R.id.widget_line1,
            R.id.widget_line2,
            R.id.widget_line3,
            R.id.widget_line4
        )
        for ((index, viewId) in ids.withIndex()) {
            if (index < entries.size) {
                views.setViewVisibility(viewId, View.VISIBLE)
                views.setTextViewText(viewId, entries[index])
            } else {
                views.setViewVisibility(viewId, View.GONE)
            }
        }
        views.setViewVisibility(
            R.id.widget_empty,
            if (entries.isEmpty()) View.VISIBLE else View.GONE
        )
        return views
    }

    private fun readEntries(context: Context): List<String> {
        return try {
            val file = File(context.filesDir, "reminder_widget.json")
            if (!file.exists()) return emptyList()
            val array = JSONArray(file.readText())
            val result = mutableListOf<String>()
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val name = obj.optString("name")
                val expiry = parseDate(obj.optString("expiry")) ?: continue
                val days = daysUntil(expiry)
                val suffix = when {
                    days < 0 -> context.getString(R.string.widget_expired)
                    days == 0 -> context.getString(R.string.widget_today)
                    else -> context.resources.getQuantityString(
                        R.plurals.widget_in_days, days, days
                    )
                }
                result.add(if (name.isBlank()) suffix else "$name – $suffix")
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
        val today = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val target = Calendar.getInstance().apply {
            time = expiry
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return ((target.timeInMillis - today.timeInMillis) /
                (1000L * 60 * 60 * 24)).toInt()
    }

    companion object {
        const val ACTION_REFRESH = "com.warrantymanager.ch2026.REFRESH_WIDGET"
    }
}
