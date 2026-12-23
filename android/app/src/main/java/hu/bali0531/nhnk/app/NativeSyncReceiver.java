package hu.bali0531.nhnk.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;

/**
 * Carries out what a background Dart isolate asked for (see BackgroundBridge in
 * lib/background_bridge.dart). Each request is read once and removed.
 */
public class NativeSyncReceiver extends BroadcastReceiver {
    private static final String PREFS = "FlutterSharedPreferences";
    private static final String SILENCE_KEY = "flutter.NativeSync_ClassSilence";
    private static final String CALENDAR_KEY = "flutter.NativeSync_Calendar";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        Context app = context.getApplicationContext();
        SharedPreferences prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String silence = prefs.getString(SILENCE_KEY, null);
        String calendar = prefs.getString(CALENDAR_KEY, null);
        prefs.edit().remove(SILENCE_KEY).remove(CALENDAR_KEY).apply();

        if (silence != null) {
            applySilence(app, silence);
        }
        if (calendar != null) {
            PendingResult pending = goAsync();
            new Thread(() -> {
                try {
                    applyCalendar(app, calendar);
                } finally {
                    pending.finish();
                }
            }).start();
        }
    }

    private static void applySilence(Context context, String json) {
        try {
            JSONObject data = new JSONObject(json);
            if (data.optBoolean("cancel")) {
                ClassSilenceReceiver.cancelAll(context, true);
                return;
            }
            ClassSilenceReceiver.scheduleWindows(
                    context, maps(data.getJSONArray("windows")), data.optString("mode", "vibrate"));
        } catch (Exception ignored) {
        }
    }

    private static void applyCalendar(Context context, String json) {
        try {
            if (!CalendarSyncManager.hasPermission(context)) return;
            JSONObject data = new JSONObject(json);
            CalendarSyncManager.syncEvents(
                    context,
                    data.optString("displayName", "NHNK"),
                    data.getLong("windowStartMs"),
                    data.getLong("windowEndMs"),
                    maps(data.getJSONArray("events")));
        } catch (Exception ignored) {
        }
    }

    private static List<Map<String, Object>> maps(JSONArray array) throws Exception {
        List<Map<String, Object>> out = new ArrayList<>();
        for (int i = 0; i < array.length(); i++) {
            JSONObject object = array.getJSONObject(i);
            Map<String, Object> map = new HashMap<>();
            for (Iterator<String> keys = object.keys(); keys.hasNext(); ) {
                String key = keys.next();
                if (!object.isNull(key)) map.put(key, object.get(key));
            }
            out.add(map);
        }
        return out;
    }
}
