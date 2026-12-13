package com.example.focus_fin

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * Writes short lines (never the SMS text) that the app shows under
 * Profile > SMS Activity. Read by lib/features/sms/services/sms_debug_log.dart.
 */
object NativeSmsLog {
    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY = "flutter.sms_debug_native"
    private const val MAX = 200

    @Synchronized
    fun add(context: Context, message: String) {
        Log.d("NativeSmsLog", message)
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val arr = JSONArray(prefs.getString(KEY, "[]"))
            arr.put(JSONObject().apply {
                put("t", System.currentTimeMillis())
                put("m", message)
            })
            val trimmed = JSONArray()
            for (i in maxOf(0, arr.length() - MAX) until arr.length()) trimmed.put(arr.get(i))
            prefs.edit().putString(KEY, trimmed.toString()).apply()
        } catch (e: Exception) {
            Log.e("NativeSmsLog", "Could not write log: ${e.message}")
        }
    }
}
