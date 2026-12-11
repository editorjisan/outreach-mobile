package com.editorjisan.outreach_engine

import android.app.AlarmManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import id.flutter.flutter_background_service.WatchdogReceiver
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onStop() {
        super.onStop()
        WatchdogReceiver.enqueue(applicationContext, WatchdogReceiver.INTERVAL_MS)
    }

    override fun onDestroy() {
        WatchdogReceiver.enqueueBurst(applicationContext)
        super.onDestroy()
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PushWakeService.refreshToken(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "oa/keepalive").setMethodCallHandler { call, result ->
            when (call.method) {
                "brand" -> result.success(Build.MANUFACTURER ?: "")
                "exactAlarmOk" -> result.success(isExactAlarmOk())
                "diagEvents" -> result.success(readDiagEvents())
                "openAutostart" -> result.success(openAutostart())
                "openExactAlarm" -> result.success(openExactAlarm())
                "openAppInfo" -> result.success(openAppInfo())
                "cacheDir" -> result.success((externalCacheDir ?: cacheDir).absolutePath)
                "installApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    result.success(installApk(path))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isExactAlarmOk(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return true
        return am.canScheduleExactAlarms()
    }

    private fun readDiagEvents(): String {
        return try {
            getSharedPreferences("id.flutter.background_service", Context.MODE_PRIVATE)
                .getString("oa_diag_events", "") ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun openExactAlarm(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return openAppInfo()
        return try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (_: Exception) {
            openAppInfo()
        }
    }

    /** Opens the phone maker's "Autostart / background launch" screen. Falls back to Phone Master or App info. */
    private fun openAutostart(): Boolean {
        val candidates = listOf(
            // Infinix / Tecno / itel (Transsion XOS / HiOS)
            ComponentName("com.transsion.phonemaster", "com.cyin.himgr.autostart.AutoStartActivity"),
            ComponentName("com.transsion.phonemaster", "com.transsion.phonemaster.autostart.AutoStartActivity"),
            ComponentName("com.transsion.security", "com.transsion.security.startupmanager.StartupManagerActivity"),
            ComponentName("com.transsion.phonemaster", "com.cyin.himgr.MainActivity"),
            // MediaTek DuraSpeed (common on Infinix / Tecno)
            ComponentName("com.mediatek.duraspeed", "com.mediatek.duraspeed.MainActivity"),
            // Xiaomi / Redmi / POCO
            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            // Oppo / Realme / OnePlus (ColorOS)
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oplus.safecenter", "com.oplus.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
            // Vivo / iQOO
            ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"),
            // Huawei / Honor
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
            // Samsung (battery → background usage limits)
            ComponentName("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity"),
            // Asus
            ComponentName("com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity"),
            // Letv
            ComponentName("com.letv.android.letvsafe", "com.letv.android.letvsafe.AutobootManageActivity"),
        )
        for (c in candidates) {
            try {
                startActivity(Intent().setComponent(c).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
            }
        }
        val mfg = (Build.MANUFACTURER ?: "").lowercase()
        if (mfg.contains("infinix") || mfg.contains("tecno") || mfg.contains("itel")) {
            try {
                val launch = packageManager.getLaunchIntentForPackage("com.transsion.phonemaster")
                if (launch != null) {
                    launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(launch)
                    return true
                }
            } catch (_: Exception) {
            }
        }
        return openAppInfo()
    }

    private fun openAppInfo(): Boolean {
        return try {
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun installApk(path: String): Boolean {
        return try {
            val file = File(path)
            if (!file.exists()) return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                return false
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
