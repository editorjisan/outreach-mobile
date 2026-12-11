package id.flutter.flutter_background_service;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
import android.util.Log;

/**
 * Second safety net next to the exact-alarm watchdog:
 * - periodic 15-min persisted job (survives reboot)
 * - one-shot 2-sec respawn job scheduled on task removal / destroy
 */
public class KeepAliveJob extends JobService {
    private static final int JOB_ID = 73310;
    private static final int RESPAWN_JOB_ID = 73311;

    public static void schedule(Context context) {
        try {
            JobScheduler js = (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
            if (js == null) return;
            if (js.getPendingJob(JOB_ID) != null) return;
            JobInfo job = new JobInfo.Builder(JOB_ID, new ComponentName(context, KeepAliveJob.class))
                    .setPeriodic(15 * 60 * 1000L)
                    .setPersisted(true)
                    .build();
            js.schedule(job);
        } catch (Exception e) {
            Log.w("OA-KeepAlive", "schedule failed: " + e);
        }
    }

    public static void scheduleRespawn(Context context) {
        try {
            JobScheduler js = (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
            if (js == null) return;
            JobInfo job = new JobInfo.Builder(RESPAWN_JOB_ID, new ComponentName(context, KeepAliveJob.class))
                    .setMinimumLatency(2000L)
                    .setOverrideDeadline(8000L)
                    .setPersisted(true)
                    .build();
            js.schedule(job);
        } catch (Exception e) {
            Log.w("OA-KeepAlive", "scheduleRespawn failed: " + e);
        }
    }

    public static void cancel(Context context) {
        try {
            JobScheduler js = (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
            if (js != null) {
                js.cancel(JOB_ID);
                js.cancel(RESPAWN_JOB_ID);
            }
        } catch (Exception ignored) {
        }
    }

    @Override
    public boolean onStartJob(JobParameters params) {
        WatchdogReceiver.enqueue(getApplicationContext(), WatchdogReceiver.INTERVAL_MS);
        WatchdogReceiver.respawnIfNeeded(getApplicationContext());
        return false;
    }

    @Override
    public boolean onStopJob(JobParameters params) {
        return true;
    }
}
