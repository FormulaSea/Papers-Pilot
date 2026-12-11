package org.paperpilot.paperpilot

import android.content.ComponentName
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val POWER_CHANNEL = "org.paperpilot/device_power"
        private const val OFFLINE_CHANNEL = "org.paperpilot/offline_download"
    }

    private var offlineChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, POWER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceManufacturer" -> result.success(Build.MANUFACTURER ?: "")
                    "timeZoneId" -> result.success(java.util.TimeZone.getDefault().id ?: "")
                    "networkInfo" -> {
                        try {
                            val cm = getSystemService(CONNECTIVITY_SERVICE) as? ConnectivityManager
                            val metered = cm?.isActiveNetworkMetered ?: false
                            var cellular = false
                            var wifi = false
                            if (cm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                val caps = cm.getNetworkCapabilities(cm.activeNetwork)
                                cellular = caps?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true
                                wifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
                            }
                            result.success(mapOf("metered" to metered, "cellular" to cellular, "wifi" to wifi))
                        } catch (_: Throwable) {
                            result.success(mapOf("metered" to false, "cellular" to false, "wifi" to false))
                        }
                    }
                    "supportedAbis" -> {
                        val abis = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                            Build.SUPPORTED_ABIS?.filter { !it.isNullOrBlank() } ?: emptyList()
                        } else {
                            @Suppress("DEPRECATION")
                            listOfNotNull(Build.CPU_ABI, Build.CPU_ABI2).filter { it.isNotBlank() }
                        }
                        result.success(abis)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(POWER_SERVICE) as? PowerManager
                        val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && pm != null) {
                            pm.isIgnoringBatteryOptimizations(packageName)
                        } else {
                            true
                        }
                        result.success(ignoring)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                                startActivity(intent)
                                result.success(true)
                                return@setMethodCallHandler
                            }
                        } catch (_: Throwable) {}
                        try {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            result.success(true)
                        } catch (_: Throwable) {
                            openAppDetailsSettings()
                            result.success(false)
                        }
                    }
                    "openMiuiAutostart" -> {
                        val candidates = listOf(
                            ComponentName(
                                "com.miui.securitycenter",
                                "com.miui.permcenter.autostart.AutoStartManagementActivity"
                            ),
                            ComponentName(
                                "com.miui.securitycenter",
                                "com.miui.powercenter.PowerSettings"
                            ),
                            ComponentName(
                                "com.coloros.safecenter",
                                "com.coloros.safecenter.permission.startup.StartupAppListActivity"
                            ),
                            ComponentName(
                                "com.oplus.battery",
                                "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity"
                            ),
                        )
                        for (cn in candidates) {
                            try {
                                val intent = Intent().apply { component = cn }
                                startActivity(intent)
                                result.success(true)
                                return@setMethodCallHandler
                            } catch (_: Throwable) {}
                        }
                        openAppDetailsSettings()
                        result.success(false)
                    }
                    else -> result.notImplemented()
                }
            }

        val dlCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OFFLINE_CHANNEL)
        offlineChannel = dlCh
        OfflineDownloadService.onCancelRequested = {
            runOnUiThread {
                try {
                    dlCh.invokeMethod("cancelRequested", null)
                } catch (_: Throwable) {}
            }
        }
        dlCh.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start", "update" -> {
                        val intent = Intent(this, OfflineDownloadService::class.java).apply {
                            action = if (call.method == "start") {
                                OfflineDownloadService.ACTION_START
                            } else {
                                OfflineDownloadService.ACTION_UPDATE
                            }
                            putExtra(OfflineDownloadService.EXTRA_TITLE, call.argument<String>("title") ?: "Downloading offline files")
                            putExtra(OfflineDownloadService.EXTRA_BODY, call.argument<String>("body") ?: "")
                            putExtra(OfflineDownloadService.EXTRA_PROGRESS, call.argument<Int>("progress") ?: 0)
                            putExtra(OfflineDownloadService.EXTRA_MAX, call.argument<Int>("max") ?: 1000)
                            putExtra(OfflineDownloadService.EXTRA_INDETERMINATE, call.argument<Boolean>("indeterminate") ?: true)
                        }
                        if (call.method == "start" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "finish" -> {
                        val intent = Intent(this, OfflineDownloadService::class.java).apply {
                            action = OfflineDownloadService.ACTION_FINISH
                            putExtra(OfflineDownloadService.EXTRA_TITLE, call.argument<String>("title") ?: "Offline download complete")
                            putExtra(OfflineDownloadService.EXTRA_BODY, call.argument<String>("body") ?: "")
                            putExtra(OfflineDownloadService.EXTRA_NOTIFY_RESULT, call.argument<Boolean>("notifyResult") ?: false)
                        }
                        startService(intent)
                        result.success(true)
                    }
                    "stop" -> {
                        val intent = Intent(this, OfflineDownloadService::class.java).apply {
                            action = OfflineDownloadService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Throwable) {
                result.success(false)
            }
        }
    }

    private fun openAppDetailsSettings() {
        try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            }
            startActivity(intent)
        } catch (_: Throwable) {}
    }
}
