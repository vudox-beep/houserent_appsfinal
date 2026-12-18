package com.houserent.africa

import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
    }

    private fun enableHighRefreshRate() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                } ?: return

                val currentMode = activeDisplay.mode
                val sameResolutionModes = activeDisplay.supportedModes.filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }

                // Prefer 90Hz (or the closest high refresh rate >= 90Hz) for smooth UI scrolling.
                val targetMode = sameResolutionModes
                    .filter { it.refreshRate >= 89.5f }
                    .minByOrNull { kotlin.math.abs(it.refreshRate - 90f) }
                    ?: sameResolutionModes.maxByOrNull { it.refreshRate }

                val params = window.attributes
                if (targetMode != null) {
                    params.preferredDisplayModeId = targetMode.modeId
                } else {
                    params.preferredRefreshRate = 90f
                }
                window.attributes = params
            }
        } catch (_: Throwable) {
            // Safely ignore on devices that restrict display mode changes.
        }
    }
}
