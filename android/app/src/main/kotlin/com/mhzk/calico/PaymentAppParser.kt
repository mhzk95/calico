package com.mhzk.calico

internal enum class PaymentApp(val id: String, val packageName: String) {
    GOOGLE_PAY("googlePay", "com.google.android.apps.nbu.paisa.user"),
    PAYTM("paytm", "net.one97.paytm"),
    PHONEPE("phonePe", "com.phonepe.app");

    companion object {
        fun fromPackage(packageName: String) = entries.firstOrNull { it.packageName == packageName }
    }
}

internal object PaymentAppParser {
    private val excluded = Regex(
        """\b(otp|pin|failed|declined|pending|processing|request(?:ed)?|reversed?|refund(?:ed)?|unsuccessful|cancelled|canceled|scheduled|cashback|reward|reminder|collect|due)\b""",
        RegexOption.IGNORE_CASE,
    )
    private val completed = Regex(
        """^(?:upi )?(?:payment|transfer) (?:was )?(?:successful|completed)[.!]?$""", RegexOption.IGNORE_CASE,
    )
    private val received = Regex(
        """^(?:upi )?payment received[.!]?$""", RegexOption.IGNORE_CASE,
    )
    private const val RUPEES = """(?:₹|rs\.?|inr)\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d,]|\.\d)"""
    private val currency = Regex(RUPEES, RegexOption.IGNORE_CASE)
    private val money = Regex("""(?:\d{1,10}|\d{1,2}(?:,\d{2})*,\d{3}|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?""")
    private val reference = Regex(
        """\b(?:upi[\s-]*(?:ref(?:erence)?|txn(?:\s+id)?|id)|rrn|utr)(?:[\s.:#-]+(?:no\.?|number))?[\s.:#-]*(\d{12})\b""",
        RegexOption.IGNORE_CASE,
    )
    private data class Pattern(val regex: Regex, val sign: Int, val requiresStatus: Boolean = false)
    private val patterns = listOf(
        Pattern(Regex("""^(?:you\s+)?(?:successfully\s+)?(?:paid|sent)\s+$RUPEES(?:\s+to\s+(.+))?[.!]?$""", RegexOption.IGNORE_CASE), -1),
        Pattern(Regex("""^$RUPEES\s+(?:paid|sent)(?:\s+to\s+(.+))?[.!]?$""", RegexOption.IGNORE_CASE), -1),
        Pattern(Regex("""^(?:you\s+)?(?:successfully\s+)?received\s+$RUPEES(?:\s+from\s+(.+))?[.!]?$""", RegexOption.IGNORE_CASE), 1),
        Pattern(Regex("""^$RUPEES\s+received(?:\s+from\s+(.+))?[.!]?$""", RegexOption.IGNORE_CASE), 1),
        Pattern(Regex("""^$RUPEES\s+successfully\s+(?:paid|sent)(?:\s+to\s+(.+))?[.!]?$""", RegexOption.IGNORE_CASE), -1),
        Pattern(Regex("""^payment of\s+$RUPEES\s+to\s+(.+?)\s+(?:was\s+)?(?:successful|completed)[.!]?$""", RegexOption.IGNORE_CASE), -1),
        Pattern(Regex("""^(?:payment of\s+)?$RUPEES\s+to\s+(.+)$""", RegexOption.IGNORE_CASE), -1, true),
        Pattern(Regex("""^$RUPEES\s+from\s+(.+)$""", RegexOption.IGNORE_CASE), 1, true),
    )
    private val referenceSuffix = Regex("""\s+\b(?:upi[\s-]*(?:ref(?:erence)?|txn(?:\s+id)?|id)|rrn|utr)\b.*$""", RegexOption.IGNORE_CASE)
    private val control = Regex("""\p{C}""")

    fun parse(app: PaymentApp, title: String, body: String): PaymentDraft? {
        val text = "$title\n$body"
        if (text.length > 3000 || excluded.containsMatchIn(text)) return null
        val lines = text.lineSequence().map { it.trim().replace('\u00a0', ' ') }.filter { it.isNotEmpty() }.toList()
        val completedPayment = lines.any(completed::matches)
        val receivedPayment = lines.any(received::matches)
        val matches = lines.mapNotNull { line ->
            val content = line.replace(referenceSuffix, "")
            patterns.firstNotNullOfOrNull { pattern ->
                val hasStatus = if (pattern.sign < 0) completedPayment else receivedPayment
                if (pattern.requiresStatus && !hasStatus) return@firstNotNullOfOrNull null
                val match = pattern.regex.matchEntire(content) ?: return@firstNotNullOfOrNull null
                val amount = paise(match.groupValues[1]) ?: return null
                val party = match.groupValues[2].replace(control, "").trim().trimEnd('.', '!')
                    .take(80).takeIf { it.isNotBlank() }
                amount * pattern.sign to party
            }
        }
        val amount = matches.map { it.first }.distinct().singleOrNull() ?: return null
        val observedAmounts = lines.flatMap { line -> currency.findAll(line).map { paise(it.groupValues[1]) }.toList() }
        if (observedAmounts.any { it != kotlin.math.abs(amount) }) return null
        return PaymentDraft(amount, buildMap {
            put("source", app.id)
            matches.mapNotNull { it.second }.distinct().singleOrNull()?.let { put("counterparty", it) }
            reference.findAll(text).map { it.groupValues[1] }.distinct().singleOrNull()?.let { put("reference", it) }
        })
    }

    private fun paise(raw: String): Long? {
        if (!money.matches(raw)) return null
        val parts = raw.replace(",", "").split('.')
        val whole = parts.first()
        if (whole.length > 10) return null
        return (whole.toLong() * 100 + (parts.getOrNull(1)?.padEnd(2, '0')?.toLong() ?: 0))
            .takeIf { it > 0 }
    }
}
