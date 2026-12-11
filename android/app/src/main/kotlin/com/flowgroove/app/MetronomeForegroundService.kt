package com.flowgroove.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.util.Log

class MetronomeForegroundService : Service() {

    private val binder = MetronomeBinder()
    private var engine: AndroidMetronomeEngine? = null
    private var currentBpm: Int = 0
    private var mediaSession: MediaSession? = null
    private var running = false

    /** Set by the bound Activity to forward ticks to the Flutter channel. */
    var tickListener: ((Int) -> Unit)? = null

    inner class MetronomeBinder : Binder() {
        fun getService(): MetronomeForegroundService = this@MetronomeForegroundService
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onCreate() {
        super.onCreate()
        engine = AndroidMetronomeEngine(
            context = applicationContext,
            onTick = { index -> tickListener?.invoke(index) },
            onStopped = {
                mediaSession?.release()
                mediaSession = null
                // Audio focus loss (a call) stops the engine without going
                // through stopPlayback: drop the notification there too.
                if (running) stopForegroundAndSelf()
                stoppedListener?.invoke()
            }
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopPlayback()
                return START_NOT_STICKY
            }
            else -> startForegroundNotification()
        }
        return START_NOT_STICKY
    }

    fun startPlayback(args: Map<*, *>) {
        running = true
        markRunning(applicationContext)
        currentBpm = bpmFromArgs(args)
        startForegroundNotification()
        engine?.start(args)
    }

    fun updatePlayback(args: Map<*, *>) {
        currentBpm = bpmFromArgs(args)
        engine?.update(args)
        // Refresh the notification text with the new BPM.
        getSystemService(NotificationManager::class.java)
            ?.notify(NOTIFICATION_ID, buildNotification())
    }

    fun stopPlayback() {
        engine?.stop(notifyFlutter = true)
        mediaSession?.release()
        mediaSession = null
        stopForegroundAndSelf()
    }

    private fun stopForegroundAndSelf() {
        running = false
        markStopped(applicationContext)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        markStopped(applicationContext)
        mediaSession?.release()
        mediaSession = null
        engine?.dispose()
        engine = null
        tickListener = null
        super.onDestroy()
    }

    private fun startForegroundNotification() {
        createChannel()
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.e(TAG, "startForeground failed", e)
        }
    }

    private fun buildNotification(): Notification {
        val session = mediaSession ?: MediaSession(this, "FlowGroove").apply {
            setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
            setCallback(object : MediaSession.Callback() {
                override fun onStop() = stopPlayback()
                override fun onPause() = stopPlayback()
                override fun onPlay() = stopPlayback()
            })
        }.also { mediaSession = it }
        session.setPlaybackState(
            PlaybackState.Builder()
                .setState(PlaybackState.STATE_PLAYING, 0L, 1f)
                .setActions(PlaybackState.ACTION_STOP or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE)
                .build()
        )
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, "FlowGroove")
                .apply {
                    if (currentBpm > 0) {
                        putString(MediaMetadata.METADATA_KEY_ARTIST, "$currentBpm BPM")
                    }
                }
                .build()
        )
        session.isActive = true
        val openIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
        }
        val contentPi = PendingIntent.getActivity(
            this, 0, openIntent ?: Intent(),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopPi = PendingIntent.getService(
            this, 1,
            Intent(this, MetronomeForegroundService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val text = if (currentBpm > 0) "$currentBpm BPM" else "Playing"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Metronome")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setOngoing(true)
            .setSound(null)
            .setVibrate(null)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(session.sessionToken)
                    .setShowActionsInCompactView(0)
            )
            .setContentIntent(contentPi)
            .addAction(android.R.drawable.ic_media_pause, "Stop", stopPi)
            .setPriority(Notification.PRIORITY_LOW)
            .build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Metronome playback",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps the metronome playing in the background"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun bpmFromArgs(args: Map<*, *>): Int {
        // intervalMicros is per subdivision tick; bpm display is best-effort.
        val intervalMicros = (args["intervalMicros"] as? Number)?.toLong() ?: return 0
        if (intervalMicros <= 0) return 0
        return Math.round(60_000_000.0 / intervalMicros).toInt()
    }

    companion object {
        private const val TAG = "MetronomeFgService"
        private const val CHANNEL_ID = "metronome_playback"
        private const val NOTIFICATION_ID = 7711
        const val ACTION_START = "com.flowgroove.app.METRONOME_START"
        const val ACTION_STOP = "com.flowgroove.app.METRONOME_STOP"

        /**
         * Tells Flutter that playback stopped. Process-wide, not per binding:
         * the Activity unbinds in onStop, and a stop from the notification or
         * an incoming call happens exactly then. Set and cleared by the
         * Activity with its Flutter engine. Main thread only.
         */
        var stoppedListener: (() -> Unit)? = null

        private const val RUN_PREFS = "flowgroove_engine_run"
        private const val RUN_KEY = "running"

        /** True while this process has a live engine; resets with the process. */
        @Volatile private var active = false

        private fun runPrefs(context: Context) =
            context.getSharedPreferences(RUN_PREFS, Context.MODE_PRIVATE)

        // commit(): the flag must survive an immediate process kill.
        fun markRunning(context: Context) {
            active = true
            runPrefs(context).edit().putBoolean(RUN_KEY, true).commit()
        }

        fun markStopped(context: Context) {
            active = false
            runPrefs(context).edit().putBoolean(RUN_KEY, false).apply()
        }

        /**
         * True when the previous run never stopped cleanly and this process has no live
         * engine, i.e. the system (battery manager / task killer) ended it. Clears the flag.
         */
        fun consumeUnexpectedStop(context: Context): Boolean {
            val prefs = runPrefs(context)
            val cutOff = prefs.getBoolean(RUN_KEY, false) && !active
            if (cutOff) prefs.edit().putBoolean(RUN_KEY, false).apply()
            return cutOff
        }
    }
}
