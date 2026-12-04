package com.anchorreader.app

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "anchorreader/brightness"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "set" -> {
                    val value = (call.arguments as? Number)?.toFloat() ?: -1f
                    window.attributes = window.attributes.apply {
                        screenBrightness = value
                    }
                    result.success(true)
                }
                "restore" -> {
                    window.attributes = window.attributes.apply {
                        screenBrightness = -1f
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onPause() {
        window.attributes = window.attributes.apply { screenBrightness = -1f }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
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
