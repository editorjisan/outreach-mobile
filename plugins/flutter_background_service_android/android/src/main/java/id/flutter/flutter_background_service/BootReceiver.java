package id.flutter.flutter_background_service;

import android.annotation.SuppressLint;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

import androidx.core.content.ContextCompat;


public class BootReceiver extends BroadcastReceiver {
    @SuppressLint("WakelockTimeout")
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) return;
        String a = intent.getAction();
        boolean ok = a.equals(Intent.ACTION_MY_PACKAGE_REPLACED) || a.equals(Intent.ACTION_BOOT_COMPLETED)
                || a.equals("android.intent.action.LOCKED_BOOT_COMPLETED")
                || a.equals("android.intent.action.QUICKBOOT_POWERON") || a.equals("com.htc.intent.action.QUICKBOOT_POWERON");
        if (!ok) return;
        final Config config = new Config(context);
        if (!config.isAutoStartOnBoot()) return;
        config.recordEvent("BootReceiver (" + a.substring(a.lastIndexOf('.') + 1) + ")");
        // Watchdog chain + job first, so the engine comes back even if the direct start below is refused.
        WatchdogReceiver.enqueue(context, 15 * 1000);
        KeepAliveJob.schedule(context);
        try {
            if (config.isForeground()) {
                ContextCompat.startForegroundService(context, new Intent(context, BackgroundService.class));
            } else {
                context.startService(new Intent(context, BackgroundService.class));
            }
        } catch (Exception e) {
            e.printStackTrace();
        }
    }
}
