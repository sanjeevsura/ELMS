package com.elms.emergency_app

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "elms/place_maps")
            .setMethodCallHandler { call, result ->
                if (call.method != "openSearch") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.argument<String>("url")?.let { Uri.parse(it) }
                if (url == null || url.scheme != "https" || url.host != "www.google.com" || url.path != "/maps/search/" || url.getQueryParameter("api") != "1") {
                    result.error("INVALID_MAP_URL", "Invalid map search URL.", null)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, url))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("MAPS_UNAVAILABLE", "No map or browser app available.", null)
                }
            }
    }
}
