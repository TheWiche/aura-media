package com.vyro.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.io.File
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * VyroFloatingBubbleService — Official Pop-Up Shazam style overlay bubble.
 *
 * Draws a lightweight draggable VYRO bubble over other apps (TikTok, Instagram,
 * YouTube, etc.) and captures speaker audio via Microphone (`UNPROCESSED` / `MIC`)
 * inside a `microphone` Foreground Service without stealing AudioFocus and
 * without ever invoking MediaProjection / screen recording prompts.
 */
class VyroFloatingBubbleService : Service() {
    companion object {
        const val ACTION_START = "com.vyro.app.floating.START"
        const val ACTION_STOP = "com.vyro.app.floating.STOP"
        const val ACTION_SHOW_RESULT = "com.vyro.app.floating.SHOW_RESULT"

        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_YOUTUBE_URL = "youtubeUrl"
        const val EXTRA_ERROR = "error"

        private const val CHANNEL_ID = "vyro_floating_bubble"
        private const val NOTIF_ID = 41102
        private const val SAMPLE_RATE = 44100
        private const val MAX_LISTEN_MS = 4500L
        private const val MIN_EARLY_STOP_MS = 2000L

        @Volatile
        var isServiceRunning: Boolean = false
            private set

        private val captureCallbacks =
            CopyOnWriteArraySet<(Map<String, Any>) -> Unit>()

        fun addCaptureCallback(cb: (Map<String, Any>) -> Unit) {
            captureCallbacks.add(cb)
        }

        fun removeCaptureCallback(cb: (Map<String, Any>) -> Unit) {
            captureCallbacks.remove(cb)
        }

        fun start(context: Context) {
            val intent = Intent(context, VyroFloatingBubbleService::class.java).apply {
                action = ACTION_START
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            if (!isServiceRunning) return
            context.stopService(Intent(context, VyroFloatingBubbleService::class.java))
        }

        fun showResult(
            context: Context,
            title: String,
            artist: String,
            youtubeUrl: String?,
            error: String? = null,
        ) {
            if (!isServiceRunning) return
            val intent = Intent(context, VyroFloatingBubbleService::class.java).apply {
                action = ACTION_SHOW_RESULT
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_ARTIST, artist)
                putExtra(EXTRA_YOUTUBE_URL, youtubeUrl ?: "")
                putExtra(EXTRA_ERROR, error ?: "")
            }
            context.startService(intent)
        }
    }

    private enum class BubblePhase { IDLE, LISTENING, ANALYZING }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var windowManager: WindowManager? = null
    private var rootLayout: FrameLayout? = null
    private var bubbleDrawableView: BubbleGlyphView? = null
    private var resultCard: LinearLayout? = null
    private var resultParams: WindowManager.LayoutParams? = null
    private var bubbleParams: WindowManager.LayoutParams? = null

    @Volatile
    private var phase: BubblePhase = BubblePhase.IDLE

    @Volatile
    private var isRecording = false
    private var audioRecord: AudioRecord? = null
    private var recordThread: Thread? = null
    private var recordStartMs: Long = 0L
    private var activeTempFile: File? = null

    private val autoStopRunnable = Runnable {
        if (phase == BubblePhase.LISTENING) {
            stopAndDispatchRecording()
        }
    }

    private val hideResultRunnable = Runnable {
        dismissResultCard()
    }

    private val spinnerTickRunnable = object : Runnable {
        override fun run() {
            if (phase == BubblePhase.ANALYZING) {
                bubbleDrawableView?.advanceSpinner()
                mainHandler.postDelayed(this, 32L)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isServiceRunning = true
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                cleanupAndStop()
                return START_NOT_STICKY
            }

            ACTION_SHOW_RESULT -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: ""
                val artist = intent.getStringExtra(EXTRA_ARTIST) ?: ""
                val youtubeUrl = intent.getStringExtra(EXTRA_YOUTUBE_URL)
                val error = intent.getStringExtra(EXTRA_ERROR)
                mainHandler.post {
                    setPhase(BubblePhase.IDLE)
                    if (!error.isNullOrBlank()) {
                        showFloatingCard(
                            headline = "Sin coincidencia",
                            subline = error,
                            youtubeUrl = null,
                        )
                    } else if (title.isNotBlank()) {
                        showFloatingCard(
                            headline = title,
                            subline = artist.ifBlank { "Canción identificada" },
                            youtubeUrl = youtubeUrl?.takeIf { it.isNotBlank() },
                        )
                    }
                }
                return START_STICKY
            }

            else -> {
                if (!Settings.canDrawOverlays(this) ||
                    checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    cleanupAndStop()
                    return START_NOT_STICKY
                }
                ensureForeground()
                mainHandler.post { ensureBubbleAttached() }
                return START_STICKY
            }
        }
    }

    private fun ensureForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(
                CHANNEL_ID,
                "Burbuja VYRO",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Acceso rápido flotante para identificar música sobre otras apps"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }

        val openAppIntent = PendingIntent.getActivity(
            this,
            101,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = PendingIntent.getService(
            this,
            102,
            Intent(this, VyroFloatingBubbleService::class.java).apply {
                action = ACTION_STOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val notif = builder
            .setContentTitle("Burbuja VYRO activa")
            .setContentText("Toca la burbuja mientras suena música en cualquier app")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(openAppIntent)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "Cerrar burbuja",
                    stopIntent,
                ).build(),
            )
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    private fun dp(value: Float): Int =
        (value * resources.displayMetrics.density).toInt()

    private fun ensureBubbleAttached() {
        if (rootLayout != null) return
        val wm = windowManager ?: return

        val screenW = resources.displayMetrics.widthPixels
        val screenH = resources.displayMetrics.heightPixels

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val container = FrameLayout(this)
        val bubbleSize = dp(58f)
        val closeSize = dp(20f)
        val totalSize = bubbleSize + dp(10f)

        val glyph = BubbleGlyphView(this).apply {
            layoutParams = FrameLayout.LayoutParams(bubbleSize, bubbleSize, Gravity.BOTTOM or Gravity.START)
        }
        container.addView(glyph)

        val closeBadge = TextView(this).apply {
            text = "×"
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setTextColor(Color.parseColor("#F1F5F7"))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#151C24"))
                setStroke(dp(1f), Color.parseColor("#222C36"))
            }
            layoutParams = FrameLayout.LayoutParams(closeSize, closeSize, Gravity.TOP or Gravity.END)
            setOnClickListener {
                cleanupAndStop()
            }
        }
        container.addView(closeBadge)

        val params = WindowManager.LayoutParams(
            totalSize,
            totalSize,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = screenW - totalSize - dp(12f)
            y = (screenH * 0.42f).toInt()
        }

        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        var initialX = 0
        var initialY = 0
        var touchDownRawX = 0f
        var touchDownRawY = 0f
        var downTime = 0L
        var moved = false

        glyph.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = params.x
                    initialY = params.y
                    touchDownRawX = event.rawX
                    touchDownRawY = event.rawY
                    downTime = System.currentTimeMillis()
                    moved = false
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - touchDownRawX).toInt()
                    val dy = (event.rawY - touchDownRawY).toInt()
                    if (!moved && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        moved = true
                    }
                    if (moved) {
                        params.x = (initialX + dx).coerceIn(0, max(0, screenW - totalSize))
                        params.y = (initialY + dy).coerceIn(dp(24f), max(dp(24f), screenH - totalSize - dp(24f)))
                        try {
                            wm.updateViewLayout(container, params)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }

                MotionEvent.ACTION_UP -> {
                    if (!moved && System.currentTimeMillis() - downTime < 350L) {
                        onBubbleTapped()
                    } else if (moved) {
                        // Snap horizontally to nearest screen edge like Pop-Up Shazam
                        val mid = params.x + (totalSize / 2)
                        params.x = if (mid < screenW / 2) dp(10f) else (screenW - totalSize - dp(10f))
                        try {
                            wm.updateViewLayout(container, params)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }

                else -> false
            }
        }

        try {
            wm.addView(container, params)
            rootLayout = container
            bubbleDrawableView = glyph
            bubbleParams = params
        } catch (_: Exception) {
            cleanupAndStop()
        }
    }

    private fun onBubbleTapped() {
        dismissResultCard()
        when (phase) {
            BubblePhase.IDLE -> startOverlayRecording()
            BubblePhase.LISTENING -> {
                val elapsed = System.currentTimeMillis() - recordStartMs
                if (elapsed >= MIN_EARLY_STOP_MS) {
                    stopAndDispatchRecording()
                }
            }
            BubblePhase.ANALYZING -> Unit
        }
    }

    private fun setPhase(next: BubblePhase) {
        phase = next
        bubbleDrawableView?.updatePhase(next, 0f)
        mainHandler.removeCallbacks(spinnerTickRunnable)
        if (next == BubblePhase.ANALYZING) {
            mainHandler.post(spinnerTickRunnable)
        }
    }

    private fun createUnprocessedOrMicRecorder(sampleRate: Int, bufferSize: Int): AudioRecord? {
        val sources = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            listOf(MediaRecorder.AudioSource.UNPROCESSED, MediaRecorder.AudioSource.MIC)
        } else {
            listOf(MediaRecorder.AudioSource.MIC)
        }
        for (src in sources) {
            try {
                val rec = AudioRecord(
                    src,
                    sampleRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufferSize,
                )
                if (rec.state == AudioRecord.STATE_INITIALIZED) {
                    return rec
                }
                rec.release()
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun startOverlayRecording() {
        if (isRecording) return
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            showFloatingCard("Permiso requerido", "Activa el micrófono en VYRO", null)
            return
        }

        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) {
            showFloatingCard("Audio no disponible", "No se pudo abrir el micrófono", null)
            return
        }

        val bufferSize = maxOf(minBuf * 2, 4096)
        val rec = createUnprocessedOrMicRecorder(SAMPLE_RATE, bufferSize)
        if (rec == null) {
            showFloatingCard("Error de captura", "Cierra otras apps que usen el mic", null)
            return
        }

        val outFile = File(cacheDir, "vyro_bubble_${System.currentTimeMillis()}.pcm")
        if (outFile.exists()) outFile.delete()

        audioRecord = rec
        activeTempFile = outFile
        recordStartMs = System.currentTimeMillis()
        isRecording = true
        setPhase(BubblePhase.LISTENING)

        mainHandler.removeCallbacks(autoStopRunnable)
        mainHandler.postDelayed(autoStopRunnable, MAX_LISTEN_MS)

        val worker = Thread({
            val buf = ByteArray(minOf(bufferSize, 4096))
            var lastUiMs = 0L
            try {
                rec.startRecording()
                outFile.outputStream().buffered().use { fos ->
                    while (isRecording) {
                        val read = rec.read(buf, 0, buf.size)
                        if (read > 0) {
                            fos.write(buf, 0, read)
                            val now = System.currentTimeMillis()
                            if (now - lastUiMs >= 65L) {
                                lastUiMs = now
                                val level = computeAmplitude(buf, read)
                                mainHandler.post {
                                    if (phase == BubblePhase.LISTENING) {
                                        bubbleDrawableView?.updatePhase(BubblePhase.LISTENING, level)
                                    }
                                }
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
                    if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                        rec.stop()
                    }
                } catch (_: Exception) {
                }
                try {
                    rec.release()
                } catch (_: Exception) {
                }
            }
        }, "VyroBubbleRecorder")

        recordThread = worker
        worker.start()
    }

    private fun stopAndDispatchRecording() {
        mainHandler.removeCallbacks(autoStopRunnable)
        if (!isRecording) return
        setPhase(BubblePhase.ANALYZING)

        Thread({
            isRecording = false
            try {
                audioRecord?.stop()
            } catch (_: Exception) {
            }
            try {
                recordThread?.join(1200L)
            } catch (_: Exception) {
            }

            val file = activeTempFile
            val durationMs = maxOf(0L, System.currentTimeMillis() - recordStartMs)
            audioRecord = null
            recordThread = null
            activeTempFile = null

            if (file == null || !file.exists() || file.length() < 8000L) {
                try {
                    file?.delete()
                } catch (_: Exception) {
                }
                mainHandler.post {
                    setPhase(BubblePhase.IDLE)
                    showFloatingCard("Muy corto", "Sube un poco el volumen e intenta de nuevo", null)
                }
                return@Thread
            }

            val payload = mapOf<String, Any>(
                "path" to file.absolutePath,
                "sampleRate" to SAMPLE_RATE,
                "channels" to 1,
                "durationMs" to durationMs,
                "byteCount" to file.length(),
            )

            mainHandler.post {
                if (captureCallbacks.isEmpty()) {
                    try {
                        file.delete()
                    } catch (_: Exception) {
                    }
                    setPhase(BubblePhase.IDLE)
                    showFloatingCard(
                        "Abre VYRO una vez",
                        "Toca aquí para reconectar el motor de identificación",
                        null,
                        openAppDirect = true,
                    )
                } else {
                    for (cb in captureCallbacks) {
                        cb(payload)
                    }
                }
            }
        }, "VyroBubbleDispatch").start()
    }

    private fun computeAmplitude(pcmBytes: ByteArray, length: Int): Float {
        if (length < 2) return 0f
        var sumSq = 0.0
        var count = 0
        var i = 0
        while (i + 1 < length) {
            val lo = pcmBytes[i].toInt() and 0xFF
            val hi = pcmBytes[i + 1].toInt()
            val sample = ((hi shl 8) or lo) / 32768.0
            sumSq += sample * sample
            count++
            i += 2
        }
        if (count == 0) return 0f
        return ((sqrt(sumSq / count) * 3.5).toFloat()).coerceIn(0f, 1f)
    }

    private fun showFloatingCard(
        headline: String,
        subline: String,
        youtubeUrl: String?,
        openAppDirect: Boolean = false,
    ) {
        dismissResultCard()
        val wm = windowManager ?: return
        val bp = bubbleParams ?: return
        val screenW = resources.displayMetrics.widthPixels

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14f), dp(11f), dp(14f), dp(11f))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#EE0C1117"))
                cornerRadius = dp(16f).toFloat()
                setStroke(dp(1.2f), Color.parseColor(if (youtubeUrl != null) "#42DDB5" else "#222C36"))
            }
            elevation = dp(10f).toFloat()
        }

        val titleTv = TextView(this).apply {
            text = headline
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.parseColor("#F1F5F7"))
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        val artistTv = TextView(this).apply {
            text = subline
            textSize = 12f
            setTextColor(Color.parseColor("#8D9BAA"))
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        card.addView(titleTv)
        card.addView(artistTv)

        if (!youtubeUrl.isNullOrBlank() || openAppDirect) {
            val actionTv = TextView(this).apply {
                text = if (!youtubeUrl.isNullOrBlank()) "Descargar en VYRO" else "Abrir VYRO"
                textSize = 12f
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(Color.parseColor("#0C1117"))
                gravity = Gravity.CENTER
                setPadding(dp(12f), dp(6f), dp(12f), dp(6f))
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#42DDB5"))
                    cornerRadius = dp(999f).toFloat()
                }
                val lp = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { topMargin = dp(8f) }
                layoutParams = lp
            }
            card.addView(actionTv)
        }

        card.setOnClickListener {
            dismissResultCard()
            if (!youtubeUrl.isNullOrBlank() || openAppDirect) {
                val launch = Intent(this, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                    if (!youtubeUrl.isNullOrBlank()) {
                        putExtra(NativeBridge.EXTRA_OPEN_URL, youtubeUrl)
                    }
                }
                startActivity(launch)
            }
        }

        val cardW = minOf(dp(236f), screenW - dp(96f))
        val onLeft = bp.x < screenW / 2
        val targetX = if (onLeft) {
            bp.x + dp(72f)
        } else {
            max(dp(12f), bp.x - cardW - dp(8f))
        }

        val lp = WindowManager.LayoutParams(
            cardW,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = targetX
            y = bp.y
        }

        try {
            wm.addView(card, lp)
            resultCard = card
            resultParams = lp
            mainHandler.removeCallbacks(hideResultRunnable)
            mainHandler.postDelayed(hideResultRunnable, 7500L)
        } catch (_: Exception) {
        }
    }

    private fun dismissResultCard() {
        mainHandler.removeCallbacks(hideResultRunnable)
        val card = resultCard ?: return
        resultCard = null
        resultParams = null
        try {
            windowManager?.removeView(card)
        } catch (_: Exception) {
        }
    }

    private fun cleanupAndStop() {
        isRecording = false
        mainHandler.removeCallbacksAndMessages(null)
        try {
            audioRecord?.stop()
        } catch (_: Exception) {
        }
        try {
            audioRecord?.release()
        } catch (_: Exception) {
        }
        try {
            activeTempFile?.delete()
        } catch (_: Exception) {
        }
        audioRecord = null
        recordThread = null
        activeTempFile = null

        dismissResultCard()
        rootLayout?.let { view ->
            try {
                windowManager?.removeView(view)
            } catch (_: Exception) {
            }
        }
        rootLayout = null
        bubbleDrawableView = null
        isServiceRunning = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        isServiceRunning = false
        mainHandler.removeCallbacksAndMessages(null)
        dismissResultCard()
        rootLayout?.let { view ->
            try {
                windowManager?.removeView(view)
            } catch (_: Exception) {
            }
        }
        rootLayout = null
        super.onDestroy()
    }

    private class BubbleGlyphView(context: Context) : View(context) {
        private var currentPhase = BubblePhase.IDLE
        private var amplitude = 0f
        private var spinnerAngle = 0f

        private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#0C1117")
            style = Paint.Style.FILL
        }
        private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#42DDB5")
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        private val pulseHaloPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#4442DDB5")
            style = Paint.Style.FILL
        }
        private val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#42DDB5")
            style = Paint.Style.FILL
        }
        private val arcBounds = RectF()

        fun updatePhase(phase: BubblePhase, amp: Float) {
            currentPhase = phase
            amplitude = amp
            invalidate()
        }

        fun advanceSpinner() {
            spinnerAngle = (spinnerAngle + 14f) % 360f
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val cx = width / 2f
            val cy = height / 2f
            val baseRadius = minOf(cx, cy) - (resources.displayMetrics.density * 4f)
            val density = resources.displayMetrics.density

            if (currentPhase == BubblePhase.LISTENING) {
                val haloR = baseRadius + (density * (2f + amplitude * 4.5f))
                canvas.drawCircle(cx, cy, haloR, pulseHaloPaint)
            }

            canvas.drawCircle(cx, cy, baseRadius, bgPaint)

            ringPaint.strokeWidth = density * 2.2f
            if (currentPhase == BubblePhase.ANALYZING) {
                arcBounds.set(cx - baseRadius, cy - baseRadius, cx + baseRadius, cy + baseRadius)
                ringPaint.color = Color.parseColor("#222C36")
                canvas.drawCircle(cx, cy, baseRadius, ringPaint)
                ringPaint.color = Color.parseColor("#42DDB5")
                canvas.drawArc(arcBounds, spinnerAngle, 120f, false, ringPaint)
            } else {
                ringPaint.color = Color.parseColor(
                    if (currentPhase == BubblePhase.LISTENING) "#42DDB5" else "#B842DDB5",
                )
                canvas.drawCircle(cx, cy, baseRadius, ringPaint)
            }

            // Minimal 4-bar waveform glyph matching VYRO identity
            val factors = floatArrayOf(0.45f, 0.92f, 0.65f, 0.42f)
            val barW = density * 3.2f
            val gap = density * 3.0f
            val totalW = (barW * factors.size) + (gap * (factors.size - 1))
            var x = cx - (totalW / 2f)
            val maxBarH = baseRadius * 0.95f
            val boost = if (currentPhase == BubblePhase.LISTENING) 0.55f + (amplitude * 0.85f) else 0.72f

            for (f in factors) {
                val h = max(density * 5f, maxBarH * f * boost.coerceAtMost(1.15f))
                val top = cy - (h / 2f)
                canvas.drawRoundRect(
                    x,
                    top,
                    x + barW,
                    top + h,
                    barW / 2f,
                    barW / 2f,
                    barPaint,
                )
                x += barW + gap
            }
        }
    }
}
