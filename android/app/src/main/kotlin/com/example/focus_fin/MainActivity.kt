package com.example.focus_fin

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.Intent
import android.util.Log
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterFragmentActivity() {
    private val ENGINE_CHANNEL   = "com.focusfin.sms/engine"
    private val SMS_CHANNEL      = "com.focusfin.sms/receiver"
    private val SETTINGS_CHANNEL = "com.focusfin/settings"
    private val ENGINE_ID        = "focusfin_sms_engine"

    // Draw Flutter with a TextureView instead of a SurfaceView. On ColorOS /
    // Realme / OnePlus phones the SurfaceView can miss its first picture when
    // the app reopens inside a still-running process (kept alive by the SMS
    // notification listener), leaving a black screen. See flutter#93276.
    override fun getRenderMode(): RenderMode = RenderMode.texture

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Cache the engine so SmsBroadcastReceiver can reuse it
        FlutterEngineCache.getInstance().put(ENGINE_ID, flutterEngine)

        // 15-minute safety-net scan of the SMS inbox (kept across reboots).
        // WorkManager opens its own database on first use, so do it off the
        // main thread: it must never hold up the first screen.
        Thread {
            try { InboxScanWorker.schedule(applicationContext) } catch (e: Exception) {
                Log.e("MainActivity", "Could not schedule inbox scan: ${e.message}")
            }
        }.start()

        // 1. Engine registration channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ENGINE_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "cacheEngine") {
                    val engineId = call.argument<String>("engineId") ?: ENGINE_ID
                    FlutterEngineCache.getInstance().put(engineId, flutterEngine)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        // 2. SMS channel — handles getSmsFromSender called by Flutter
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SMS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSmsFromSender" -> {
                        val sender = call.argument<String>("sender") ?: ""
                        val limit  = call.argument<Int>("limit") ?: 50

                        try {
                            val messages = mutableListOf<Map<String, Any?>>()
                            val uri = Uri.parse("content://sms/inbox")

                            val cursor = contentResolver.query(
                                uri,
                                arrayOf("address", "body", "date"),
                                "address LIKE ?",
                                arrayOf("%$sender%"),
                                "date DESC"
                            )

                            cursor?.use {
                                var count = 0
                                while (it.moveToNext() && count < limit) {
                                    messages.add(
                                        mapOf(
                                            "sender"    to (it.getString(it.getColumnIndexOrThrow("address")) ?: ""),
                                            "body"      to (it.getString(it.getColumnIndexOrThrow("body")) ?: ""),
                                            "timestamp" to it.getLong(it.getColumnIndexOrThrow("date"))
                                        )
                                    )
                                    count++
                                }
                            }

                            result.success(messages)
                        } catch (e: Exception) {
                            result.error("SMS_READ_ERROR", e.message, null)
                        }
                    }

                    // ─── NEW: FLUTTER ASKING FOR MISSED MESSAGES ───
                    "getAndClearMissedSmsQueue" -> {
                        try {
                            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                            val json = prefs.getString("flutter.missed_sms_queue", "[]")

                            // Convert the JSON array into a List of Maps so Flutter understands it
                            val messagesList = mutableListOf<Map<String, Any>>()
                            if (json != null && json != "[]") {
                                val arr = org.json.JSONArray(json)
                                for (i in 0 until arr.length()) {
                                    val obj = arr.getJSONObject(i)
                                    messagesList.add(mapOf(
                                        "sender" to obj.getString("sender"),
                                        "body" to obj.getString("body"),
                                        "timestamp" to obj.getLong("timestamp")
                                    ))
                                }
                            }

                            // Clear the queue so we don't process them twice
                            prefs.edit().remove("flutter.missed_sms_queue").apply()

                            Log.d("MainActivity", "📤 Sent ${messagesList.size} queued messages to Flutter.")
                            result.success(messagesList)

                        } catch (e: Exception) {
                            result.error("QUEUE_ERROR", "Failed to get queue: ${e.message}", null)
                        }
                    }

                    "getAndClearCategoryQueue" -> {
                        try {
                            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                            val json = prefs.getString("flutter.category_queue", "[]")
                            val list = mutableListOf<Map<String, Any>>()

                            if (!json.isNullOrEmpty() && json != "[]") {
                                val arr = org.json.JSONArray(json)
                                for (i in 0 until arr.length()) {
                                    val obj = arr.getJSONObject(i)
                                    list.add(mapOf(
                                        "sender"    to obj.getString("sender"),
                                        "body"      to obj.getString("body"),
                                        "amount"    to obj.getString("amount"),
                                        "type"      to obj.getString("type"),
                                        "timestamp" to obj.getLong("timestamp"),
                                        "category"  to obj.getString("category")
                                    ))
                                }
                            }

                            prefs.edit().remove("flutter.category_queue").apply()
                            result.success(list)
                        } catch (e: Exception) {
                            result.error("CAT_QUEUE_ERROR", e.message, null)
                        }
                    }

                    // ─── Native SMS inbox (SmsStore) ───
                    "getReadySms" -> {
                        try {
                            val rows = SmsStore.get(this).readyRows().map { r ->
                                hashMapOf<String, Any?>(
                                    "rowId" to r.id, "sender" to r.sender, "body" to r.body,
                                    "timestamp" to r.ts, "source" to r.source,
                                    "category" to (r.category ?: "")
                                )
                            }
                            result.success(rows)
                        } catch (e: Exception) {
                            result.error("STORE_ERROR", e.message, null)
                        }
                    }

                    "markSmsProcessed" -> {
                        try {
                            val ids = (call.argument<List<Any>>("ids") ?: emptyList())
                                .map { (it as Number).toLong() }
                            SmsStore.get(this).markProcessed(ids)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("STORE_ERROR", e.message, null)
                        }
                    }

                    // Catch-up scan of the SMS inbox, off the main thread.
                    "scanInbox" -> {
                        val reason = call.argument<String>("reason") ?: "app opened"
                        Thread {
                            val found = SmsPipeline.scanInbox(applicationContext, reason)
                            runOnUiThread { result.success(found) }
                        }.start()
                    }

                    else -> result.notImplemented()
                }
            }

        // 3. Settings channel — Handles opening & checking the Notification Access settings
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SETTINGS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_ERROR", "Failed to open settings: ${e.message}", null)
                        }
                    }
                    "checkPermission" -> {
                        val enabledListeners = Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
                        val isGranted = enabledListeners != null && enabledListeners.contains(packageName)
                        result.success(isGranted)
                    }
                    "hasAutoStartSettings" -> result.success(autoStartIntent() != null)
                    "openAutoStartSettings" -> {
                        val intent = autoStartIntent()
                            ?: Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"))
                        try {
                            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Phone makers that freeze background apps have their own "auto-start"
    // page. Returns the first one that exists on this phone, or null.
    private fun autoStartIntent(): Intent? {
        val candidates = listOf(
            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
            ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
            ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
            ComponentName("com.letv.android.letvsafe", "com.letv.android.letvsafe.AutobootManageActivity"),
            ComponentName("com.asus.mobilemanager", "com.asus.mobilemanager.MainActivity")
        )
        for (c in candidates) {
            val intent = Intent().setComponent(c)
            if (packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null) return intent
        }
        return null
    }
}