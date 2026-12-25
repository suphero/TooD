package com.example.helloblood;

import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.LocalDate;
import java.time.ZoneId;
import org.json.JSONArray;
import org.json.JSONObject;

/** Sets an alarm for each reminder Blood wrote (reminders.blood) and shows it when it rings. */
public final class Reminders extends BroadcastReceiver {
    static final String TASK = "task";
    private static final String CHANNEL = "reminders";
    private static final int MOST = 60; // as in reminders.blood

    static File file(Context c) { return new File(c.getFilesDir(), "todo.json.reminders"); }

    @Override public void onReceive(Context c, Intent i) {
        if (i.getAction() != null) { set(c); return; } // restarted, updated, or the clock or zone changed
        NotificationManager nm = c.getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_HIGH));
        String id = i.getStringExtra(TASK);
        Intent open = new Intent(c, MainActivity.class).putExtra(TASK, id)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        nm.notify(id, 0, new Notification.Builder(c, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(i.getStringExtra("title"))
            .setContentText(i.getStringExtra("about"))
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(c, id.hashCode(), open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE))
            .build());
    }

    /** Replaces every alarm with the present list. Returns how many are set. */
    static int set(Context c) {
        AlarmManager alarms = c.getSystemService(AlarmManager.class);
        for (int n = 0; n < MOST; n++) alarms.cancel(alarm(c, n, new Intent(c, Reminders.class)));
        int n = 0;
        try {
            JSONArray list = new JSONArray(new String(Files.readAllBytes(file(c).toPath()), StandardCharsets.UTF_8));
            for (int k = 0; k < list.length() && n < MOST; k++) {
                JSONObject r = list.getJSONObject(k);
                int minute = r.getInt("minute");
                long at = LocalDate.ofEpochDay(r.getLong("day")).atTime(minute / 60, minute % 60)
                    .atZone(ZoneId.systemDefault()).toInstant().toEpochMilli();
                if (at <= System.currentTimeMillis()) continue;
                PendingIntent ring = alarm(c, n++, new Intent(c, Reminders.class).putExtra(TASK, r.getString("id"))
                    .putExtra("title", r.getString("title")).putExtra("about", r.getString("about")));
                if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ring);
                } else {
                    alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ring);
                }
            }
        } catch (java.io.IOException | org.json.JSONException e) {
            android.util.Log.w("TooD", "No reminders to set: " + e);
        }
        return n;
    }

    private static PendingIntent alarm(Context c, int n, Intent i) {
        return PendingIntent.getBroadcast(c, n, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
}
