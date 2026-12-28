package com.elms.driver_app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var manager: AudioManager? = null
    private var request: AudioFocusRequest? = null
    private var listener: AudioManager.OnAudioFocusChangeListener? = null
    private var activeToken: Int? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "elms/road_audio")
        channel?.setMethodCallHandler { call, result ->
            val token = call.arguments as? Int
            when {
                call.method == "acquire" && token != null -> result.success(acquireRoadFocus(token))
                call.method == "release" && token != null -> {
                    if (activeToken == token) releaseRoadFocus()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun acquireRoadFocus(token: Int): Boolean {
        releaseRoadFocus()
        val audio = manager ?: return false
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val change = AudioManager.OnAudioFocusChangeListener { focus ->
            if (focus < 0 && activeToken == token) {
                channel?.invokeMethod("focusLost", token)
                releaseRoadFocus()
            }
        }
        listener = change
        activeToken = token
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val candidate = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener(change)
                .build()
            request = candidate
            audio.requestAudioFocus(candidate)
        } else {
            audio.requestAudioFocus(change, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        }
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            releaseRoadFocus()
            return false
        }
        return true
    }

    @Suppress("DEPRECATION")
    private fun releaseRoadFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            request?.let { manager?.abandonAudioFocusRequest(it) }
        } else {
            listener?.let { manager?.abandonAudioFocus(it) }
        }
        request = null
        listener = null
        activeToken = null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        releaseRoadFocus()
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
