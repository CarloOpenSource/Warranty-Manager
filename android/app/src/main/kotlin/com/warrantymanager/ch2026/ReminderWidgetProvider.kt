package com.warrantymanager.ch2026

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.net.Uri
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.roundToInt

/**
 * Scrollable home-screen widget showing upcoming warranty expiry dates.
 *
 * The app writes the rendered rows per widget instance to
 * files/reminder_widget[_<id>].json; the appearance (color, opacity,
 * corner radius) is stored in files/widget_config.json and read here
 * per instance. This allows configuring widgets both in the app and
 * via the launcher's native configuration page.
 */
class ReminderWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context, id))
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
                manager.updateAppWidget(id, buildViews(context, id))
            }
            manager.notifyAppWidgetViewDataChanged(ids, R.id.widget_list)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle?
    ) {
        appWidgetManager.updateAppWidget(appWidgetId, buildViews(context, appWidgetId))
        appWidgetManager.notifyAppWidgetViewDataChanged(
            intArrayOf(appWidgetId), R.id.widget_list
        )
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        for (id in appWidgetIds) {
            WidgetConfigStore.removeInstance(context, id)
        }
    }

    private fun buildViews(context: Context, widgetId: Int): RemoteViews {
        // Switch between two identical layouts: some launchers re-apply
        // the old RemoteViews when the layout ID stays the same and ignore
        // color changes. The alternating layout ID forces a rebuild with
        // the current values.
        val prefs = context.getSharedPreferences(
            "reminder_widget_state", Context.MODE_PRIVATE
        )
        val flip = prefs.getInt("layout_flip", 0)
        prefs.edit().putInt("layout_flip", 1 - flip).apply()
        val style = WidgetConfigStore.styleFor(context, widgetId)
        val (layoutNormal, layoutAlt) = when (style.fontFamily) {
            "serif" -> R.layout.reminder_widget_serif to R.layout.reminder_widget_serif_alt
            "mono" -> R.layout.reminder_widget_mono to R.layout.reminder_widget_mono_alt
            else -> R.layout.reminder_widget to R.layout.reminder_widget_alt
        }
        val layoutId = if (flip == 0) layoutNormal else layoutAlt
        val views = RemoteViews(context.packageName, layoutId)

        val manager = AppWidgetManager.getInstance(context)
        val options = try {
            manager.getAppWidgetOptions(widgetId)
        } catch (_: Exception) {
            null
        }
        // Measured on the test launcher: the widget's current on-screen size
        // is reported in OPTION_APPWIDGET_MIN_WIDTH (width) and
        // OPTION_APPWIDGET_MAX_HEIGHT (height); the maxWidth/minHeight keys
        // carry static limits. Reading the wrong keys generated the
        // background bitmap with a wrong aspect ratio, which fitXY then
        // stretched and the corner rounding appeared squashed after a resize.
        val widthDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
            ?.takeIf { it > 0 } ?: 180
        val heightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
            ?.takeIf { it > 0 } ?: 110
        val compact = heightDp < 90 || widthDp < 150

        val widgetData = ReminderWidgetEntries.readData(context, widgetId)
        val accent = WidgetConfigStore.resolveAccent(
            context, style, widgetData.accentColor
        )

        val baseRgb = accent ?: Color.parseColor("#1E1E1E")
        var alpha = (style.opacity * 255).roundToInt().coerceIn(0, 255)
        if (accent != null && Color.alpha(accent) < 255) {
            alpha = (alpha * Color.alpha(accent) / 255f).roundToInt()
        }
        val bgColor = Color.argb(alpha, Color.red(baseRgb), Color.green(baseRgb), Color.blue(baseRgb))
        views.setImageViewBitmap(
            R.id.widget_bg,
            WidgetConfigStore.roundedBitmap(context, widthDp, heightDp, bgColor, style.cornerRadiusDp)
        )

        val autoTitleColor = if (accent != null) {
            WidgetConfigStore.contrastColor(accent)
        } else {
            Color.WHITE
        }
        val titleColor = style.titleColor ?: autoTitleColor
        val emptyColor = style.titleColor?.let { tc ->
            WidgetConfigStore.withAlpha(tc, (Color.alpha(tc) * 0.7).roundToInt())
        } ?: if (accent != null) {
            WidgetConfigStore.withAlpha(
                WidgetConfigStore.contrastColor(accent), 179
            )
        } else {
            Color.parseColor("#B3FFFFFF")
        }
        views.setTextColor(R.id.widget_title, titleColor)
        views.setTextColor(R.id.widget_empty, emptyColor)
        val compactPadDp = if (compact) 8 else 12
        val radiusPadDp = (style.cornerRadiusDp * 0.75).roundToInt() + 4
        val padDp = if (radiusPadDp > compactPadDp) radiusPadDp else compactPadDp
        val padPx = (padDp * context.resources.displayMetrics.density).roundToInt()
        views.setViewPadding(R.id.widget_content, padPx, padPx, padPx, padPx)

        val openIntent = Intent(context, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            context,
            widgetId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        views.setOnClickPendingIntent(R.id.widget_title, pending)
        views.setOnClickPendingIntent(R.id.widget_empty, pending)
        // The list template gets its own MUTABLE PendingIntent: fill-in
        // intents from list rows are only applied to mutable records, and
        // the direct-click record must not be shared with the template.
        val templatePending = PendingIntent.getActivity(
            context,
            widgetId + TEMPLATE_REQUEST_CODE_OFFSET,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )
        views.setPendingIntentTemplate(R.id.widget_list, templatePending)

        val adapterIntent = Intent(context, ReminderWidgetService::class.java).apply {
            putExtra("appWidgetId", widgetId)
            data = Uri.parse("widget://reminder/$widgetId")
        }
        views.setRemoteAdapter(R.id.widget_list, adapterIntent)
        views.setEmptyView(R.id.widget_list, R.id.widget_empty)
        return views
    }

    companion object {
        const val ACTION_REFRESH = "com.warrantymanager.ch2026.REFRESH_WIDGET"

        // Request-code offset so the mutable list-template PendingIntent never
        // collides with the immutable direct-click record of the same widget.
        private const val TEMPLATE_REQUEST_CODE_OFFSET = 10000
    }
}

/** Provides the entries for the scrollable widget list. */
class ReminderWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(
        intent: Intent
    ): RemoteViewsService.RemoteViewsFactory =
        ReminderWidgetFactory(
            applicationContext,
            intent.getIntExtra("appWidgetId", 0)
        )
}

private class ReminderWidgetFactory(
    private val context: Context,
    private val widgetId: Int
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
        val style = WidgetConfigStore.styleFor(context, widgetId)
        val itemLayout = when (style.fontFamily) {
            "serif" -> R.layout.reminder_widget_item_serif
            "mono" -> R.layout.reminder_widget_item_mono
            else -> R.layout.reminder_widget_item
        }
        val views = RemoteViews(context.packageName, itemLayout)
        views.setTextViewText(R.id.widget_item_text, data.entries[position])
        val accent = WidgetConfigStore.resolveAccent(
            context, style, data.accentColor
        )
        val itemColor = style.itemColor ?: if (accent != null) {
            WidgetConfigStore.withAlpha(
                WidgetConfigStore.contrastColor(accent), 230
            )
        } else {
            Color.parseColor("#E6FFFFFF")
        }
        views.setTextColor(R.id.widget_item_text, itemColor)
        val compact = try {
            val options = AppWidgetManager.getInstance(context)
                .getAppWidgetOptions(widgetId)
            fun sizeDp(maxKey: String, minKey: String, fallback: Int): Int {
                val max = options.getInt(maxKey, 0)
                if (max > 0) return max
                val min = options.getInt(minKey, 0)
                return if (min > 0) min else fallback
            }
            val h = sizeDp(
                "appWidgetMaxResizeHeight",
                AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT,
                110
            )
            val w = sizeDp(
                "appWidgetMaxResizeWidth",
                AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH,
                180
            )
            h < 90 || w < 150
        } catch (_: Exception) {
            false
        }
        views.setTextViewTextSize(
            R.id.widget_item_text,
            TypedValue.COMPLEX_UNIT_DIP,
            if (compact) 11f else 12f
        )
        views.setOnClickFillInIntent(R.id.widget_item_root, Intent())
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = true

    private fun reload() {
        data = ReminderWidgetEntries.readData(context, widgetId)
    }
}

private object ReminderWidgetEntries {

    data class WidgetData(
        val entries: List<String>,
        val accentColor: Int?
    )

    fun readData(context: Context, widgetId: Int): WidgetData {
        val candidates = mutableListOf<File>()
        if (widgetId != 0) {
            candidates.add(File(context.filesDir, "reminder_widget_$widgetId.json"))
        }
        candidates.add(File(context.filesDir, "reminder_widget.json"))
        for (file in candidates) {
            try {
                if (!file.exists()) continue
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
                    return WidgetData(readRows(obj.optJSONArray("rows")), accent)
                } else {
                    return WidgetData(readRows(JSONArray(raw)), null)
                }
            } catch (_: Exception) {
                // Try the next file.
            }
        }
        return WidgetData(emptyList(), null)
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
}

object WidgetConfigStore {

    data class Style(
        val useAppAccent: Boolean,
        val customColor: Int?,
        val opacity: Float,
        val cornerRadiusDp: Int,
        val fontFamily: String = "sans",
        val titleColor: Int? = null,
        val itemColor: Int? = null
    )

    private const val FILE_NAME = "widget_config.json"
    private const val DEFAULT_OPACITY = 0.9f
    private const val DEFAULT_RADIUS = 16

    fun styleFor(context: Context, widgetId: Int): Style {
        val root = readRoot(context)
        val entry = entryObject(root, widgetId)
        return entry?.let { parseStyle(it) }
            ?: Style(true, null, DEFAULT_OPACITY, DEFAULT_RADIUS)
    }

    fun resolveAccent(context: Context, style: Style, dataAccent: Int?): Int? {
        return if (style.useAppAccent) {
            flutterAccent(context) ?: dataAccent
        } else {
            style.customColor ?: dataAccent
        }
    }

    fun saveStyle(context: Context, widgetId: Int, style: Style) {
        try {
            val root = readRoot(context) ?: JSONObject()
            val instances = root.optJSONObject("instances") ?: JSONObject()
            root.put("instances", instances)
            val base = entryObject(root, widgetId) ?: root.optJSONObject("default") ?: JSONObject()
            val entry = JSONObject(base.toString())
            entry.put("useAppAccent", style.useAppAccent)
            if (style.customColor != null) {
                entry.put("customColor", style.customColor.toLong() and 0xFFFFFFFFL)
            } else {
                entry.remove("customColor")
            }
            entry.put("opacity", style.opacity.toDouble())
            entry.put("cornerRadius", style.cornerRadiusDp)
            if (widgetId != 0) {
                instances.put(widgetId.toString(), entry)
            } else {
                root.put("default", entry)
            }
            writeRoot(context, root.toString())
        } catch (_: Exception) {
        }
    }

    fun removeInstance(context: Context, widgetId: Int) {
        try {
            val root = readRoot(context) ?: return
            val instances = root.optJSONObject("instances") ?: return
            if (instances.has(widgetId.toString())) {
                instances.remove(widgetId.toString())
                writeRoot(context, root.toString())
            }
            File(context.filesDir, "reminder_widget_$widgetId.json").delete()
        } catch (_: Exception) {
        }
    }

    // Atomic write via a temporary file + rename: Dart writes the same
    // file concurrently, a plain truncate-and-write could leave a
    // half-written (corrupt) config behind.
    private fun writeRoot(context: Context, text: String) {
        try {
            val target = File(context.filesDir, FILE_NAME)
            val tmp = File(context.filesDir, "$FILE_NAME.tmp")
            tmp.writeText(text)
            if (!tmp.renameTo(target)) {
                target.writeText(text)
                tmp.delete()
            }
        } catch (_: Exception) {
        }
    }

    private fun readRoot(context: Context): JSONObject? {
        return try {
            val file = File(context.filesDir, FILE_NAME)
            if (!file.exists()) null else JSONObject(file.readText())
        } catch (_: Exception) {
            null
        }
    }

    private fun entryObject(root: JSONObject?, widgetId: Int): JSONObject? {
        if (root == null) return null
        if (widgetId != 0) {
            val instances = root.optJSONObject("instances")
            val entry = instances?.optJSONObject(widgetId.toString())
            if (entry != null) return entry
        }
        return root.optJSONObject("default")
    }

    private fun parseStyle(entry: JSONObject): Style {
        fun optDouble(key: String, fallback: Double): Double {
            return if (entry.has(key) && !entry.isNull(key)) {
                entry.optDouble(key, fallback)
            } else {
                fallback
            }
        }
        val custom = if (entry.has("customColor") && !entry.isNull("customColor")) {
            entry.optLong("customColor", Long.MIN_VALUE)
                .takeIf { it != Long.MIN_VALUE }
                ?.toInt()
        } else {
            null
        }
        fun optColor(key: String): Int? {
            return if (entry.has(key) && !entry.isNull(key)) {
                entry.optLong(key, Long.MIN_VALUE)
                    .takeIf { it != Long.MIN_VALUE }
                    ?.toInt()
            } else {
                null
            }
        }
        val fontFamily = when (entry.optString("fontFamily", "sans")) {
            "serif", "mono" -> entry.optString("fontFamily", "sans")
            else -> "sans"
        }
        return Style(
            useAppAccent = !entry.has("useAppAccent") || entry.optBoolean("useAppAccent", true),
            customColor = custom,
            opacity = optDouble("opacity", DEFAULT_OPACITY.toDouble())
                .coerceIn(0.1, 1.0).toFloat(),
            cornerRadiusDp = optDouble("cornerRadius", DEFAULT_RADIUS.toDouble())
                .roundToInt().coerceIn(0, 48),
            fontFamily = fontFamily,
            titleColor = optColor("titleColor"),
            itemColor = optColor("itemColor")
        )
    }

    private fun flutterAccent(context: Context): Int? {
        return try {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences", Context.MODE_PRIVATE
            )
            val all = prefs.all
            // Only the prefixed key: the Dart shared_preferences plugin
            // is the source of truth. Reading the legacy unprefixed key
            // as fallback resurrects long-removed accent colors that
            // the app itself no longer sees.
            val value = all["flutter.accent_color"]
            (value as? Number)?.toInt()
        } catch (_: Exception) {
            null
        }
    }

    fun roundedBitmap(
        context: Context,
        widthDp: Int,
        heightDp: Int,
        color: Int,
        radiusDp: Int
    ): Bitmap {
        val density = context.resources.displayMetrics.density
        // Generate the bitmap at the widget's real pixel size: fitXY would
        // squash the corner rounding if the bitmap aspect differs from the
        // view (the old 512px cap did exactly that for wide widgets).
        val w = (widthDp * density).roundToInt().coerceIn(96, 2048)
        val h = (heightDp * density).roundToInt().coerceIn(64, 2048)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val radiusPx = (radiusDp * density).coerceAtMost(minOf(w, h) / 2f)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        val path = Path().apply {
            addRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), radiusPx, radiusPx, Path.Direction.CW)
        }
        canvas.drawPath(path, paint)
        return bitmap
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
