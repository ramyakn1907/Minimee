package com.example.money_assistant

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONArray
import org.json.JSONObject

/** Keeps planner reminders in AlarmManager so they fire while the app is closed. */
object ReminderScheduler {
    private const val PREFS = "minimee_reminders"
    private const val KEY = "items"

    /** Replaces the scheduled set with [items] (maps of key, at, title, body). */
    fun replace(context: Context, items: List<Map<String, Any?>>) {
        val now = System.currentTimeMillis()
        val old = load(context)
        // Alarms already due are left alone so a late one is not lost.
        for (i in 0 until old.length()) {
            val item = old.getJSONObject(i)
            if (item.getLong("at") > now) cancel(context, item.getString("key"))
        }
        val saved = JSONArray()
        for (item in items) {
            saved.put(JSONObject(item))
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY, saved.toString()).apply()
        restore(context)
    }

    /** Sets alarms for every saved reminder still in the future. */
    fun restore(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()
        val now = System.currentTimeMillis()
        val items = load(context)
        for (i in 0 until items.length()) {
            val item = items.getJSONObject(i)
            val at = item.getLong("at")
            if (at <= now) continue
            val key = item.getString("key")
            val intent = alarmIntent(context, key)
                .putExtra("title", item.optString("title"))
                .putExtra("body", item.optString("body"))
            val pending = PendingIntent.getBroadcast(
                context, key.hashCode(), intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            if (exact) {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
            } else {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
            }
        }
    }

    // The data URI makes each reminder's PendingIntent distinct.
    private fun alarmIntent(context: Context, key: String): Intent =
        Intent(context, ReminderReceiver::class.java)
            .setData(Uri.parse("minimee://reminder/" + Uri.encode(key)))

    private fun cancel(context: Context, key: String) {
        val pending = PendingIntent.getBroadcast(
            context, key.hashCode(), alarmIntent(context, key),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        ) ?: return
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pending)
        pending.cancel()
    }

    private fun load(context: Context): JSONArray {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
        return try {
            JSONArray(raw ?: "[]")
        } catch (_: Exception) {
            JSONArray()
        }
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        val channelId = "minimee_reminders"
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Reminders & Check-ins", NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val id = intent.dataString.hashCode()
        val open = PendingIntent.getActivity(
            context, id,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val body = intent.getStringExtra("body") ?: ""
        manager.notify(
            id,
            NotificationCompat.Builder(context, channelId)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle(intent.getStringExtra("title") ?: "Minimee")
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(open)
                .build()
        )
    }
}

/** Android drops alarms on reboot and app update; put them back. */
class ReminderRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ReminderScheduler.restore(context)
    }
}
