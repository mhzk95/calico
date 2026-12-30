package com.mhzk.calico

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat

internal class PaymentAlerts(private val context: Context) {
    companion object {
        const val REVIEW = "${BuildConfig.APPLICATION_ID}.REVIEW_PAYMENT"
        const val DRAFT_ID = "draftId"
        private const val CHANNEL = "payment_drafts"
        private const val NOTIFICATION = 1
        private const val ENABLED = "paymentAlerts"
    }

    private val reminders = DraftReminders(context)
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val preferences = context.getSharedPreferences("calico.preferences", Context.MODE_PRIVATE)

    fun systemAllowsAlerts() = manager.areNotificationsEnabled() &&
        manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    fun enabled() = preferences.getBoolean(ENABLED, false) && systemAllowsAlerts()

    fun setEnabled(value: Boolean): Boolean {
        check(preferences.edit().putBoolean(ENABLED, value).commit())
        if (!value) {
            manager.cancel(NOTIFICATION)
            reminders.cancel()
        }
        return enabled()
    }

    // Call on Vault.worker after a committed change. Alert failures must never fail a save.
    fun sync(
        vault: Vault,
        newDraft: Boolean = false,
        reminder: Boolean = false,
        resetReminder: Boolean = false,
    ) {
        runCatching {
            val pending = if (enabled() && vault.exists()) vault.paymentDraftIds() else emptyList()
            if (pending.isEmpty()) {
                manager.cancel(NOTIFICATION)
                reminders.cancel()
                return
            }
            runCatching { reminders.schedule(reset = resetReminder) }

            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Payments to review", NotificationManager.IMPORTANCE_DEFAULT)
            )
            val review = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java).apply {
                    action = REVIEW
                    flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    putExtra(DRAFT_ID, pending.first())
                }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val count = pending.size
            val message = if (count == 1) "Payment ready to review" else "$count payments ready to review"
            manager.notify(NOTIFICATION, NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("Calico")
                .setContentText(message)
                .setContentIntent(review)
                .addAction(0, "Review", review)
                .setOngoing(true)
                .setAutoCancel(false)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(Notification.Builder(context, CHANNEL)
                    .setSmallIcon(android.R.drawable.ic_dialog_info)
                    .setContentTitle("Calico")
                    .setContentText("Open Calico to review")
                    .build())
                .setOnlyAlertOnce(!reminder)
                .setSilent(!newDraft && !reminder)
                .build())
        }
    }
}
