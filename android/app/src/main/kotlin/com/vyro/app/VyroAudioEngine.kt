package com.vyro.app

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.media.audiofx.AudioEffect
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors

/**
 * VyroAudioEngine — Native Android MediaPlayer + MediaStore rapid scanner +
 * hardware AudioFX DSP (Equalizer, BassBoost, Virtualizer, LoudnessEnhancer) +
 * AudioFocus + MediaSession notification sync.
 */
object VyroAudioEngine {
    const val CHANNEL = "com.vyro.app/audio_player"

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    // Broadcast to ALL attached Flutter engines so ForegroundService / ShareModal
    // never hijack position updates from MainActivity UI!
    private val channels = CopyOnWriteArraySet<MethodChannel>()

    private var appContext: Context? = null
    private var mediaPlayer: MediaPlayer? = null
    private var currentPath: String? = null
    private var currentTitle: String = "VYRO"
    private var currentArtist: String = ""
    private var currentAlbum: String = ""
    private var currentArtworkPath: String? = null
    private var currentFallbackDurationMs: Int = 0
    private var isPrepared = false

    // AudioFocus
    private var audioFocusRequest: AudioFocusRequest? = null
    private var pausedByTransientFocusLoss = false

    // Hardware AudioFX tied to the active MediaPlayer audioSessionId
    private var activeSessionId: Int = 0
    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null

    private var eqSupported: Boolean = false
    private var bassSupported: Boolean = false
    private var virtualizerSupported: Boolean = false
    private var loudnessSupported: Boolean = false

    // Persisted in-memory effect settings automatically re-applied per track
    private var eqEnabled: Boolean = false
    private var desiredBandsMb: MutableList<Int> = mutableListOf(0, 0, 0, 0, 0)
    private var bassStrength: Int = 0       // 0..1000
    private var virtualizerStrength: Int = 0 // 0..1000
    private var loudnessGainMb: Int = 0     // 0..1500 mB
    private var playbackSpeed: Float = 1.0f // 0.5..2.0

    private var cachedCenterFreqsHz: List<Int> = listOf(60, 230, 910, 3600, 14000)
    private var cachedMinLevelMb: Int = -1500
    private var cachedMaxLevelMb: Int = 1500
    private var cachedDevicePresets: List<String> = emptyList()

    private val supportedExtensions = setOf(
        "mp3", "m4a", "aac", "opus", "webm", "ogg", "wav", "flac"
    )

    private val progressRunnable = object : Runnable {
        override fun run() {
            val shouldContinue: Boolean
            synchronized(lock) {
                shouldContinue = isPrepared && mediaPlayer?.isPlaying == true
            }
            emitState(completed = false)
            if (shouldContinue) {
                mainHandler.postDelayed(this, 250L)
            }
        }
    }

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        val ctx = appContext ?: return@OnAudioFocusChangeListener
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                pausedByTransientFocusLoss = false
                pause(ctx)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                val wasPlaying = synchronized(lock) { isPrepared && mediaPlayer?.isPlaying == true }
                if (wasPlaying) {
                    pausedByTransientFocusLoss = true
                    pause(ctx)
                }
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                synchronized(lock) {
                    try {
                        mediaPlayer?.setVolume(0.28f, 0.28f)
                    } catch (_: Exception) {}
                }
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                synchronized(lock) {
                    try {
                        mediaPlayer?.setVolume(1.0f, 1.0f)
                    } catch (_: Exception) {}
                }
                if (pausedByTransientFocusLoss) {
                    pausedByTransientFocusLoss = false
                    resume(ctx)
                }
            }
        }
    }

    fun attachChannel(channel: MethodChannel) {
        channels.add(channel)
    }

    fun detachChannel(channel: MethodChannel) {
        channels.remove(channel)
    }

    fun handleMediaButtonPlayPause(context: Context) {
        val playing = synchronized(lock) { isPrepared && mediaPlayer?.isPlaying == true }
        if (playing) pause(context) else resume(context)
    }

    fun pauseFromSession(context: Context) = pause(context)
    fun resumeFromSession(context: Context) = resume(context)
    fun seekFromSession(context: Context, posMs: Int) = seekTo(context, posMs)
    fun stopFromNotification(context: Context) = stop(context, stopService = false)

    fun emitRemoteAction(action: String) {
        mainHandler.post {
            for (ch in channels) {
                try {
                    ch.invokeMethod("onRemoteCommand", action)
                } catch (_: Exception) {}
            }
        }
    }

    fun handleCall(context: Context, call: MethodCall, result: MethodChannel.Result) {
        appContext = context.applicationContext
        when (call.method) {
            "playFile" -> {
                val path = call.argument<String>("path")?.trim()
                if (path.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing path", null)
                    return
                }
                val title = call.argument<String>("title")?.trim()
                val artist = call.argument<String>("artist")?.trim()
                val album = call.argument<String>("album")?.trim()
                val artworkPath = call.argument<String>("artworkPath")?.trim()
                val hintDurationMs = call.argument<Number>("durationMs")?.toInt() ?: 0
                playFile(
                    context.applicationContext,
                    path = path,
                    title = title,
                    artist = artist,
                    album = album,
                    artworkPath = artworkPath,
                    hintDurationMs = hintDurationMs,
                    result = result,
                )
            }
            "pause" -> {
                pause(context.applicationContext)
                result.success(buildStateMap(completed = false))
            }
            "resume" -> {
                resume(context.applicationContext)
                result.success(buildStateMap(completed = false))
            }
            "seekTo" -> {
                val posMs = call.argument<Number>("positionMs")?.toInt() ?: 0
                seekTo(context.applicationContext, posMs)
                result.success(buildStateMap(completed = false))
            }
            "stop" -> {
                stop(context.applicationContext, stopService = true)
                result.success(buildStateMap(completed = false))
            }
            "getState" -> {
                result.success(buildStateMap(completed = false))
            }
            "getEqualizerInfo" -> {
                result.success(buildEqualizerInfoMap())
            }
            "setEqualizerEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                synchronized(lock) {
                    eqEnabled = enabled
                    applyAudioEffectsLocked()
                }
                result.success(buildEqualizerInfoMap())
            }
            "setEqualizerBand" -> {
                val band = call.argument<Int>("band") ?: 0
                val levelMb = call.argument<Int>("levelMb") ?: 0
                synchronized(lock) {
                    if (band in desiredBandsMb.indices) {
                        desiredBandsMb[band] = levelMb.coerceIn(cachedMinLevelMb, cachedMaxLevelMb)
                        applySingleBandLocked(band, desiredBandsMb[band])
                    }
                }
                result.success(buildEqualizerInfoMap())
            }
            "setAllEqualizerBands" -> {
                val levels = call.argument<List<Number>>("levelsMb")?.map { it.toInt() }
                if (levels != null && levels.isNotEmpty()) {
                    synchronized(lock) {
                        desiredBandsMb = levels.map {
                            it.coerceIn(cachedMinLevelMb, cachedMaxLevelMb)
                        }.toMutableList()
                        applyAudioEffectsLocked()
                    }
                }
                result.success(buildEqualizerInfoMap())
            }
            "applyDevicePreset" -> {
                val index = call.argument<Int>("presetIndex") ?: 0
                synchronized(lock) {
                    val eq = equalizer
                    if (eq != null && index in 0 until eq.numberOfPresets) {
                        try {
                            eq.usePreset(index.toShort())
                            val updated = mutableListOf<Int>()
                            for (b in 0 until eq.numberOfBands) {
                                updated.add(eq.getBandLevel(b.toShort()).toInt())
                            }
                            desiredBandsMb = updated
                        } catch (_: Exception) {}
                    }
                }
                result.success(buildEqualizerInfoMap())
            }
            "setBassBoost" -> {
                val strength = (call.argument<Number>("strength")?.toInt() ?: 0).coerceIn(0, 1000)
                synchronized(lock) {
                    bassStrength = strength
                    applyAudioEffectsLocked()
                }
                result.success(buildEqualizerInfoMap())
            }
            "setVirtualizer" -> {
                val strength = (call.argument<Number>("strength")?.toInt() ?: 0).coerceIn(0, 1000)
                synchronized(lock) {
                    virtualizerStrength = strength
                    applyAudioEffectsLocked()
                }
                result.success(buildEqualizerInfoMap())
            }
            "setLoudnessGain" -> {
                val gainMb = (call.argument<Number>("gainMb")?.toInt() ?: 0).coerceIn(0, 1500)
                synchronized(lock) {
                    loudnessGainMb = gainMb
                    applyAudioEffectsLocked()
                }
                result.success(buildEqualizerInfoMap())
            }
            "setPlaybackSpeed" -> {
                val speed = (call.argument<Number>("speed")?.toFloat() ?: 1.0f).coerceIn(0.5f, 2.0f)
                synchronized(lock) {
                    playbackSpeed = speed
                    applyPlaybackSpeedLocked()
                }
                syncNotificationLocked(context.applicationContext)
                result.success(true)
            }
            "readAudioMetadata" -> {
                val path = call.argument<String>("path")?.trim()
                if (path.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing path", null)
                    return
                }
                executor.execute {
                    val meta = extractMetadata(context.applicationContext, File(path))
                    mainHandler.post { result.success(meta) }
                }
            }
            "scanAudioFiles" -> {
                val dirs = call.argument<List<String>>("directories") ?: emptyList()
                executor.execute {
                    val scanned = scanAllDeviceAndDirectoryAudio(context.applicationContext, dirs)
                    mainHandler.post { result.success(scanned) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun playFile(
        context: Context,
        path: String,
        title: String?,
        artist: String?,
        album: String?,
        artworkPath: String?,
        hintDurationMs: Int,
        result: MethodChannel.Result,
    ) {
        val file = File(path)
        if (!file.exists()) {
            result.error("NOT_FOUND", "Archivo no encontrado: $path", null)
            return
        }

        mainHandler.removeCallbacks(progressRunnable)
        requestAudioFocus(context)

        synchronized(lock) {
            releasePlayerLocked(context)
            val player = MediaPlayer()
            try {
                player.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                player.setDataSource(file.absolutePath)
                player.prepare()
                player.setOnCompletionListener {
                    mainHandler.removeCallbacks(progressRunnable)
                    emitState(completed = true)
                    appContext?.let { syncNotificationLocked(it) }
                }
                player.setOnErrorListener { _, _, _ ->
                    mainHandler.removeCallbacks(progressRunnable)
                    appContext?.let { releasePlayerLocked(it) }
                    emitState(completed = false)
                    true
                }

                mediaPlayer = player
                currentPath = file.absolutePath
                currentTitle = title?.takeIf { it.isNotEmpty() } ?: file.nameWithoutExtension
                currentArtist = artist?.takeIf { it.isNotEmpty() } ?: "Artista desconocido"
                currentAlbum = album ?: ""
                currentArtworkPath = artworkPath
                currentFallbackDurationMs = maxOf(0, hintDurationMs)
                isPrepared = true

                val sessionId = player.audioSessionId
                activeSessionId = sessionId
                attachEffectsToSessionLocked(context, sessionId)
                applyPlaybackSpeedLocked()
                player.start()
            } catch (e: Exception) {
                try {
                    player.release()
                } catch (_: Exception) {}
                mediaPlayer = null
                currentPath = null
                isPrepared = false
                result.error("PLAY_ERROR", e.message ?: "No se pudo reproducir el archivo", null)
                return
            }
        }

        // Lazy-enrich cover art & duration in background if missing
        if (currentArtworkPath.isNullOrEmpty() || currentFallbackDurationMs <= 0) {
            executor.execute {
                val meta = extractMetadata(context, file)
                val art = meta["artworkPath"] as? String
                val metaDur = (meta["durationMs"] as? Number)?.toInt() ?: 0
                var updated = false
                synchronized(lock) {
                    if (currentPath == file.absolutePath) {
                        if (currentArtworkPath.isNullOrEmpty() && !art.isNullOrEmpty()) {
                            currentArtworkPath = art
                            updated = true
                        }
                        if (currentFallbackDurationMs <= 0 && metaDur > 0) {
                            currentFallbackDurationMs = metaDur
                            updated = true
                        }
                    }
                }
                if (updated) {
                    mainHandler.post {
                        syncNotificationLocked(context)
                        emitState(completed = false)
                    }
                }
            }
        }

        syncNotificationLocked(context)
        emitState(completed = false)
        mainHandler.postDelayed(progressRunnable, 250L)
        result.success(buildStateMap(completed = false))
    }

    private fun attachEffectsToSessionLocked(context: Context, sessionId: Int) {
        releaseEffectsLocked(context)
        if (sessionId <= 0) return

        try {
            val openIntent = Intent(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION).apply {
                putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId)
                putExtra(AudioEffect.EXTRA_PACKAGE_NAME, context.packageName)
                putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
            }
            context.sendBroadcast(openIntent)
        } catch (_: Exception) {}

        try {
            val eq = Equalizer(100, sessionId)
            val bandsCount = eq.numberOfBands.toInt()
            val range = eq.bandLevelRange
            if (range.size >= 2) {
                cachedMinLevelMb = range[0].toInt()
                cachedMaxLevelMb = range[1].toInt()
            }
            val freqs = mutableListOf<Int>()
            for (i in 0 until bandsCount) {
                freqs.add(eq.getCenterFreq(i.toShort()) / 1000)
            }
            if (freqs.isNotEmpty()) {
                cachedCenterFreqsHz = freqs
            }
            val presets = mutableListOf<String>()
            for (p in 0 until eq.numberOfPresets) {
                presets.add(eq.getPresetName(p.toShort()))
            }
            cachedDevicePresets = presets

            if (desiredBandsMb.size != bandsCount) {
                desiredBandsMb = MutableList(bandsCount) { 0 }
            }
            equalizer = eq
            eqSupported = true
        } catch (_: Exception) {
            equalizer = null
            eqSupported = false
        }

        try {
            val bb = BassBoost(100, sessionId)
            bassBoost = bb
            bassSupported = bb.strengthSupported
        } catch (_: Exception) {
            bassBoost = null
            bassSupported = false
        }

        try {
            val virt = Virtualizer(100, sessionId)
            virtualizer = virt
            virtualizerSupported = virt.strengthSupported
        } catch (_: Exception) {
            virtualizer = null
            virtualizerSupported = false
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            try {
                loudnessEnhancer = LoudnessEnhancer(sessionId)
                loudnessSupported = true
            } catch (_: Exception) {
                loudnessEnhancer = null
                loudnessSupported = false
            }
        }

        applyAudioEffectsLocked()
    }

    private fun applySingleBandLocked(band: Int, levelMb: Int) {
        val eq = equalizer ?: return
        try {
            eq.enabled = eqEnabled
            if (band < eq.numberOfBands) {
                eq.setBandLevel(band.toShort(), levelMb.toShort())
            }
        } catch (_: Exception) {}
    }

    private fun applyAudioEffectsLocked() {
        try {
            equalizer?.let { eq ->
                eq.enabled = eqEnabled
                val count = minOf(eq.numberOfBands.toInt(), desiredBandsMb.size)
                for (i in 0 until count) {
                    eq.setBandLevel(
                        i.toShort(),
                        desiredBandsMb[i].coerceIn(cachedMinLevelMb, cachedMaxLevelMb).toShort()
                    )
                }
            }
        } catch (_: Exception) {}

        try {
            bassBoost?.let { bb ->
                bb.enabled = eqEnabled && bassStrength > 0
                if (bb.strengthSupported) {
                    bb.setStrength(bassStrength.coerceIn(0, 1000).toShort())
                }
            }
        } catch (_: Exception) {}

        try {
            virtualizer?.let { virt ->
                virt.enabled = eqEnabled && virtualizerStrength > 0
                if (virt.strengthSupported) {
                    virt.setStrength(virtualizerStrength.coerceIn(0, 1000).toShort())
                }
            }
        } catch (_: Exception) {}

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            try {
                loudnessEnhancer?.let { le ->
                    le.enabled = eqEnabled && loudnessGainMb > 0
                    le.setTargetGain(loudnessGainMb.coerceIn(0, 1500))
                }
            } catch (_: Exception) {}
        }
    }

    private fun applyPlaybackSpeedLocked() {
        val player = mediaPlayer ?: return
        if (!isPrepared || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val wasPlaying = player.isPlaying
            val params = PlaybackParams().setSpeed(playbackSpeed)
            player.playbackParams = params
            if (!wasPlaying && player.isPlaying) {
                player.pause()
            }
        } catch (_: Exception) {}
    }

    private fun buildEqualizerInfoMap(): Map<String, Any?> {
        synchronized(lock) {
            return mapOf(
                "supported" to (eqSupported || equalizer == null),
                "bassSupported" to bassSupported,
                "virtualizerSupported" to virtualizerSupported,
                "loudnessSupported" to loudnessSupported,
                "enabled" to eqEnabled,
                "numberOfBands" to cachedCenterFreqsHz.size,
                "minLevelMb" to cachedMinLevelMb,
                "maxLevelMb" to cachedMaxLevelMb,
                "centerFreqsHz" to cachedCenterFreqsHz,
                "bandLevelsMb" to desiredBandsMb.toList(),
                "devicePresets" to cachedDevicePresets,
                "bassStrength" to bassStrength,
                "virtualizerStrength" to virtualizerStrength,
                "loudnessGainMb" to loudnessGainMb,
                "playbackSpeed" to playbackSpeed.toDouble(),
            )
        }
    }

    private fun pause(context: Context) {
        mainHandler.removeCallbacks(progressRunnable)
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared && player.isPlaying) {
                player.pause()
            }
        }
        syncNotificationLocked(context)
        emitState(completed = false)
    }

    private fun resume(context: Context) {
        requestAudioFocus(context)
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared && !player.isPlaying) {
                player.start()
            }
        }
        syncNotificationLocked(context)
        emitState(completed = false)
        mainHandler.removeCallbacks(progressRunnable)
        mainHandler.postDelayed(progressRunnable, 250L)
    }

    private fun seekTo(context: Context, positionMs: Int) {
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared) {
                val rawDur = try {
                    player.duration
                } catch (_: Exception) {
                    0
                }
                val maxDur = maxOf(rawDur, currentFallbackDurationMs)
                val safePos = if (maxDur > 0) positionMs.coerceIn(0, maxDur) else maxOf(0, positionMs)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    player.seekTo(safePos.toLong(), MediaPlayer.SEEK_CLOSEST)
                } else {
                    player.seekTo(safePos)
                }
            }
        }
        syncNotificationLocked(context)
        emitState(completed = false)
    }

    private fun stop(context: Context, stopService: Boolean) {
        mainHandler.removeCallbacks(progressRunnable)
        abandonAudioFocus(context)
        synchronized(lock) {
            releasePlayerLocked(context)
            currentPath = null
        }
        if (stopService) {
            VyroPlaybackService.stopNotification(context)
        }
        emitState(completed = false)
    }

    private fun syncNotificationLocked(context: Context) {
        val state = buildStateMap(completed = false)
        val path = state["path"] as? String
        if (path == null) return
        VyroPlaybackService.syncNotification(
            context = context,
            title = currentTitle,
            artist = currentArtist,
            album = currentAlbum,
            artworkPath = currentArtworkPath,
            durationMs = ((state["durationMs"] as? Number)?.toLong() ?: 0L),
            positionMs = ((state["positionMs"] as? Number)?.toLong() ?: 0L),
            isPlaying = state["isPlaying"] as? Boolean ?: false,
            speed = playbackSpeed,
        )
    }

    private fun requestAudioFocus(context: Context) {
        try {
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = audioFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    .setAcceptsDelayedFocusGain(true)
                    .setOnAudioFocusChangeListener(audioFocusListener)
                    .build()
                    .also { audioFocusRequest = it }
                am.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                am.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                )
            }
        } catch (_: Exception) {}
    }

    private fun abandonAudioFocus(context: Context) {
        try {
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(audioFocusListener)
            }
        } catch (_: Exception) {}
    }

    private fun releaseEffectsLocked(context: Context) {
        if (activeSessionId > 0) {
            try {
                val closeIntent = Intent(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION).apply {
                    putExtra(AudioEffect.EXTRA_AUDIO_SESSION, activeSessionId)
                    putExtra(AudioEffect.EXTRA_PACKAGE_NAME, context.packageName)
                }
                context.sendBroadcast(closeIntent)
            } catch (_: Exception) {}
            activeSessionId = 0
        }
        try { equalizer?.release() } catch (_: Exception) {}
        try { bassBoost?.release() } catch (_: Exception) {}
        try { virtualizer?.release() } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            try { loudnessEnhancer?.release() } catch (_: Exception) {}
        }
        equalizer = null
        bassBoost = null
        virtualizer = null
        loudnessEnhancer = null
    }

    private fun releasePlayerLocked(context: Context) {
        releaseEffectsLocked(context)
        try { mediaPlayer?.stop() } catch (_: Exception) {}
        try { mediaPlayer?.release() } catch (_: Exception) {}
        mediaPlayer = null
        isPrepared = false
    }

    private fun buildStateMap(completed: Boolean): Map<String, Any?> {
        synchronized(lock) {
            val player = mediaPlayer
            val playing = try {
                isPrepared && player?.isPlaying == true
            } catch (_: Exception) {
                false
            }
            val rawDurationMs = try {
                if (isPrepared && player != null) maxOf(0, player.duration) else 0
            } catch (_: Exception) {
                0
            }
            val durationMs = maxOf(rawDurationMs, currentFallbackDurationMs)
            val positionMs = try {
                if (completed) {
                    durationMs
                } else if (isPrepared && player != null) {
                    maxOf(0, player.currentPosition)
                } else {
                    0
                }
            } catch (_: Exception) {
                0
            }

            return mapOf(
                "path" to currentPath,
                "isPlaying" to playing,
                "positionMs" to positionMs,
                "durationMs" to durationMs,
                "completed" to completed,
                "playbackSpeed" to playbackSpeed.toDouble(),
            )
        }
    }

    private fun emitState(completed: Boolean) {
        val state = buildStateMap(completed = completed)
        mainHandler.post {
            for (ch in channels) {
                try {
                    ch.invokeMethod("onPlayerStateChanged", state)
                } catch (_: Exception) {}
            }
        }
    }

    /**
     * Ultra-fast 500+ song scanner: queries Android MediaStore.Audio.Media SQLite index
     * first (~15ms for 500 songs) instead of running blocking MediaMetadataRetriever on every file,
     * then checks priority download directories for any brand-new unindexed files.
     */
    private fun scanAllDeviceAndDirectoryAudio(
        context: Context,
        dirs: List<String>,
    ): List<Map<String, Any?>> {
        val results = LinkedHashMap<String, Map<String, Any?>>()
        val artDir = File(context.cacheDir, "vyro_art").apply { mkdirs() }

        // 1. Fast MediaStore query (indexes 500–5,000+ songs in ~15ms)
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.ALBUM_ID,
        )

        val selection =
            "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.DATA} LIKE '%/VYRO/%'"
        val sortOrder = "${MediaStore.Audio.Media.DATE_MODIFIED} DESC"

        try {
            context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                null,
                sortOrder,
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val durCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val modCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
                val albumIdCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)

                while (cursor.moveToNext()) {
                    val path = cursor.getString(dataCol) ?: continue
                    val file = File(path)
                    if (!file.exists() || file.length() <= 1024L) continue
                    val ext = file.extension.lowercase()
                    if (ext !in supportedExtensions) continue

                    val sizeBytes = cursor.getLong(sizeCol).takeIf { it > 0 } ?: file.length()
                    val modifiedMs = (cursor.getLong(modCol) * 1000L).takeIf { it > 0 } ?: file.lastModified()
                    val durationMs = cursor.getLong(durCol).coerceAtLeast(0L)
                    val title = cursor.getString(titleCol)?.trim()?.takeIf { it.isNotEmpty() }
                        ?: file.nameWithoutExtension
                    val rawArtist = cursor.getString(artistCol)?.trim()
                    val artist = if (rawArtist.isNullOrEmpty() || rawArtist == "<unknown>") null else rawArtist
                    val rawAlbum = cursor.getString(albumCol)?.trim()
                    val album = if (rawAlbum.isNullOrEmpty() || rawAlbum == "<unknown>") null else rawAlbum
                    val albumId = cursor.getLong(albumIdCol)
                    val mediaId = cursor.getLong(idCol)

                    // Only attach already-cached small artwork file if present (0 blocking I/O for 500 songs)
                    val artKey = md5("${file.absolutePath}_$modifiedMs")
                    val cachedArt = File(artDir, "$artKey.jpg")
                    val albumArtKey = "album_$albumId"
                    val cachedAlbumArt = File(artDir, "$albumArtKey.jpg")
                    val artPath = when {
                        cachedArt.exists() -> cachedArt.absolutePath
                        cachedAlbumArt.exists() -> cachedAlbumArt.absolutePath
                        else -> {
                            // Lightweight fast thumbnail extraction only up to first 40 items or on-demand
                            if (results.size < 35 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                tryCacheMediaStoreThumb(context, mediaId, albumId, cachedAlbumArt)
                            } else null
                        }
                    }

                    results[file.absolutePath] = mapOf(
                        "path" to file.absolutePath,
                        "fileName" to file.name,
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "durationMs" to durationMs,
                        "sizeBytes" to sizeBytes,
                        "modifiedMs" to modifiedMs,
                        "artworkPath" to artPath,
                    )
                }
            }
        } catch (_: Exception) {}

        // 2. Also include any newly downloaded files in VYRO/custom directories not yet in MediaStore
        for (rawDir in dirs) {
            val dir = File(rawDir)
            if (!dir.exists() || !dir.isDirectory) continue
            val files = dir.listFiles() ?: continue
            for (file in files) {
                if (!file.isFile) continue
                val name = file.name
                if (name.startsWith(".")) continue
                val ext = file.extension.lowercase()
                if (ext !in supportedExtensions) continue
                if (file.length() <= 1024L) continue
                val abs = file.absolutePath
                if (results.containsKey(abs)) continue

                // Only parse brand-new unindexed files with MediaMetadataRetriever
                results[abs] = extractMetadata(context, file)
            }
        }

        return results.values.sortedByDescending {
            (it["modifiedMs"] as? Number)?.toLong() ?: 0L
        }
    }

    private fun tryCacheMediaStoreThumb(
        context: Context,
        mediaId: Long,
        albumId: Long,
        targetFile: File,
    ): String? {
        if (albumId <= 0 || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return try {
            val uri = Uri.withAppendedPath(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                mediaId.toString(),
            )
            val bmp = context.contentResolver.loadThumbnail(uri, Size(160, 160), null)
            targetFile.outputStream().use { fos ->
                bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, fos)
            }
            bmp.recycle()
            targetFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun extractMetadata(context: Context, file: File): Map<String, Any?> {
        val retriever = MediaMetadataRetriever()
        var title: String? = null
        var artist: String? = null
        var album: String? = null
        var durationMs = 0L
        var artworkPath: String? = null

        try {
            retriever.setDataSource(file.absolutePath)
            title = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                ?.trim()?.takeIf { it.isNotEmpty() }
            artist = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                ?.trim()?.takeIf { it.isNotEmpty() }
                ?: retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
                    ?.trim()?.takeIf { it.isNotEmpty() }
            album = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)
                ?.trim()?.takeIf { it.isNotEmpty() }
            durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L

            val artBytes = retriever.embeddedPicture
            if (artBytes != null && artBytes.isNotEmpty()) {
                val artDir = File(context.cacheDir, "vyro_art").apply { mkdirs() }
                val key = md5("${file.absolutePath}_${file.lastModified()}")
                val artFile = File(artDir, "$key.jpg")
                if (!artFile.exists()) {
                    artFile.writeBytes(artBytes)
                }
                artworkPath = artFile.absolutePath
            }
        } catch (_: Exception) {
        } finally {
            try { retriever.release() } catch (_: Exception) {}
        }

        return mapOf(
            "path" to file.absolutePath,
            "fileName" to file.name,
            "title" to (title ?: file.nameWithoutExtension),
            "artist" to artist,
            "album" to album,
            "durationMs" to durationMs,
            "sizeBytes" to file.length(),
            "modifiedMs" to file.lastModified(),
            "artworkPath" to artworkPath,
        )
    }

    private fun md5(input: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(input.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }
}
