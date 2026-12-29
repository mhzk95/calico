package com.mhzk.calico

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.Callable

internal class DailyBackupWorker(
    context: Context,
    params: WorkerParameters,
) : Worker(context, params) {
    override fun doWork(): Result {
        val vault = Vault(applicationContext)
        return try {
            val future = Vault.worker.submit(
                Callable {
                    if (DriveBackup.signedInEmail(applicationContext) != null && vault.hasAutoBackupPassword()) {
                        DriveBackup.uploadNow(applicationContext, vault)
                    }
                },
            )
            future.get()
            Result.success()
        } catch (e: Exception) {
            DriveBackup.recordError(applicationContext, e.message ?: "Backup failed")
            Result.retry()
        }
    }
}
