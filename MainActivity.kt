package com.purpleplayer.purple_player

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.MediaMetadata
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.widget.RemoteViews
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Path
import android.graphics.Shader
import android.media.AudioDeviceInfo
import android.media.AudioManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.cos
import kotlin.math.sin

class MainActivity : AudioServiceActivity() {
    private val mediaChannelName = "com.purpleplayer/media_scanner"
    private val fxChannelName = "com.purpleplayer/audio_fx"
    private val reqAudio = 4102
    private var pendingResult: MethodChannel.Result? = null

    private var currentSessionId: Int = -1
    private var eq: Equalizer? = null
    private var bass: BassBoost? = null
    private var virt: Virtualizer? = null
    private var reverb: PresetReverb? = null
    private var loud: LoudnessEnhancer? = null

    // Native MediaPlayer for REAL Left/Right 8D/12D/16D/24D/32D circular stereo panning
    private var nativePlayer: MediaPlayer? = null
    private var spatialMode: String = "Off"
    private var fxEnabled: Boolean = true
    private var savedBassStrength: Short = 0
    private var savedVirtStrength: Short = 0
    private var savedReverbPreset: Short = 0
    private var savedLoudGainMb: Int = 0
    private val savedBandLevels = HashMap<Short, Short>()
    private var panPhase: Double = 0.0
    private val panHandler = Handler(Looper.getMainLooper())
    private var fxChannel: MethodChannel? = null
    private var currentSpeed: Float = 1.0f
    private var currentPitch: Float = 1.0f

    // Native MediaSession + Notification bar controls
    private val notifChannelId = "sadbhav_media_player_v6"
    private val notifId = 8102
    private val actPrev = "com.purpleplayer.ACTION_PREV"
    private val actToggle = "com.purpleplayer.ACTION_TOGGLE"
    private val actNext = "com.purpleplayer.ACTION_NEXT"
    private val actOutput = "com.purpleplayer.ACTION_OUTPUT"
    private val actClose = "com.purpleplayer.ACTION_CLOSE"
    private val actRew10 = "com.purpleplayer.ACTION_REW10"
    private val actFwd10 = "com.purpleplayer.ACTION_FWD10"

    private var mediaSession: MediaSession? = null
    private var currentTitle: String = "Sadbhav music"
    private var currentArtist: String = "Offline Library"
    private var currentAlbum: String = "Offline Library"
    private var currentArt: Bitmap? = null
    private var currentArtPath: String? = null
    private var lastIsPlaying: Boolean = false
    private var lastDurationMs: Long = 0L
    private var lastPositionMs: Long = 0L
    private var receiverRegistered: Boolean = false
    private val progressHandler = Handler(Looper.getMainLooper())
    private var lastUpdateRealtimeMs: Long = 0L
    private var wavePhase: Double = 0.0

    private val progressRunnable = object : Runnable {
        override fun run() {
            if (lastIsPlaying) {
                val p = nativePlayer
                val pos = if (p != null) {
                    try { p.currentPosition.toLong().coerceAtLeast(0L) } catch (_: Exception) { lastPositionMs }
                } else {
                    val elapsed = (System.currentTimeMillis() - lastUpdateRealtimeMs).coerceAtLeast(0L)
                    (lastPositionMs + (elapsed * currentSpeed).toLong()).coerceAtMost(
                        if (lastDurationMs > 0L) lastDurationMs else Long.MAX_VALUE
                    )
                }
                wavePhase += 0.95
                updateMediaSessionAndNotification(true, lastDurationMs, pos)
                progressHandler.postDelayed(this, 1000L)
            }
        }
    }

    private val notifReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                actPrev -> runOnUiThread {
                    fxChannel?.invokeMethod("onNotificationAction", "prev")
                }
                actNext -> runOnUiThread {
                    fxChannel?.invokeMethod("onNotificationAction", "next")
                }
                actToggle -> {
                    val p = nativePlayer
                    if (p != null) {
                        if (p.isPlaying) {
                            try { p.pause() } catch (_: Exception) {}
                            stopPanLoop()
                            updateMediaSessionAndNotification(false)
                            runOnUiThread {
                                fxChannel?.invokeMethod("onNotificationAction", "pause")
                            }
                        } else {
                            try { p.start() } catch (_: Exception) {}
                            startOrStopPanLoop()
                            updateMediaSessionAndNotification(true)
                            runOnUiThread {
                                fxChannel?.invokeMethod("onNotificationAction", "play")
                            }
                        }
                    } else {
                        runOnUiThread {
                            fxChannel?.invokeMethod("onNotificationAction", "toggle")
                        }
                    }
                }
                actOutput -> openAudioOutputSwitcher()
                actRew10 -> {
                    val p = nativePlayer
                    if (p != null) {
                        val target = (try { p.currentPosition - 10000 } catch (_: Exception) { 0 }).coerceAtLeast(0)
                        try { p.seekTo(target) } catch (_: Exception) {}
                        updateMediaSessionAndNotification(p.isPlaying, lastDurationMs, target.toLong())
                    } else {
                        runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "rew10") }
                    }
                }
                actFwd10 -> {
                    val p = nativePlayer
                    if (p != null) {
                        val dur = try { p.duration } catch (_: Exception) { Int.MAX_VALUE }
                        val target = (try { p.currentPosition + 10000 } catch (_: Exception) { 0 }).coerceAtMost(dur)
                        try { p.seekTo(target) } catch (_: Exception) {}
                        updateMediaSessionAndNotification(p.isPlaying, lastDurationMs, target.toLong())
                    } else {
                        runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "fwd10") }
                    }
                }
                actClose -> {
                    progressHandler.removeCallbacks(progressRunnable)
                    lastIsPlaying = false
                    if (nativePlayer != null) {
                        try { nativePlayer?.pause() } catch (_: Exception) {}
                        stopPanLoop()
                    }
                    runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "pause") }
                    cancelNativeNotification()
                }
            }
        }
    }

    private val panRunnable = object : Runnable {
        override fun run() {
            val p = nativePlayer
            if (p != null && spatialMode != "Off" && fxEnabled) {
                val step = when (spatialMode) {
                    "8D" -> 0.032
                    "12D" -> 0.044
                    "16D" -> 0.058
                    "24D" -> 0.075
                    "32D" -> 0.095
                    else -> 0.0
                }
                panPhase += step
                // Constant-power sine/cosine panning for zero center dip & smooth L<->R spin
                val angle = when (spatialMode) {
                    "16D" -> (sin(panPhase) * 0.5 + 0.5) * (Math.PI / 2.0)
                    "24D" -> (sin(panPhase * 1.15) * 0.5 + 0.5) * (Math.PI / 2.0)
                    "32D" -> ((sin(panPhase) * 0.65 + cos(panPhase * 0.6) * 0.35) * 0.5 + 0.5).coerceIn(0.0, 1.0) * (Math.PI / 2.0)
                    else -> (sin(panPhase) * 0.5 + 0.5) * (Math.PI / 2.0)
                }
                val left = cos(angle).toFloat().coerceIn(0.04f, 1.0f)
                val right = sin(angle).toFloat().coerceIn(0.04f, 1.0f)
                try {
                    p.setVolume(left, right)
                } catch (_: Exception) {}
                panHandler.postDelayed(this, 40L)
            } else if (p != null) {
                try {
                    p.setVolume(1.0f, 1.0f)
                } catch (_: Exception) {}
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannel()
        registerNotifReceiver()
        if (!hasAudioPermission()) {
            val perms = mutableListOf(audioPermission())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                perms.add(Manifest.permission.POST_NOTIFICATIONS)
            }
            ActivityCompat.requestPermissions(this, perms.toTypedArray(), reqAudio)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), reqAudio + 1)
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(
                notifChannelId,
                "Sadbhav music Controls",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Now playing controls for Sadbhav music"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            mgr.createNotificationChannel(ch)
            val lockCh = NotificationChannel(
                "com.purpleplayer.app.audio.v3",
                "Sadbhav music Playback",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Lockscreen and playback controls for Sadbhav music"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            mgr.createNotificationChannel(lockCh)
        }
    }

    private fun registerNotifReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(actPrev)
            addAction(actToggle)
            addAction(actNext)
            addAction(actOutput)
            addAction(actClose)
            addAction(actRew10)
            addAction(actFwd10)
        }
        ContextCompat.registerReceiver(
            this,
            notifReceiver,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        receiverRegistered = true
    }

    private fun ensureMediaSession(): MediaSession {
        mediaSession?.let { return it }
        val session = MediaSession(this, "SadbhavMusicSession")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() {
                if (nativePlayer != null) {
                    try { nativePlayer?.start() } catch (_: Exception) {}
                    startOrStopPanLoop()
                    updateMediaSessionAndNotification(true)
                }
                runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "play") }
            }

            override fun onPause() {
                if (nativePlayer != null) {
                    try { nativePlayer?.pause() } catch (_: Exception) {}
                    stopPanLoop()
                    updateMediaSessionAndNotification(false)
                }
                runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "pause") }
            }

            override fun onSkipToNext() {
                runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "next") }
            }

            override fun onSkipToPrevious() {
                runOnUiThread { fxChannel?.invokeMethod("onNotificationAction", "prev") }
            }

            override fun onSeekTo(pos: Long) {
                try { nativePlayer?.seekTo(pos.toInt()) } catch (_: Exception) {}
                updateMediaSessionAndNotification(nativePlayer?.isPlaying == true)
            }
        })
        session.isActive = true
        mediaSession = session
        return session
    }

    private fun extractAlbumArt(path: String): Bitmap? {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(path)
            val bytes = mmr.embeddedPicture
            if (bytes != null && bytes.isNotEmpty()) {
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } else {
                BitmapFactory.decodeResource(resources, applicationInfo.icon)
            }
        } catch (_: Exception) {
            try { BitmapFactory.decodeResource(resources, applicationInfo.icon) } catch (_: Exception) { null }
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
    }

    private fun makeActionPendingIntent(action: String, reqCode: Int): PendingIntent {
        val intent = Intent(action).apply { setPackage(packageName) }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getBroadcast(this, reqCode, intent, flags)
    }

    private fun resId(name: String, type: String): Int {
        return resources.getIdentifier(name, type, packageName)
    }

    private fun getActiveOutputLabel(): String {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val devs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                val bt = devs.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                }
                if (bt != null) {
                    val name = bt.productName?.toString()?.trim()
                    if (!name.isNullOrEmpty()) "● $name" else "● Bluetooth audio"
                } else {
                    val wired = devs.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                        it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_USB_HEADSET
                    }
                    if (wired != null) "● Headphones" else "● Phone speaker"
                }
            } else {
                "● Phone speaker"
            }
        } catch (_: Exception) {
            "● Phone speaker"
        }
    }

    private fun drawDivineWaveBar(fraction: Float, isPlaying: Boolean): Bitmap {
        val w = 720
        val h = 48
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val cy = h / 2f
        val pad = 16f
        val usable = w - pad * 2f
        val thumbX = pad + usable * fraction.coerceIn(0f, 1f)

        // Inactive right track
        val trackPaint = Paint().apply {
            isAntiAlias = true
            color = Color.argb(95, 196, 181, 253)
            strokeWidth = 5f
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        canvas.drawLine(thumbX, cy, w - pad, cy, trackPaint)

        // Active left divine wavy shimmer path
        val wavePath = Path()
        val amp = if (isPlaying) 8.5f else 0f
        val freq = 0.068
        val step = 3f
        wavePath.moveTo(pad, cy + (sin(pad * freq + wavePhase) * amp).toFloat())
        var x = pad + step
        while (x <= thumbX) {
            val y = cy + (sin(x * freq + wavePhase) * amp).toFloat()
            wavePath.lineTo(x, y)
            x += step
        }

        // Soft glowing aura under the wave
        val glowPaint = Paint().apply {
            isAntiAlias = true
            strokeWidth = 11f
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            shader = LinearGradient(
                pad, cy, thumbX.coerceAtLeast(pad + 1f), cy,
                intArrayOf(
                    Color.argb(85, 139, 92, 246),
                    Color.argb(120, 192, 132, 252),
                    Color.argb(110, 253, 230, 138)
                ),
                null,
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawPath(wavePath, glowPaint)

        // Crisp luminous core wave
        val wavePaint = Paint().apply {
            isAntiAlias = true
            strokeWidth = 5.5f
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            shader = LinearGradient(
                pad, cy, thumbX.coerceAtLeast(pad + 1f), cy,
                intArrayOf(
                    Color.rgb(168, 85, 247),
                    Color.rgb(216, 180, 254),
                    Color.rgb(254, 243, 199)
                ),
                null,
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawPath(wavePath, wavePaint)

        // Glowing pearl thumb dot
        val haloPaint = Paint().apply {
            isAntiAlias = true
            color = Color.argb(115, 233, 213, 255)
            style = Paint.Style.FILL
        }
        canvas.drawCircle(thumbX, cy, 13.5f, haloPaint)

        val thumbPaint = Paint().apply {
            isAntiAlias = true
            color = Color.rgb(255, 252, 245)
            style = Paint.Style.FILL
        }
        canvas.drawCircle(thumbX, cy, 8.5f, thumbPaint)

        return bmp
    }

    private fun formatTimeMs(ms: Long): String {
        val totalSec = (ms / 1000L).coerceAtLeast(0L)
        val m = totalSec / 60L
        val s = totalSec % 60L
        return String.format("%02d:%02d", m, s)
    }

    private fun roundBitmap(src: Bitmap, sizePx: Int = 180, radiusPx: Float = 28f): Bitmap {
        return try {
            val scaled = Bitmap.createScaledBitmap(src, sizePx, sizePx, true)
            val output = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(output)
            val paint = Paint().apply { isAntiAlias = true }
            val rect = Rect(0, 0, sizePx, sizePx)
            val rectF = RectF(rect)
            canvas.drawARGB(0, 0, 0, 0)
            canvas.drawRoundRect(rectF, radiusPx, radiusPx, paint)
            paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
            canvas.drawBitmap(scaled, rect, rect, paint)
            output
        } catch (_: Exception) {
            src
        }
    }

    private fun updateMediaSessionAndNotification(
        isPlaying: Boolean,
        overrideDurationMs: Long? = null,
        overridePositionMs: Long? = null
    ) {
        lastIsPlaying = isPlaying
        val p = nativePlayer
        // Always keep ONE smooth native MediaStyle card visible in BOTH normal and 8D modes.
        val session = ensureMediaSession()
        val duration = overrideDurationMs ?: (if (p != null) {
            try { p.duration.toLong().coerceAtLeast(0L) } catch (_: Exception) { lastDurationMs }
        } else {
            lastDurationMs
        })
        val position = overridePositionMs ?: (if (p != null) {
            try { p.currentPosition.toLong().coerceAtLeast(0L) } catch (_: Exception) { lastPositionMs }
        } else {
            lastPositionMs
        })
        lastDurationMs = duration
        lastPositionMs = position
        lastUpdateRealtimeMs = System.currentTimeMillis()

        progressHandler.removeCallbacks(progressRunnable)

        val metaBuilder = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, currentTitle)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, currentArtist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, currentAlbum)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
        currentArt?.let {
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it)
            metaBuilder.putBitmap(MediaMetadata.METADATA_KEY_ART, it)
        }
        session.setMetadata(metaBuilder.build())

        val actions = PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS or
            PlaybackState.ACTION_SEEK_TO
        val state = PlaybackState.Builder()
            .setActions(actions)
            .setState(
                if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                position,
                if (isPlaying) currentSpeed else 0f
            )
            .build()
        session.setPlaybackState(state)
        session.isActive = true

        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPending = PendingIntent.getActivity(
            this,
            900,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        )

        val toggleIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val maxSec = (duration / 1000L).toInt().coerceAtLeast(1)
        val curSec = (position / 1000L).toInt().coerceIn(0, maxSec)
        val toggleLabel = if (isPlaying) "Pause" else "Play"
        val bgRes = if (isPlaying) resId("sadbhav_notif_bg_playing", "drawable") else resId("sadbhav_notif_bg_paused", "drawable")
        val statusText = if (isPlaying) "Playing • $currentArtist" else "Paused • $currentArtist"
        val roundedArt = currentArt?.let { roundBitmap(it) }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, notifChannelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(currentTitle)
            .setContentText(statusText)
            .setSubText("Sadbhav music")
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(contentPending)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(isPlaying)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)

        val collapsedId = resId("sadbhav_notif_collapsed", "layout")
        val expandedId = resId("sadbhav_notif_expanded", "layout")
        var usedCustom = false
        if (collapsedId != 0 && expandedId != 0) {
            try {
                val collapsed = RemoteViews(packageName, collapsedId).apply {
                    val rootC = resId("root_c", "id")
                    if (rootC != 0 && bgRes != 0) setInt(rootC, "setBackgroundResource", bgRes)
                    val titleC = resId("tv_title_c", "id")
                    if (titleC != 0) setTextViewText(titleC, currentTitle)
                    val artistC = resId("tv_artist_c", "id")
                    if (artistC != 0) setTextViewText(artistC, statusText)
                    val playC = resId("btn_play_c", "id")
                    if (playC != 0) {
                        setImageViewResource(playC, toggleIcon)
                        setOnClickPendingIntent(playC, makeActionPendingIntent(actToggle, 902))
                    }
                    val artC = resId("iv_art_c", "id")
                    if (artC != 0 && roundedArt != null) setImageViewBitmap(artC, roundedArt)
                    val prevC = resId("btn_prev_c", "id")
                    if (prevC != 0) setOnClickPendingIntent(prevC, makeActionPendingIntent(actPrev, 901))
                    val nextC = resId("btn_next_c", "id")
                    if (nextC != 0) setOnClickPendingIntent(nextC, makeActionPendingIntent(actNext, 903))
                }

                val expanded = RemoteViews(packageName, expandedId).apply {
                    val rootE = resId("root_e", "id")
                    if (rootE != 0 && bgRes != 0) setInt(rootE, "setBackgroundResource", bgRes)
                    val titleE = resId("tv_title", "id")
                    if (titleE != 0) setTextViewText(titleE, currentTitle)
                    val artistE = resId("tv_artist", "id")
                    if (artistE != 0) setTextViewText(artistE, statusText)
                    val posE = resId("tv_pos", "id")
                    if (posE != 0) setTextViewText(posE, formatTimeMs(position))
                    val durE = resId("tv_dur", "id")
                    if (durE != 0) setTextViewText(durE, formatTimeMs(duration))
                    val outNameE = resId("tv_output_name", "id")
                    if (outNameE != 0) setTextViewText(outNameE, getActiveOutputLabel())
                    val waveE = resId("iv_wave_bar", "id")
                    if (waveE != 0) {
                        val frac = if (duration > 0L) (position.toFloat() / duration.toFloat()) else 0f
                        setImageViewBitmap(waveE, drawDivineWaveBar(frac, isPlaying))
                    }
                    val playE = resId("btn_play", "id")
                    if (playE != 0) {
                        setImageViewResource(playE, toggleIcon)
                        setOnClickPendingIntent(playE, makeActionPendingIntent(actToggle, 902))
                    }
                    val artE = resId("iv_art", "id")
                    if (artE != 0 && roundedArt != null) setImageViewBitmap(artE, roundedArt)
                    val prevE = resId("btn_prev", "id")
                    if (prevE != 0) setOnClickPendingIntent(prevE, makeActionPendingIntent(actPrev, 901))
                    val nextE = resId("btn_next", "id")
                    if (nextE != 0) setOnClickPendingIntent(nextE, makeActionPendingIntent(actNext, 903))
                    val outE = resId("btn_output", "id")
                    if (outE != 0) setOnClickPendingIntent(outE, makeActionPendingIntent(actOutput, 904))
                    val rewE = resId("btn_rew10", "id")
                    if (rewE != 0) setOnClickPendingIntent(rewE, makeActionPendingIntent(actRew10, 906))
                    val fwdE = resId("btn_fwd10", "id")
                    if (fwdE != 0) setOnClickPendingIntent(fwdE, makeActionPendingIntent(actFwd10, 907))
                }

                builder.setCustomContentView(collapsed)
                builder.setCustomBigContentView(expanded)
                usedCustom = true
            } catch (_: Exception) {
                usedCustom = false
            }
        }

        if (!usedCustom) {
            roundedArt?.let { builder.setLargeIcon(it) }
            builder
                .addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_previous,
                        "Prev",
                        makeActionPendingIntent(actPrev, 901)
                    ).build()
                )
                .addAction(
                    Notification.Action.Builder(
                        toggleIcon,
                        toggleLabel,
                        makeActionPendingIntent(actToggle, 902)
                    ).build()
                )
                .addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_next,
                        "Next",
                        makeActionPendingIntent(actNext, 903)
                    ).build()
                )
        }

        // Single smooth native MediaStyle card (VISIBILITY_PUBLIC, 60fps draggable seek bar via MediaSession)
        progressHandler.removeCallbacks(progressRunnable)
        try {
            val mediaStyle = Notification.MediaStyle()
                .setMediaSession(session.sessionToken)
                .setShowActionsInCompactView(0, 1, 2)
            val nativeBuilder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, "com.purpleplayer.app.audio.v3")
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            nativeBuilder
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle(currentTitle)
                .setContentText(currentArtist)
                .setSubText("Sadbhav music")
                .setCategory(Notification.CATEGORY_TRANSPORT)
                .setContentIntent(contentPending)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setColor(0xFF8B5CF6.toInt())
                .setOngoing(isPlaying)
                .setAutoCancel(false)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setStyle(mediaStyle)
                .addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_previous,
                        "Prev",
                        makeActionPendingIntent(actPrev, 901)
                    ).build()
                )
                .addAction(
                    Notification.Action.Builder(
                        toggleIcon,
                        toggleLabel,
                        makeActionPendingIntent(actToggle, 902)
                    ).build()
                )
                .addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_next,
                        "Next",
                        makeActionPendingIntent(actNext, 903)
                    ).build()
                )
            roundedArt?.let { nativeBuilder.setLargeIcon(it) }
            val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            mgr.notify(notifId, nativeBuilder.build())
        } catch (_: Exception) {}
    }

    private fun cancelNativeNotification() {
        progressHandler.removeCallbacks(progressRunnable)
        val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { mgr.cancel(notifId) } catch (_: Exception) {}
        try {
            mediaSession?.isActive = false
        } catch (_: Exception) {}
    }

    private fun openAudioOutputSwitcher() {
        val candidates = listOf(
            Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT").apply {
                putExtra("com.android.settings.panel.extra.PACKAGE_NAME", packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent("android.settings.panel.action.MEDIA_OUTPUT").apply {
                putExtra("com.android.settings.panel.extra.PACKAGE_NAME", packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Settings.ACTION_BLUETOOTH_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
        for (i in candidates) {
            try {
                startActivity(i)
                return
            } catch (_: Exception) {}
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "scanAudio") {
                    if (hasAudioPermission()) {
                        result.success(queryAudioFiles())
                    } else {
                        pendingResult = result
                        ActivityCompat.requestPermissions(this, arrayOf(audioPermission()), reqAudio)
                    }
                } else {
                    result.notImplemented()
                }
            }

        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, fxChannelName)
        fxChannel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "attachSession" -> {
                        val sid = call.argument<Int>("sessionId") ?: 0
                        if (nativePlayer == null) {
                            attachEffects(sid)
                        }
                        result.success(getBandInfo())
                    }
                    "setSpatialMode" -> {
                        spatialMode = call.argument<String>("mode") ?: "Off"
                        startOrStopPanLoop()
                        result.success(true)
                    }
                    "nativePlay" -> {
                        val path = call.argument<String>("path") ?: ""
                        val posMs = call.argument<Int>("positionMs") ?: 0
                        currentTitle = call.argument<String>("title") ?: currentTitle
                        currentArtist = call.argument<String>("artist") ?: currentArtist
                        currentAlbum = call.argument<String>("album") ?: currentAlbum
                        if (path.isNotEmpty()) {
                            playNativeFile(path, posMs)
                        }
                        result.success(getBandInfo())
                    }
                    "updateMeta" -> {
                        currentTitle = call.argument<String>("title") ?: currentTitle
                        currentArtist = call.argument<String>("artist") ?: currentArtist
                        currentAlbum = call.argument<String>("album") ?: currentAlbum
                        val path = call.argument<String>("path")
                        if (!path.isNullOrEmpty() && path != currentArtPath) {
                            currentArtPath = path
                            currentArtPath = path
            currentArt = extractAlbumArt(path)
                        }
                        val playing = call.argument<Boolean>("isPlaying") ?: lastIsPlaying
                        val durMs = (call.argument<Int>("durationMs") ?: lastDurationMs.toInt()).toLong().coerceAtLeast(0L)
                        val posMs = (call.argument<Int>("positionMs") ?: lastPositionMs.toInt()).toLong().coerceAtLeast(0L)
                        updateMediaSessionAndNotification(playing, durMs, posMs)
                        result.success(true)
                    }
                    "openOutputSwitcher" -> {
                        openAudioOutputSwitcher()
                        result.success(true)
                    }
                    "nativePause" -> {
                        try { nativePlayer?.pause() } catch (_: Exception) {}
                        stopPanLoop()
                        updateMediaSessionAndNotification(false)
                        result.success(true)
                    }
                    "nativeResume" -> {
                        try { nativePlayer?.start() } catch (_: Exception) {}
                        startOrStopPanLoop()
                        updateMediaSessionAndNotification(true)
                        result.success(true)
                    }
                    "nativeSeek" -> {
                        val posMs = call.argument<Int>("positionMs") ?: 0
                        try { nativePlayer?.seekTo(posMs) } catch (_: Exception) {}
                        updateMediaSessionAndNotification(nativePlayer?.isPlaying == true)
                        result.success(true)
                    }
                    "nativeStop" -> {
                        val pos = try { nativePlayer?.currentPosition ?: 0 } catch (_: Exception) { 0 }
                        releaseNativePlayer()
                        result.success(pos)
                    }
                    "nativePosition" -> {
                        val pos = try { nativePlayer?.currentPosition ?: 0 } catch (_: Exception) { 0 }
                        result.success(pos)
                    }
                    "setSpeedPitch" -> {
                        currentSpeed = (call.argument<Double>("speed") ?: 1.0).toFloat().coerceIn(0.5f, 2.0f)
                        currentPitch = (call.argument<Double>("pitch") ?: 1.0).toFloat().coerceIn(0.6f, 1.8f)
                        applySpeedPitch()
                        result.success(true)
                    }
                    "setEnabled" -> {
                        fxEnabled = call.argument<Boolean>("enabled") ?: true
                        eq?.enabled = fxEnabled
                        bass?.enabled = fxEnabled
                        virt?.enabled = fxEnabled
                        reverb?.enabled = fxEnabled
                        loud?.enabled = fxEnabled
                        startOrStopPanLoop()
                        result.success(true)
                    }
                    "setBass" -> {
                        val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                        savedBassStrength = strength.toShort()
                        try { bass?.setStrength(savedBassStrength) } catch (_: Exception) {}
                        result.success(true)
                    }
                    "setVirtualizer" -> {
                        val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                        savedVirtStrength = strength.toShort()
                        try { virt?.setStrength(savedVirtStrength) } catch (_: Exception) {}
                        result.success(true)
                    }
                    "setReverb" -> {
                        val preset = (call.argument<Int>("preset") ?: 0).coerceIn(0, 6)
                        savedReverbPreset = preset.toShort()
                        try { reverb?.preset = savedReverbPreset } catch (_: Exception) {}
                        result.success(true)
                    }
                    "setLoudness" -> {
                        val gainMb = (call.argument<Int>("gainMb") ?: 0).coerceIn(0, 1200)
                        savedLoudGainMb = gainMb
                        try { loud?.setTargetGain(savedLoudGainMb) } catch (_: Exception) {}
                        result.success(true)
                    }
                    "setBandLevel" -> {
                        val band = (call.argument<Int>("band") ?: 0).toShort()
                        val level = (call.argument<Int>("level") ?: 0).toShort()
                        savedBandLevels[band] = level
                        try { eq?.setBandLevel(band, level) } catch (_: Exception) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.success(false)
            }
        }
    }

    private fun startOrStopPanLoop() {
        panHandler.removeCallbacks(panRunnable)
        val p = nativePlayer
        if (p != null && spatialMode != "Off" && fxEnabled) {
            panHandler.post(panRunnable)
        } else if (p != null) {
            try { p.setVolume(1.0f, 1.0f) } catch (_: Exception) {}
        }
    }

    private fun stopPanLoop() {
        panHandler.removeCallbacks(panRunnable)
    }

    private fun applySpeedPitch() {
        val p = nativePlayer ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val params = PlaybackParams()
                params.speed = currentSpeed
                params.pitch = currentPitch
                p.playbackParams = params
            } catch (_: Exception) {}
        }
    }

    private fun playNativeFile(path: String, startPosMs: Int) {
        releaseNativePlayer()
        try {
            val mp = MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .build()
            )
            mp.setDataSource(path)
            mp.setOnCompletionListener {
                runOnUiThread {
                    fxChannel?.invokeMethod("onNativeComplete", null)
                }
            }
            mp.prepare()
            if (startPosMs > 0) {
                mp.seekTo(startPosMs)
            }
            attachEffects(mp.audioSessionId)
            nativePlayer = mp
            currentArt = extractAlbumArt(path)
            mp.start()
            applySpeedPitch()
            startOrStopPanLoop()
            updateMediaSessionAndNotification(true)
        } catch (_: Exception) {
            releaseNativePlayer()
            cancelNativeNotification()
        }
    }

    private fun releaseNativePlayer() {
        stopPanLoop()
        try { nativePlayer?.stop() } catch (_: Exception) {}
        try { nativePlayer?.release() } catch (_: Exception) {}
        nativePlayer = null
    }

    private fun releaseEffects() {
        try { eq?.release() } catch (_: Exception) {}
        try { bass?.release() } catch (_: Exception) {}
        try { virt?.release() } catch (_: Exception) {}
        try { reverb?.release() } catch (_: Exception) {}
        try { loud?.release() } catch (_: Exception) {}
        eq = null
        bass = null
        virt = null
        reverb = null
        loud = null
    }

    private fun attachEffects(sessionId: Int) {
        if (sessionId <= 0) return
        if (sessionId == currentSessionId && eq != null) return
        releaseEffects()
        currentSessionId = sessionId
        try {
            eq = Equalizer(0, sessionId).apply { enabled = fxEnabled }
        } catch (_: Exception) {}
        try {
            bass = BassBoost(0, sessionId).apply { enabled = fxEnabled }
        } catch (_: Exception) {}
        try {
            virt = Virtualizer(0, sessionId).apply { enabled = fxEnabled }
        } catch (_: Exception) {}
        try {
            reverb = PresetReverb(0, sessionId).apply { enabled = fxEnabled }
        } catch (_: Exception) {}
        try {
            loud = LoudnessEnhancer(sessionId).apply { enabled = fxEnabled }
        } catch (_: Exception) {}
        // Re-apply saved slider values immediately when switching songs or 8D mode
        try { if (savedBassStrength > 0) bass?.setStrength(savedBassStrength) } catch (_: Exception) {}
        try { if (savedVirtStrength > 0) virt?.setStrength(savedVirtStrength) } catch (_: Exception) {}
        try { if (savedReverbPreset > 0) reverb?.preset = savedReverbPreset } catch (_: Exception) {}
        try { if (savedLoudGainMb > 0) loud?.setTargetGain(savedLoudGainMb) } catch (_: Exception) {}
        for ((band, level) in savedBandLevels) {
            try { eq?.setBandLevel(band, level) } catch (_: Exception) {}
        }
    }

    private fun getBandInfo(): HashMap<String, Any> {
        val map = HashMap<String, Any>()
        val e = eq ?: return map
        val range = e.bandLevelRange
        val count = e.numberOfBands.toInt()
        val freqs = ArrayList<Int>()
        for (i in 0 until count) {
            freqs.add(e.getCenterFreq(i.toShort()) / 1000)
        }
        map["minDb"] = range[0].toInt()
        map["maxDb"] = range[1].toInt()
        map["freqs"] = freqs
        return map
    }

    override fun onDestroy() {
        releaseNativePlayer()
        cancelNativeNotification()
        try { mediaSession?.release() } catch (_: Exception) {}
        mediaSession = null
        if (receiverRegistered) {
            try { unregisterReceiver(notifReceiver) } catch (_: Exception) {}
            receiverRegistered = false
        }
        releaseEffects()
        super.onDestroy()
    }

    private fun audioPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
    }

    private fun hasAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, audioPermission()) == PackageManager.PERMISSION_GRANTED
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqAudio) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) {
                pendingResult?.success(queryAudioFiles())
            } else {
                pendingResult?.success(ArrayList<Any>())
            }
            pendingResult = null
        }
    }

    private fun queryAudioFiles(): ArrayList<Any> {
        val songs = ArrayList<Any>()
        val uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DATA
        )
        val selection = MediaStore.Audio.Media.IS_MUSIC + " != 0"
        val sortOrder = MediaStore.Audio.Media.TITLE + " ASC"

        contentResolver.query(uri, projection, selection, null, sortOrder)?.use { cursor ->
            val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)

            while (cursor.moveToNext()) {
                val path = cursor.getString(dataCol) ?: continue
                val title = cursor.getString(titleCol) ?: "Unknown Title"
                val rawArtist = cursor.getString(artistCol)
                val artist = if (rawArtist.isNullOrBlank() || rawArtist == "<unknown>") {
                    "Unknown Artist"
                } else {
                    rawArtist
                }
                val rawAlbum = cursor.getString(albumCol)
                val album = if (rawAlbum.isNullOrBlank() || rawAlbum == "<unknown>") {
                    "Offline Library"
                } else {
                    rawAlbum
                }

                val item = HashMap<String, String>()
                item["id"] = path
                item["title"] = title
                item["artist"] = artist
                item["album"] = album
                item["path"] = path
                songs.add(item)
            }
        }
        return songs
    }
}
