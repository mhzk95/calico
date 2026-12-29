package com.mhzk.calico

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.ZonedDateTime

class DraftRemindersTest {
    @Test
    fun choosesTheNextMorningOrEveningInLocalTime() {
        val morning = ZonedDateTime.parse("2026-12-23T10:00+05:30[Asia/Kolkata]")
        val evening = morning.withHour(18)
        assertEquals(morning, nextDraftReminder(morning.minusMinutes(1)))
        assertEquals(evening, nextDraftReminder(morning))
        assertEquals(evening, nextDraftReminder(evening.minusMinutes(1)))
        assertEquals(morning.plusDays(1), nextDraftReminder(evening.plusHours(3)))
    }

    @Test
    fun keepsTheMorningTimeAcrossAClockChange() {
        val evening = ZonedDateTime.parse("2026-03-07T18:15-05:00[America/New_York]")
        val morning = ZonedDateTime.parse("2026-03-08T10:00-04:00[America/New_York]")
        assertEquals(morning, nextDraftReminder(evening))
    }
}
