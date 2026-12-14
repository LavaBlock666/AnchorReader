package com.anchorreader.app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.ColorDrawable
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.View
import android.view.WindowInsetsController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "anchorreader/brightness"
    private val keysChannelName = "anchorreader/keys"
    private val systemInfoChannelName = "anchorreader/system_info"
    private val launchThemePrefsName = "anchor_launch_theme"
    // Off by default: the reader enables capture explicitly and releases it on exit.
    private var volumePagingEnabled = false
    private var keysChannel: MethodChannel? = null
    private var lastBrightness = -1f

    override fun onCreate(savedInstanceState: Bundle?) {
        applySavedLaunchTheme()
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splashView ->
                splashView.remove()
            }
        }
        applySavedLaunchTheme()
    }

    private fun applySavedLaunchTheme() {
        try {
            val prefs = getSharedPreferences(launchThemePrefsName, Context.MODE_PRIVATE)
            val defaultPaper = 0xFFF6F0E4.toInt()
            val paperArgb = prefs.getInt("paperArgb", defaultPaper)
            val isDark = prefs.getBoolean("isDark", false)
            window.setBackgroundDrawable(ColorDrawable(paperArgb))
            applySystemBarAppearance(isDark)
        } catch (_: Throwable) {
            // Keep manifest theme background if preferences cannot be read yet.
        }
    }

    @Suppress("DEPRECATION")
    private fun applySystemBarAppearance(isDark: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val controller = window.insetsController ?: return
            val flags = if (isDark) {
                0
            } else {
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            }
            val mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            controller.setSystemBarsAppearance(flags, mask)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            var vis = window.decorView.systemUiVisibility
            vis = if (isDark) {
                vis and View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
            } else {
                vis or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vis = if (isDark) {
                    vis and View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR.inv()
                } else {
                    vis or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
                }
            }
            window.decorView.systemUiVisibility = vis
        }
    }

    private fun saveLaunchTheme(paperArgb: Int, topBarArgb: Int, isDark: Boolean) {
        getSharedPreferences(launchThemePrefsName, Context.MODE_PRIVATE)
            .edit()
            .putInt("paperArgb", paperArgb)
            .putInt("topBarArgb", topBarArgb)
            .putBoolean("isDark", isDark)
            .apply()
        window.setBackgroundDrawable(ColorDrawable(paperArgb))
        applySystemBarAppearance(isDark)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        keysChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            keysChannelName,
        )
        keysChannel?.setMethodCallHandler { call, result ->
            if (call.method == "setVolumeEnabled") {
                volumePagingEnabled = call.arguments as? Boolean ?: true
                result.success(true)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "set" -> {
                    val value = (call.arguments as? Number)?.toFloat() ?: -1f
                    lastBrightness = value
                    window.attributes = window.attributes.apply {
                        screenBrightness = value
                    }
                    result.success(true)
                }
                "restore" -> {
                    lastBrightness = -1f
                    window.attributes = window.attributes.apply {
                        screenBrightness = -1f
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            systemInfoChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getBatteryInfo" -> result.success(readBatteryInfo())
                "getThermalStatus" -> result.success(readThermalInfo())
                "setLaunchTheme" -> {
                    val args = call.arguments as? Map<*, *>
                    val paperArgb = (args?.get("paperArgb") as? Number)?.toInt()
                    val topBarArgb = (args?.get("topBarArgb") as? Number)?.toInt()
                    val isDark = args?.get("isDark") as? Boolean ?: false
                    if (paperArgb != null) {
                        saveLaunchTheme(paperArgb, topBarArgb ?: paperArgb, isDark)
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun readBatteryInfo(): Map<String, Any> {
        var level = -1
        var charging = false
        try {
            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            if (bm != null) {
                val cap = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                if (cap in 0..100) {
                    level = cap
                }
            }
            val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            if (intent != null) {
                if (level !in 0..100) {
                    val rawLevel = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                    val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                    if (rawLevel >= 0 && scale > 0) {
                        level = ((rawLevel * 100f) / scale).toInt().coerceIn(0, 100)
                    }
                }
                val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                    status == BatteryManager.BATTERY_STATUS_FULL
            }
        } catch (_: Throwable) {
            // Fall back to unknown battery level if unavailable.
        }
        return mapOf(
            "level" to level,
            "charging" to charging,
        )
    }

    private fun readThermalInfo(): Map<String, Any> {
        var thermalStatus = 0
        var batteryTempC = -1.0
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                if (pm != null) {
                    thermalStatus = pm.currentThermalStatus
                }
            }
            val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            if (intent != null) {
                val rawTemp = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1)
                if (rawTemp > 0) {
                    batteryTempC = rawTemp / 10.0
                }
            }
        } catch (_: Throwable) {
            // Fall back cleanly if platform thermal info is restricted.
        }
        return mapOf(
            "status" to thermalStatus,
            "batteryTempC" to batteryTempC,
        )
    }

    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (volumePagingEnabled &&
            (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP ||
                keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            keysChannel?.invokeMethod(
                "volume",
                if (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP) "up" else "down",
            )
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (volumePagingEnabled &&
            (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP ||
                keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        if (volumePagingEnabled &&
            (event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == android.view.KeyEvent.ACTION_DOWN) {
                val direction =
                    if (event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                keysChannel?.invokeMethod("volume", direction)
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onPause() {
        // Keep the reader's manual brightness across app switches; the reader
        // restores the system value when the book is closed.
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        if (lastBrightness >= 0f) {
            window.attributes = window.attributes.apply {
                screenBrightness = lastBrightness
            }
        }
        requestHighestRefreshRate()
    }

    /// Ask the window to use the display's highest refresh rate (90/120Hz)
    /// instead of the system default. Flutter and the EPUB WebView both vsync
    /// to this window, so the whole app follows it.
    private fun requestHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val mode = display?.supportedModes?.maxByOrNull { it.refreshRate } ?: return
            window.attributes = window.attributes.apply {
                preferredDisplayModeId = mode.modeId
            }
        } catch (_: Throwable) {
            // Older/odd devices: keep the system default refresh rate.
        }
    }
}
