package hu.bali0531.nhnk.app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.Locale;

import es.antonborri.home_widget.HomeWidgetBackgroundIntent;
import es.antonborri.home_widget.HomeWidgetPlugin;

/** What the averages and upcoming widgets share: sign-in state, snapshot reading, taps. */
final class WidgetSupport {
    static final String PREFS = "FlutterSharedPreferences";
    static final String PREFIX = "flutter.";

    private WidgetSupport() {
    }

    static boolean signedIn(SharedPreferences prefs) {
        return prefs.getLong(PREFIX + "HasLogin", 0) != 0
                || prefs.getLong(PREFIX + "ICS_HasIcsUpload", 0) != 0;
    }

    /**
     * The snapshot the app saved under {@code key}, or null when there is none yet. A snapshot that
     * belongs to another account or institution is treated as missing, like the timetable widget does.
     */
    static JSONObject snapshot(Context context, String key) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (!signedIn(prefs)) return null;
        String raw = HomeWidgetPlugin.Companion.getData(context).getString(key, null);
        if (raw == null) return null;
        try {
            JSONObject data = new JSONObject(raw);
            if (!data.optString("account").equals(prefs.getString(PREFIX + "Username", ""))
                    || !data.optString("institution").equals(prefs.getString(PREFIX + "URL", ""))) {
                return null;
            }
            return data;
        } catch (JSONException ignored) {
            return null;
        }
    }

    static boolean hungarian(JSONObject data) {
        String language = data == null ? Locale.getDefault().getLanguage()
                : data.optString("language", Locale.getDefault().getLanguage());
        return language.startsWith("hu");
    }

    /** Asks the app's background isolate to republish from its caches (same hook the timetable uses). */
    static void requestRefresh(Context context) {
        try {
            HomeWidgetBackgroundIntent.INSTANCE.getBroadcast(context, Uri.parse("nhnk://refresh")).send();
        } catch (PendingIntent.CanceledException ignored) {
        }
    }

    static PendingIntent launchApp(Context context) {
        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (launch == null) return null;
        return PendingIntent.getActivity(context, 0, launch,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    /** True for the broadcasts that should re-render every placed instance. */
    static boolean shouldRefresh(Intent intent) {
        String action = intent.getAction();
        return Intent.ACTION_BOOT_COMPLETED.equals(action)
                || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)
                || Intent.ACTION_TIME_CHANGED.equals(action)
                || Intent.ACTION_TIMEZONE_CHANGED.equals(action)
                || (AppWidgetManager.ACTION_APPWIDGET_UPDATE.equals(action)
                    && intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS) == null);
    }

    static int[] ids(Context context, Class<?> provider) {
        return AppWidgetManager.getInstance(context).getAppWidgetIds(new ComponentName(context, provider));
    }
}
