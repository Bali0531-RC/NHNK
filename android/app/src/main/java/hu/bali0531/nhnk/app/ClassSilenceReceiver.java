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

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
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
    /** The windows last scheduled, so a reboot or clock change can re-arm them. */
    private static final String KEY_WINDOWS = "windows_json";
    private static final String KEY_WINDOWS_MODE = "windows_mode";
    /** Start of the class this receiver last silenced for. A re-sync during that
     *  class leaves the phone as the user has it (they may have unmuted it). */
    private static final String KEY_SILENCED_WINDOW = "silenced_window_start";
    /** The mode that class was silenced with: switching vibrate/DND mid-class applies. */
    private static final String KEY_SILENCED_MODE = "silenced_window_mode";
    /** Set while silenced from the Quick Settings tile rather than for a class. */
    private static final String KEY_MANUAL = "manual";
    private static final int REQUEST_CODE_BASE = 71000;
    private static final int MAX_WINDOWS = 40;

    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        String action = intent.getAction();
        if (ACTION_SILENCE_START.equals(action)) {
            String mode = intent.getStringExtra("mode");
            applySilence(context, mode != null ? mode : "vibrate");
            markSilenced(context, intent.getLongExtra("windowStart", 0L), mode != null ? mode : "vibrate");
        } else if (ACTION_SILENCE_END.equals(action)) {
            restorePrevious(context);
        } else if (Intent.ACTION_BOOT_COMPLETED.equals(action)
                || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)
                || Intent.ACTION_TIME_CHANGED.equals(action)
                || Intent.ACTION_TIMEZONE_CHANGED.equals(action)
                || "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED".equals(action)) {
            // Alarms do not survive a reboot. Without this, a reboot during a class
            // lost the END alarm and left the phone on vibrate or DND indefinitely.
            rearmFromSaved(context, Intent.ACTION_BOOT_COMPLETED.equals(action));
        }
    }

    private static void markSilenced(Context context, long windowStart, String mode) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putLong(KEY_SILENCED_WINDOW, windowStart).putString(KEY_SILENCED_MODE, mode).apply();
    }

    static void rearmFromSaved(Context context, boolean afterBoot) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        String json = prefs.getString(KEY_WINDOWS, null);
        if (json == null && !afterBoot) {
            // Scheduled by a version that did not save its windows: those alarms are
            // still pending, and re-arming from nothing would cancel them (and turn
            // the ringer back on mid-class) right after the update.
            return;
        }
        String mode = prefs.getString(KEY_WINDOWS_MODE, "vibrate");
        List<Map<String, Object>> windows = new ArrayList<>();
        if (json != null) {
            try {
                JSONArray arr = new JSONArray(json);
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject o = arr.getJSONObject(i);
                    Map<String, Object> w = new HashMap<>();
                    w.put("startEpoch", o.getLong("s"));
                    w.put("endEpoch", o.getLong("e"));
                    windows.add(w);
                }
            } catch (Exception ignored) {
            }
        }
        // With nothing saved this still restores a ringer left silenced.
        scheduleWindows(context, windows, mode, false);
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
            ed.apply();
        } else if (!"dnd".equals(mode) && "dnd".equals(prefs.getString(KEY_MODE, null))) {
            // Switched from DND to vibrate mid-class: give the filter back first.
            restoreFilter(nm, prefs);
        }
        // What restorePrevious has to undo, also after a mid-class switch.
        prefs.edit().putString(KEY_MODE, mode).apply();

        if ("dnd".equals(mode)) {
            // Already on DND by the user or a schedule: nothing to add, and
            // PRIORITY could even be louder than what they chose.
            if (hadOwnDnd(prefs)) return;
            if (nm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && nm.isNotificationPolicyAccessGranted()) {
                try {
                    nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY);
                    return;
                } catch (SecurityException ignored) {
                }
            }
        }

        // A phone already on silent must not start vibrating for class.
        if (audio != null && audio.getRingerMode() != AudioManager.RINGER_MODE_SILENT) {
            try {
                audio.setRingerMode(AudioManager.RINGER_MODE_VIBRATE);
            } catch (SecurityException ignored) {
            }
        }
    }

    static void silenceByHand(Context context, String mode) {
        applySilence(context, mode);
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putBoolean(KEY_MANUAL, true).apply();
    }

    public static void restorePrevious(Context context) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        if (!prefs.getBoolean(KEY_ACTIVE, false)) return;

        AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        String mode = prefs.getString(KEY_MODE, "vibrate");

        boolean dnd = "dnd".equals(mode);
        if (dnd) {
            restoreFilter(nm, prefs);
        }

        // What was never changed is not put back: the user may have unmuted a
        // silent phone, or their own DND may have ended during the class.
        boolean untouched = dnd ? hadOwnDnd(prefs)
                : prefs.getInt(KEY_PREV_RINGER, AudioManager.RINGER_MODE_NORMAL) == AudioManager.RINGER_MODE_SILENT;

        if (!untouched && audio != null && prefs.contains(KEY_PREV_RINGER)) {
            int prevRinger = prefs.getInt(KEY_PREV_RINGER, AudioManager.RINGER_MODE_NORMAL);
            try {
                // Changing interruption filter might be blocked without DND policy access when returning from silent.
                if (prevRinger != AudioManager.RINGER_MODE_SILENT || hasNotificationPolicyAccess(context)) {
                    audio.setRingerMode(prevRinger);
                }
            } catch (SecurityException ignored) {
            }
        }

        prefs.edit().putBoolean(KEY_ACTIVE, false).remove(KEY_MANUAL).apply();
    }

    /**
     * Whether DND was already on before the class. Never from Android 15, where the
     * call drives a rule of this app's own, independent of the user's.
     */
    private static boolean hadOwnDnd(SharedPreferences prefs) {
        if (Build.VERSION.SDK_INT >= 35) return false;
        int before = prefs.getInt(KEY_PREV_FILTER, NotificationManager.INTERRUPTION_FILTER_ALL);
        return before != NotificationManager.INTERRUPTION_FILTER_ALL
                && before != NotificationManager.INTERRUPTION_FILTER_UNKNOWN;
    }

    private static void restoreFilter(NotificationManager nm, SharedPreferences prefs) {
        if (nm == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M || !nm.isNotificationPolicyAccessGranted()
                || hadOwnDnd(prefs)) {
            return;
        }
        int filter = prefs.getInt(KEY_PREV_FILTER, NotificationManager.INTERRUPTION_FILTER_ALL);
        // From Android 15 the call drives a rule owned by this app, not the phone's
        // DND: "restoring" PRIORITY would leave our own rule on. ALL releases it.
        if (Build.VERSION.SDK_INT >= 35) {
            filter = NotificationManager.INTERRUPTION_FILTER_ALL;
        }
        try {
            nm.setInterruptionFilter(filter);
        } catch (SecurityException ignored) {
        }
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
        prefs.edit().putInt(KEY_SCHEDULED_COUNT, 0).remove(KEY_WINDOWS).apply();
        if (restoreIfActive) {
            // Turned off (or logged out): turning it back on mid-class silences again.
            prefs.edit().remove(KEY_SILENCED_WINDOW).apply();
            restorePrevious(context);
        }
    }

    public static void scheduleWindows(Context context, List<Map<String, Object>> windows, String mode) {
        scheduleWindows(context, windows, mode, true);
    }

    /**
     * @param applyIfActive false when re-arming on our own (reboot, clock change):
     *     a class that is already silenced is left as the user has it now, so a time
     *     correction does not re-silence a phone they turned back on.
     */
    static void scheduleWindows(Context context, List<Map<String, Object>> windows, String mode, boolean applyIfActive) {
        cancelAll(context, false);
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null || windows == null) return;

        long now = System.currentTimeMillis();
        boolean activeNow = false;
        long activeStart = 0L;
        int scheduled = 0;
        JSONArray saved = new JSONArray();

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
                activeStart = start;
            } else {
                scheduleExactOrInexact(context, am, ACTION_SILENCE_START, mode, start, start, REQUEST_CODE_BASE + scheduled * 2);
            }
            scheduleExactOrInexact(context, am, ACTION_SILENCE_END, mode, end, start, REQUEST_CODE_BASE + scheduled * 2 + 1);
            try {
                saved.put(new JSONObject().put("s", start).put("e", end));
            } catch (Exception ignored) {
            }
            scheduled++;
        }

        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_SCHEDULED_COUNT, scheduled)
                .putString(KEY_WINDOWS, saved.toString())
                .putString(KEY_WINDOWS_MODE, mode)
                .apply();

        if (activeNow) {
            SharedPreferences p = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            // Silence once per class. Every calendar refresh re-syncs, and it used
            // to re-silence a phone the user had unmuted mid-class.
            boolean alreadyHandled = p.getLong(KEY_SILENCED_WINDOW, -1L) == activeStart
                    && mode != null && mode.equals(p.getString(KEY_SILENCED_MODE, null));
            if (!alreadyHandled && (applyIfActive || !isCurrentlySilenced(context))) {
                applySilence(context, mode);
                markSilenced(context, activeStart, mode);
            }
        } else if (!context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).getBoolean(KEY_MANUAL, false)) {
            // Not for a phone silenced by hand: every re-sync would unmute it.
            restorePrevious(context);
        }
    }

    private static void scheduleExactOrInexact(
            Context context, AlarmManager am, String action, String mode, long triggerAtMs, long windowStart, int requestCode) {
        Intent intent = new Intent(context, ClassSilenceReceiver.class);
        intent.setAction(action);
        intent.putExtra("mode", mode);
        intent.putExtra("windowStart", windowStart);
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
