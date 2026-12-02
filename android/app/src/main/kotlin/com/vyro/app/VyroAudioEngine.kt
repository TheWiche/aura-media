package com.vyro.app

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * VyroAudioEngine — Native Android MediaPlayer + MediaMetadataRetriever + hardware AudioFX
 * (Equalizer, BassBoost, Virtualizer, LoudnessEnhancer, PlaybackSpeed).
 */
object VyroAudioEngine {
    const val CHANNEL = "com.vyro.app/audio_player"

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    private var activeChannel: MethodChannel? = null
    private var mediaPlayer: MediaPlayer? = null
    private var currentPath: String? = null
    private var isPrepared = false

    // Hardware AudioFX tied to the active MediaPlayer audioSessionId
    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null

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
                shouldContinue = mediaPlayer?.isPlaying == true
            }
            emitState(completed = false)
            if (shouldContinue) {
                mainHandler.postDelayed(this, 300L)
            }
        }
    }

    fun attachChannel(channel: MethodChannel) {
        activeChannel = channel
    }

    fun detachChannel(channel: MethodChannel) {
        if (activeChannel === channel) {
            activeChannel = null
        }
    }

    fun handleCall(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "playFile" -> {
                val path = call.argument<String>("path")?.trim()
                if (path.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing path", null)
                    return
                }
                playFile(path, result)
            }
            "pause" -> {
                pause()
                result.success(buildStateMap(completed = false))
            }
            "resume" -> {
                resume()
                result.success(buildStateMap(completed = false))
            }
            "seekTo" -> {
                val posMs = call.argument<Number>("positionMs")?.toInt() ?: 0
                seekTo(posMs)
                result.success(buildStateMap(completed = false))
            }
            "stop" -> {
                stop()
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
                    val scanned = scanDirectories(context.applicationContext, dirs)
                    mainHandler.post { result.success(scanned) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun playFile(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists()) {
            result.error("NOT_FOUND", "Archivo no encontrado: $path", null)
            return
        }

        mainHandler.removeCallbacks(progressRunnable)
        synchronized(lock) {
            releasePlayerLocked()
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
                }
                player.setOnErrorListener { _, _, _ ->
                    mainHandler.removeCallbacks(progressRunnable)
                    releasePlayerLocked()
                    emitState(completed = false)
                    true
                }

                mediaPlayer = player
                currentPath = file.absolutePath
                isPrepared = true

                attachEffectsToSessionLocked(player.audioSessionId)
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

        emitState(completed = false)
        mainHandler.postDelayed(progressRunnable, 300L)
        result.success(buildStateMap(completed = false))
    }

    private fun attachEffectsToSessionLocked(sessionId: Int) {
        releaseEffectsLocked()
        if (sessionId <= 0) return

        try {
            val eq = Equalizer(0, sessionId)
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
        } catch (_: Exception) {
            equalizer = null
        }

        try {
            bassBoost = BassBoost(0, sessionId)
        } catch (_: Exception) {
            bassBoost = null
        }

        try {
            virtualizer = Virtualizer(0, sessionId)
        } catch (_: Exception) {
            virtualizer = null
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            try {
                loudnessEnhancer = LoudnessEnhancer(sessionId)
            } catch (_: Exception) {
                loudnessEnhancer = null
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
                "supported" to true,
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

    private fun pause() {
        mainHandler.removeCallbacks(progressRunnable)
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared && player.isPlaying) {
                player.pause()
            }
        }
        emitState(completed = false)
    }

    private fun resume() {
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared && !player.isPlaying) {
                player.start()
            }
        }
        emitState(completed = false)
        mainHandler.removeCallbacks(progressRunnable)
        mainHandler.postDelayed(progressRunnable, 300L)
    }

    private fun seekTo(positionMs: Int) {
        synchronized(lock) {
            val player = mediaPlayer ?: return
            if (isPrepared) {
                val safePos = positionMs.coerceIn(0, maxOf(0, player.duration))
                player.seekTo(safePos)
            }
        }
        emitState(completed = false)
    }

    private fun stop() {
        mainHandler.removeCallbacks(progressRunnable)
        synchronized(lock) {
            releasePlayerLocked()
            currentPath = null
        }
        emitState(completed = false)
    }

    private fun releaseEffectsLocked() {
        try {
            equalizer?.release()
        } catch (_: Exception) {}
        try {
            bassBoost?.release()
        } catch (_: Exception) {}
        try {
            virtualizer?.release()
        } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
            try {
                loudnessEnhancer?.release()
            } catch (_: Exception) {}
        }
        equalizer = null
        bassBoost = null
        virtualizer = null
        loudnessEnhancer = null
    }

    private fun releasePlayerLocked() {
        releaseEffectsLocked()
        try {
            mediaPlayer?.stop()
        } catch (_: Exception) {}
        try {
            mediaPlayer?.release()
        } catch (_: Exception) {}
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
            val durationMs = try {
                if (isPrepared && player != null) maxOf(0, player.duration) else 0
            } catch (_: Exception) {
                0
            }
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
            activeChannel?.invokeMethod("onPlayerStateChanged", state)
        }
    }

    private fun scanDirectories(context: Context, dirs: List<String>): List<Map<String, Any?>> {
        val seenPaths = HashSet<String>()
        val collected = ArrayList<File>()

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
                if (seenPaths.add(abs)) {
                    collected.add(file)
                }
            }
        }

        collected.sortByDescending { it.lastModified() }
        return collected.map { extractMetadata(context, it) }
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
            try {
                retriever.release()
            } catch (_: Exception) {}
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
