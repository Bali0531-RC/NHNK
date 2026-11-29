package hu.bali0531.nhnk.app;

import android.app.AlarmManager;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.media.AudioManager;
import android.os.Build;

import java.util.List;
import java.util.Map;

/**
 * Switches ringer/DND mode when scheduled classes start and restores the user's
 * previous ringer/interruption state when classes end.
 */
public class ClassSilenceReceiver extends BroadcastReceiver {
    public static final String ACTION_SILENCE_START = "hu.bali0531.nhnk.app.CLASS_SILENCE_START";
    public static final String ACTION_SILENCE_END = "hu.bali0531.nhnk.app.CLASS_SILENCE_END";

    private static final String PREFS_NAME = "nhnk_class_silence";
    private static final String KEY_ACTIVE = "active";
    private static final String KEY_PREV_RINGER = "prev_ringer_mode";
    private static final String KEY_PREV_FILTER = "prev_interruption_filter";
    private static final String KEY_MODE = "mode";
    private static final String KEY_SCHEDULED_COUNT = "scheduled_count";
    private static final int REQUEST_CODE_BASE = 71000;
    private static final int MAX_WINDOWS = 40;

    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        String action = intent.getAction();
        if (ACTION_SILENCE_START.equals(action)) {
            String mode = intent.getStringExtra("mode");
            applySilence(context, mode != null ? mode : "vibrate");
        } else if (ACTION_SILENCE_END.equals(action)) {
            restorePrevious(context);
        }
    }

    public static boolean hasNotificationPolicyAccess(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        return nm != null && nm.isNotificationPolicyAccessGranted();
    }

    public static boolean isCurrentlySilenced(Context context) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        return prefs.getBoolean(KEY_ACTIVE, false);
    }

    public static void applySilence(Context context, String mode) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);

        if (!prefs.getBoolean(KEY_ACTIVE, false)) {
            SharedPreferences.Editor ed = prefs.edit().putBoolean(KEY_ACTIVE, true);
            if (audio != null) {
                ed.putInt(KEY_PREV_RINGER, audio.getRingerMode());
            }
            if (nm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                ed.putInt(KEY_PREV_FILTER, nm.getCurrentInterruptionFilter());
            }
            ed.putString(KEY_MODE, mode);
            ed.apply();
        }

        if ("dnd".equals(mode)) {
            if (nm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && nm.isNotificationPolicyAccessGranted()) {
                try {
                    nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY);
                    return;
                } catch (SecurityException ignored) {
                }
            }
        }

        if (audio != null) {
            try {
                audio.setRingerMode(AudioManager.RINGER_MODE_VIBRATE);
            } catch (SecurityException ignored) {
            }
        }
    }

    public static void restorePrevious(Context context) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        if (!prefs.getBoolean(KEY_ACTIVE, false)) return;

        AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        String mode = prefs.getString(KEY_MODE, "vibrate");

        if ("dnd".equals(mode) && nm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                && nm.isNotificationPolicyAccessGranted()) {
            int prevFilter = prefs.getInt(KEY_PREV_FILTER, NotificationManager.INTERRUPTION_FILTER_ALL);
            try {
                nm.setInterruptionFilter(prevFilter);
            } catch (SecurityException ignored) {
            }
        }

        if (audio != null && prefs.contains(KEY_PREV_RINGER)) {
            int prevRinger = prefs.getInt(KEY_PREV_RINGER, AudioManager.RINGER_MODE_NORMAL);
            try {
                // Changing interruption filter might be blocked without DND policy access when returning from silent.
                if (prevRinger != AudioManager.RINGER_MODE_SILENT || hasNotificationPolicyAccess(context)) {
                    audio.setRingerMode(prevRinger);
                }
            } catch (SecurityException ignored) {
            }
        }

        prefs.edit().putBoolean(KEY_ACTIVE, false).apply();
    }

    public static void cancelAll(Context context, boolean restoreIfActive) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        int prevCount = Math.min(prefs.getInt(KEY_SCHEDULED_COUNT, MAX_WINDOWS), MAX_WINDOWS);
        if (am != null) {
            for (int i = 0; i < prevCount; i++) {
                cancelPending(context, am, ACTION_SILENCE_START, REQUEST_CODE_BASE + i * 2);
                cancelPending(context, am, ACTION_SILENCE_END, REQUEST_CODE_BASE + i * 2 + 1);
            }
        }
        prefs.edit().putInt(KEY_SCHEDULED_COUNT, 0).apply();
        if (restoreIfActive) {
            restorePrevious(context);
        }
    }

    public static void scheduleWindows(Context context, List<Map<String, Object>> windows, String mode) {
        cancelAll(context, false);
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null || windows == null) return;

        long now = System.currentTimeMillis();
        boolean activeNow = false;
        int scheduled = 0;

        for (int i = 0; i < windows.size() && scheduled < MAX_WINDOWS; i++) {
            Map<String, Object> w = windows.get(i);
            Object startObj = w.get("startEpoch");
            Object endObj = w.get("endEpoch");
            if (!(startObj instanceof Number) || !(endObj instanceof Number)) continue;
            long start = ((Number) startObj).longValue();
            long end = ((Number) endObj).longValue();
            if (end <= now || end <= start) continue;

            if (start <= now) {
                activeNow = true;
            } else {
                scheduleExactOrInexact(context, am, ACTION_SILENCE_START, mode, start, REQUEST_CODE_BASE + scheduled * 2);
            }
            scheduleExactOrInexact(context, am, ACTION_SILENCE_END, mode, end, REQUEST_CODE_BASE + scheduled * 2 + 1);
            scheduled++;
        }

        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_SCHEDULED_COUNT, scheduled)
                .apply();

        if (activeNow) {
            applySilence(context, mode);
        } else {
            restorePrevious(context);
        }
    }

    private static void scheduleExactOrInexact(
            Context context, AlarmManager am, String action, String mode, long triggerAtMs, int requestCode) {
        Intent intent = new Intent(context, ClassSilenceReceiver.class);
        intent.setAction(action);
        intent.putExtra("mode", mode);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        PendingIntent pi = PendingIntent.getBroadcast(context, requestCode, intent, flags);

        boolean canExact = true;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            canExact = am.canScheduleExactAlarms();
        }
        if (canExact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi);
                return;
            } catch (SecurityException ignored) {
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi);
        } else {
            am.set(AlarmManager.RTC_WAKEUP, triggerAtMs, pi);
        }
    }

    private static void cancelPending(Context context, AlarmManager am, String action, int requestCode) {
        Intent intent = new Intent(context, ClassSilenceReceiver.class);
        intent.setAction(action);
        int flags = PendingIntent.FLAG_NO_CREATE | PendingIntent.FLAG_IMMUTABLE;
        PendingIntent pi = PendingIntent.getBroadcast(context, requestCode, intent, flags);
        if (pi != null) {
            am.cancel(pi);
            pi.cancel();
        }
    }
}
