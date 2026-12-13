package com.example.focus_fin

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Durable native inbox for bank SMS. Every SMS that passes the filters is
 * written here first (status "awaiting" while its popup is open, then
 * "ready"), and the Flutter app marks it "processed" after saving it to the
 * encrypted database. Survives the app being killed or the phone rebooting.
 * Processed rows are kept for 7 days so the duplicate check still works.
 */
class SmsStore private constructor(context: Context) :
    SQLiteOpenHelper(context, "focusfin_sms_inbox.db", null, 1) {

    data class Row(
        val id: Long, val sender: String, val body: String, val ts: Long,
        val source: String, val category: String?
    )

    companion object {
        const val STATUS_AWAITING = "awaiting"
        const val STATUS_READY = "ready"
        const val STATUS_PROCESSED = "processed"

        // Same SMS seen by two listeners within this window counts once.
        private const val DEDUP_WINDOW_MS = 2 * 60 * 1000L
        // A popup older than this was lost (service killed): release it.
        private const val STALE_AWAITING_MS = 4 * 60 * 1000L
        private const val KEEP_MS = 7 * 24 * 60 * 60 * 1000L

        @Volatile private var instance: SmsStore? = null
        fun get(context: Context): SmsStore =
            instance ?: synchronized(this) {
                instance ?: SmsStore(context.applicationContext).also { instance = it }
            }

        fun normalize(body: String): String =
            body.lowercase().replace(Regex("\\s+"), " ").trim()
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """CREATE TABLE sms_inbox (
                id         INTEGER PRIMARY KEY AUTOINCREMENT,
                sender     TEXT NOT NULL,
                sender_key TEXT NOT NULL,
                body       TEXT,
                body_norm  TEXT NOT NULL,
                ts         INTEGER NOT NULL,
                source     TEXT NOT NULL,
                status     TEXT NOT NULL,
                category   TEXT,
                created_at INTEGER NOT NULL
            )"""
        )
        db.execSQL("CREATE INDEX idx_inbox_key_ts ON sms_inbox(sender_key, ts)")
        db.execSQL("CREATE INDEX idx_inbox_status ON sms_inbox(status)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}

    /**
     * Inserts the SMS unless the same one is already stored. Returns the new
     * row id, or null for a duplicate.
     */
    @Synchronized
    fun insertIfNew(
        sender: String, senderKey: String, body: String, ts: Long,
        source: String, status: String
    ): Long? {
        val norm = normalize(body)
        val db = writableDatabase
        db.rawQuery(
            "SELECT body_norm FROM sms_inbox WHERE sender_key = ? AND ts BETWEEN ? AND ?",
            arrayOf(senderKey, (ts - DEDUP_WINDOW_MS).toString(), (ts + DEDUP_WINDOW_MS).toString())
        ).use { c ->
            while (c.moveToNext()) {
                if (sameMessage(norm, c.getString(0))) return null
            }
        }
        val values = ContentValues().apply {
            put("sender", sender)
            put("sender_key", senderKey)
            put("body", body)
            put("body_norm", norm)
            put("ts", ts)
            put("source", source)
            put("status", status)
            put("created_at", System.currentTimeMillis())
        }
        return db.insert("sms_inbox", null, values).takeIf { it != -1L }
    }

    // Equal text, or one is a cut-off copy of the other (notifications can
    // shorten long SMS).
    private fun sameMessage(a: String, b: String): Boolean {
        if (a == b) return true
        val shorter = if (a.length <= b.length) a else b
        val longer = if (a.length <= b.length) b else a
        return shorter.length >= 30 && longer.startsWith(shorter.removeSuffix("…").trimEnd())
    }

    @Synchronized
    fun markReady(id: Long, category: String?) {
        val values = ContentValues().apply {
            put("status", STATUS_READY)
            put("category", category ?: "")
        }
        writableDatabase.update("sms_inbox", values, "id = ? AND status != ?",
            arrayOf(id.toString(), STATUS_PROCESSED))
    }

    /** Rows the Flutter app still has to save. */
    @Synchronized
    fun readyRows(): List<Row> {
        val staleBefore = System.currentTimeMillis() - STALE_AWAITING_MS
        val out = mutableListOf<Row>()
        writableDatabase.rawQuery(
            """SELECT id, sender, body, ts, source, category FROM sms_inbox
               WHERE status = ? OR (status = ? AND created_at < ?)
               ORDER BY ts ASC""",
            arrayOf(STATUS_READY, STATUS_AWAITING, staleBefore.toString())
        ).use { c ->
            while (c.moveToNext()) {
                out.add(Row(c.getLong(0), c.getString(1), c.getString(2) ?: "",
                    c.getLong(3), c.getString(4), c.getString(5)))
            }
        }
        return out
    }

    /** Called after the Flutter app saved (or deliberately skipped) the rows. */
    @Synchronized
    fun markProcessed(ids: List<Long>) {
        if (ids.isEmpty()) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            val values = ContentValues().apply {
                put("status", STATUS_PROCESSED)
                putNull("body") // raw text no longer needed
            }
            for (id in ids) db.update("sms_inbox", values, "id = ?", arrayOf(id.toString()))
            db.delete("sms_inbox", "status = ? AND created_at < ?",
                arrayOf(STATUS_PROCESSED, (System.currentTimeMillis() - KEEP_MS).toString()))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun pendingCount(): Int =
        readableDatabase.rawQuery(
            "SELECT COUNT(*) FROM sms_inbox WHERE status != ?", arrayOf(STATUS_PROCESSED)
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else 0 }
}
