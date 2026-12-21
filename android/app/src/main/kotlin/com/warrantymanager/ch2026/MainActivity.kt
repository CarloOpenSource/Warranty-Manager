package com.warrantymanager.ch2026

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.os.Process
import android.os.StatFs
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val installChannel = "com.warrantymanager.ch2026/install"
    private val abiChannel = "com.warrantymanager.ch2026/abi"
    private val widgetChannel = "com.warrantymanager.ch2026/widget"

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
                        // Öffnet die native Widget-Konfiguration für eine
                        // Instanz (oder den Standard, wenn id fehlt/0).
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
     * ABI, in der dieser Prozess tatsächlich läuft – nicht die beste ABI
     * des Geräts. os.arch und Process.is64Bit() beschreiben den laufenden
     * Prozess (z. B. „armv8l" für einen 32-bit-Prozess auf arm64-Hardware).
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
        // Fallback: Geräte-ABIs.
        val supported = Build.SUPPORTED_ABIS.toList()
        if (is64) {
            if (supported.contains("arm64-v8a")) return "arm64-v8a"
            if (supported.contains("x86_64")) return "x86_64"
        }
        if (supported.contains("armeabi-v7a")) return "armeabi-v7a"
        if (supported.contains("x86")) return "x86"
        return supported.firstOrNull() ?: "unknown"
    }

    /** Lädt testweise die OCR-Bibliothek – false, wenn sie fehlt. */
    private fun probeOcrLibraries(): Boolean {
        return try {
            System.loadLibrary("Native")
            true
        } catch (_: Throwable) {
            false
        }
    }
}
