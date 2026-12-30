package com.fliq.fliq_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Keeps a LIVE host's microphone on while they share their screen and use other
 * apps. Android silences an app that isn't in front unless it runs a service
 * like this, with a notification that says so.
 */
class LiveMicService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification())
            }
        } catch (e: RuntimeException) {
            // The microphone isn't allowed, or FLIQ is no longer in front.
            Log.w("fliq", "LIVE microphone service refused", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // FLIQ was swiped away: the LIVE is gone with it.
    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "LIVE screen sharing", NotificationManager.IMPORTANCE_LOW),
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setContentTitle("You're LIVE on FLIQ")
            .setContentText("Viewers see your screen and hear you. Tap to go back.")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val ID = 7301
        private const val CHANNEL = "live_screen_share"

        fun start(context: Context): Boolean = try {
            val intent = Intent(context, LiveMicService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            true
        } catch (e: IllegalStateException) {
            Log.w("fliq", "LIVE microphone service not started", e)
            false
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, LiveMicService::class.java))
        }
    }
}
