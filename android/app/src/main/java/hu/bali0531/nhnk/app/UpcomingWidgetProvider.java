package hu.bali0531.nhnk.app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.Calendar;
import java.util.Locale;

/** Next exams, deadlines and manual ZHs, pushed from Dart as "upcoming_snapshot". */
public class UpcomingWidgetProvider extends AppWidgetProvider {

    private static final int[] ROW = {R.id.up_row_0, R.id.up_row_1, R.id.up_row_2, R.id.up_row_3, R.id.up_row_4};
    private static final int[] DATE = {R.id.up_date_0, R.id.up_date_1, R.id.up_date_2, R.id.up_date_3, R.id.up_date_4};
    private static final int[] TITLE = {R.id.up_title_0, R.id.up_title_1, R.id.up_title_2, R.id.up_title_3, R.id.up_title_4};
    private static final int[] COUNT = {R.id.up_count_0, R.id.up_count_1, R.id.up_count_2, R.id.up_count_3, R.id.up_count_4};

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) {
            manager.updateAppWidget(id, buildViews(context, manager.getAppWidgetOptions(id)));
        }
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id, Bundle options) {
        manager.updateAppWidget(id, buildViews(context, options));
    }

    @Override
    public void onEnabled(Context context) {
        super.onEnabled(context);
        WidgetSupport.requestRefresh(context);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        super.onReceive(context, intent);
        if (WidgetSupport.shouldRefresh(intent)) {
            int[] ids = WidgetSupport.ids(context, UpcomingWidgetProvider.class);
            if (ids.length > 0) onUpdate(context, AppWidgetManager.getInstance(context), ids);
        }
    }

    private RemoteViews buildViews(Context context, Bundle options) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_upcoming);
        android.content.SharedPreferences prefs =
                context.getSharedPreferences(WidgetSupport.PREFS, Context.MODE_PRIVATE);
        JSONObject data = WidgetSupport.snapshot(context, "upcoming_snapshot");
        boolean hu = WidgetSupport.hungarian(data);

        views.setTextViewText(R.id.up_title, hu ? "Közelgő" : "Upcoming");
        views.setViewVisibility(R.id.up_body, View.GONE);
        views.setViewVisibility(R.id.up_more, View.GONE);
        for (int row : ROW) views.setViewVisibility(row, View.GONE);

        long now = System.currentTimeMillis();
        JSONArray items = data == null ? null : data.optJSONArray("items");
        int fit = rowsThatFit(context, options);
        int shown = 0;
        int future = 0;
        if (items != null) {
            for (int i = 0; i < items.length(); i++) {
                JSONObject item = items.optJSONObject(i);
                // Dropping what has already passed keeps the list right between app refreshes.
                if (item == null || item.optLong("when", 0) <= now) continue;
                future++;
                if (shown >= fit || shown >= ROW.length) continue;
                long when = item.optLong("when");
                Calendar c = Calendar.getInstance();
                c.setTimeInMillis(when);
                String time = (c.get(Calendar.HOUR_OF_DAY) == 0 && c.get(Calendar.MINUTE) == 0) ? ""
                        : String.format(Locale.US, "%02d:%02d ", c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE));
                views.setTextViewText(DATE[shown], String.format(Locale.US, "%02d.%02d.",
                        c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH)));
                views.setTextViewText(TITLE[shown], time + item.optString("title"));
                // Minutes left would go stale between redraws; the time is in the title.
                Calendar today = Calendar.getInstance();
                boolean sameDay = c.get(Calendar.YEAR) == today.get(Calendar.YEAR)
                        && c.get(Calendar.DAY_OF_YEAR) == today.get(Calendar.DAY_OF_YEAR);
                views.setTextViewText(COUNT[shown], sameDay ? (hu ? "ma" : "today") : countdown(when, now, hu));
                views.setViewVisibility(ROW[shown], View.VISIBLE);
                shown++;
            }
        }

        if (!WidgetSupport.signedIn(prefs)) {
            showBody(views, hu ? "Jelentkezz be az appban." : "Sign in to the app.");
        } else if (data == null) {
            showBody(views, hu ? "Nyisd meg az appot az adatokért." : "Open the app to load data.");
        } else if (future == 0) {
            showBody(views, hu ? "Semmi sem vár rád: nincs közelgő vizsga vagy határidő."
                    : "Nothing coming up: no exams or deadlines.");
        } else if (future > shown) {
            views.setTextViewText(R.id.up_more, hu ? "+" + (future - shown) + " további" : "+" + (future - shown) + " more");
            views.setViewVisibility(R.id.up_more, View.VISIBLE);
        }

        PendingIntent pending = WidgetSupport.launchApp(context);
        if (pending != null) views.setOnClickPendingIntent(R.id.up_root, pending);
        return views;
    }

    private void showBody(RemoteViews views, String text) {
        views.setTextViewText(R.id.up_body, text);
        views.setViewVisibility(R.id.up_body, View.VISIBLE);
    }

    /** Same rules as HomeWidgets.countdownText on the Dart side. */
    static String countdown(long when, long now, boolean hu) {
        long diff = when - now;
        if (diff <= 0) return hu ? "most" : "now";
        Calendar w = Calendar.getInstance();
        w.setTimeInMillis(when);
        Calendar n = Calendar.getInstance();
        n.setTimeInMillis(now);
        w.set(Calendar.HOUR_OF_DAY, 12);
        n.set(Calendar.HOUR_OF_DAY, 12);
        long days = Math.round((w.getTimeInMillis() - n.getTimeInMillis()) / 86400000.0);
        if (days <= 0) {
            long minutes = diff / 60000L;
            if (minutes < 60) {
                if (minutes < 1) minutes = 1;
                return hu ? minutes + " perc" : minutes + " min";
            }
            long hours = diff / 3600000L;
            return hu ? hours + " óra" : hours + " h";
        }
        if (days == 1) return hu ? "holnap" : "tomorrow";
        return hu ? days + " nap" : days + " days";
    }

    /** RemoteViews cannot measure text, so the room under the header is estimated from the widget size. */
    private int rowsThatFit(Context context, Bundle options) {
        float fontScale = context.getResources().getConfiguration().fontScale;
        boolean portrait = context.getResources().getConfiguration().orientation
                == android.content.res.Configuration.ORIENTATION_PORTRAIT;
        int height = options == null ? 0 : options.getInt(portrait
                ? AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT
                : AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0);
        if (height <= 0) height = 110;
        float header = 13 * fontScale * 1.35f;
        float rowHeight = 4 + 12 * fontScale * 1.35f;
        // padding (24) + header + gap (6) + room for the "+N more" line (16)
        float available = height - 24 - header - 6 - 16;
        return Math.max((int) (available / rowHeight), 1);
    }
}
