package com.example.money_assistant

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Telephony
import java.io.File
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        @Volatile
        var isSmsStreamActive: Boolean = false
    }

    private val smsMethodChannel = "com.example.money_assistant/sms"
    private val smsEventChannel = "com.example.money_assistant/sms_incoming"
    private val exportMethodChannel = "com.example.money_assistant/export"
    private val notificationMethodChannel = "com.example.money_assistant/notifications"
    private val smsPermissionRequestCode = 4421
    private val notificationPermissionRequestCode = 4422
    private var pendingNotifPermissionResult: MethodChannel.Result? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var incomingReceiver: BroadcastReceiver? = null

    private fun isAllowedTransactionalSms(sender: String, body: String): Boolean =
        SmsFilter.isAllowed(sender, body)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, notificationMethodChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasNotificationPermission" -> {
                        result.success(hasNotificationPermission())
                    }
                    "requestNotificationPermission" -> {
                        if (hasNotificationPermission()) {
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            pendingNotifPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                notificationPermissionRequestCode
                            )
                        } else {
                            result.success(true)
                        }
                    }
                    "showNotification" -> {
                        val id = call.argument<Int>("id") ?: (System.currentTimeMillis() % 100000).toInt()
                        val title = call.argument<String>("title") ?: "Minimee"
                        val body = call.argument<String>("body") ?: ""
                        val channelId = call.argument<String>("channelId") ?: "minimee_finance"
                        val channelName = call.argument<String>("channelName") ?: "Money Tracker Alerts"
                        showLocalNotification(id, title, body, channelId, channelName)
                        result.success(true)
                    }
                    "scheduleReminders" -> {
                        try {
                            val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                            ReminderScheduler.replace(applicationContext, items)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("REMINDER_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, exportMethodChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "saveToDownloads") {
                    val fileName = call.argument<String>("fileName") ?: "transactions.csv"
                    val content = call.argument<String>("content") ?: ""
                    val mimeType = call.argument<String>("mimeType") ?: "text/csv"
                    try {
                        val savedPath = saveFileToDownloads(fileName, content, mimeType)
                        result.success(savedPath)
                    } catch (e: Exception) {
                        result.error("EXPORT_ERROR", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, smsMethodChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasSmsPermission" -> {
                        result.success(hasSmsPermissions())
                    }
                    "requestSmsPermission" -> {
                        if (hasSmsPermissions()) {
                            result.success(true)
                        } else {
                            pendingPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS),
                                smsPermissionRequestCode
                            )
                        }
                    }
                    "readInboxSms" -> {
                        if (!hasSmsPermissions()) {
                            result.error("PERMISSION_DENIED", "READ_SMS permission not granted", null)
                            return@setMethodCallHandler
                        }
                        val lookbackDays = call.argument<Int>("lookbackDays") ?: 14
                        val maxResults = call.argument<Int>("maxResults") ?: 100
                        val sinceMillis = call.argument<Number>("sinceMillis")?.toLong() ?: 0L
                        try {
                            val messages = readInboxSmsMessages(lookbackDays, maxResults, sinceMillis)
                            result.success(messages)
                        } catch (e: Exception) {
                            result.error("SMS_READ_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, smsEventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    unregisterIncomingReceiver()
                    if (events == null || !hasSmsPermissions()) return
                    isSmsStreamActive = true

                    incomingReceiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            if (intent?.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
                            val smsMessages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
                            if (smsMessages.isNullOrEmpty()) return

                            val grouped = linkedMapOf<String, StringBuilder>()
                            var latestTs = System.currentTimeMillis()
                            for (sms in smsMessages) {
                                val sender = sms.displayOriginatingAddress ?: sms.originatingAddress ?: ""
                                val body = sms.messageBody ?: ""
                                latestTs = sms.timestampMillis
                                grouped.getOrPut(sender) { StringBuilder() }.append(body)
                            }
                            for ((sender, bodyBuilder) in grouped) {
                                val bodyText = bodyBuilder.toString()
                                if (!isAllowedTransactionalSms(sender, bodyText)) continue
                                events.success(
                                    mapOf(
                                        "id" to "sms_live_${latestTs}_${sender.hashCode()}",
                                        "sender" to sender,
                                        "body" to bodyText,
                                        "timestamp" to latestTs.toString()
                                    )
                                )
                            }
                        }
                    }
                    val filter = IntentFilter(Telephony.Sms.Intents.SMS_RECEIVED_ACTION)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        registerReceiver(incomingReceiver, filter, Context.RECEIVER_EXPORTED)
                    } else {
                        registerReceiver(incomingReceiver, filter)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    unregisterIncomingReceiver()
                }
            })
    }

    private fun saveFileToDownloads(fileName: String, content: String, mimeType: String): String {
        val bytes = content.toByteArray(Charsets.UTF_8)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create file in Downloads")
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "Downloads/$fileName"
        } else {
            val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, fileName)
            outFile.writeBytes(bytes)
            return outFile.absolutePath
        }
    }

    private fun hasSmsPermissions(): Boolean {
        val readGranted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_SMS
        ) == PackageManager.PERMISSION_GRANTED
        val receiveGranted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECEIVE_SMS
        ) == PackageManager.PERMISSION_GRANTED
        return readGranted && receiveGranted
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun showLocalNotification(
        id: Int,
        title: String,
        body: String,
        channelId: String,
        channelName: String
    ) {
        if (!hasNotificationPermission()) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                channelName,
                NotificationManager.IMPORTANCE_HIGH
            )
            manager.createNotificationChannel(channel)
        }
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()
        manager.notify(id, notification)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == smsPermissionRequestCode) {
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        } else if (requestCode == notificationPermissionRequestCode) {
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingNotifPermissionResult?.success(granted)
            pendingNotifPermissionResult = null
        }
    }

    private fun readInboxSmsMessages(lookbackDays: Int, maxResults: Int, sinceMillis: Long = 0L): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        val lookbackCutoff = System.currentTimeMillis() - lookbackDays.toLong() * 24L * 60L * 60L * 1000L
        val cutoffMillis = if (sinceMillis > lookbackCutoff) sinceMillis else lookbackCutoff
        val projection = arrayOf(
            Telephony.Sms._ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE
        )
        val selection = "${Telephony.Sms.DATE} >= ?"
        val selectionArgs = arrayOf(cutoffMillis.toString())
        val sortOrder = "${Telephony.Sms.DATE} DESC"

        contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            sortOrder
        )?.use { cursor ->
            val idIdx = cursor.getColumnIndexOrThrow(Telephony.Sms._ID)
            val addrIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val bodyIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val dateIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.DATE)

            while (cursor.moveToNext() && out.size < maxResults) {
                val id = cursor.getString(idIdx) ?: ""
                val sender = cursor.getString(addrIdx) ?: ""
                val body = cursor.getString(bodyIdx) ?: ""
                val ts = cursor.getLong(dateIdx).toString()
                if (!isAllowedTransactionalSms(sender, body)) {
                    continue
                }
                out.add(
                    mapOf(
                        "id" to "sms_$id",
                        "sender" to sender,
                        "body" to body,
                        "timestamp" to ts
                    )
                )
            }
        }
        return out
    }

    private fun unregisterIncomingReceiver() {
        isSmsStreamActive = false
        incomingReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
            incomingReceiver = null
        }
    }

    override fun onDestroy() {
        unregisterIncomingReceiver()
        super.onDestroy()
    }
}
