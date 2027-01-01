package com.purpleplayer.purple_player

import android.Manifest
import android.content.pm.PackageManager
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, fxChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "attachSession" -> {
                            val sid = call.argument<Int>("sessionId") ?: 0
                            attachEffects(sid)
                            result.success(getBandInfo())
                        }
                        "setEnabled" -> {
                            val on = call.argument<Boolean>("enabled") ?: true
                            eq?.enabled = on
                            bass?.enabled = on
                            virt?.enabled = on
                            reverb?.enabled = on
                            loud?.enabled = on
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
            eq = Equalizer(0, sessionId).apply { enabled = true }
        } catch (_: Exception) {}
        try {
            bass = BassBoost(0, sessionId).apply { enabled = true }
        } catch (_: Exception) {}
        try {
            virt = Virtualizer(0, sessionId).apply { enabled = true }
        } catch (_: Exception) {}
        try {
            reverb = PresetReverb(0, sessionId).apply { enabled = true }
        } catch (_: Exception) {}
        try {
            loud = LoudnessEnhancer(sessionId).apply { enabled = true }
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
