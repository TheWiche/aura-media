package com.vyro.app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import java.io.File
import kotlin.math.sqrt

/**
 * VyroAudioCaptureService — Foreground service (mediaProjection) required on Android 10–15
 * to capture internal device playback audio (YouTube, TikTok, Instagram, browsers, etc.)
 * using AudioPlaybackCaptureConfiguration for Shazam recognition.
 */
class VyroAudioCaptureService : Service() {
    companion object {
        const val ACTION_START = "com.vyro.app.ACTION_START_INTERNAL_CAPTURE"
        const val ACTION_STOP = "com.vyro.app.ACTION_STOP_INTERNAL_CAPTURE"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_SAMPLE_RATE = "sample_rate"

        private const val CHANNEL_ID = "vyro_internal_audio_capture"
        private const val NOTIFICATION_ID = 41095

        private val captureLock = Any()

        @Volatile
        private var isCapturing = false

        @Volatile
        private var captureThread: Thread? = null

        @Volatile
        private var activeRecorder: AudioRecord? = null

        @Volatile
        private var activeProjection: MediaProjection? = null

        @Volatile
        private var activeOutputFile: File? = null

        @Volatile
        private var captureStartTimeMs: Long = 0L

        @Volatile
        private var onAmplitudeCallback: ((Double) -> Unit)? = null

        @Volatile
        private var onStartedCallback: ((Boolean, String?) -> Unit)? = null

        fun setCallbacks(
            onAmplitude: ((Double) -> Unit)?,
            onStarted: ((Boolean, String?) -> Unit)? = null,
        ) {
            onAmplitudeCallback = onAmplitude
            if (onStarted != null) {
                onStartedCallback = onStarted
            }
        }

        fun stopAndCollect(context: Context): Map<String, Any>? {
            val thread: Thread?
            val file: File?
            val startMs: Long

            synchronized(captureLock) {
                if (!isCapturing && activeOutputFile == null) {
                    return null
                }
                isCapturing = false
                thread = captureThread
                file = activeOutputFile
                startMs = captureStartTimeMs
                try {
                    activeRecorder?.stop()
                } catch (_: Exception) {}
            }

            try {
                thread?.join(1500L)
            } catch (_: Exception) {}

            val durationMs = maxOf(0L, System.currentTimeMillis() - startMs)
            releaseResourcesLocked()
            stopServiceSafe(context)

            if (file == null || !file.exists()) {
                return null
            }

            return mapOf(
                "path" to file.absolutePath,
                "sampleRate" to 44100,
                "channels" to 1,
                "durationMs" to durationMs,
                "byteCount" to file.length(),
            )
        }

        fun cancel(context: Context, deleteFile: Boolean) {
            val thread: Thread?
            val file: File?

            synchronized(captureLock) {
                isCapturing = false
                thread = captureThread
                file = activeOutputFile
                try {
                    activeRecorder?.stop()
                } catch (_: Exception) {}
            }

            try {
                thread?.join(1000L)
            } catch (_: Exception) {}

            releaseResourcesLocked()
            stopServiceSafe(context)

            if (deleteFile) {
                try {
                    if (file != null && file.exists()) {
                        file.delete()
                    }
                } catch (_: Exception) {}
            }
        }

        private fun releaseResourcesLocked() {
            synchronized(captureLock) {
                try {
                    activeRecorder?.release()
                } catch (_: Exception) {}
                try {
                    activeProjection?.stop()
                } catch (_: Exception) {}
                activeRecorder = null
                activeProjection = null
                captureThread = null
                activeOutputFile = null
                isCapturing = false
            }
        }

        private fun stopServiceSafe(context: Context) {
            try {
                context.stopService(Intent(context, VyroAudioCaptureService::class.java))
            } catch (_: Exception) {}
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            cancel(this, deleteFile = true)
            stopSelf()
            return START_NOT_STICKY
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            notifyStartResult(false, "Requiere Android 10 o superior")
            stopSelf()
            return START_NOT_STICKY
        }

        ensureNotificationChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
            ?: Activity.RESULT_CANCELED
        @Suppress("DEPRECATION")
        val resultData = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA)
        }
        val sampleRate = intent?.getIntExtra(EXTRA_SAMPLE_RATE, 44100) ?: 44100

        if (resultCode != Activity.RESULT_OK || resultData == null) {
            notifyStartResult(false, "Permiso de audio interno cancelado")
            stopSelf()
            return START_NOT_STICKY
        }

        startPlaybackCapture(resultCode, resultData, sampleRate)
        return START_NOT_STICKY
    }

    private fun startPlaybackCapture(resultCode: Int, resultData: Intent, sampleRate: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            notifyStartResult(false, "Requiere Android 10 o superior")
            stopSelf()
            return
        }

        synchronized(captureLock) {
            if (isCapturing) {
                notifyStartResult(false, "Captura ya en progreso")
                return
            }

            val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val projection = try {
                mgr.getMediaProjection(resultCode, resultData)
            } catch (e: Exception) {
                notifyStartResult(false, e.message ?: "No se pudo iniciar MediaProjection")
                stopSelf()
                return
            }

            if (projection == null) {
                notifyStartResult(false, "MediaProjection nulo")
                stopSelf()
                return
            }

            projection.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    synchronized(captureLock) {
                        isCapturing = false
                    }
                }
            }, null)

            val config = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()

            val channelMask = AudioFormat.CHANNEL_IN_MONO
            val encoding = AudioFormat.ENCODING_PCM_16BIT
            val minBuffer = AudioRecord.getMinBufferSize(sampleRate, channelMask, encoding)
            val bufferSize = maxOf(minBuffer * 2, 4096)

            val recorder = try {
                AudioRecord.Builder()
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(encoding)
                            .setSampleRate(sampleRate)
                            .setChannelMask(channelMask)
                            .build()
                    )
                    .setBufferSizeInBytes(bufferSize)
                    .setAudioPlaybackCaptureConfig(config)
                    .build()
            } catch (e: SecurityException) {
                projection.stop()
                notifyStartResult(false, e.message ?: "Sin permiso de audio")
                stopSelf()
                return
            } catch (e: Exception) {
                projection.stop()
                notifyStartResult(false, e.message ?: "Error al crear AudioPlaybackCapture")
                stopSelf()
                return
            }

            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                try {
                    recorder.release()
                } catch (_: Exception) {}
                projection.stop()
                notifyStartResult(false, "No se pudo inicializar la captura de audio interno")
                stopSelf()
                return
            }

            val outFile = File(cacheDir, "vyro_internal_rec_${System.currentTimeMillis()}.pcm")
            if (outFile.exists()) {
                outFile.delete()
            }

            activeProjection = projection
            activeRecorder = recorder
            activeOutputFile = outFile
            captureStartTimeMs = System.currentTimeMillis()
            isCapturing = true

            val worker = Thread({
                val readBuffer = ByteArray(minOf(bufferSize, 4096))
                var lastEmit = 0L
                try {
                    recorder.startRecording()
                    outFile.outputStream().buffered().use { fos ->
                        while (isCapturing) {
                            val read = recorder.read(readBuffer, 0, readBuffer.size)
                            if (read > 0) {
                                fos.write(readBuffer, 0, read)
                                val now = System.currentTimeMillis()
                                if (now - lastEmit >= 65L) {
                                    lastEmit = now
                                    onAmplitudeCallback?.invoke(computeAmplitude(readBuffer, read))
                                }
                            } else if (read < 0) {
                                break
                            }
                        }
                        fos.flush()
                    }
                } catch (_: Exception) {
                } finally {
                    try {
                        if (recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                            recorder.stop()
                        }
                    } catch (_: Exception) {}
                }
            }, "VyroInternalAudioCapture")

            captureThread = worker
            worker.start()
        }

        notifyStartResult(true, null)
    }

    private fun notifyStartResult(ok: Boolean, error: String?) {
        val cb = onStartedCallback
        onStartedCallback = null
        cb?.invoke(ok, error)
    }

    private fun computeAmplitude(pcm: ByteArray, length: Int): Double {
        if (length < 2) return 0.0
        var sumSq = 0.0
        var count = 0
        var i = 0
        while (i + 1 < length) {
            val lo = pcm[i].toInt() and 0xFF
            val hi = pcm[i + 1].toInt()
            val sample = (hi shl 8) or lo
            val norm = sample / 32768.0
            sumSq += norm * norm
            count++
            i += 2
        }
        if (count == 0) return 0.0
        val rms = sqrt(sumSq / count)
        return (rms * 4.0).coerceIn(0.0, 1.0)
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(NotificationManager::class.java)
            if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "Reconocimiento de audio interno",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Captura temporal del audio que suena en tu dispositivo"
                }
                mgr.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("VYRO está escuchando")
            .setContentText("Capturando el audio interno del dispositivo")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .build()
    }
}
