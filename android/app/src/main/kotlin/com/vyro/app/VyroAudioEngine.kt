package com.vyro.app

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * VyroAudioEngine — Native Android MediaPlayer + MediaMetadataRetriever engine
 * shared across engines so internal music playback stays responsive without extra dependencies.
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
                player.start()
                mediaPlayer = player
                currentPath = file.absolutePath
                isPrepared = true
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

    private fun releasePlayerLocked() {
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
