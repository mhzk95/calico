package com.mhzk.calico

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Telephony
import java.time.LocalDate
import java.time.LocalTime
import java.util.Locale

class UpiSmsReceiver : BroadcastReceiver() {
    companion object {
        private val upi = Regex("""\bUPI\b""", RegexOption.IGNORE_CASE)
        private val excluded = Regex(
            """\b(otp|failed|declined|pending|request|reversed|password|unsuccessful|attempted)\b""",
            RegexOption.IGNORE_CASE,
        )
        private val debit = Regex("""\b(debited|spent|paid|sent|withdrawn)\b""", RegexOption.IGNORE_CASE)
        private val credit = Regex("""\b(credited|received|deposited)\b""", RegexOption.IGNORE_CASE)
        private val currency = Regex(
            """(?:₹|\b(?:rs\.?|inr))\s*([0-9]+(?:,[0-9]+)*(?:\.[0-9]+)?)""",
            RegexOption.IGNORE_CASE,
        )
        private val balance = Regex(
            """\b(?:(?:avl|avail|available|closing|current|remaining)\.?\s*)?(?:bal\b\.?|balance\b|limit\b)(?:\s+(?:is|of|now))*\s*[:=\-]?\s*$""",
            RegexOption.IGNORE_CASE,
        )
        private val reference = Regex(
            """\b(?:upi[\s-]*(?:ref(?:erence)?|txn(?:\s+id)?|id)|ref(?:erence)?|rrn|utr)(?:[\s.:#-]+(?:no\.?|number))?[\s.:#-]*(\d{12})\b""",
            RegexOption.IGNORE_CASE,
        )
        private val money = Regex("""(?:\d{1,10}|\d{1,2}(?:,\d{2})*,\d{3}|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?""")
        private val footer = Regex(
            """(?:^|[\r\n])\s*(?:not\s+you\b|if\s+not\b|call\s+\d|sms\s+block\b)""",
            RegexOption.IGNORE_CASE,
        )
        private val bankAccount = Regex(
            """^(.*?)\s*\b(?:a/c|acct|account)\b\s*[:.-]?\s*[\s*Xx•-]*([0-9]{4,})(?:\b|$)""",
            RegexOption.IGNORE_CASE,
        )
        private val date = Regex(
            """\b(?:on|date)\s*:?\s*(\d{1,2})[/-](\d{1,2})[/-](\d{4}|\d{2})(?!\d)(?:[ \t]*(?:at[ \t]+)?(\d{1,2}):(\d{2})(?::\d{2})?[ \t]*(am|pm)?)?""",
            RegexOption.IGNORE_CASE,
        )

        internal fun enabled(context: Context) =
            context.checkSelfPermission(Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED &&
                context.getSharedPreferences("calico.preferences", Context.MODE_PRIVATE)
                    .getBoolean("smsCapture", false)

        private fun amount(text: String): Long? {
            if (excluded.containsMatchIn(text)) return null
            val isDebit = debit.containsMatchIn(text)
            if (isDebit == credit.containsMatchIn(text)) return null
            val candidates = currency.findAll(text).filterNot { balance.containsMatchIn(text.take(it.range.first)) }
                .map { it.groupValues[1] }.toList().map {
                    if (!money.matches(it)) return null
                    val parts = it.replace(",", "").split('.')
                    val whole = parts.first()
                    if (whole.length > 10) return null
                    whole.toLong() * 100 + (parts.getOrNull(1)?.padEnd(2, '0')?.toLong() ?: 0)
                }.distinct().toList()
            val value = candidates.singleOrNull()?.takeIf { it > 0 } ?: return null
            return if (isDebit) -value else value
        }

        internal fun parse(text: String): PaymentDraft? {
            if (!upi.containsMatchIn(text)) return null
            val body = text.substring(0, footer.find(text)?.range?.first ?: text.length)
            val amount = amount(body) ?: return null
            fun party(label: String) = Regex("""(?im)^[ \t]*$label[ \t]+([^\r\n]+)""")
                .find(body)?.groupValues?.get(1)?.trim()
            fun clean(value: String?) = value?.replace(Regex("""\p{C}"""), "")
                ?.trim()?.take(80)?.takeIf { it.isNotEmpty() }
            val counterparty = party(if (amount < 0) "to" else "from")
            val bankLine = party(if (amount < 0) "from" else "to")
            val account = bankLine?.let { bankAccount.find(it) }
            val ref = reference.find(body)?.groupValues?.get(1)
            if (!upi.containsMatchIn(body) && (account == null || ref == null)) return null
            val details = buildMap {
                if (counterparty != null && bankAccount.find(counterparty) == null) {
                    clean(counterparty)?.let { put("counterparty", it) }
                }
                account?.let {
                    clean(it.groupValues[1])?.let { bank -> put("bank", bank) }
                    put("accountLast4", it.groupValues[2].takeLast(4))
                }
                ref?.let { put("reference", it) }
                date.find(body)?.groupValues?.let { parts ->
                    val year = parts[3].toInt() + if (parts[3].length == 2) 2000 else 0
                    runCatching { LocalDate.of(year, parts[2].toInt(), parts[1].toInt()) }
                        .getOrNull()?.let { put("transactionDate", it.toString()) }
                    val hour = parts[4].toIntOrNull()
                    val minute = parts[5].toIntOrNull()
                    val period = parts[6].lowercase(Locale.ROOT)
                    if (hour != null && minute != null && (period.isEmpty() || hour in 1..12)) {
                        val hour24 = if (period.isEmpty()) hour else hour % 12 + if (period == "pm") 12 else 0
                        runCatching { LocalTime.of(hour24, minute) }.getOrNull()
                            ?.let { put("transactionTime", it.toString()) }
                    }
                }
            }
            return PaymentDraft(amount, details)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION || !enabled(context)) return
        val messages = runCatching { Telephony.Sms.Intents.getMessagesFromIntent(intent) }
            .getOrNull()?.filterNotNull() ?: return
        val first = messages.firstOrNull() ?: return
        val text = messages.joinToString("") { it.displayMessageBody.orEmpty() }
        if (text.length > 3000) return
        val alert = parse(text) ?: return
        val now = System.currentTimeMillis()
        val timestamp = first.timestampMillis.takeIf { it in 1..now } ?: now
        val id = PaymentDrafts.id(
            alert, "sms:${first.originatingAddress.orEmpty()}:$timestamp:${text.trim().lowercase(Locale.ROOT)}"
        )
        val app = context.applicationContext
        val pending = goAsync()
        Vault.worker.execute {
            try {
                if (enabled(app)) PaymentDrafts.store(app, id, alert, now)
            } catch (_: Exception) {
                // The draft is optional. Leave the original message in the SMS app.
            } finally {
                pending.finish()
            }
        }
    }
}
