package com.mhzk.calico

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationManagerCompat

class PaymentAppListener : NotificationListenerService() {
    private var connected = false

    override fun onListenerConnected() {
        connected = true
    }

    override fun onListenerDisconnected() {
        connected = false
    }

    override fun onNotificationPosted(post: StatusBarNotification) {
        if (!connected) return
        val app = PaymentApp.fromPackage(post.packageName) ?: return
        val context = applicationContext
        if (!selected(context, app)) return
        val notification = post.notification
        val ignored = Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT
        if (notification.flags and ignored != 0) return
        val extras = notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        val draft = PaymentAppParser.parse(app, title, body) ?: return
        val received = post.postTime
        val id = PaymentDrafts.id(draft, "app:${app.id}:${post.key}:$received:${draft.amount}")
        Vault.worker.execute {
            if (selected(context, app) && hasAccess(context)) {
                runCatching { PaymentDrafts.store(context, id, draft, received) }
            }
        }
    }

    internal companion object {
        private fun preferences(context: Context) =
            context.getSharedPreferences("calico.paymentSources", Context.MODE_PRIVATE)

        fun hasAccess(context: Context): Boolean =
            context.packageName in NotificationManagerCompat.getEnabledListenerPackages(context)

        fun selected(context: Context, app: PaymentApp) = preferences(context).getBoolean(app.id, false)

        fun setSelected(context: Context, app: PaymentApp, enabled: Boolean) {
            check(preferences(context).edit().putBoolean(app.id, enabled).commit())
        }
    }
}
