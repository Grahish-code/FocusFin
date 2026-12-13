package com.example.focus_fin

import android.content.Context
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * Every 15 minutes (Android's minimum), checks the SMS inbox for bank SMS
 * that both listeners missed, for example while a battery saver had frozen
 * the app. Found SMS are stored natively and saved when FocusFin opens.
 * WorkManager keeps this schedule across reboots.
 */
class InboxScanWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        SmsPipeline.scanInbox(applicationContext, "background check")
        return Result.success()
    }

    companion object {
        private const val WORK_NAME = "focusfin_inbox_scan"

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<InboxScanWorker>(15, TimeUnit.MINUTES).build()
            WorkManager.getInstance(context.applicationContext)
                .enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
