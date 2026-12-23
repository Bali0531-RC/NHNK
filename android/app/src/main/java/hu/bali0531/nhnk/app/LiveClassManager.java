package hu.bali0531.nhnk.app;

import android.Manifest;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.service.quicksettings.TileService;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/**
 * Drives the "current class" notification and the next-class Quick Settings tile from the
 * class list Dart writes to SharedPreferences (lib/live_class.dart, key LiveClassPayload).
 *
 * Nothing here polls. The notification is posted once per phase (10 minutes before a class,
 * then at its start) with a counting-down chronometer, an exact alarm wakes it at the next
 * boundary, and while a class runs one inexact alarm every 15 minutes nudges the progress bar.
 */
public final class LiveClassManager {
    public static final String ACTION_REFRESH = "hu.bali0531.nhnk.app.LIVE_CLASS_REFRESH";

    private static final String PREFS = "FlutterSharedPreferences";
    private static final String PREFIX = "flutter.";
    private static final String PAYLOAD_KEY = PREFIX + "LiveClassPayload";
    private static final String CHANNEL_ID = "nhnk_live_class";
    private static final int NOTIFICATION_ID = 73010;
    private static final int REQUEST_BOUNDARY = 73011;
    private static final int REQUEST_TICK = 73012;
    private static final int REQUEST_DISMISS = 73013;
    static final String ACTION_DISMISSED = "hu.bali0531.nhnk.app.LIVE_CLASS_DISMISSED";
    static final String EXTRA_PHASE = "phase";
    /** Native-only file: Dart never reads it. */
    private static final String DISMISS_PREFS = "nhnk_live_class_state";
    private static final long MINUTE = 60_000L;
    private static final long TICK_MS = 15 * MINUTE;
    /** Not yet public in the API 36 SDK; the same key NotificationCompat writes. */
    private static final String EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing";

    private LiveClassManager() {
    }

    static final class Slot {
        final long start;
        final long end;
        final String title;
        final String room;

        Slot(long start, long end, String title, String room) {
            this.start = start;
            this.end = end;
            this.title = title;
            this.room = room;
        }
    }

    static final class State {
        boolean notification;
        boolean tile;
        boolean hungarian;
        long leadMs = 10 * MINUTE;
        final List<Slot> slots = new ArrayList<>();
    }

    /** Reads the payload, or an all-off state when signed out or written for another account. */
    static State readState(Context context) {
        State state = new State();
        state.hungarian = Locale.getDefault().getLanguage().startsWith("hu");
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String raw = prefs.getString(PAYLOAD_KEY, null);
        if (raw == null) return state;
        try {
            JSONObject data = new JSONObject(raw);
            state.hungarian = data.optString("language", Locale.getDefault().getLanguage()).startsWith("hu");
            boolean signedIn = prefs.getLong(PREFIX + "HasLogin", 0) != 0
                    || prefs.getLong(PREFIX + "ICS_HasIcsUpload", 0) != 0;
            if (!signedIn
                    || !data.optString("account").equals(prefs.getString(PREFIX + "Username", ""))
                    || !data.optString("institution").equals(prefs.getString(PREFIX + "URL", ""))) {
                return state;
            }
            state.notification = data.optBoolean("notification", false);
            state.tile = data.optBoolean("tile", false);
            state.leadMs = Math.max(0, data.optInt("leadMinutes", 10)) * MINUTE;
            JSONArray classes = data.optJSONArray("classes");
            if (classes != null) {
                for (int i = 0; i < classes.length(); i++) {
                    JSONObject c = classes.optJSONObject(i);
                    if (c == null) continue;
                    long start = c.optLong("start", 0);
                    long end = c.optLong("end", 0);
                    if (start <= 0 || end <= start) continue;
                    state.slots.add(new Slot(start, end, c.optString("title", ""), c.optString("room", "")));
                }
            }
            Collections.sort(state.slots, (a, b) -> Long.compare(a.start, b.start));
        } catch (JSONException ignored) {
            // A broken payload is treated like no payload until Dart writes the next one.
        }
        return state;
    }

    /** The class to show in the notification: running now, or starting within the lead time. */
    static Slot current(State state, long now) {
        for (Slot s : state.slots) {
            if (s.start - state.leadMs <= now && now < s.end) return s;
        }
        return null;
    }

    /** The class after [slot] on the same day, skipping ones wholly inside it. */
    static Slot nextSameDay(State state, Slot slot) {
        for (Slot s : state.slots) {
            if (s.start <= slot.start) continue;
            if (s.start < slot.end && s.end <= slot.end) continue;
            return sameDay(s.start, slot.start) ? s : null;
        }
        return null;
    }

    /** First class not yet over: the running one if any, otherwise the next one. */
    static Slot upcoming(State state, long now) {
        for (Slot s : state.slots) {
            if (s.end > now) return s;
        }
        return null;
    }

    /** Re-reads the payload and brings the notification, alarms and tile in line with it. */
    public static void refresh(Context context) {
        State state = readState(context);
        // From the setting, not the payload: an account switch empties the payload for a
        // moment, and a disabled tile drops out of the Quick Settings panel.
        setTileEnabled(context, context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getLong(PREFIX + "SETTING_NextClassTile", 0) != 0);
        if (state.tile) {
            try {
                TileService.requestListeningState(context, tileComponent(context));
            } catch (Exception ignored) {
                // Only a hint to the system UI; the tile refreshes itself when shown anyway.
            }
        }

        if (!state.notification) {
            cancel(context);
            return;
        }

        long now = System.currentTimeMillis();
        Slot shown = current(state, now);
        if (shown != null) {
            post(context, state, shown, now);
        } else {
            cancelNotification(context);
        }
        scheduleAlarms(context, state, shown, now);
    }

    static void rememberDismissed(Context context, String phase) {
        context.getSharedPreferences(DISMISS_PREFS, Context.MODE_PRIVATE)
                .edit().putString(EXTRA_PHASE, phase).apply();
    }

    public static void cancel(Context context) {
        cancelNotification(context);
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        am.cancel(alarmIntent(context, REQUEST_BOUNDARY));
        am.cancel(alarmIntent(context, REQUEST_TICK));
    }

    private static void cancelNotification(Context context) {
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null) nm.cancel(NOTIFICATION_ID);
    }

    private static PendingIntent alarmIntent(Context context, int requestCode) {
        Intent intent = new Intent(context, LiveClassReceiver.class).setAction(ACTION_REFRESH);
        return PendingIntent.getBroadcast(context, requestCode, intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    private static void scheduleAlarms(Context context, State state, Slot shown, long now) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;

        long boundary = Long.MAX_VALUE;
        for (Slot s : state.slots) {
            long[] points = {s.start - state.leadMs, s.start, s.end};
            for (long p : points) {
                if (p > now && p < boundary) boundary = p;
            }
        }
        PendingIntent boundaryPi = alarmIntent(context, REQUEST_BOUNDARY);
        if (boundary == Long.MAX_VALUE) {
            am.cancel(boundaryPi);
        } else {
            setExactOrInexact(am, boundary + 500L, boundaryPi);
        }

        // Progress only moves while a class is running, and a quarter-hour step is plenty:
        // the countdown itself is a chronometer the system ticks for free.
        PendingIntent tickPi = alarmIntent(context, REQUEST_TICK);
        if (shown != null && shown.start <= now && now + TICK_MS < shown.end) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                am.setAndAllowWhileIdle(AlarmManager.RTC, now + TICK_MS, tickPi);
            } else {
                am.set(AlarmManager.RTC, now + TICK_MS, tickPi);
            }
        } else {
            am.cancel(tickPi);
        }
    }

    private static void setExactOrInexact(AlarmManager am, long at, PendingIntent pi) {
        boolean exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms();
        if (exact && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi);
                return;
            } catch (SecurityException ignored) {
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi);
        } else {
            am.set(AlarmManager.RTC_WAKEUP, at, pi);
        }
    }

    private static void ensureChannel(Context context, NotificationManager nm, boolean hungarian) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID,
                hungarian ? "Aktuális óra" : "Current class",
                NotificationManager.IMPORTANCE_LOW);
        channel.setDescription(hungarian
                ? "Folyamatos értesítés az épp zajló óráról"
                : "Ongoing notification about the class in progress");
        channel.setShowBadge(false);
        channel.enableVibration(false);
        channel.setSound(null, null);
        nm.createNotificationChannel(channel);
    }

    static String clock(long epochMs) {
        Calendar c = Calendar.getInstance();
        c.setTimeInMillis(epochMs);
        return String.format(Locale.getDefault(), "%02d:%02d",
                c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE));
    }

    static boolean sameDay(long a, long b) {
        Calendar ca = Calendar.getInstance();
        ca.setTimeInMillis(a);
        Calendar cb = Calendar.getInstance();
        cb.setTimeInMillis(b);
        return ca.get(Calendar.YEAR) == cb.get(Calendar.YEAR)
                && ca.get(Calendar.DAY_OF_YEAR) == cb.get(Calendar.DAY_OF_YEAR);
    }

    static boolean hasRoom(String room) {
        return room != null && !room.trim().isEmpty() && !"NULL".equals(room);
    }

    @SuppressWarnings("deprecation")
    private static void post(Context context, State state, Slot slot, long now) {
        NotificationManager nm = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        boolean hu = state.hungarian;
        ensureChannel(context, nm, hu);

        boolean running = slot.start <= now;
        // Swiped away (allowed from Android 14): stay away until the class starts,
        // and after that until the next one.
        String phase = slot.start + (running ? ":running" : ":before");
        if (phase.equals(context.getSharedPreferences(DISMISS_PREFS, Context.MODE_PRIVATE)
                .getString(EXTRA_PHASE, null))) {
            return;
        }
        // The live countdown is the chronometer; the text only carries times that never go stale.
        String when = running
                ? (hu ? clock(slot.end) + "-ig" : "until " + clock(slot.end))
                : (hu ? "kezdés " + clock(slot.start) : "starts " + clock(slot.start));
        String text = hasRoom(slot.room) ? slot.room + " · " + when : when;

        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, CHANNEL_ID)
                : new Notification.Builder(context).setPriority(Notification.PRIORITY_LOW);
        b.setSmallIcon(R.drawable.ic_stat_nhnk)
                .setContentTitle(slot.title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(true)
                .setWhen(running ? slot.end : slot.start)
                .setCategory(Notification.CATEGORY_EVENT)
                .setVisibility(Notification.VISIBILITY_PUBLIC);
        b.setUsesChronometer(true).setChronometerCountDown(true);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Clears itself at the end of the class even if the end alarm runs late.
            b.setTimeoutAfter(Math.max(slot.end - now, MINUTE));
        }

        Slot next = nextSameDay(state, slot);
        if (next != null) {
            StringBuilder sub = new StringBuilder(hu ? "Következő: " : "Next: ")
                    .append(next.title).append(' ').append(clock(next.start));
            if (hasRoom(next.room)) sub.append(", ").append(next.room);
            b.setSubText(sub.toString());
        }

        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (launch != null) {
            b.setContentIntent(PendingIntent.getActivity(context, NOTIFICATION_ID, launch,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
        }

        Intent dismissed = new Intent(context, LiveClassReceiver.class)
                .setAction(ACTION_DISMISSED)
                .putExtra(EXTRA_PHASE, phase);
        b.setDeleteIntent(PendingIntent.getBroadcast(context, REQUEST_DISMISS, dismissed,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        int total = (int) Math.max(1, (slot.end - slot.start) / MINUTE);
        int done = running ? (int) Math.min(total, Math.max(0, (now - slot.start) / MINUTE)) : 0;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            Notification.ProgressStyle style = new Notification.ProgressStyle()
                    .setStyledByProgress(true)
                    .setProgressSegments(Collections.singletonList(new Notification.ProgressStyle.Segment(total)))
                    .setProgress(done);
            b.setStyle(style);
            // Asks for Live Update treatment (status bar chip, top of the shade). The system
            // decides; without it this is still a normal ongoing notification.
            Bundle extras = new Bundle();
            extras.putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true);
            b.addExtras(extras);
        } else {
            b.setProgress(total, done, false);
        }

        try {
            nm.notify(NOTIFICATION_ID, b.build());
        } catch (SecurityException ignored) {
        }
    }

    private static ComponentName tileComponent(Context context) {
        return new ComponentName(context, NextClassTileService.class);
    }

    private static void setTileEnabled(Context context, boolean enabled) {
        PackageManager pm = context.getPackageManager();
        ComponentName tile = tileComponent(context);
        int wanted = enabled
                ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                : PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
        try {
            if (pm.getComponentEnabledSetting(tile) != wanted) {
                pm.setComponentEnabledSetting(tile, wanted, PackageManager.DONT_KILL_APP);
            }
        } catch (Exception ignored) {
        }
    }
}
