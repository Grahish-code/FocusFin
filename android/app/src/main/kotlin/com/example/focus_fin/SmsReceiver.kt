package com.example.focus_fin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Telephony

/**
 * Standard SMS path. Android wakes this receiver for every incoming SMS, even
 * when FocusFin is swiped away, usually before the SMS app shows its
 * notification. Only fast work happens here (filters, one SQLite row, start
 * the popup); the encrypted save is done later by the Flutter app.
 */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val startedAt = SystemClock.elapsedRealtime()
        val receivedAt = System.currentTimeMillis()

        val parts = try {
            Telephony.Sms.Intents.getMessagesFromIntent(intent)
        } catch (e: Exception) {
            NativeSmsLog.add(context, "SMS receiver could not read the SMS: ${e.message}")
            return
        } ?: return

        // A long SMS arrives in several parts; join them per sender.
        val bySender = linkedMapOf<String, StringBuilder>()
        for (p in parts) {
            if (p == null) continue
            val from = p.displayOriginatingAddress ?: p.originatingAddress ?: continue
            bySender.getOrPut(from) { StringBuilder() }.append(p.displayMessageBody ?: p.messageBody ?: "")
        }
        for ((sender, body) in bySender) {
            NativeSmsLog.add(context, "SMS arrived from $sender (SMS receiver)")
            SmsPipeline.handle(context, sender, body.toString(), receivedAt,
                SmsPipeline.Source.RECEIVER, startedAt)
        }
    }
}
