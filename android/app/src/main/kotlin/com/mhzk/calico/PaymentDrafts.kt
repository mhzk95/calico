package com.mhzk.calico

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import java.security.MessageDigest

internal data class PaymentDraft(val amount: Long, val details: Map<String, String>)

internal object PaymentDrafts {
    var onChanged: (() -> Unit)? = null
    private val main by lazy { Handler(Looper.getMainLooper()) }

    fun id(draft: PaymentDraft, event: String): String {
        // Keep the original SMS identity for a confirmed UPI reference.
        val key = draft.details["reference"]?.let { "upi:$it:${draft.amount}" } ?: event
        val digest = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(digest, Base64.NO_WRAP)
    }

    // Both intake paths run here on Vault.worker.
    fun store(context: Context, id: String, draft: PaymentDraft, received: Long) {
        val vault = Vault(context)
        when (vault.addPaymentDraft(id, draft, received)) {
            Vault.DraftChange.ADDED -> {
                PaymentAlerts(context).sync(vault, newDraft = true)
                ActionsWidget.refresh(context, vault)
            }
            Vault.DraftChange.UPDATED -> Unit
            Vault.DraftChange.UNCHANGED -> return
        }
        main.post { onChanged?.invoke() }
    }
}
