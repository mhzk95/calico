package com.mhzk.calico

import org.junit.Assert.assertEquals
import org.junit.Test

class PinThrottleTest {
    @Test
    fun delayStartsAtFiveAndCapsAtFifteenMinutes() {
        var throttle = PinThrottle()
        var now = 4_000L
        for (delay in listOf(0L, 0, 0, 0, 30_000, 60_000, 120_000, 240_000, 480_000, 900_000, 900_000)) {
            throttle = throttle.failed("boot:12", now)
            assertEquals(delay, throttle.remaining(now))
            now += delay
            assertEquals(0L, throttle.remaining(now))
        }
        assertEquals(10, throttle.failures)
    }

    @Test
    fun processRestartUsesTheStoredDeadlineOnTheSameBoot() {
        val saved = PinThrottle(6, "boot:12", 80_000)
        assertEquals(saved, saved.forBoot("boot:12", 50_000))
        assertEquals(30_000L, saved.remaining(50_000))
        assertEquals(0L, saved.forBoot("boot:12", 90_000).remaining(90_000))
    }

    @Test
    fun rebootReappliesTheDelayOnceEvenWhenUptimeExceedsTheOldDeadline() {
        val saved = PinThrottle(6, "boot:12", 80_000)
        val restored = saved.forBoot("boot:13", 100_000)
        assertEquals(60_000L, restored.remaining(100_000))
        assertEquals(restored, restored.forBoot("boot:13", 120_000))
        assertEquals(40_000L, restored.remaining(120_000))
        assertEquals(0L, restored.remaining(160_000))
    }

    @Test
    fun legacyDeadlineIsRebasedWithoutUsingWallClockTime() {
        val saved = PinThrottle(failures = 5, retryAt = 1_800_000_000_000)
        val restored = saved.forBoot("boot:12", 9_000)
        assertEquals(30_000L, restored.remaining(9_000))
        assertEquals(10_000L, restored.forBoot("boot:12", 29_000).remaining(29_000))
    }
}
