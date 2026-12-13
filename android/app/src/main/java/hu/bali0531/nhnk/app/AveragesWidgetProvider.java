package hu.bali0531.nhnk.app;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;

import org.json.JSONObject;

/** Weighted average, credit index and credits, pushed from Dart as "averages_snapshot". */
public class AveragesWidgetProvider extends AppWidgetProvider {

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
            int[] ids = WidgetSupport.ids(context, AveragesWidgetProvider.class);
            if (ids.length > 0) onUpdate(context, AppWidgetManager.getInstance(context), ids);
        }
    }

    private RemoteViews buildViews(Context context, Bundle options) {
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.widget_averages);
        android.content.SharedPreferences prefs =
                context.getSharedPreferences(WidgetSupport.PREFS, Context.MODE_PRIVATE);
        JSONObject data = WidgetSupport.snapshot(context, "averages_snapshot");
        boolean hu = WidgetSupport.hungarian(data);

        views.setTextViewText(R.id.avg_title, hu ? "Átlag és kreditek" : "Averages & credits");
        views.setViewVisibility(R.id.avg_index, View.VISIBLE);
        views.setViewVisibility(R.id.avg_credits, View.VISIBLE);

        if (!WidgetSupport.signedIn(prefs)) {
            views.setTextViewText(R.id.avg_value, "–");
            views.setTextViewText(R.id.avg_index, hu ? "Jelentkezz be az appban." : "Sign in to the app.");
            views.setViewVisibility(R.id.avg_credits, View.GONE);
        } else if (data == null) {
            views.setTextViewText(R.id.avg_value, "–");
            views.setTextViewText(R.id.avg_index, hu ? "Nyisd meg az appot az adatokért." : "Open the app to load data.");
            views.setViewVisibility(R.id.avg_credits, View.GONE);
        } else {
            String average = data.isNull("average") ? null : data.optString("average", null);
            String index = data.isNull("creditIndex") ? null : data.optString("creditIndex", null);
            views.setTextViewText(R.id.avg_value, average == null ? "–" : average);
            if (average == null) {
                views.setTextViewText(R.id.avg_index, hu ? "Még nincs jegy." : "No grades yet.");
            } else {
                views.setTextViewText(R.id.avg_index,
                        (hu ? "Kreditindex: " : "Credit index: ") + (index == null ? "–" : index));
            }
            int height = options == null ? 0 : options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0);
            if (!data.isNull("cumulativeCredits") && (height == 0 || height >= 90)) {
                views.setTextViewText(R.id.avg_credits, (hu ? "Összes kredit: " : "Total credits: ")
                        + data.optInt("cumulativeCredits"));
            } else if (data.optInt("gradedCredits", 0) > 0 && (height == 0 || height >= 90)) {
                views.setTextViewText(R.id.avg_credits, (hu ? "Kredit: " : "Credits: ")
                        + data.optInt("gradedCredits"));
            } else {
                views.setViewVisibility(R.id.avg_credits, View.GONE);
            }
        }

        PendingIntent pending = WidgetSupport.launchApp(context);
        if (pending != null) views.setOnClickPendingIntent(R.id.avg_root, pending);
        return views;
    }
}
