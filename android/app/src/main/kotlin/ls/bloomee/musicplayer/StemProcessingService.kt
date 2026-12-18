package ls.bloomee.musicplayer

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.StatFs
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Only a foreground user action can bind a manual job to this service. */
class StemProcessingService : Service() {
    private data class Job(val id: String, val track: String, val title: String, val cancel: String)
    private var active: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("job")
        if (intent?.action == CANCEL) {
            active?.takeIf { it.id == id }?.let(::expire)
            if (active == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        val job = requested?.takeIf { it.id == id }
        if (job == null) {
            if (active == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        active = job
        current = this
        try {
            val notification = notification(job, -1)
            when {
                Build.VERSION.SDK_INT >= 35 -> startForeground(NOTIFICATION, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING)
                Build.VERSION.SDK_INT >= 29 -> startForeground(NOTIFICATION, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
                else -> startForeground(NOTIFICATION, notification)
            }
        } catch (failure: RuntimeException) {
            Log.w(TAG, "System declined media processing", failure)
            expire(job)
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        active?.let(::expire)
        stopSelf(startId)
    }

    override fun onDestroy() {
        active?.let { job ->
            if (requested?.id == job.id) {
                requested = null
                interrupt(job.id)
            }
        }
        active = null
        if (current === this) current = null
        super.onDestroy()
    }

    private fun expire(job: Job) {
        interrupt(job.id)
        end(job.id)
    }

    private fun end(id: String) {
        if (active?.id != id) return
        if (requested?.id == id) requested = null
        active = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun progress(id: String, units: Int) {
        val job = active?.takeIf { it.id == id } ?: return
        getSystemService(NotificationManager::class.java)?.notify(NOTIFICATION, notification(job, units))
    }

    @Suppress("DEPRECATION")
    private fun notification(job: Job, units: Int): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                NotificationChannel(CHANNEL, job.title, NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else Notification.Builder(this)
        val intent = Intent(this, StemProcessingService::class.java).setAction(CANCEL).putExtra("job", job.id)
        val cancel = PendingIntent.getService(this, job.id.hashCode(), intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return builder.setSmallIcon(android.R.drawable.ic_menu_manage)
            .setContentTitle(job.title).setContentText(job.track).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS).setOngoing(true)
            .setProgress(1000, units.coerceIn(0, 1000), units < 0)
            .addAction(Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel, job.cancel, cancel).build())
            .build()
    }

    companion object {
        private const val CHANNEL = "bloomee.stem.processing"
        private const val CANCEL = "ls.bloomee.musicplayer.CANCEL_STEM"
        private const val NOTIFICATION = 7682
        private const val TAG = "BloomeeStems"
        private val io = Executors.newSingleThreadExecutor()
        private var requested: Job? = null
        private var current: StemProcessingService? = null
        private var channel: MethodChannel? = null

        @JvmStatic private external fun nativeInterrupt(id: String)

        private fun interrupt(id: String) {
            StemLocalSource.interrupt(id)
            // This path can stop ORT even when Flutter is not taking messages.
            try {
                System.loadLibrary("rust_lib_Bloomee")
                nativeInterrupt(id)
            } catch (failure: LinkageError) {
                Log.w(TAG, "Could not signal the native worker", failure)
            }
            channel?.invokeMethod("expire", id)
        }

        internal fun interruptForegroundBenchmark(id: String) = interrupt(id)

        fun register(context: Context, messenger: BinaryMessenger) {
            val bridge = MethodChannel(messenger, "ls.bloomee/stem_policy")
            channel = bridge
            bridge.setMethodCallHandler { call, result ->
                val id = call.argument<String>("id")
                when (call.method) {
                    "check" -> {
                        val lookahead = call.argument<Boolean>("lookahead") == true
                        val bytes = call.argument<Number>("bytes")?.toLong() ?: 0
                        io.execute {
                            runCatching { constrained(context, lookahead, bytes) }
                                .onSuccess { result.success(it) }
                                .onFailure { result.error("resources", it.message, null) }
                        }
                    }
                    "begin" -> {
                        val title = call.argument<String>("title")
                        val track = call.argument<String>("track")
                        val cancel = call.argument<String>("cancel")
                        if (id == null || title == null || track == null || cancel == null || requested != null) {
                            result.success(false)
                        } else {
                            requested = Job(id, track, title, cancel)
                            val request = Intent(context, StemProcessingService::class.java).putExtra("job", id)
                            try {
                                val started = if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(request)
                                    else context.startService(request)
                                if (started == null) requested = null
                                result.success(started != null)
                            } catch (_: RuntimeException) {
                                requested = null
                                result.success(false)
                            }
                        }
                    }
                    "end" -> {
                        if (id != null && requested?.id == id) {
                            requested = null
                            val service = current
                            if (service != null) service.end(id)
                            else context.stopService(Intent(context, StemProcessingService::class.java))
                        }
                        result.success(null)
                    }
                    "progress" -> {
                        if (id != null) current?.progress(id, call.argument<Int>("units") ?: -1)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        private fun constrained(context: Context, lookahead: Boolean, bytes: Long): String? {
            if (StatFs(context.filesDir.path).availableBytes < bytes) return "storage"
            val power = checkNotNull(context.getSystemService(PowerManager::class.java))
            val thermalLimit = if (lookahead) PowerManager.THERMAL_STATUS_MODERATE else PowerManager.THERMAL_STATUS_SEVERE
            if (Build.VERSION.SDK_INT >= 29 && power.currentThermalStatus >= thermalLimit) return "thermal"
            val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
            val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
            val batteryLimit = if (lookahead) 15 else 8
            if (!plugged && ((level >= 0 && scale > 0 && level * 100 / scale <= batteryLimit) ||
                    (lookahead && power.isPowerSaveMode))) return "lowBattery"
            val memory = ActivityManager.MemoryInfo()
            checkNotNull(context.getSystemService(ActivityManager::class.java)).getMemoryInfo(memory)
            if (memory.lowMemory || memory.availMem < 512L * 1024 * 1024) return "memory"
            return null
        }
    }
}
