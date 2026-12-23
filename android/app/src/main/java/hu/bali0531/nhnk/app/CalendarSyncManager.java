package hu.bali0531.nhnk.app;

import android.Manifest;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.provider.CalendarContract;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TimeZone;

/**
 * Maintains a single dedicated local NHNK calendar in Android's CalendarProvider
 * using stable sync keys (SYNC_DATA1) and content hashes (SYNC_DATA2) so every sync
 * updates/replaces/deletes idempotently without creating duplicate events.
 */
public class CalendarSyncManager {
    private static final String ACCOUNT_NAME = "NHNK";
    private static final String ACCOUNT_TYPE = CalendarContract.ACCOUNT_TYPE_LOCAL;
    private static final String CALENDAR_INTERNAL_NAME = "nhnk_timetable";
    private static final int CALENDAR_COLOR = 0xFF00A5C7;

    private static final class ExistingRow {
        final long id;
        final String syncKey;
        final String contentHash;
        final long dtStart;

        ExistingRow(long id, String syncKey, String contentHash, long dtStart) {
            this.id = id;
            this.syncKey = syncKey;
            this.contentHash = contentHash;
            this.dtStart = dtStart;
        }
    }

    public static boolean hasPermission(Context context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        return context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED
                && context.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED;
    }

    private static Uri asSyncAdapter(Uri uri) {
        return uri.buildUpon()
                .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
                .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_NAME, ACCOUNT_NAME)
                .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_TYPE, ACCOUNT_TYPE)
                .build();
    }

    private static Long findCalendarId(ContentResolver resolver) {
        String selection = CalendarContract.Calendars.ACCOUNT_NAME + "=? AND "
                + CalendarContract.Calendars.ACCOUNT_TYPE + "=? AND "
                + CalendarContract.Calendars.NAME + "=?";
        String[] args = new String[]{ACCOUNT_NAME, ACCOUNT_TYPE, CALENDAR_INTERNAL_NAME};
        try (Cursor cursor = resolver.query(
                CalendarContract.Calendars.CONTENT_URI,
                new String[]{CalendarContract.Calendars._ID},
                selection,
                args,
                null
        )) {
            if (cursor != null && cursor.moveToFirst()) {
                return cursor.getLong(0);
            }
        }
        return null;
    }

    private static Long getOrCreateCalendarId(ContentResolver resolver, String displayName) {
        Long existing = findCalendarId(resolver);
        if (existing != null) return existing;

        ContentValues values = new ContentValues();
        values.put(CalendarContract.Calendars.ACCOUNT_NAME, ACCOUNT_NAME);
        values.put(CalendarContract.Calendars.ACCOUNT_TYPE, ACCOUNT_TYPE);
        values.put(CalendarContract.Calendars.NAME, CALENDAR_INTERNAL_NAME);
        values.put(CalendarContract.Calendars.CALENDAR_DISPLAY_NAME, displayName);
        values.put(CalendarContract.Calendars.CALENDAR_COLOR, CALENDAR_COLOR);
        values.put(CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL, CalendarContract.Calendars.CAL_ACCESS_OWNER);
        values.put(CalendarContract.Calendars.OWNER_ACCOUNT, ACCOUNT_NAME);
        values.put(CalendarContract.Calendars.VISIBLE, 1);
        values.put(CalendarContract.Calendars.SYNC_EVENTS, 1);
        values.put(CalendarContract.Calendars.CALENDAR_TIME_ZONE, TimeZone.getDefault().getID());

        Uri inserted = resolver.insert(asSyncAdapter(CalendarContract.Calendars.CONTENT_URI), values);
        if (inserted == null) return null;
        return ContentUris.parseId(inserted);
    }

    public static synchronized Map<String, Integer> syncEvents(
            Context context,
            String displayName,
            long windowStartMs,
            long windowEndMs,
            List<Map<String, Object>> desiredEvents
    ) {
        Map<String, Integer> stats = new HashMap<>();
        stats.put("inserted", 0);
        stats.put("updated", 0);
        stats.put("deleted", 0);
        stats.put("unchanged", 0);

        if (!hasPermission(context) || desiredEvents == null) {
            return stats;
        }

        ContentResolver resolver = context.getContentResolver();
        Long calendarId = getOrCreateCalendarId(resolver, displayName != null && !displayName.isEmpty() ? displayName : "NHNK");
        if (calendarId == null) {
            return stats;
        }

        Map<String, ExistingRow> existingByKey = new HashMap<>();
        int deleted = 0;

        String selection = CalendarContract.Events.CALENDAR_ID + "=? AND "
                + CalendarContract.Events.DELETED + "=0";
        String[] args = new String[]{String.valueOf(calendarId)};

        try (Cursor cursor = resolver.query(
                CalendarContract.Events.CONTENT_URI,
                new String[]{
                        CalendarContract.Events._ID,
                        CalendarContract.Events.SYNC_DATA1,
                        CalendarContract.Events.SYNC_DATA2,
                        CalendarContract.Events.DTSTART,
                },
                selection,
                args,
                null
        )) {
            while (cursor != null && cursor.moveToNext()) {
                long id = cursor.getLong(0);
                String syncKey = cursor.isNull(1) ? "" : cursor.getString(1);
                String syncHash = cursor.isNull(2) ? "" : cursor.getString(2);
                long dtStart = cursor.isNull(3) ? 0L : cursor.getLong(3);

                // Every event of ours carries a key. One without is something the
                // user added to this calendar themselves: not ours to delete.
                if (syncKey == null || syncKey.isEmpty()) continue;

                if (existingByKey.containsKey(syncKey)) {
                    // Remove duplicate rows sharing the same sync key immediately.
                    resolver.delete(asSyncAdapter(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id)), null, null);
                    deleted++;
                } else {
                    existingByKey.put(syncKey, new ExistingRow(id, syncKey, syncHash, dtStart));
                }
            }
        }

        int inserted = 0;
        int updated = 0;
        int unchanged = 0;
        String tzId = TimeZone.getDefault().getID();

        for (Map<String, Object> item : desiredEvents) {
            String syncKey = strVal(item.get("syncKey"));
            String contentHash = strVal(item.get("contentHash"));
            String title = strVal(item.get("title"));
            String location = strVal(item.get("location"));
            String description = strVal(item.get("description"));
            long startEpoch = numVal(item.get("startEpoch"));
            long endEpoch = numVal(item.get("endEpoch"));
            if (syncKey.isEmpty() || endEpoch <= startEpoch) continue;

            ExistingRow prev = existingByKey.remove(syncKey);
            if (prev != null && contentHash.equals(prev.contentHash)) {
                unchanged++;
                continue;
            }

            ContentValues values = new ContentValues();
            values.put(CalendarContract.Events.CALENDAR_ID, calendarId);
            values.put(CalendarContract.Events.TITLE, title);
            values.put(CalendarContract.Events.EVENT_LOCATION, location);
            values.put(CalendarContract.Events.DESCRIPTION, description);
            values.put(CalendarContract.Events.DTSTART, startEpoch);
            values.put(CalendarContract.Events.DTEND, endEpoch);
            values.put(CalendarContract.Events.EVENT_TIMEZONE, tzId);
            values.put(CalendarContract.Events.SYNC_DATA1, syncKey);
            values.put(CalendarContract.Events.SYNC_DATA2, contentHash);

            if (prev != null) {
                resolver.update(
                        asSyncAdapter(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, prev.id)),
                        values,
                        null,
                        null
                );
                updated++;
            } else {
                resolver.insert(asSyncAdapter(CalendarContract.Events.CONTENT_URI), values);
                inserted++;
            }
        }

        for (ExistingRow stale : existingByKey.values()) {
            if (stale.dtStart >= windowStartMs && stale.dtStart <= windowEndMs) {
                resolver.delete(
                        asSyncAdapter(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, stale.id)),
                        null,
                        null
                );
                deleted++;
            }
        }

        stats.put("inserted", inserted);
        stats.put("updated", updated);
        stats.put("deleted", deleted);
        stats.put("unchanged", unchanged);
        return stats;
    }

    public static synchronized boolean clearCalendar(Context context) {
        if (!hasPermission(context)) return false;
        ContentResolver resolver = context.getContentResolver();
        Long calendarId = findCalendarId(resolver);
        if (calendarId == null) return true;
        resolver.delete(
                asSyncAdapter(ContentUris.withAppendedId(CalendarContract.Calendars.CONTENT_URI, calendarId)),
                null,
                null
        );
        return true;
    }

    private static String strVal(Object v) {
        return v == null ? "" : v.toString();
    }

    private static long numVal(Object v) {
        return v instanceof Number ? ((Number) v).longValue() : 0L;
    }
}
