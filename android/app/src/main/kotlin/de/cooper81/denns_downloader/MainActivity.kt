package de.cooper81.denns_downloader

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var asked = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "denns/background")
            .setMethodCallHandler { call, result ->
                val service = Intent(this, DownloadService::class.java)
                try {
                    when (call.method) {
                        "start" -> {
                            askForNotifications()
                            if (Build.VERSION.SDK_INT >= 26) {
                                startForegroundService(service)
                            } else {
                                startService(service)
                            }
                        }
                        "stop" -> stopService(service)
                        // "Zurück" auf der Startseite darf die Downloads nicht beenden.
                        "toBack" -> moveTaskToBack(true)
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("service", error.javaClass.simpleName, null)
                }
            }
    }

    /** Ohne Erlaubnis läuft der Dienst auch, nur ohne sichtbaren Hinweis. */
    private fun askForNotifications() {
        if (asked || Build.VERSION.SDK_INT < 33) return
        asked = true
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(permission), 1)
        }
    }

    override fun onDestroy() {
        // Mit der Oberfläche endet auch das Laden.
        if (isFinishing) stopService(Intent(this, DownloadService::class.java))
        super.onDestroy()
    }
}
