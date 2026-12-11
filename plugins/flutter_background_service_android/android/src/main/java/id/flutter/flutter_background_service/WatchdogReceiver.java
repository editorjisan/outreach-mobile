package id.flutter.flutter_background_service;

import static android.content.Context.ALARM_SERVICE;
import static android.os.Build.VERSION.SDK_INT;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.util.Log;

import androidx.core.app.AlarmManagerCompat;
import androidx.core.content.ContextCompat;

/**
 * Keeps the 24/7 engine alive.
 *
 * 1. A standing chain of exact alarms (every {@link #INTERVAL_MS}, 20 s). When the engine is alive
 *    this returns in <1 ms; if an OEM kills the process without calling onTaskRemoved/onDestroy,
 *    it respawns within 20 s.
 * 2. Two fast post-swipe alarms (+2 s and +8 s) + a direct PendingIntent.getForegroundService (+3 s)
 *    triggered from both BackgroundService.onTaskRemoved and MainActivity.onDestroy.
 */
public class WatchdogReceiver extends BroadcastReceiver {
    private static final String TAG = "OA-Watchdog";
    private static final int QUEUE_REQUEST_ID = 111;
    private static final int BURST_2S_ID = 112;
    private static final int BURST_8S_ID = 113;
    private static final int DIRECT_SVC_3S_ID = 114;
    private static final String ACTION_RESPAWN = "id.flutter.background_service.RESPAWN";
    public static final int INTERVAL_MS = 60 * 1000; // 20 s woke the phone 4300x a day; OEM battery managers flagged and killed the app

    public static void enqueue(Context context) {
        enqueue(context, INTERVAL_MS);
    }

    public static void enqueue(Context context, int millis) {
        enqueueWithId(context, QUEUE_REQUEST_ID, millis);
    }

    /** Schedule +2s, +3s (direct FGS), and +8s checks right after Recents swipe / destroy. */
    public static void enqueueBurst(Context context) {
        enqueueWithId(context, BURST_2S_ID, 2000);
        enqueueWithId(context, BURST_8S_ID, 8000);
        enqueueDirectService(context, 3000);
    }

    private static void enqueueDirectService(Context context, int millis) {
        try {
            if (new Config(context).isManuallyStopped()) return;
            AlarmManager manager = (AlarmManager) context.getSystemService(ALARM_SERVICE);
            if (manager == null) return;
            Intent svc = new Intent(context, BackgroundService.class);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (SDK_INT >= Build.VERSION_CODES.S) flags |= PendingIntent.FLAG_IMMUTABLE;
            PendingIntent pi = (SDK_INT >= Build.VERSION_CODES.O)
                    ? PendingIntent.getForegroundService(context, DIRECT_SVC_3S_ID, svc, flags)
                    : PendingIntent.getService(context, DIRECT_SVC_3S_ID, svc, flags);
            long at = System.currentTimeMillis() + millis;
            boolean exactOk = SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms();
            if (exactOk) {
                AlarmManagerCompat.setExactAndAllowWhileIdle(manager, AlarmManager.RTC_WAKEUP, at, pi);
            } else {
                AlarmManagerCompat.setAndAllowWhileIdle(manager, AlarmManager.RTC_WAKEUP, at, pi);
            }
        } catch (Exception e) {
            Log.w(TAG, "enqueueDirectService failed: " + e);
        }
    }

    private static void enqueueWithId(Context context, int requestId, int millis) {
        try {
            Intent intent = new Intent(context, WatchdogReceiver.class);
            intent.setAction(ACTION_RESPAWN);
            AlarmManager manager = (AlarmManager) context.getSystemService(ALARM_SERVICE);
            if (manager == null) return;

            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (SDK_INT >= Build.VERSION_CODES.S) flags |= PendingIntent.FLAG_IMMUTABLE;
            PendingIntent pIntent = PendingIntent.getBroadcast(context, requestId, intent, flags);

            long at = System.currentTimeMillis() + millis;
            boolean exactOk = SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms();
            if (exactOk) {
                AlarmManagerCompat.setExactAndAllowWhileIdle(manager, AlarmManager.RTC_WAKEUP, at, pIntent);
            } else {
                AlarmManagerCompat.setAndAllowWhileIdle(manager, AlarmManager.RTC_WAKEUP, at, pIntent);
            }
        } catch (Exception e) {
            Log.w(TAG, "enqueue failed: " + e);
        }
    }

    public static void remove(Context context) {
        AlarmManager alarmManager = (AlarmManager) context.getSystemService(ALARM_SERVICE);
        if (alarmManager == null) return;
        int flags = PendingIntent.FLAG_CANCEL_CURRENT;
        if (SDK_INT >= Build.VERSION_CODES.S) flags |= PendingIntent.FLAG_IMMUTABLE;
        for (int id : new int[]{QUEUE_REQUEST_ID, BURST_2S_ID, BURST_8S_ID}) {
            Intent intent = new Intent(context, WatchdogReceiver.class);
            intent.setAction(ACTION_RESPAWN);
            PendingIntent pi = PendingIntent.getBroadcast(context, id, intent, flags);
            alarmManager.cancel(pi);
        }
        Intent svc = new Intent(context, BackgroundService.class);
        PendingIntent spi = (SDK_INT >= Build.VERSION_CODES.O)
                ? PendingIntent.getForegroundService(context, DIRECT_SVC_3S_ID, svc, flags)
                : PendingIntent.getService(context, DIRECT_SVC_3S_ID, svc, flags);
        alarmManager.cancel(spi);
    }

    /** Starts the service if it is not alive. Safe to call often. */
    public static void respawnIfNeeded(Context context) {
        final Config config = new Config(context);
        if (config.isManuallyStopped()) return;
        if (BackgroundService.alive) return;
        try {
            Intent serviceIntent = new Intent(context, BackgroundService.class);
            if (config.isForeground()) {
                ContextCompat.startForegroundService(context, serviceIntent);
            } else {
                context.startService(serviceIntent);
            }
            config.recordEvent("Watchdog restarted engine");
            Log.i(TAG, "engine was not running -> started again");
        } catch (Exception e) {
            config.recordEvent("Watchdog blocked: " + e.getClass().getSimpleName());
            Log.w(TAG, "could not start engine now (will retry): " + e);
            enqueueWithId(context, BURST_8S_ID, 15 * 1000);
        }
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !ACTION_RESPAWN.equals(intent.getAction())) return;
        if (new Config(context).isManuallyStopped()) return;
        // Keep the standing chain going first, so a failure below never breaks it.
        enqueue(context, INTERVAL_MS);
        respawnIfNeeded(context);
        Config.writeDiag(context);
    }
}
