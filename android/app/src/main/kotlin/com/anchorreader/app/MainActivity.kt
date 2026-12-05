package com.anchorreader.app

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "anchorreader/brightness"
    private val keysChannelName = "anchorreader/keys"
    // Off by default: the reader enables capture explicitly and releases it on exit.
    private var volumePagingEnabled = false
    private var keysChannel: MethodChannel? = null
    private var lastBrightness = -1f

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
