package com.warrantymanager.ch2026

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.text.Editable
import android.text.InputFilter
import android.text.TextWatcher
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import kotlin.math.roundToInt

/**
 * Native configuration page for the widget. Opened by the launcher when
 * the widget is placed and (depending on the launcher) when it is edited.
 * Writes the same widget_config.json as the app – changes take effect in
 * the widget immediately and are picked up by the app.
 */
class WidgetConfigActivity : Activity() {

    private var widgetId: Int = AppWidgetManager.INVALID_APPWIDGET_ID

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        setContentView(R.layout.widget_config)

        widgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

        val style = WidgetConfigStore.styleFor(this, widgetId)

        val accentSwitch = findViewById<Switch>(R.id.config_accent)
        val hexField = findViewById<EditText>(R.id.config_hex)
        val preview = findViewById<View>(R.id.config_preview)
        val opacitySeek = findViewById<SeekBar>(R.id.config_opacity)
        val radiusSeek = findViewById<SeekBar>(R.id.config_radius)
        val opacityLabel = findViewById<TextView>(R.id.config_opacity_label)
        val radiusLabel = findViewById<TextView>(R.id.config_radius_label)

        accentSwitch.isChecked = style.useAppAccent
        hexField.filters = arrayOf(InputFilter.LengthFilter(7))
        hexField.setText(style.customColor?.let { hexOf(it) } ?: "")

        fun updatePreview() {
            val parsed = parseHex(hexField.text.toString())
            val color = parsed ?: Color.parseColor("#1E1E1E")
            val drawable = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = 12 * resources.displayMetrics.density
                setColor(color)
            }
            preview.background = drawable
        }

        fun updateLabels() {
            opacityLabel.text = "${getString(R.string.widget_config_opacity)}: ${opacitySeek.progress}%"
            radiusLabel.text = "${getString(R.string.widget_config_radius)}: ${radiusSeek.progress} dp"
        }

        opacitySeek.progress = (style.opacity * 100).roundToInt()
        radiusSeek.progress = style.cornerRadiusDp
        updateLabels()
        updatePreview()

        hexField.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {
                updatePreview()
            }
            override fun afterTextChanged(s: Editable?) {}
        })

        opacitySeek.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                updateLabels()
            }
            override fun onStartTrackingTouch(seekBar: SeekBar?) {}
            override fun onStopTrackingTouch(seekBar: SeekBar?) {}
        })
        radiusSeek.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                updateLabels()
            }
            override fun onStartTrackingTouch(seekBar: SeekBar?) {}
            override fun onStopTrackingTouch(seekBar: SeekBar?) {}
        })

        val presetsRow = findViewById<LinearLayout>(R.id.config_presets)
        val presets = listOf(
            "#448AFF", "#009688", "#00C853", "#FF6D00",
            "#E53935", "#8E24AA", "#1E1E1E", "#FFFFFF"
        )
        for (hex in presets) {
            val dot = View(this).apply {
                val size = (36 * resources.displayMetrics.density).roundToInt()
                layoutParams = LinearLayout.LayoutParams(size, size).apply {
                    marginEnd = (10 * resources.displayMetrics.density).roundToInt()
                }
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.parseColor(hex))
                    setStroke(
                        (1.5f * resources.displayMetrics.density).roundToInt(),
                        Color.parseColor("#BDBDBD")
                    )
                }
                setOnClickListener { hexField.setText(hex.removePrefix("#")) }
            }
            presetsRow.addView(dot)
        }

        findViewById<TextView>(R.id.config_none).setOnClickListener {
            hexField.setText("")
        }

        findViewById<Button>(R.id.config_save).setOnClickListener {
            val hexText = hexField.text.toString().trim()
            val customColor: Int?
            if (hexText.isEmpty()) {
                customColor = null
            } else {
                val parsed = parseHex(hexText)
                if (parsed == null) {
                    Toast.makeText(
                        this,
                        getString(R.string.widget_config_color),
                        Toast.LENGTH_SHORT
                    ).show()
                    return@setOnClickListener
                }
                customColor = parsed
            }
            val newStyle = WidgetConfigStore.Style(
                useAppAccent = accentSwitch.isChecked,
                customColor = customColor,
                opacity = opacitySeek.progress / 100f,
                cornerRadiusDp = radiusSeek.progress,
                fontFamily = style.fontFamily,
                titleColor = style.titleColor,
                itemColor = style.itemColor
            )
            WidgetConfigStore.saveStyle(this, widgetId, newStyle)
            sendBroadcast(
                Intent(this, ReminderWidgetProvider::class.java).apply {
                    action = ReminderWidgetProvider.ACTION_REFRESH
                }
            )
            val resultIntent = Intent().putExtra(
                AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId
            )
            setResult(RESULT_OK, resultIntent)
            finish()
        }

        findViewById<Button>(R.id.config_open_app).setOnClickListener {
            val intent = Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            finish()
        }
    }

    private fun hexOf(color: Int): String {
        val rgb = color and 0xFFFFFF
        return rgb.toString(16).uppercase().padStart(6, '0')
    }

    private fun parseHex(input: String): Int? {
        val h = input.trim().removePrefix("#")
        if (h.length != 6) return null
        val value = h.toIntOrNull(16) ?: return null
        return Color.rgb(
            (value shr 16) and 0xFF,
            (value shr 8) and 0xFF,
            value and 0xFF
        )
    }
}
