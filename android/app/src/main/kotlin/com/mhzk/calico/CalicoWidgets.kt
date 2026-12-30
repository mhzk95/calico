package com.mhzk.calico

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.icu.text.NumberFormat
import android.icu.util.ULocale
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import java.math.BigDecimal
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale

enum class WidgetAction(val route: String) {
    EXPENSE("expense"),
    INCOME("income"),
    INBOX("inbox");

    val intentAction get() = "${BuildConfig.APPLICATION_ID}.widget.$route"

    fun pendingIntent(context: Context): PendingIntent = PendingIntent.getActivity(
        context, 0, Intent(context, MainActivity::class.java).apply {
            action = intentAction
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }, PendingIntent.FLAG_IMMUTABLE
    )
}

class ExpenseWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.calico_expense_widget).apply {
            setOnClickPendingIntent(R.id.widget_expense, WidgetAction.EXPENSE.pendingIntent(context))
        }
        manager.updateAppWidget(ids, views)
    }
}

class ActionsWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val pending = goAsync()
        val app = context.applicationContext
        Vault.worker.execute {
            try {
                runCatching { update(app, manager, ids, Vault(app)) }
            } finally {
                pending.finish()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != WAVE) {
            super.onReceive(context, intent)
            return
        }
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val app = context.applicationContext
        val pending = goAsync()
        Vault.worker.execute {
            try {
                val manager = AppWidgetManager.getInstance(app)
                if (id !in manager.getAppWidgetIds(ComponentName(app, ActionsWidget::class.java))) {
                    pending.finish()
                    return@execute
                }
                val expires = SystemClock.uptimeMillis() + WAVE_DURATION
                val ids = intArrayOf(id)
                val vault = Vault(app)
                waves[id] = expires
                update(app, manager, ids, vault)
                main.postAtTime({
                    Vault.worker.execute {
                        try {
                            if (waves[id] == expires) {
                                waves.remove(id)
                                runCatching { update(app, manager, ids, vault) }
                            }
                        } finally {
                            pending.finish()
                        }
                    }
                }, expires)
            } catch (_: Exception) {
                waves.remove(id)
                pending.finish()
            }
        }
    }

    internal companion object {
        private const val WAVE = "${BuildConfig.APPLICATION_ID}.widget.WAVE"
        private const val WAVE_DURATION = 1200L
        private val main by lazy { Handler(Looper.getMainLooper()) }
        // Only accessed on Vault.worker so a draft update cannot race a tap.
        private val waves = mutableMapOf<Int, Long>()

        private fun preferences(context: Context) =
            context.getSharedPreferences("calico.preferences", Context.MODE_PRIVATE)

        fun showsSpending(context: Context) = preferences(context).getBoolean("widgetSpending", false)

        fun setSpending(context: Context, enabled: Boolean) {
            check(preferences(context).edit().putBoolean("widgetSpending", enabled).commit())
        }

        // The launcher may retain the last RemoteViews. Always send a full replacement.
        // Run after the ledger or preference is committed, on Vault.worker.
        fun refresh(context: Context, vault: Vault) {
            runCatching {
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(ComponentName(context, ActionsWidget::class.java))
                update(context, manager, ids, vault)
            }
        }

        private fun update(context: Context, manager: AppWidgetManager, ids: IntArray, vault: Vault) {
            if (ids.isEmpty()) return
            val heading = if (showsSpending(context) && vault.exists()) {
                runCatching {
                    val month = YearMonth.now()
                    val amount = NumberFormat.getCurrencyInstance(ULocale("en_IN")).apply {
                        minimumFractionDigits = 0
                        maximumFractionDigits = 2
                    }.format(BigDecimal.valueOf(vault.monthlyWidgetSpending(month), 2))
                    val label = month.format(DateTimeFormatter.ofPattern("MMM", Locale.ENGLISH))
                    context.getString(R.string.widget_spending, label, amount)
                }.getOrNull()
            } else null
            val draftCount = if (vault.exists()) {
                runCatching { vault.paymentDraftIds().size }.getOrDefault(0)
            } else 0
            val review = if (draftCount > 0) {
                context.resources.getQuantityString(R.plurals.widget_inbox_pending, draftCount, draftCount)
            } else context.getString(R.string.widget_inbox)
            val expenseAction = WidgetAction.EXPENSE.pendingIntent(context)
            val incomeAction = WidgetAction.INCOME.pendingIntent(context)
            val inboxAction = WidgetAction.INBOX.pendingIntent(context)
            for (id in ids) {
                val waving = (waves[id] ?: 0L) > SystemClock.uptimeMillis()
                val pose = when {
                    waving -> R.drawable.widget_calico_wave
                    draftCount > 0 -> R.drawable.widget_calico_receipt
                    else -> R.drawable.widget_calico_rest
                }
                val waveAction = PendingIntent.getBroadcast(
                    context, id, Intent(context, ActionsWidget::class.java).apply {
                        action = WAVE
                        flags = Intent.FLAG_RECEIVER_FOREGROUND
                        putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                    }, PendingIntent.FLAG_IMMUTABLE,
                )
                val views = RemoteViews(context.packageName, R.layout.calico_actions_widget).apply {
                    setTextViewText(R.id.widget_heading, heading)
                    setViewVisibility(R.id.widget_heading, if (heading == null) View.GONE else View.VISIBLE)
                    setImageViewResource(R.id.widget_character, pose)
                    setContentDescription(
                        R.id.widget_character,
                        context.getString(if (waving) R.string.widget_waving else R.string.widget_wave),
                    )
                    setTextViewText(R.id.widget_inbox, review)
                    setOnClickPendingIntent(R.id.widget_character, waveAction)
                    setOnClickPendingIntent(R.id.widget_expense, expenseAction)
                    setOnClickPendingIntent(R.id.widget_income, incomeAction)
                    setOnClickPendingIntent(R.id.widget_inbox, inboxAction)
                }
                manager.updateAppWidget(id, views)
            }
        }
    }
}
