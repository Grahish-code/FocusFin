package com.example.focus_fin

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * One path for every bank SMS, whichever way it reached the app:
 *  - SmsReceiver (SMS_RECEIVED broadcast, usually first),
 *  - SmsBroadcastReceiver (SMS app notification, also covers RCS),
 *  - scanInbox (catch-up scan of the SMS inbox on app open and every 15 min).
 *
 * All filters run here in Kotlin, so the popup can show without waiting for
 * Flutter. Order: filters → durable row in SmsStore (also the duplicate check)
 * → popup (or hand to Flutter). The encrypted save happens afterwards.
 */
object SmsPipeline {
    private const val TAG = "SmsPipeline"
    private const val ENGINE_ID = "focusfin_sms_engine"
    private const val CHANNEL_NAME = "com.focusfin.sms/receiver"
    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY_SENDER_IDS = "flutter.selected_sender_ids"
    // {senderId: ["1234", ...]} written by bank_accounts_provider.dart
    private const val KEY_ACCOUNT_FILTER = "flutter.account_filter"
    private const val NATIVE_PREFS = "focusfin_native"
    private const val KEY_LAST_SMS_ID = "last_synced_sms_id"
    // Only SMS this fresh get a popup; older ones (found by the catch-up
    // scan) are saved uncategorized and show under "categorize" on Home.
    private const val POPUP_MAX_AGE_MS = 5 * 60 * 1000L

    enum class Source(val label: String) {
        RECEIVER("SMS receiver"), NOTIFICATION("notification"), INBOX("inbox scan")
    }

    // Same rules as account_number_extractor.dart — keep them in sync.
    private const val TAIL =
        """\.?\s*(?:no\.?|number|num\.?)?\s*(?:ending\s*(?:with|in)?|ends\s*with)?\s*[:\-#]?\s*[x*#.]*\s*(\d{3,})(?!\d)"""
    private val ACCOUNT_RE = Regex(
        """(?:\ba/c\b|\ba\.c\.|\bacct\b|\bacc\b|\baccount\b|\bac\b)""" + TAIL,
        RegexOption.IGNORE_CASE)
    private val CARD_RE = Regex("""\bcard\b""" + TAIL, RegexOption.IGNORE_CASE)
    private val MASK_RE = Regex("""(?:^|[^a-z0-9])[x*]{2,}(\d{3,6})(?!\d)""", RegexOption.IGNORE_CASE)
    private val CREDIT_CARD_RE = Regex(
        """credit\s*card|\bcr\.?\s*card\b|\bcc\s*(?:no|ending|xx)""", RegexOption.IGNORE_CASE)
    private val AMOUNT_RE = Regex("""(?:INR|Rs\.?|₹)\s*([\d,]+\.?\d*)""", RegexOption.IGNORE_CASE)
    private val CARD_WORD_RE = Regex("""(?:credit|debit)\s*card""", RegexOption.IGNORE_CASE)
    private val TYPE_WORDS = mapOf(
        "debited" to "debited", "withdrawn" to "debited", "spent" to "debited",
        "deducted" to "debited", "sent" to "debited", "paid" to "debited",
        "credited" to "credited", "received" to "credited", "deposited" to "credited"
    ).mapKeys { Regex("\\b${it.key}\\b") }

    private val main = Handler(Looper.getMainLooper())
    private val scanLock = Any()

    /**
     * Runs the filters and, if the SMS passes, stores it and shows the popup.
     * Returns true when a new transaction SMS was accepted.
     */
    fun handle(
        context: Context, sender: String, body: String, ts: Long, source: Source,
        startedAt: Long = SystemClock.elapsedRealtime()
    ): Boolean {
        val ctx = context.applicationContext
        if (body.isBlank()) return false

        val allowedSenders = selectedSenderIds(ctx)
        if (allowedSenders.isEmpty()) {
            if (source != Source.INBOX) NativeSmsLog.add(ctx, "Skipped SMS from $sender: no banks set up yet")
            return false
        }
        val cleanSender = sender.replace(" ", "").uppercase()
        val matchedId = allowedSenders.firstOrNull { allowedId ->
            val cleanAllowed = allowedId.replace(" ", "").uppercase()
            cleanSender.contains(cleanAllowed) || cleanAllowed.contains(cleanSender)
        }
        if (matchedId == null) {
            if (source != Source.INBOX) {
                NativeSmsLog.add(ctx, "Skipped SMS from $sender (${source.label}): not one of your banks")
            }
            return false
        }
        if (!passesAccountFilter(ctx, sender, matchedId, body)) return false

        val amount = AMOUNT_RE.find(body)?.groupValues?.get(1)?.replace(",", "")
        if (amount == null) {
            NativeSmsLog.add(ctx, "Skipped SMS from $sender: no ₹/INR amount found")
            return false
        }
        val type = detectType(body)

        val fresh = System.currentTimeMillis() - ts < POPUP_MAX_AGE_MS
        val popup = fresh && Settings.canDrawOverlays(ctx)
        val status = if (popup) SmsStore.STATUS_AWAITING else SmsStore.STATUS_READY

        val rowId: Long?
        try {
            rowId = SmsStore.get(ctx).insertIfNew(sender, matchedId.uppercase(), body, ts, source.label, status)
        } catch (e: Exception) {
            Log.e(TAG, "Could not store SMS: ${e.message}")
            NativeSmsLog.add(ctx, "Error storing SMS from $sender: ${e.message}")
            return false
        }
        if (rowId == null) {
            NativeSmsLog.add(ctx, "Duplicate ₹$amount from $sender (${source.label}): already handled")
            return false
        }
        val filterMs = SystemClock.elapsedRealtime() - startedAt

        if (popup) {
            try {
                OverlayService.start(ctx, rowId, sender, body, amount, type, ts, startedAt)
                NativeSmsLog.add(ctx, "₹$amount $type from $sender (${source.label}): filters passed in $filterMs ms, opening popup")
                return true
            } catch (e: Exception) {
                // e.g. Android blocked starting the popup from the background.
                NativeSmsLog.add(ctx, "Popup blocked by Android (${e.javaClass.simpleName}): ₹$amount saved without a category")
                SmsStore.get(ctx).markReady(rowId, null)
            }
        } else {
                val why = if (!fresh) "older SMS, no popup" else "no popup permission"
            NativeSmsLog.add(ctx, "₹$amount $type from $sender (${source.label}): kept for the app ($why)")
        }
        // Inbox-scan rows are picked up by the app's own drain right after the scan.
        if (source != Source.INBOX) deliverToFlutter(ctx, rowId, sender, body, ts, null)
        return true
    }

    /**
     * Hands a stored row to the Flutter app if it is running. The app marks
     * the row processed after saving; otherwise it stays in SmsStore and is
     * saved on the next open.
     */
    fun deliverToFlutter(
        context: Context, rowId: Long, sender: String, body: String, ts: Long, category: String?
    ) {
        val engine = FlutterEngineCache.getInstance().get(ENGINE_ID)
        if (engine == null || !engine.dartExecutor.isExecutingDart) {
            NativeSmsLog.add(context, "App closed: SMS kept, saved when FocusFin opens")
            return
        }
        val args = hashMapOf<String, Any?>(
            "rowId" to rowId, "sender" to sender, "body" to body,
            "timestamp" to ts, "category" to (category ?: "")
        )
        val method = if (category == null) "onSmSReceived" else "onCategorySelected"
        main.post {
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
                .invokeMethod(method, args, object : MethodChannel.Result {
                    override fun success(result: Any?) {}
                    override fun error(code: String, msg: String?, details: Any?) {
                        NativeSmsLog.add(context, "App couldn't save yet ($msg): kept for next open")
                    }
                    override fun notImplemented() {
                        NativeSmsLog.add(context, "App not ready: kept for next open")
                    }
                })
        }
    }

    /**
     * Safety net: looks at SMS in the inbox newer than the last one checked
     * and runs each through [handle]. The duplicate check skips SMS the
     * receivers already caught. Needs READ_SMS. Returns how many were new.
     */
    fun scanInbox(context: Context, reason: String): Int {
        val ctx = context.applicationContext
        if (ctx.checkSelfPermission(Manifest.permission.READ_SMS) != PackageManager.PERMISSION_GRANTED) {
            return 0
        }
        synchronized(scanLock) {
            val prefs = ctx.getSharedPreferences(NATIVE_PREFS, Context.MODE_PRIVATE)
            val lastId = prefs.getLong(KEY_LAST_SMS_ID, -1L)
            val uri = Uri.parse("content://sms/inbox")
            try {
                if (lastId < 0) {
                    // First run: start from now so old SMS are not imported twice.
                    val maxId = ctx.contentResolver.query(uri, arrayOf("_id"), null, null, "_id DESC")
                        ?.use { c -> if (c.moveToFirst()) c.getLong(0) else 0L } ?: 0L
                    prefs.edit().putLong(KEY_LAST_SMS_ID, maxId).apply()
                    NativeSmsLog.add(ctx, "Inbox scan set up: checking SMS from now on")
                    return 0
                }
                var newest = lastId
                var accepted = 0
                ctx.contentResolver.query(
                    uri, arrayOf("_id", "address", "body", "date"),
                    "_id > ?", arrayOf(lastId.toString()), "_id ASC"
                )?.use { c ->
                    var n = 0
                    while (c.moveToNext() && n < 300) {
                        n++
                        val id = c.getLong(0)
                        val address = c.getString(1) ?: ""
                        val body = c.getString(2) ?: ""
                        val date = c.getLong(3)
                        if (handle(ctx, address, body, date, Source.INBOX)) accepted++
                        if (id > newest) newest = id
                    }
                }
                prefs.edit().putLong(KEY_LAST_SMS_ID, newest).apply()
                if (accepted > 0) {
                    NativeSmsLog.add(ctx, "Inbox scan ($reason) found $accepted bank SMS the listeners missed")
                }
                return accepted
            } catch (e: Exception) {
                NativeSmsLog.add(ctx, "Inbox scan failed: ${e.message}")
                return 0
            }
        }
    }

    // ─── Filters ─────────────────────────────────────────────────────────────

    private fun detectType(body: String): String {
        val lower = CARD_WORD_RE.replace(body.lowercase(), " card ")
        var best = -1
        var type: String? = null
        for ((re, t) in TYPE_WORDS) {
            val m = re.find(lower) ?: continue
            if (best == -1 || m.range.first < best) { best = m.range.first; type = t }
        }
        return type ?: if (lower.contains("credit")) "credited" else "debited"
    }

    private fun selectedSenderIds(context: Context): List<String> = try {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val json = prefs.getString(KEY_SENDER_IDS, null)
        if (json == null) emptyList() else JSONArray(json).let { arr -> List(arr.length()) { arr.getString(it) } }
    } catch (e: Exception) {
        emptyList()
    }

    // Drops credit card SMS, SMS with no account/card number, and SMS for
    // accounts the user hasn't saved.
    private fun passesAccountFilter(context: Context, sender: String, senderId: String?, body: String): Boolean {
        val hasAccountWord = ACCOUNT_RE.containsMatchIn(body)
        if (CREDIT_CARD_RE.containsMatchIn(body) && !hasAccountWord) {
            NativeSmsLog.add(context, "Skipped SMS from $sender: credit card alert")
            return false
        }
        val seen = (ACCOUNT_RE.findAll(body) + CARD_RE.findAll(body) + MASK_RE.findAll(body))
            .map { it.groupValues[1] }
            .toList()
        if (seen.isEmpty()) {
            NativeSmsLog.add(context, "Skipped SMS from $sender: no account number in it")
            return false
        }
        // Account-type numbers only (a bare mask right after "card" is a card).
        val accountSeen = ACCOUNT_RE.findAll(body).map { it.groupValues[1] }.toList() +
            MASK_RE.findAll(body).filter { m ->
                val from = maxOf(0, m.range.first - 20)
                !body.substring(from, m.range.first).lowercase().contains("card")
            }.map { it.groupValues[1] }.toList()
        val saved: List<String> = try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val json = prefs.getString(KEY_ACCOUNT_FILTER, null) ?: return true // not set up yet
            val obj = JSONObject(json)
            if (senderId == null || !obj.has(senderId)) return true
            val arr = obj.getJSONArray(senderId)
            List(arr.length()) { arr.getString(it) }
        } catch (e: Exception) {
            return true
        }
        // Nothing saved for this bank yet: the app learns the account number
        // from this SMS, which needs an account number (not only a card).
        if (saved.isEmpty()) {
            if (accountSeen.isEmpty()) {
                NativeSmsLog.add(context, "Skipped SMS from $sender: only a card number, add the account in Bank Information")
                return false
            }
            return true
        }
        val ok = seen.any { digits ->
            saved.any { s -> if (digits.length >= 4) s == digits.takeLast(4) else s.endsWith(digits) }
        }
        if (!ok) {
            val shown = seen.joinToString("/") { it.takeLast(4) }
            NativeSmsLog.add(context, "Skipped SMS from $sender: account ••$shown is not saved in Bank Information")
        }
        return ok
    }
}
