package id.flutter.flutter_background_service;

import android.content.Context;
import android.content.SharedPreferences;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

public class Config {
    final SharedPreferences pref;

    public Config(Context context) {
        this.pref = context.getSharedPreferences("id.flutter.background_service", Context.MODE_PRIVATE);
    }

    public boolean isAutoStartOnBoot() {
        return pref.getBoolean("auto_start_on_boot", false);
    }

    public void setAutoStartOnBoot(boolean value) {
        pref.edit()
                .putBoolean("auto_start_on_boot", value)
                .apply();
    }

    public boolean isForeground() {
        return pref.getBoolean("is_foreground", false);
    }

    public void setIsForeground(boolean value) {
        pref.edit()
                .putBoolean("is_foreground", value)
                .apply();
    }

    public boolean isManuallyStopped() {
        return pref.getBoolean("is_manually_stopped", false);
    }

    public void setManuallyStopped(boolean value) {
        pref.edit().putBoolean("is_manually_stopped", value).apply();
    }

    public long getBackgroundHandle() {
        return pref.getLong("background_handle", 0);
    }

    public void setBackgroundHandle(long value) {
        pref.edit().putLong("background_handle", value).apply();
    }

    public String getInitialNotificationTitle() {
        return pref.getString("initial_notification_title", "Background Service");
    }

    public void setInitialNotificationTitle(String value) {
        pref.edit().putString("initial_notification_title", value).apply();
    }

    public String getInitialNotificationContent() {
        return pref.getString("initial_notification_content", "Preparing");
    }

    public void setInitialNotificationContent(String value) {
        pref.edit().putString("initial_notification_content", value).apply();
    }

    public String getNotificationChannelId() {
        return pref.getString("notification_channel_id", null);
    }

    public void setNotificationChannelId(String value) {
        pref.edit().putString("notification_channel_id", value).apply();
    }

    public int getForegroundNotificationId() {
        return pref.getInt("foreground_notification_id", 112233);
    }

    public void setForegroundNotificationId(int value) {
        pref.edit().putInt("foreground_notification_id", value).apply();
    }

    public String getForegroundServiceTypes() {
        return pref.getString("foreground_service_types", null);
    }

    public void setForegroundServiceTypes(String value) {
        pref.edit().putString("foreground_service_types", value).apply();
    }

    /** Append a short timestamped lifecycle line (sync commit so it survives immediate process kill). */
    public void recordEvent(String event) {
        try {
            String ts = new SimpleDateFormat("hh:mm:ss a", Locale.US).format(new Date());
            String line = ts + " · " + event;
            String prev = pref.getString("oa_diag_events", "");
            String combined = prev.isEmpty() ? line : (line + "\n" + prev);
            String[] lines = combined.split("\n");
            StringBuilder out = new StringBuilder();
            int max = Math.min(lines.length, 6);
            for (int i = 0; i < max; i++) {
                if (i > 0) out.append("\n");
                out.append(lines[i]);
            }
            pref.edit().putString("oa_diag_events", out.toString()).commit();
        } catch (Exception ignored) {
        }
    }

    /**
     * Writes a small health report into the Flutter prefs ("flutter.oa_native_diag") so the Dart
     * side can upload it: is the FocusKiosk guardian installed, battery / background limits, and
     * the last start/restart events. Lets the Mac see why the phone stopped, without a cable.
     */
    public static void writeDiag(Context ctx) {
        try {
            String fk = "missing";
            try {
                android.content.pm.PackageInfo pi = ctx.getPackageManager().getPackageInfo("com.focuskiosk", 0);
                fk = pi.versionName + " (" + (android.os.Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode) + ")";
            } catch (Exception ignored) {
            }
            android.os.PowerManager pm = (android.os.PowerManager) ctx.getSystemService(Context.POWER_SERVICE);
            boolean battIgnored = pm != null && pm.isIgnoringBatteryOptimizations(ctx.getPackageName());
            boolean bgRestricted = false;
            int bucket = -1;
            if (android.os.Build.VERSION.SDK_INT >= 28) {
                android.app.ActivityManager am = (android.app.ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
                if (am != null) bgRestricted = am.isBackgroundRestricted();
                android.app.usage.UsageStatsManager us = (android.app.usage.UsageStatsManager) ctx.getSystemService(Context.USAGE_STATS_SERVICE);
                if (us != null) bucket = us.getAppStandbyBucket();
            }
            boolean exact = true;
            if (android.os.Build.VERSION.SDK_INT >= 31) {
                android.app.AlarmManager al = (android.app.AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
                exact = al != null && al.canScheduleExactAlarms();
            }
            Config c = new Config(ctx);
            org.json.JSONObject j = new org.json.JSONObject();
            j.put("focusKiosk", fk);
            j.put("batteryUnrestricted", battIgnored);
            j.put("backgroundRestricted", bgRestricted);
            j.put("standbyBucket", bucket);
            j.put("exactAlarms", exact);
            j.put("manuallyStopped", c.isManuallyStopped());
            j.put("events", c.getRecentEvents());
            j.put("model", android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL + " · Android " + android.os.Build.VERSION.RELEASE);
            j.put("at", System.currentTimeMillis());
            ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
                    .putString("flutter.oa_native_diag", j.toString()).apply();
        } catch (Exception ignored) {
        }
    }

    public String getRecentEvents() {
        return pref.getString("oa_diag_events", "");
    }

}
