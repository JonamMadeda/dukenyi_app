package com.dukenyi.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Network-constrained WorkManager worker that syncs queued shop events and
 * pulls remote updates even after the user leaves Dukenyi or connectivity
 * returns hours later.
 *
 * If the UI FlutterEngine is already alive in this process, it delegates to
 * that engine over [liveChannel] so only one Sembast instance ever touches the
 * local database. If the process was restarted in the background, it spins up
 * a short-lived headless engine at `backgroundSyncMain`.
 */
class BackgroundSyncWorker(
    context: Context,
    params: WorkerParameters
) : Worker(context, params) {

    override fun doWork(): Result {
        if (isForeground.get()) {
            return Result.success()
        }
        synchronized(syncLock) {
            if (isForeground.get()) return Result.success()
            val channel = liveChannel
            if (channel != null) {
                return runViaLiveEngine(channel)
            }
            return runViaHeadlessEngine()
        }
    }

    private fun runViaLiveEngine(channel: MethodChannel): Result {
        val latch = CountDownLatch(1)
        val ok = AtomicBoolean(false)
        mainHandler.post {
            try {
                channel.invokeMethod("runBackgroundSync", null, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        ok.set(result == true)
                        latch.countDown()
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        latch.countDown()
                    }

                    override fun notImplemented() {
                        ok.set(true)
                        latch.countDown()
                    }
                })
            } catch (_: Exception) {
                latch.countDown()
            }
        }
        val completed = latch.await(30, TimeUnit.SECONDS)
        return if (completed && ok.get()) Result.success() else Result.retry()
    }

    private fun runViaHeadlessEngine(): Result {
        val latch = CountDownLatch(1)
        val ok = AtomicBoolean(false)
        var engine: FlutterEngine? = null
        mainHandler.post {
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
                val created = FlutterEngine(applicationContext)
                engine = created
                val channel = MethodChannel(
                    created.dartExecutor.binaryMessenger,
                    WORKER_CHANNEL
                )
                channel.setMethodCallHandler { call, result ->
                    if (call.method == "backgroundSyncDone") {
                        ok.set(call.argument<Boolean>("ok") == true)
                        result.success(null)
                        latch.countDown()
                    } else {
                        result.notImplemented()
                    }
                }
                val entrypoint = DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "backgroundSyncMain"
                )
                created.dartExecutor.executeDartEntrypoint(entrypoint)
            } catch (_: Exception) {
                latch.countDown()
            }
        }
        val completed = latch.await(45, TimeUnit.SECONDS)
        mainHandler.post {
            try {
                engine?.destroy()
            } catch (_: Exception) {
            }
        }
        return if (completed && ok.get()) Result.success() else Result.retry()
    }

    companion object {
        const val WORKER_CHANNEL = "dukenyi/background_sync_worker"
        private const val UNIQUE_ONCE = "dukenyi_sync_once"
        private const val UNIQUE_PERIODIC = "dukenyi_sync_periodic"

        private val mainHandler = Handler(Looper.getMainLooper())
        private val syncLock = Object()

        @Volatile
        var liveChannel: MethodChannel? = null

        @Volatile
        var isForeground: AtomicBoolean = AtomicBoolean(false)

        fun schedule(context: Context) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val once = OneTimeWorkRequestBuilder<BackgroundSyncWorker>()
                .setConstraints(constraints)
                .build()
            val periodic = PeriodicWorkRequestBuilder<BackgroundSyncWorker>(
                15,
                TimeUnit.MINUTES
            )
                .setConstraints(constraints)
                .build()
            val manager = WorkManager.getInstance(context)
            manager.enqueueUniqueWork(UNIQUE_ONCE, ExistingWorkPolicy.REPLACE, once)
            manager.enqueueUniquePeriodicWork(
                UNIQUE_PERIODIC,
                ExistingPeriodicWorkPolicy.KEEP,
                periodic
            )
        }

        fun cancel(context: Context) {
            val manager = WorkManager.getInstance(context)
            manager.cancelUniqueWork(UNIQUE_ONCE)
            manager.cancelUniqueWork(UNIQUE_PERIODIC)
        }
    }
}
