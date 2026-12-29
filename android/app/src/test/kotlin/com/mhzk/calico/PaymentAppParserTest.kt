package com.mhzk.calico

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class PaymentAppParserTest {
    @Test
    fun recognizesConservativePatternsForAllPilotSources() {
        val fixtures = listOf(
            Triple(PaymentApp.GOOGLE_PAY, "Payment successful", "You paid ₹1,250.50 to Corner Shop"),
            Triple(PaymentApp.PAYTM, "UPI payment successful", "₹1,250.50 to Corner Shop"),
            Triple(PaymentApp.PHONEPE, "₹1,250.50 paid", "Paid ₹1,250.50 to Corner Shop"),
        )
        for ((app, title, body) in fixtures) {
            val draft = PaymentAppParser.parse(app, title, "$body\nUPI Ref: 123456789012")
            assertEquals(-125050L, draft?.amount)
            assertEquals(app.id, draft?.details?.get("source"))
            assertEquals("Corner Shop", draft?.details?.get("counterparty"))
            assertEquals("123456789012", draft?.details?.get("reference"))
        }
        val credit = PaymentAppParser.parse(PaymentApp.PAYTM, "", "You received Rs. 50.25 from Priya")
        assertEquals(5025L, credit?.amount)
        assertNull(credit?.details?.get("reference"))
    }

    @Test
    fun skipsUnsupportedStatusesAndAmbiguousAmounts() {
        val rejected = listOf(
            "Payment failed\nYou paid ₹50 to Corner Shop",
            "Payment pending\nYou paid ₹50 to Corner Shop",
            "Payment request\n₹50 to Corner Shop",
            "Refund successful\nYou received ₹50",
            "Payment reversed\n₹50 paid",
            "Your OTP is 123456\n₹50 paid",
            "Cashback received\nYou received ₹50",
            "Payment successful\n₹50 will be paid to Corner Shop",
            "You paid ₹50 to Corner Shop\nYou received ₹50",
            "You paid ₹50 to Corner Shop\nFee ₹2",
            "You paid ₹50.001 to Corner Shop",
            "You paid ₹0 to Corner Shop",
        )
        for (body in rejected) {
            assertNull(body, PaymentAppParser.parse(PaymentApp.PHONEPE, "", body))
        }
    }

    @Test
    fun neverTreatsAnAppOrderNumberOrConflictingReferencesAsAUpiReference() {
        val draft = PaymentAppParser.parse(
            PaymentApp.GOOGLE_PAY, "You paid ₹50", "Order ID 123456789012",
        )
        assertNotNull(draft)
        assertNull(draft?.details?.get("reference"))
        assertNull(
            PaymentAppParser.parse(
                PaymentApp.PAYTM, "You paid ₹50", "RRN 123456789012\nUTR 123456789013",
            )?.details?.get("reference")
        )
        assertNull(PaymentApp.fromPackage("com.example.googlepay"))
    }
}
