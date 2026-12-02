package com.anchorreader.app

import android.os.Build
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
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
