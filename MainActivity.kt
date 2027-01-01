package com.purpleplayer.purple_player

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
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
    private var panPhase: Double = 0.0
    private val panHandler = Handler(Looper.getMainLooper())
    private var fxChannel: MethodChannel? = null
    private var currentSpeed: Float = 1.0f
    private var currentPitch: Float = 1.0f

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
        if (!hasAudioPermission()) {
            ActivityCompat.requestPermissions(this, arrayOf(audioPermission()), reqAudio)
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
                        if (path.isNotEmpty()) {
                            playNativeFile(path, posMs)
                        }
                        result.success(getBandInfo())
                    }
                    "nativePause" -> {
                        try { nativePlayer?.pause() } catch (_: Exception) {}
                        stopPanLoop()
                        result.success(true)
                    }
                    "nativeResume" -> {
                        try { nativePlayer?.start() } catch (_: Exception) {}
                        startOrStopPanLoop()
                        result.success(true)
                    }
                    "nativeSeek" -> {
                        val posMs = call.argument<Int>("positionMs") ?: 0
                        try { nativePlayer?.seekTo(posMs) } catch (_: Exception) {}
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
                        bass?.setStrength(strength.toShort())
                        result.success(true)
                    }
                    "setVirtualizer" -> {
                        val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                        virt?.setStrength(strength.toShort())
                        result.success(true)
                    }
                    "setReverb" -> {
                        val preset = (call.argument<Int>("preset") ?: 0).coerceIn(0, 6)
                        reverb?.preset = preset.toShort()
                        result.success(true)
                    }
                    "setLoudness" -> {
                        val gainMb = (call.argument<Int>("gainMb") ?: 0).coerceIn(0, 1200)
                        loud?.setTargetGain(gainMb)
                        result.success(true)
                    }
                    "setBandLevel" -> {
                        val band = (call.argument<Int>("band") ?: 0).toShort()
                        val level = (call.argument<Int>("level") ?: 0).toShort()
                        eq?.setBandLevel(band, level)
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
            mp.start()
            applySpeedPitch()
            startOrStopPanLoop()
        } catch (_: Exception) {
            releaseNativePlayer()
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
