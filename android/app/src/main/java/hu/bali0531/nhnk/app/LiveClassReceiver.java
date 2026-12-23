package hu.bali0531.nhnk.app;

import android.appwidget.AppWidgetManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Wakes {@link LiveClassManager} at class boundaries, after boot or a clock change, and when
 * Dart rewrites the payload. Dart reaches it through home_widget's updateWidget, which sends
 * an explicit APPWIDGET_UPDATE broadcast and, unlike a MethodChannel on MainActivity, also
 * works from the Workmanager isolate.
 */
public class LiveClassReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        String action = intent.getAction();
        if (LiveClassManager.ACTION_DISMISSED.equals(action)) {
            LiveClassManager.rememberDismissed(context, intent.getStringExtra(LiveClassManager.EXTRA_PHASE));
            return;
        }
        if (LiveClassManager.ACTION_REFRESH.equals(action)
                || AppWidgetManager.ACTION_APPWIDGET_UPDATE.equals(action)
                || Intent.ACTION_BOOT_COMPLETED.equals(action)
                || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)
                || Intent.ACTION_TIME_CHANGED.equals(action)
                || Intent.ACTION_TIMEZONE_CHANGED.equals(action)
                || "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED".equals(action)) {
            LiveClassManager.refresh(context.getApplicationContext());
        }
    }
}
