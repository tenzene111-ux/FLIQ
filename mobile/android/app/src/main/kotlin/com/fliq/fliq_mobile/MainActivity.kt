package com.fliq.fliq_mobile

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Picture-in-picture (lib/core/ui/pip.dart): the app says when something worth
 * keeping on screen is playing, and leaving the app then shrinks it to a small window.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var ready = false

    private val supported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fliq/pip").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "ready") return@setMethodCallHandler result.notImplemented()
                ready = call.argument<Boolean>("on") == true
                if (supported) {
                    prepare(call.argument<Double>("aspect") ?: (9.0 / 16.0))
                }
                result.success(supported)
            }
        }
        // The host's voice while they share their screen (lib/features/live/screen_share.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fliq/screen_share").setMethodCallHandler { call, result ->
            when (call.method) {
                "startMic" -> result.success(LiveMicService.start(this))
                "stopMic" -> {
                    LiveMicService.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun prepare(aspect: Double) {
        // Android refuses shapes narrower or wider than these.
        val shape = Rational((aspect.coerceIn(0.42, 2.38) * 1000).toInt(), 1000)
        val params = PictureInPictureParams.Builder().setAspectRatio(shape)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) params.setAutoEnterEnabled(ready)
        try {
            setPictureInPictureParams(params.build())
        } catch (_: IllegalStateException) {
            // Turned off for FLIQ by the phone's maker or owner.
            ready = false
        }
    }

    // Android 8 to 11; newer versions go in by themselves (setAutoEnterEnabled).
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (ready && supported && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            try {
                enterPictureInPictureMode()
            } catch (_: IllegalStateException) {
                ready = false
            }
        }
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        // Closed with its X (rather than opened back up): the app is already stopped.
        val closed = !inPip && !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        channel?.invokeMethod("changed", mapOf("active" to inPip, "closed" to closed))
    }
}
