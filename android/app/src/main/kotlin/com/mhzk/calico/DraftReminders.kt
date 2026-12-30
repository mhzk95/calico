package com.mhzk.calico

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import java.time.LocalTime
import java.time.ZonedDateTime

private val reminderTimes = listOf(LocalTime.of(10, 0), LocalTime.of(18, 0))

internal fun nextDraftReminder(now: ZonedDateTime): ZonedDateTime {
    val today = now.toLocalDate()
    return reminderTimes
        .map { today.atTime(it).atZone(now.zone) }
        .firstOrNull { it.isAfter(now) }
        ?: today.plusDays(1).atTime(reminderTimes.first()).atZone(now.zone)
}

internal class DraftReminders(private val context: Context) {
    companion object {
        const val REMIND = "${BuildConfig.APPLICATION_ID}.REMIND_PAYMENT_DRAFTS"
        private const val PREF = "pendingDraftReminder"
    }

    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val preferences = context.getSharedPreferences("calico.preferences", Context.MODE_PRIVATE)

    // Schedule one occurrence at a time so the hours follow the local calendar.
    fun schedule(reset: Boolean = false) {
        val scheduled = preferences.getLong(PREF, 0)
        if (!reset && scheduled != 0L && pending(scheduled, PendingIntent.FLAG_NO_CREATE) != null) return
        cancel()
        val next = nextDraftReminder(ZonedDateTime.now()).toInstant().toEpochMilli()
        val operation = checkNotNull(pending(next, 0))
        check(preferences.edit().putLong(PREF, next).commit())
        try {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, operation)
        } catch (e: RuntimeException) {
            cancel()
            throw e
        }
    }

    fun cancel() {
        val scheduled = preferences.getLong(PREF, 0)
        if (scheduled == 0L) return
        pending(scheduled, PendingIntent.FLAG_NO_CREATE)?.let {
            alarms.cancel(it)
            it.cancel()
        }
        preferences.edit().remove(PREF).apply()
    }

    fun consume(intent: Intent): Boolean {
        val occurrence = intent.data?.schemeSpecificPart?.toLongOrNull() ?: return false
        if (occurrence != preferences.getLong(PREF, 0)) return false
        cancel()
        return true
    }

    private fun pending(occurrence: Long, flags: Int): PendingIntent? =
        PendingIntent.getBroadcast(context, 0, Intent(context, DraftReminderReceiver::class.java).apply {
            action = REMIND
            data = Uri.fromParts("calico-reminder", occurrence.toString(), null)
        }, PendingIntent.FLAG_IMMUTABLE or flags)
}

class DraftReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val action = intent.action
        val broadcast = goAsync()
        Vault.worker.execute {
            try {
                val alerts = PaymentAlerts(app)
                when (action) {
                    DraftReminders.REMIND -> {
                        if (DraftReminders(app).consume(intent)) alerts.sync(Vault(app), reminder = true)
                    }
                    Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
                    Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED ->
                        alerts.sync(Vault(app), resetReminder = true)
                }
            } finally {
                broadcast.finish()
            }
        }
    }
}
