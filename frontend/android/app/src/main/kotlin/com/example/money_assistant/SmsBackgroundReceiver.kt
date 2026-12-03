package com.example.money_assistant

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Telephony
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

class SmsBackgroundReceiver : BroadcastReceiver() {
    private val transactionalSenderRegex = Regex("^[A-Za-z0-9]{2,3}-[A-Za-z0-9]{2,16}-S$", RegexOption.IGNORE_CASE)
    private val sensitiveAuthRegex = Regex("\\b(?:otp|one[\\s\\-]*time[\\s\\-]*password|password)\\b", RegexOption.IGNORE_CASE)

    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null || intent?.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        // If Flutter's live listener in MainActivity is already active, let it handle and notify once.
        if (MainActivity.isSmsStreamActive) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val hasNotif = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!hasNotif) return
        }

        val smsMessages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (smsMessages.isNullOrEmpty()) return

        val grouped = linkedMapOf<String, StringBuilder>()
        for (sms in smsMessages) {
            val sender = sms.displayOriginatingAddress ?: sms.originatingAddress ?: ""
            val body = sms.messageBody ?: ""
            grouped.getOrPut(sender) { StringBuilder() }.append(body)
        }

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "minimee_finance"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Money Tracker Alerts", NotificationManager.IMPORTANCE_HIGH)
            )
        }

        for ((rawSender, bodyBuilder) in grouped) {
            val sender = rawSender.trim()
            val body = bodyBuilder.toString().trim()
            if (!transactionalSenderRegex.matches(sender)) continue
            if (sensitiveAuthRegex.containsMatchIn("$sender\n$body")) continue

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val notifId = (System.currentTimeMillis() % 100000).toInt()
            val pendingIntent = PendingIntent.getActivity(
                context,
                notifId,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val preview = if (body.length > 110) body.substring(0, 110) + "..." else body
            val notification = NotificationCompat.Builder(context, channelId)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle("New Bank SMS • $sender")
                .setContentText("Tap to sync & categorize: $preview")
                .setStyle(NotificationCompat.BigTextStyle().bigText("Tap to sync & categorize:\n$preview"))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .build()

            manager.notify(notifId, notification)
        }
    }
}
