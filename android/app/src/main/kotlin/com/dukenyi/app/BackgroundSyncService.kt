package com.dukenyi.app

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
import android.os.PowerManager

/**
 * Foreground service that keeps the app process running while a long
 * operation (update download, cloud sync) finishes with the screen off.
 * Without it Android freezes the backgrounded process and in-flight
 * downloads/syncs stall. Started and stopped from Dart via the
 * `dukenyi/background_service` method channel in [MainActivity]; the
 * service itself does no work beyond holding foreground priority and
 * showing progress in its notification.
 */
class BackgroundSyncService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT)
            ?: "Working in the background…"
        val progress = intent?.getIntExtra(EXTRA_PROGRESS, -1) ?: -1
        val openInstaller = intent?.getBooleanExtra(EXTRA_OPEN_INSTALLER, false) == true
        val notification = buildNotification(text, progress, openInstaller)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        acquireWakeLock()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let {
            if (it.isHeld) it.release()
        }
        wakeLock = null
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        // Bounded, refreshed on every start/update intent: an unbounded
        // wake lock held by a leaked service would drain the battery
        // indefinitely, while no lock at all lets Doze freeze a
        // background download mid-flight.
        wakeLock?.let {
            if (it.isHeld) it.release()
        }
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "$packageName:background-operation"
        ).apply {
            setReferenceCounted(false)
            acquire(WAKE_LOCK_TIMEOUT_MS)
        }
    }

    private fun buildNotification(
        text: String,
        progress: Int,
        openInstaller: Boolean
    ): Notification {
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Background sync",
                NotificationManager.IMPORTANCE_LOW
            )
            manager.createNotificationChannel(channel)
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        // Tapping returns to Dukenyi (with the installer extra when the
        // operation is an update), instead of a dead notification.
        val openIntent = Intent(this, MainActivity::class.java).apply {
            putExtra(MainActivity.EXTRA_OPEN_INSTALLER, openInstaller)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Dukenyi")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(contentIntent)
        if (progress in 0..100) {
            builder.setProgress(100, progress, false)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    companion object {
        const val CHANNEL_ID = "dukenyi_background"
        const val NOTIFICATION_ID = 1001
        const val EXTRA_TEXT = "text"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_OPEN_INSTALLER = "openInstaller"
        const val WAKE_LOCK_TIMEOUT_MS = 30 * 60 * 1000L
    }
}
