package org.paperpilot.paperpilot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock

/**
 * Foreground dataSync service that keeps offline vault downloads alive when the user
 * minimizes or leaves PaperPilot, displaying a temporarily persistent notification
 * with an animated progress bar and releasing all locks/notifications upon completion.
 */
class OfflineDownloadService : Service() {
    companion object {
        const val CHANNEL_ID = "pp_offline_download"
        const val NOTIF_ID = 4401
        const val RESULT_NOTIF_ID = 4402

        const val ACTION_START = "org.paperpilot.paperpilot.OFFLINE_START"
        const val ACTION_UPDATE = "org.paperpilot.paperpilot.OFFLINE_UPDATE"
        const val ACTION_FINISH = "org.paperpilot.paperpilot.OFFLINE_FINISH"
        const val ACTION_STOP = "org.paperpilot.paperpilot.OFFLINE_STOP"
        const val ACTION_CANCEL_FROM_NOTIF = "org.paperpilot.paperpilot.OFFLINE_CANCEL"

        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_MAX = "max"
        const val EXTRA_INDETERMINATE = "indeterminate"
        const val EXTRA_NOTIFY_RESULT = "notify_result"

        /** Stop if Dart sends no ACTION_UPDATE for this long (Dart crashed, was killed, or forgot to stop us). */
        const val IDLE_TIMEOUT_MS = 10 * 60 * 1000L

        /** Hard cap on how long one service run may hold the wake and wifi locks. */
        const val MAX_TOTAL_MS = 2 * 60 * 60 * 1000L

        /** True between an accepted ACTION_START and any stop. A late UPDATE outside that window is ignored. */
        @Volatile
        var active = false

        @Volatile
        var onCancelRequested: (() -> Unit)? = null
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var isInForeground = false
    private val handler = Handler(Looper.getMainLooper())
    private var startedAt = 0L
    private val watchdog = Runnable {
        stopDownloadForeground()
        stopSelf()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        when (action) {
            ACTION_CANCEL_FROM_NOTIF -> {
                try {
                    onCancelRequested?.invoke()
                } catch (_: Throwable) {}
                stopDownloadForeground()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopDownloadForeground()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_FINISH -> {
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Offline download complete"
                val body = intent?.getStringExtra(EXTRA_BODY) ?: ""
                val notifyResult = intent?.getBooleanExtra(EXTRA_NOTIFY_RESULT, false) == true
                stopDownloadForeground()
                if (notifyResult) {
                    postResultNotification(title, body)
                }
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, ACTION_UPDATE -> {
                if (action == ACTION_START) {
                    active = true
                } else if (!active) {
                    // Late update after a stop (or task removal): do not start a new foreground service.
                    stopSelf()
                    return START_NOT_STICKY
                }
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Downloading offline files"
                val body = intent?.getStringExtra(EXTRA_BODY) ?: "Preparing…"
                val progress = intent?.getIntExtra(EXTRA_PROGRESS, 0) ?: 0
                val max = intent?.getIntExtra(EXTRA_MAX, 1000) ?: 1000
                val indeterminate = intent?.getBooleanExtra(EXTRA_INDETERMINATE, true) ?: true
                if (startedAt == 0L) startedAt = SystemClock.elapsedRealtime()
                val remaining = MAX_TOTAL_MS - (SystemClock.elapsedRealtime() - startedAt)
                if (remaining <= 0L) {
                    stopDownloadForeground()
                    stopSelf()
                    return START_NOT_STICKY
                }
                acquireLocks(remaining)
                handler.removeCallbacks(watchdog)
                handler.postDelayed(watchdog, minOf(IDLE_TIMEOUT_MS, remaining))
                val notif = buildProgressNotification(title, body, progress, max, indeterminate)
                if (!isInForeground || action == ACTION_START) {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
                        } else {
                            startForeground(NOTIF_ID, notif)
                        }
                        isInForeground = true
                    } catch (_: Throwable) {
                        // Not allowed to run in the foreground (e.g. Android 12+ background start): give up cleanly.
                        stopDownloadForeground()
                        stopSelf()
                        return START_NOT_STICKY
                    }
                } else {
                    notifySafely(NOTIF_ID, notif)
                }
            }
        }
        return START_NOT_STICKY
    }

    /** The user swiped the app away: nothing is left to download for, so release everything. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopDownloadForeground()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        handler.removeCallbacks(watchdog)
        releaseLocks()
        isInForeground = false
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "Offline downloads",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shows progress while PaperPilot saves questions and notes offline."
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildProgressNotification(
        title: String,
        body: String,
        progress: Int,
        max: Int,
        indeterminate: Boolean
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val openPi = PendingIntent.getActivity(this, 101, openIntent, piFlags)

        val cancelIntent = Intent(this, OfflineDownloadService::class.java).apply {
            action = ACTION_CANCEL_FROM_NOTIF
        }
        val cancelPi = PendingIntent.getService(this, 102, cancelIntent, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPi)
            .setProgress(max.coerceAtLeast(1), progress.coerceIn(0, max.coerceAtLeast(1)), indeterminate)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setCategory(Notification.CATEGORY_PROGRESS)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            builder.addAction(
                Notification.Action.Builder(null, "Cancel", cancelPi).build()
            )
        } else {
            @Suppress("DEPRECATION")
            builder.addAction(0, "Cancel", cancelPi)
        }
        return builder.build()
    }

    private fun postResultNotification(title: String, body: String) {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val openPi = PendingIntent.getActivity(this, 103, openIntent, piFlags)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notif = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setOngoing(false)
            .setContentIntent(openPi)
            .build()
        notifySafely(RESULT_NOTIF_ID, notif)
    }

    private fun notifySafely(id: Int, notif: Notification) {
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.notify(id, notif)
        } catch (_: Throwable) {}
    }

    private fun stopDownloadForeground() {
        active = false
        handler.removeCallbacks(watchdog)
        startedAt = 0L
        releaseLocks()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {}
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(NOTIF_ID)
        } catch (_: Throwable) {}
        isInForeground = false
    }

    private fun acquireLocks(remainingMs: Long) {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "PaperPilot::OfflineVaultSync")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(minOf(30 * 60 * 1000L, remainingMs)) // never past the overall cap
            }
        } catch (_: Throwable) {}
        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm?.createWifiLock(mode, "PaperPilot::OfflineWifi")?.apply {
                    setReferenceCounted(false)
                }
            }
            // No timeout API for wifi locks: the watchdog and the overall cap release it.
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
        } catch (_: Throwable) {}
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {}
        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: Throwable) {}
    }
}
