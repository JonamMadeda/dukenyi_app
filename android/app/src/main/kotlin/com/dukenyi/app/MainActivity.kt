package com.dukenyi.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    // Set when the app is (re)opened by tapping the "update ready"
    // notification; buffered here until Dart asks, so cold starts work.
    @Volatile
    private var pendingInstallTap: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.getBooleanExtra(EXTRA_OPEN_INSTALLER, false) == true) {
            pendingInstallTap = true
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra(EXTRA_OPEN_INSTALLER, false)) {
            pendingInstallTap = true
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val workerChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BackgroundSyncWorker.WORKER_CHANNEL
        )
        BackgroundSyncWorker.liveChannel = workerChannel
        workerChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleBackgroundSync" -> {
                    BackgroundSyncWorker.schedule(applicationContext)
                    result.success(null)
                }
                "cancelBackgroundSync" -> {
                    BackgroundSyncWorker.cancel(applicationContext)
                    result.success(null)
                }
                "setForeground" -> {
                    val active = call.argument<Boolean>("active") == true
                    BackgroundSyncWorker.isForeground.set(active)
                    result.success(null)
                }
                "requestNotificationPermission" -> {
                    maybeRequestNotificationPermission()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dukenyi/background_service"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start", "update" -> {
                    val intent = Intent(this, BackgroundSyncService::class.java).apply {
                        putExtra(
                            BackgroundSyncService.EXTRA_TEXT,
                            call.argument<String>("text")
                                ?: "Working in the background…"
                        )
                        putExtra(
                            BackgroundSyncService.EXTRA_PROGRESS,
                            call.argument<Int>("progress") ?: -1
                        )
                        putExtra(
                            BackgroundSyncService.EXTRA_OPEN_INSTALLER,
                            call.argument<Boolean>("openInstaller") == true
                        )
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("start_failed", e.message, null)
                    }
                }
                "stop" -> {
                    stopService(Intent(this, BackgroundSyncService::class.java))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            INSTALLER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAbi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull())
                "canInstallPackages" -> result.success(canInstallPackages())
                "openInstallPermissionSettings" -> {
                    openInstallPermissionSettings()
                    result.success(null)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("file_not_found", "No APK path supplied", null)
                    } else {
                        installApk(path, result)
                    }
                }
                "showUpdateReadyNotification" -> {
                    showUpdateReadyNotification(
                        call.argument<String>("title") ?: "Dukenyi update ready",
                        call.argument<String>("text") ?: "Tap to install the downloaded update."
                    )
                    result.success(null)
                }
                "cancelUpdateReadyNotification" -> {
                    val manager =
                        getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                    manager.cancel(UPDATE_READY_NOTIFICATION_ID)
                    result.success(null)
                }
                "consumeInstallTap" -> {
                    val tapped = pendingInstallTap
                    pendingInstallTap = false
                    result.success(tapped)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        BackgroundSyncWorker.liveChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun canInstallPackages(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    private fun openInstallPermissionSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (e: Exception) {
            try {
                startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Exception) {
                // Nothing sensible left to do; Dart keeps the downloaded
                // APK and offers the settings route again later.
            }
        }
    }

    /**
     * Opens the system installer for [path]. Only ever called from a
     * foreground user tap (Dart side): Android 10+ silently drops
     * activity starts issued from the background, which is how updates
     * previously vanished when a download finished with the screen off.
     */
    private fun installApk(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists() || file.length() == 0L) {
            result.error("file_not_found", "Downloaded APK is missing: $path", null)
            return
        }
        if (!canInstallPackages()) {
            result.error("permission_required", "App cannot install packages yet", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.ota_update_provider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            result.error("no_installer", e.message, null)
        } catch (e: IllegalArgumentException) {
            // FileProvider could not expose the path (file outside the
            // configured roots) — treat as missing so Dart re-downloads
            // into the right place instead of looping on a bad path.
            result.error("file_not_found", e.message, null)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }

    private fun showUpdateReadyNotification(title: String, text: String) {
        val manager =
            getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    UPDATE_READY_CHANNEL_ID,
                    "App updates",
                    NotificationManager.IMPORTANCE_HIGH
                )
            )
        }
        val openIntent = Intent(this, MainActivity::class.java).apply {
            putExtra(EXTRA_OPEN_INSTALLER, true)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            UPDATE_READY_NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, UPDATE_READY_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()
        manager.notify(UPDATE_READY_NOTIFICATION_ID, notification)
    }

    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS
            )
        }
    }

    companion object {
        private const val REQUEST_NOTIFICATIONS = 1001
        const val INSTALLER_CHANNEL = "dukenyi/app_installer"
        const val EXTRA_OPEN_INSTALLER = "open_update_installer"
        const val UPDATE_READY_CHANNEL_ID = "dukenyi_app_updates"
        const val UPDATE_READY_NOTIFICATION_ID = 2002
    }
}
