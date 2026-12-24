package com.warrantymanager.ch2026

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle

/**
 * Trampoline for the launcher's "widget settings" entry point.
 *
 * The old native configuration screen was removed: the launcher still
 * needs an activity for android:configure (and for long-press → widget
 * settings), so this activity only forwards the widget id to MainActivity,
 * which passes it on to Flutter – the app then opens directly at the
 * settings of that widget instance.
 *
 * The configuration result is confirmed immediately so the launcher can
 * place the widget without waiting; customization happens in the app.
 */
class WidgetConfigActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val widgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        })

        if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
            setResult(
                RESULT_OK,
                Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            )
        } else {
            setResult(RESULT_CANCELED)
        }
        finish()
    }
}
