package de.cooper81.denns_downloader

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var asked = false
    private var askedBattery = false
    private val folder by lazy { DeviceFolder(this) }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (folder.onResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "denns/device")
            .setMethodCallHandler { call, result ->
                if (call.method != "isTv") {
                    result.notImplemented()
                } else {
                    result.success(
                        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                            packageManager.hasSystemFeature("amazon.hardware.fire_tv"),
                    )
                }
            }
        // Der vom Nutzer gewählte Ordner auf dem Gerät.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "denns/saf")
            .setMethodCallHandler(folder::call)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "denns/background")
            .setMethodCallHandler { call, result ->
                val service = Intent(this, DownloadService::class.java)
                try {
                    when (call.method) {
                        "start" -> {
                            askForNotifications()
                            askToRunUnrestricted()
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

    /**
     * Der Akkusparer hält Apps bei ausgeschaltetem Bildschirm an. Android fragt
     * den Nutzer selbst; nach einer Ablehnung erst beim nächsten App-Start wieder.
     */
    @SuppressLint("BatteryLife")
    private fun askToRunUnrestricted() {
        if (askedBattery) return
        val power = getSystemService(PowerManager::class.java)
        if (power.isIgnoringBatteryOptimizations(packageName)) return
        askedBattery = true
        try {
            startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                ),
            )
        } catch (error: Exception) {
            // Manche Geräte haben die Frage nicht, dann bleibt es wie bisher.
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
