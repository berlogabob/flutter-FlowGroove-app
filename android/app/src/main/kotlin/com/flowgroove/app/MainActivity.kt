package com.flowgroove.app

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var audioRouteEmitter: AudioRouteEmitter? = null
    private var channel: MethodChannel? = null
    private var service: MetronomeForegroundService? = null
    private val backingWorker = Executors.newSingleThreadExecutor()
    // True from the moment bindService is requested until unbind, so we never
    // double-bind (which would require matched double-unbind).
    private var bound = false
    // A 'start' that arrived before the service has connected; played and answered
    // in onServiceConnected. Closes the start/connect race.
    private var pendingStart: Pair<Map<*, *>, MethodChannel.Result>? = null
    private val stoppedListener: (String?) -> Unit = { reason ->
        channel?.invokeMethod("stopped", mapOf("reason" to reason))
    }
    private val tickListener: (Int, Boolean) -> Unit = { index, isCountIn ->
        runOnUiThread { channel?.invokeMethod("tick", mapOf("index" to index, "countIn" to isCountIn)) }
    }

    private val connection = object : android.content.ServiceConnection {
        override fun onServiceConnected(name: android.content.ComponentName?, binder: android.os.IBinder?) {
            val svc = (binder as? MetronomeForegroundService.MetronomeBinder)?.getService()
            service = svc
            svc?.tickListener = tickListener
            pendingStart?.let { (args, result) ->
                pendingStart = null
                answerStart(result) { checkNotNull(svc) { "No metronome service" }.startPlayback(args) }
            }
        }

        override fun onServiceDisconnected(name: android.content.ComponentName?) {
            service = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flowgroove/battery"
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "oemFamily" -> result.success(OemPowerSettings.family())
                    "lastRunEndedUnexpectedly" ->
                        result.success(MetronomeForegroundService.consumeUnexpectedStop(applicationContext))
                    "openOemSettings" -> result.success(OemPowerSettings.open(this))
                    "isIgnoringBatteryOptimizations" ->
                        result.success(isIgnoringBatteryOptimizations())
                    "requestIgnoreBatteryOptimizations" -> {
                        requestIgnoreBatteryOptimizations()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("battery_optimization_error", error.message, null)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flowgroove/audio"
        ).setMethodCallHandler { call, result ->
            val mainHandler = Handler(mainLooper)
            // Minutes of audio: never on the platform thread.
            Thread {
                val outcome = audioJob {
                    when (call.method) {
                        "toAac" -> AudioTranscoder.toAac(
                            call.argument<String>("in")!!,
                            call.argument<String>("out")!!,
                            call.argument<Int>("bitrate") ?: 192_000,
                            call.argument<Int>("sampleRate") ?: 0,
                            call.argument<Int>("padFrames") ?: 0
                        )
                        "toWav" -> AudioTranscoder.toWav(
                            call.argument<String>("in")!!,
                            call.argument<String>("out")!!
                        )
                        "decodePcm" -> {
                            AudioTranscoder.decodePcm(
                                call.argument<String>("in")!!,
                                call.argument<String>("out")!!,
                                call.argument<Int>("sampleRate")!!
                            )
                            null
                        }
                        else -> {
                            mainHandler.post { result.notImplemented() }
                            return@Thread
                        }
                    }
                }
                mainHandler.post { answer(result, "audio_error", outcome) }
            }.start()
        }

        val ch = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flowgroove/metronome"
        )
        channel = ch
        MetronomeForegroundService.stoppedListener = stoppedListener
        val backing = AndroidMetronomeEngine.backingFor(applicationContext)
        val mainHandler = Handler(mainLooper)
        synchronized(backing) {
            backing.onState = { token, state, bar ->
                mainHandler.post {
                    channel?.invokeMethod("backingState", mapOf(
                        "token" to if (token.startsWith("n:")) token.substring(2).toLong()
                            else token.removePrefix("s:"),
                        "state" to state, "bar" to bar
                    ))
                }
            }
        }
        AndroidMetronomeEngine.onBar = { index ->
            channel?.invokeMethod("bar", mapOf("index" to index))
        }
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "engineSampleRate" -> result.success(backing.sampleRate)
                "syncCaptureStart" -> {
                    val seconds = (call.argument<Number>("seconds") ?: 60).toInt().coerceIn(5, 300)
                    val file = java.io.File(getExternalFilesDir(null), "sync_capture.wav")
                    AndroidMetronomeEngine.syncCapture =
                        SyncCapture(file, backing.sampleRate, seconds.toLong() * backing.sampleRate)
                    result.success(file.absolutePath)
                }
                "engineLatencyMs" -> result.success(AndroidMetronomeEngine.engineLatencyMs())
                // Minutes of samples: never read on the platform thread.
                "backingLoad" -> onBackingWorker(result) { loadBacking(backing, call) }
                "backingCommand" -> handleMetronomeCall(call, result) { args ->
                    val token = requireNotNull(args["token"]) { "Missing token" }
                    require(token is String || token is Int || token is Long) { "Invalid token" }
                    val kind = requireNotNull(args["kind"] as? String) { "Missing kind" }
                    val atBar = requireNotNull(args["atBar"] as? Number) { "Missing atBar" }.toInt()
                    if (kind == "cancel") {
                        val target = requireNotNull(args["fromBar"] as? Number) { "Missing cancel token" }.toInt()
                        synchronized(backing) { backing.cancel("n:$target") }
                        return@handleMetronomeCall
                    }
                    synchronized(backing) {
                        backing.command(
                            (if (token is String) "s:$token" else "n:$token"), kind,
                            (args["fromBar"] as? Number)?.toInt() ?: 0,
                            (args["bars"] as? Number)?.toInt() ?: 0,
                            args["loop"] as? Boolean ?: true, atBar
                        )
                    }
                }
                "backingGain" -> handleMetronomeCall(call, result) { args ->
                    val stem = requireNotNull(args["stem"]) { "Missing stem" }.toString()
                    val gain = requireNotNull(args["gain"] as? Number) { "Missing gain" }.toDouble()
                    synchronized(backing) { backing.setGain(stem, gain) }
                }
                // On the same thread, so that it cannot overtake a load.
                "backingClear" -> onBackingWorker(result) {
                    synchronized(backing) { backing.load(emptyMap(), 120.0, 4, 500_000.0) }
                }
                "start" -> {
                    dropPendingStart()
                    val args = call.arguments as? Map<*, *>
                    answerStart(result) {
                        requireNotNull(args) { "Expected metronome config map" }
                        ensureServiceStartedAndBound()
                        val svc = service
                        if (svc == null) pendingStart = args to result
                        svc?.startPlayback(args)
                    }
                }
                "update" -> handleMetronomeCall(call, result) { args ->
                    pendingStart = pendingStart?.copy(first = args)
                    service?.updatePlayback(args)
                }
                "stop" -> {
                    dropPendingStart()
                    service?.stopPlayback(notifyFlutter = false)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val routeChannel = EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flowgroove/audio_route"
        )
        audioRouteEmitter = AudioRouteEmitter(this)
        routeChannel.setStreamHandler(audioRouteEmitter)
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        return powerManager.isIgnoringBatteryOptimizations(packageName)
    }

    private fun requestIgnoreBatteryOptimizations() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            !isIgnoringBatteryOptimizations()) {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                data = Uri.parse("package:$packageName")
            })
        }
    }

    /**
     * Answers a 'start': whether the click plays protected, or the error. [start] gives
     * null when the answer has to wait for the service.
     */
    private fun answerStart(result: MethodChannel.Result, start: () -> Boolean?) {
        try {
            start()?.let { result.success(it) }
        } catch (error: Exception) {
            result.error("metronome_error", error.message, null)
        }
    }

    /** A start that was stopped, or started again, before the service was there. */
    private fun dropPendingStart() {
        pendingStart?.second?.success(true)
        pendingStart = null
    }

    /** Only our own listener: a newer Activity may already have set its own. */
    private fun dropTicks() {
        service?.let { if (it.tickListener === tickListener) it.tickListener = null }
    }

    private fun bindIfNeeded() {
        if (bound) return
        val intent = Intent(this, MetronomeForegroundService::class.java)
        bound = bindService(intent, connection, Context.BIND_AUTO_CREATE)
        // Even a refused binding has to be given back.
        if (!bound) unbindService(connection)
    }

    private fun ensureServiceStartedAndBound() {
        // Make it a *started* service so it outlives this Activity's binding and
        // keeps playing in the background.
        val intent = Intent(this, MetronomeForegroundService::class.java)
            .setAction(MetronomeForegroundService.ACTION_START)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        bindIfNeeded()
        check(bound) { "Could not reach the metronome service" }
    }

    override fun onStart() {
        super.onStart()
        // Reattaches to a service that may still be playing.
        bindIfNeeded()
        service?.tickListener = tickListener
    }

    override fun onStop() {
        // Ticks draw a screen nobody sees now. The binding stays: Dart runs on, and
        // its stop and update must reach the service with the screen off.
        dropTicks()
        super.onStop()
    }

    override fun onDestroy() {
        dropPendingStart()
        if (bound) {
            // Unbind (do NOT stop the service) so playback continues without us.
            dropTicks()
            unbindService(connection)
            bound = false
            service = null
        }
        audioRouteEmitter?.dispose()
        audioRouteEmitter = null
        val backing = AndroidMetronomeEngine.backingFor(applicationContext)
        synchronized(backing) { backing.onState = null }
        AndroidMetronomeEngine.onBar = null
        // Only our own: a newer Activity may already have set its listener.
        if (MetronomeForegroundService.stoppedListener === stoppedListener) {
            MetronomeForegroundService.stoppedListener = null
        }
        channel = null
        super.onDestroy()
        // After Flutter has let go; what was asked before still runs.
        backingWorker.shutdown()
    }

    private fun loadBacking(backing: BackingMixer, call: MethodCall) {
        val args = requireNotNull(call.arguments as? Map<*, *>) { "Expected backing map" }
        val sampleRate = (args["sampleRate"] as? Number)?.toInt()
        require(sampleRate == backing.sampleRate) { "Backing sampleRate must match engine rate" }
        val paths = requireNotNull(args["paths"] as? List<*>) { "Expected paths list" }
        val stems = paths.mapIndexed { index, path ->
            index.toString() to readPcm16(File(requireNotNull(path as? String) { "Invalid backing path" }))
        }.toMap()
        val channels = requireNotNull(args["channels"] as? List<*>) { "Missing channels" }
        require(channels.size == stems.size) { "Channel count mismatch" }
        val stemChannels = channels.mapIndexed { index, value -> index.toString() to (value as Number).toInt() }.toMap()
        val renderBpm = requireNotNull(args["renderBpm"] as? Number) { "Missing renderBpm" }.toDouble()
        val ticksPerBar = requireNotNull(args["ticksPerBar"] as? Number) { "Missing ticksPerBar" }.toInt()
        val intervalMicros = requireNotNull(args["intervalMicros"] as? Number) { "Missing intervalMicros" }.toDouble()
        // A song that holds no one tempo: its bars, in seconds from bar 0.
        val barStarts = (args["barStarts"] as? List<*>)
            ?.map { requireNotNull(it as? Number) { "Invalid barStarts" }.toDouble() }
            ?.toDoubleArray()
        // Held only to swap the stems in: the sound thread waits for the same lock.
        synchronized(backing) {
            backing.load(stems, renderBpm, ticksPerBar, intervalMicros, stemChannels, barStarts)
        }
    }

    /** Runs [job] on the one backing thread, in the order asked, and answers when it is done. */
    private fun onBackingWorker(result: MethodChannel.Result, job: () -> Unit) {
        val mainHandler = Handler(mainLooper)
        backingWorker.execute {
            val outcome = audioJob { job(); null }
            mainHandler.post { answer(result, "metronome_error", outcome) }
        }
    }

    private fun answer(result: MethodChannel.Result, code: String, outcome: Result<Any?>) =
        outcome.fold({ result.success(it) }, { result.error(code, it.message, null) })

    private fun handleMetronomeCall(
        call: MethodCall,
        result: MethodChannel.Result,
        action: (Map<*, *>) -> Unit
    ) {
        val args = call.arguments as? Map<*, *>
        if (args == null) {
            result.error("invalid_args", "Expected metronome config map", null)
            return
        }

        try {
            action(args)
            result.success(null)
        } catch (error: Exception) {
            result.error("metronome_error", error.message, null)
        }
    }
}

/**
 * What [job] gives, or why it failed. A song too big for the memory is a failure
 * to tell the user about, not a crash.
 */
internal inline fun audioJob(job: () -> Any?): Result<Any?> = try {
    Result.success(job())
} catch (error: Exception) {
    Result.failure(error)
} catch (error: OutOfMemoryError) {
    Result.failure(IOException("This song is too long for the memory of this phone", error))
}

/** The raw little-endian 16-bit samples in [file], read in pieces so memory holds them once. */
internal fun readPcm16(file: File): ShortArray {
    val length = file.length()
    require(length % 2 == 0L) { "Expected raw Int16 PCM" }
    val samples = ShortArray((length / 2).toInt())
    val piece = ByteBuffer.allocate(65536).order(ByteOrder.LITTLE_ENDIAN)
    file.inputStream().channel.use { input ->
        var at = 0
        while (at < samples.size) {
            piece.clear()
            while (piece.hasRemaining() && input.read(piece) >= 0) { /* fill the piece */ }
            piece.flip()
            val count = minOf(piece.remaining() / 2, samples.size - at)
            if (count == 0) throw IOException("The backing file ended early")
            piece.asShortBuffer().get(samples, at, count)
            at += count
        }
    }
    return samples
}

private val wirelessTypes = setOf(
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
    AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_BLE_SPEAKER,
    AudioDeviceInfo.TYPE_HEARING_AID,
)
private val cableTypes = setOf(
    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
    AudioDeviceInfo.TYPE_WIRED_HEADSET,
    AudioDeviceInfo.TYPE_USB_HEADSET,
    AudioDeviceInfo.TYPE_USB_DEVICE,
)

/**
 * The route ("bluetooth", "wired" or "speaker") and the name of the output that plays,
 * from the type and name of every connected one. The speaker has no name.
 * shortcut: two connected headphones give the first, until Android 13 is the oldest
 * supported and `getAudioDevicesForAttributes` can say which one plays.
 */
internal fun currentOutput(outputs: List<Pair<Int, String>>): Pair<String, String> {
    outputs.firstOrNull { it.first in wirelessTypes }?.let { return "bluetooth" to it.second }
    outputs.firstOrNull { it.first in cableTypes }?.let { return "wired" to it.second }
    return "speaker" to ""
}

/**
 * Emits the active audio output, its route and its name ([currentOutput]), over an
 * [EventChannel] whenever the set of connected audio devices changes, so the Dart
 * metronome knows which sound delay applies.
 */
private class AudioRouteEmitter(
    private val context: Context
) : EventChannel.StreamHandler {
    private val mainHandler = Handler(context.mainLooper)
    private val callbackThread = HandlerThread("FlowGrooveAudioRoute").also { it.start() }
    private val callbackHandler = Handler(callbackThread.looper)
    private var deviceCallback: AudioDeviceCallback? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audioManager == null) {
            mainHandler.post { events.success(mapOf("route" to "speaker", "name" to "")) }
            return
        }

        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<AudioDeviceInfo>) {
                emitCurrentRoute(audioManager, events)
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<AudioDeviceInfo>) {
                emitCurrentRoute(audioManager, events)
            }
        }
        deviceCallback = callback
        audioManager.registerAudioDeviceCallback(callback, callbackHandler)

        emitCurrentRoute(audioManager, events)
    }

    override fun onCancel(arguments: Any?) {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        deviceCallback?.let { callback ->
            audioManager?.unregisterAudioDeviceCallback(callback)
        }
        deviceCallback = null
    }

    fun dispose() {
        callbackThread.quitSafely()
    }

    private fun emitCurrentRoute(audioManager: AudioManager, events: EventChannel.EventSink) {
        val (route, name) = currentOutput(
            audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type to it.productName.toString() }
        )
        mainHandler.post { events.success(mapOf("route" to route, "name" to name)) }
    }
}
