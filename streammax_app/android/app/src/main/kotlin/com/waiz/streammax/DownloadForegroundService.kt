package com.waiz.streammax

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
import androidx.core.app.NotificationCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * Foreground service that keeps the app process alive while the existing
 * Dart DownloadService is downloading, so downloads continue when the app
 * is minimized or the screen is off (as far as Android allows). It does
 * NOT download anything itself and does not change any
 * server/download-source logic.
 *
 * Note: force-stopping the app from Android Settings still kills the
 * process and any in-flight download — no foreground service can prevent
 * that. Swiping the task away may also detach the Flutter engine on some
 * OEM builds. Partial files are handled by DownloadService's existing
 * pause/resume storage on next launch.
 */
class DownloadForegroundService : Service() {

    companion object {
        const val ACTION_START = "com.waiz.streammax.action.DOWNLOAD_START"
        const val ACTION_UPDATE = "com.waiz.streammax.action.DOWNLOAD_UPDATE"
        const val ACTION_STOP = "com.waiz.streammax.action.DOWNLOAD_STOP"
        const val EXTRA_TITLE = "extra_title"
        const val EXTRA_TEXT = "extra_text"
        const val EXTRA_PROGRESS = "extra_progress" // 0..100, -1 = indeterminate

        private const val CHANNEL_ID = "streammax_downloads"
        private const val NOTIFICATION_ID = 4711

        @Volatile
        var isRunning: Boolean = false
            private set

        // Last notification shown, so onTaskRemoved can re-post it if
        // the user swipes the app away mid-download.
        @Volatile
        var lastTitle: String = "Downloading"
        @Volatile
        var lastText: String = "StreamMax is downloading in the background"
        @Volatile
        var lastProgress: Int = -1

        fun start(context: Context, title: String, text: String, progress: Int) {
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
                putExtra(EXTRA_PROGRESS, progress)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun update(context: Context, title: String, text: String, progress: Int) {
            if (!isRunning) {
                start(context, title, text, progress)
                return
            }
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
                putExtra(EXTRA_PROGRESS, progress)
            }
            context.startService(intent)
        }

        fun stop(context: Context) {
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                try {
                    context.stopService(
                        Intent(context, DownloadForegroundService::class.java)
                    )
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent != null && intent.action != ACTION_STOP) {
            lastTitle = intent.getStringExtra(EXTRA_TITLE) ?: lastTitle
            lastText = intent.getStringExtra(EXTRA_TEXT) ?: lastText
            lastProgress = intent.getIntExtra(EXTRA_PROGRESS, lastProgress)
        }
        when (intent?.action) {
            ACTION_STOP -> {
                isRunning = false
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val notification = buildNotification(intent)
                val manager =
                    getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(NOTIFICATION_ID, notification)
                isRunning = true
            }
            else -> {
                // ACTION_START (or a system restart with null intent).
                val notification = buildNotification(intent)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                isRunning = true
            }
        }
        // Sticky: if the system kills us under memory pressure while a
        // download is active, restart so the process (and Dart download
        // loop) has a chance to come back. Dart stops us explicitly
        // when no download is active.
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // User swiped the app away from Recents mid-download. On many
        // OEM builds this only removes the task; re-asserting the
        // foreground service keeps the process + notification alive so
        // the Dart download keeps running. If the OEM kills the whole
        // process anyway (Tecno/HiOS often does), DownloadService
        // auto-resumes the interrupted download on next launch.
        if (isRunning) {
            try {
                start(this, lastTitle, lastText, lastProgress)
            } catch (_: Exception) {
            }
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Downloads",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Shows progress while StreamMax downloads in the background"
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(intent: Intent?): Notification {
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Downloading"
        val text = intent?.getStringExtra(EXTRA_TEXT)
            ?: "StreamMax is downloading in the background"
        val progress = intent?.getIntExtra(EXTRA_PROGRESS, -1) ?: -1

        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(
            this, 0, openIntent, pendingFlags
        )

        // Custom layout with the StreamMax logo on the left, like
        // LinkedIn's notification. The standard small icon is rendered
        // black-on-black by Tecno/HiOS, so the logo lives in the
        // custom view instead, where the phone cannot recolor it.
        val night = (resources.configuration.uiMode and
            android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        val titleColor = if (night) android.graphics.Color.WHITE
            else android.graphics.Color.BLACK
        val textColor = if (night) 0xFFB0B0B0.toInt() else 0xFF555555.toInt()
        val customView = android.widget.RemoteViews(
            packageName, R.layout.notification_download
        ).apply {
            setImageViewResource(R.id.notification_logo, R.mipmap.ic_launcher)
            setTextViewText(R.id.notification_title, title)
            setTextColor(R.id.notification_title, titleColor)
            setTextViewText(R.id.notification_text, text)
            setTextColor(R.id.notification_text, textColor)
            if (progress in 0..100) {
                setProgressBar(R.id.notification_progress, 100, progress, false)
            } else {
                setProgressBar(R.id.notification_progress, 0, 0, true)
            }
        }

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(IconCompat.createWithBitmap(logoBitmap()))
            .setColor(0xFFD81E26.toInt())
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setCustomContentView(customView)
            .setCustomBigContentView(customView)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)

        if (progress in 0..100) {
            builder.setProgress(100, progress, false)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    /**
     * Original StreamMax "S" logo (exact path from MDPI-01.svg, 48x48)
     * drawn white on a red circle, LinkedIn-notification style.
     */
    private fun logoBitmap(): android.graphics.Bitmap {
        val size = 192
        val s = size / 48f
        val bitmap = android.graphics.Bitmap.createBitmap(
            size, size, android.graphics.Bitmap.Config.ARGB_8888
        )
        val canvas = android.graphics.Canvas(bitmap)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)

        paint.color = 0xFFD81E26.toInt()
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)

        // Inset the S a little so it sits inside the circle.
        canvas.save()
        canvas.translate(size * 0.14f, size * 0.14f)
        canvas.scale(0.72f, 0.72f)
        val p = android.graphics.Path().apply {
            moveTo(27.97f * s, 6.05f * s)
            lineTo(7.25f * s, 13.09f * s)
            cubicTo(5.81f * s, 13.58f * s, 5.66f * s, 15.57f * s, 7.02f * s, 16.26f * s)
            lineTo(26.20f * s, 26.07f * s)
            cubicTo(27.45f * s, 26.71f * s, 27.32f * s, 28.54f * s, 25.98f * s, 28.99f * s)
            lineTo(6.87f * s, 35.43f * s)
            lineTo(19.75f * s, 41.95f * s)
            lineTo(40.85f * s, 34.66f * s)
            cubicTo(42.18f * s, 34.20f * s, 42.30f * s, 32.37f * s, 41.04f * s, 31.73f * s)
            lineTo(21.79f * s, 22.07f * s)
            cubicTo(20.42f * s, 21.38f * s, 20.56f * s, 19.38f * s, 22.02f * s, 18.90f * s)
            lineTo(41.05f * s, 12.57f * s)
            close()
        }
        paint.color = android.graphics.Color.WHITE
        canvas.drawPath(p, paint)
        canvas.restore()
        return bitmap
    }
}
