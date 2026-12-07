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
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, POWER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceManufacturer" -> result.success(Build.MANUFACTURER ?: "")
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
