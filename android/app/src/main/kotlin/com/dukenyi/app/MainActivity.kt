package com.dukenyi.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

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
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        BackgroundSyncWorker.liveChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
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
    }
}
