package com.warrantymanager.ch2026

import android.app.ActivityOptions
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.os.StatFs
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val installChannel = "com.warrantymanager.ch2026/install"
    private val abiChannel = "com.warrantymanager.ch2026/abi"
    private val widgetChannel = "com.warrantymanager.ch2026/widget"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.getBooleanExtra("pi_test", false) == true) {
            runPiDiagnostics()
        }
    }

    /**
     * TEMPORARY widget-tap diagnostics: replays the launcher's PendingIntent
     * send from our own process so the original exception (which the launcher
     * masks as ActivityNotFoundException) is logged with its real stack.
     * Trigger:
     *   adb shell am start -n com.warrantymanager.ch2026/.MainActivity --ez pi_test true
     * REMOVE after root-cause analysis.
     */
    private fun runPiDiagnostics() {
        val openIntent = Intent(this, MainActivity::class.java)
        val immutablePi = PendingIntent.getActivity(
            this, 6, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        // (a) Raw send: bypasses the Activity.startIntentSender client path.
        try {
            immutablePi.send()
            Log.e("PITest", "a) PendingIntent.send OK")
        } catch (e: Exception) {
            Log.e("PITest", "a) PendingIntent.send FAILED", e)
        }
        // (b) Plain startIntentSender: direct analog of RemoteViews.startPendingIntent.
        try {
            startIntentSender(immutablePi.getIntentSender(), Intent(), 0, 0, 0, null)
            Log.e("PITest", "b) startIntentSender OK")
        } catch (e: Exception) {
            Log.e("PITest", "b) startIntentSender FAILED", e)
        }
        // (c) With fill-in carrying sourceBounds like RemoteViews.getLaunchOptions.
        try {
            val fill = Intent().apply { setSourceBounds(Rect(10, 10, 120, 60)) }
            startIntentSender(immutablePi.getIntentSender(), fill, 0, 0, 0, null)
            Log.e("PITest", "c) startIntentSender+sourceBounds OK")
        } catch (e: Exception) {
            Log.e("PITest", "c) startIntentSender+sourceBounds FAILED", e)
        }
        // (d) With ActivityOptions mimicking RemoteViews (hidden setters via reflection).
        try {
            val opts = ActivityOptions.makeBasic()
            try {
                ActivityOptions::class.java
                    .getMethod("setPendingIntentLaunchFlags", Int::class.javaPrimitiveType)
                    .invoke(opts, Intent.FLAG_ACTIVITY_NEW_TASK)
            } catch (_: Exception) {
            }
            try {
                ActivityOptions::class.java
                    .getMethod("setLaunchDisplayId", Int::class.javaPrimitiveType)
                    .invoke(opts, 0)
            } catch (_: Exception) {
            }
            try {
                ActivityOptions::class.java
                    .getMethod(
                        "setPendingIntentBackgroundActivityStartMode",
                        Int::class.javaPrimitiveType
                    )
                    .invoke(opts, 2) // MODE_BACKGROUND_ACTIVITY_START_ALLOW_ALWAYS
            } catch (_: Exception) {
            }
            startIntentSender(immutablePi.getIntentSender(), Intent(), 0, 0, 0, opts.toBundle())
            Log.e("PITest", "d) startIntentSender+options OK")
        } catch (e: Exception) {
            Log.e("PITest", "d) startIntentSender+options FAILED", e)
        }
        // (e) Mutable variant with distinct request code (template-correctness check).
        try {
            val mutablePi = PendingIntent.getActivity(
                this, 6006, openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            startIntentSender(mutablePi.getIntentSender(), Intent(), 0, 0, 0, null)
            Log.e("PITest", "e) mutable startIntentSender OK")
        } catch (e: Exception) {
            Log.e("PITest", "e) mutable startIntentSender FAILED", e)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, installChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("ARG", "Path missing", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(path)
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    uri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, abiChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getProcessAbi" -> result.success(processAbi())
                    "probeOcrLibraries" -> result.success(probeOcrLibraries())
                    "getApkVersionCode" -> {
                        val path = call.argument<String>("path")
                        val code = if (path == null || !File(path).exists()) {
                            -1L
                        } else {
                            val info = packageManager.getPackageArchiveInfo(path, 0)
                            when {
                                info == null -> -1L
                                Build.VERSION.SDK_INT >= 28 -> info.longVersionCode
                                else -> @Suppress("DEPRECATION") info.versionCode.toLong()
                            }
                        }
                        result.success(code)
                    }
                    "getFreeSpace" -> {
                        val free = try {
                            StatFs(filesDir.path).availableBytes
                        } catch (_: Exception) {
                            -1L
                        }
                        result.success(free)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, widgetChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateWidgets" -> {
                        sendBroadcast(
                            Intent(this, ReminderWidgetProvider::class.java).apply {
                                action = ReminderWidgetProvider.ACTION_REFRESH
                            }
                        )
                        result.success(true)
                    }
                    "getWidgetIds" -> {
                        val ids = AppWidgetManager.getInstance(this)
                            .getAppWidgetIds(
                                ComponentName(this, ReminderWidgetProvider::class.java)
                            )
                        result.success(ids.toList())
                    }
                    "openWidgetConfig" -> {
                        // Opens the native widget configuration for an
                        // instance (or the default if id is missing/0).
                        val id = call.argument<Int>("id") ?: 0
                        val intent = Intent(this, WidgetConfigActivity::class.java).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            putExtra(
                                AppWidgetManager.EXTRA_APPWIDGET_ID, id
                            )
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * ABI this process actually runs in – not the device's best ABI.
     * os.arch and Process.is64Bit() describe the running process
     * (e.g. "armv8l" for a 32-bit process on arm64 hardware).
     */
    private fun processAbi(): String {
        val arch = (System.getProperty("os.arch") ?: "").lowercase()
        val is64 = Process.is64Bit()
        when {
            arch.contains("aarch64") || arch.startsWith("arm") ->
                return if (is64) "arm64-v8a" else "armeabi-v7a"
            arch.contains("x86") || arch.contains("amd64") ||
                arch.contains("i386") || arch.contains("i686") ->
                return if (is64) "x86_64" else "x86"
        }
        // Fallback: device ABIs.
        val supported = Build.SUPPORTED_ABIS.toList()
        if (is64) {
            if (supported.contains("arm64-v8a")) return "arm64-v8a"
            if (supported.contains("x86_64")) return "x86_64"
        }
        if (supported.contains("armeabi-v7a")) return "armeabi-v7a"
        if (supported.contains("x86")) return "x86"
        return supported.firstOrNull() ?: "unknown"
    }

    /** Probe-loads the OCR library – false if it is missing. */
    private fun probeOcrLibraries(): Boolean {
        return try {
            System.loadLibrary("Native")
            true
        } catch (_: Throwable) {
            false
        }
    }
}
