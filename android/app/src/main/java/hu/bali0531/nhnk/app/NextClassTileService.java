package hu.bali0531.nhnk.app;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

import androidx.annotation.RequiresApi;

import java.util.Calendar;

/**
 * Quick Settings tile showing the running or next class. Tapping it toggles class silence
 * when that feature is on in Settings, otherwise it opens the app. Disabled in the manifest;
 * {@link LiveClassManager} enables it only while its Settings toggle is on.
 */
@RequiresApi(api = Build.VERSION_CODES.N)
public class NextClassTileService extends TileService {
    private static final String PREFS = "FlutterSharedPreferences";
    private static final String PREFIX = "flutter.";

    @Override
    public void onStartListening() {
        super.onStartListening();
        render();
    }

    @Override
    public void onClick() {
        super.onClick();
        SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (silenceFeatureOn(prefs)) {
            Context app = getApplicationContext();
            if (ClassSilenceReceiver.isCurrentlySilenced(app)) {
                ClassSilenceReceiver.restorePrevious(app);
            } else {
                String mode = prefs.getString(PREFIX + "SETTING_ClassSilenceMode", "vibrate");
                ClassSilenceReceiver.silenceByHand(app, mode != null ? mode : "vibrate");
            }
            render();
            return;
        }
        openApp();
    }

    private static boolean silenceFeatureOn(SharedPreferences prefs) {
        return prefs.getLong(PREFIX + "SETTING_ClassSilenceEnabled", 0) != 0;
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    @SuppressWarnings("deprecation")
    private void openApp() {
        Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
        if (launch == null) return;
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startActivityAndCollapse(PendingIntent.getActivity(this, 0, launch,
                        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
            } else {
                startActivityAndCollapse(launch);
            }
        } catch (Exception ignored) {
        }
    }

    private void render() {
        Tile tile = getQsTile();
        if (tile == null) return;
        LiveClassManager.State state = LiveClassManager.readState(this);
        boolean hu = state.hungarian;
        long now = System.currentTimeMillis();
        LiveClassManager.Slot slot = LiveClassManager.upcoming(state, now);

        String label;
        String subtitle;
        if (slot == null) {
            label = hu ? "Nincs következő óra" : "No upcoming class";
            subtitle = "NHNK";
        } else {
            label = slot.title;
            boolean running = slot.start <= now;
            StringBuilder sub = new StringBuilder();
            if (running) {
                sub.append(hu ? LiveClassManager.clock(slot.end) + "-ig" : "until " + LiveClassManager.clock(slot.end));
            } else {
                String day = dayLabel(slot.start, now, hu);
                if (day != null) sub.append(day).append(' ');
                sub.append(LiveClassManager.clock(slot.start));
            }
            if (LiveClassManager.hasRoom(slot.room)) sub.append(" · ").append(slot.room);
            subtitle = sub.toString();
        }

        SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        int stateValue;
        if (silenceFeatureOn(prefs)) {
            stateValue = ClassSilenceReceiver.isCurrentlySilenced(getApplicationContext())
                    ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE;
        } else {
            stateValue = slot != null && slot.start <= now ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE;
        }

        tile.setIcon(Icon.createWithResource(this, R.drawable.ic_stat_nhnk));
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.setLabel(label);
            tile.setSubtitle(subtitle);
        } else {
            tile.setLabel(slot == null ? label : label + "\n" + subtitle);
        }
        tile.setState(stateValue);
        tile.updateTile();
    }

    /** Null for today, otherwise "Holnap"/"Tomorrow" or a short weekday. */
    private static String dayLabel(long start, long now, boolean hu) {
        if (LiveClassManager.sameDay(start, now)) return null;
        Calendar tomorrow = Calendar.getInstance();
        tomorrow.setTimeInMillis(now);
        tomorrow.add(Calendar.DAY_OF_MONTH, 1);
        if (LiveClassManager.sameDay(start, tomorrow.getTimeInMillis())) return hu ? "Holnap" : "Tomorrow";
        Calendar c = Calendar.getInstance();
        c.setTimeInMillis(start);
        String[] huDays = {"V", "H", "K", "Sze", "Cs", "P", "Szo"};
        String[] enDays = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
        int idx = c.get(Calendar.DAY_OF_WEEK) - 1;
        return hu ? huDays[idx] : enDays[idx];
    }
}
