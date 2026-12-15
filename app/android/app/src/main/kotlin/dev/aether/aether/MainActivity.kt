package dev.aether.aether

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.aether.aether/links",
        ).setMethodCallHandler { call, result ->
            if (call.method == "openUrl") {
                val rawUrl = call.argument<String>("url")?.trim()
                if (rawUrl.isNullOrEmpty()) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    val uri = Uri.parse(rawUrl)
                    val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
