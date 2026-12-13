package com.example.focus_fin

import android.app.Notification
import android.content.ComponentName
import android.os.Build
import android.os.SystemClock
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Notification path (despite the name, this is a NotificationListenerService).
 * Catches SMS and RCS messages from the phone's SMS app notification. Works
 * alongside SmsReceiver; SmsStore's duplicate check makes sure an SMS caught
 * by both is only handled once. All filtering is in SmsPipeline.
 */
class SmsBroadcastReceiver : NotificationListenerService() {

    companion object {
        private val KNOWN_SMS_PACKAGES = setOf(
            "com.google.android.apps.messaging",
            "com.samsung.android.messaging",
            "com.android.mms",
            "com.android.messaging",
            "com.oneplus.mms",
            "com.miui.smsextra",
            "com.coloros.mms",
            "com.oplus.mms",
            "com.realme.mms",
            "com.vivo.mms",
            "com.huawei.message",
            "com.motorola.messaging",
            "com.sonyericsson.conversations",
            "com.asus.message",
            "com.nothing.messaging"
        )
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        NativeSmsLog.add(applicationContext, "Notification listener connected")
    }

    // Android (or a battery saver) can unbind the listener; ask to come back.
    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        NativeSmsLog.add(applicationContext, "Notification listener disconnected, asking Android to reconnect")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            requestRebind(ComponentName(this, SmsBroadcastReceiver::class.java))
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val startedAt = SystemClock.elapsedRealtime()
        val packageName = sbn.packageName
        val defaultSmsApp = try { Telephony.Sms.getDefaultSmsPackage(applicationContext) } catch (_: Exception) { null }
        if (packageName != defaultSmsApp && packageName !in KNOWN_SMS_PACKAGES) return

        val notification = sbn.notification
        // Group summaries repeat a message that already had its own notification.
        if (notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return

        val extras = notification.extras
        val sender = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: "Unknown"
        // The big text holds the full SMS; the normal text can be cut short.
        val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""

        NativeSmsLog.add(applicationContext, "Notification from $sender via $packageName")
        if (body.isBlank() || sbn.isOngoing) {
            NativeSmsLog.add(applicationContext, "Skipped notification from $sender: no message text")
            return
        }
        SmsPipeline.handle(applicationContext, sender, body, sbn.postTime,
            SmsPipeline.Source.NOTIFICATION, startedAt)
    }
}
