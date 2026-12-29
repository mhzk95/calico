package com.mhzk.calico

internal data class PinThrottle(
    val failures: Int = 0,
    val boot: String = "",
    val retryAt: Long = 0,
) {
    private val delay: Long
        get() = when (failures) {
            in 0..4 -> 0
            5 -> 30_000
            6 -> 60_000
            7 -> 120_000
            8 -> 240_000
            9 -> 480_000
            else -> 900_000
        }

    fun forBoot(currentBoot: String, now: Long): PinThrottle {
        if (retryAt == 0L || boot == currentBoot) return this
        // An elapsed-time deadline from another boot is incomparable. Reapply
        // the current bounded delay once, using the new boot's clock.
        return copy(boot = currentBoot, retryAt = now + delay)
    }

    fun failed(currentBoot: String, now: Long): PinThrottle {
        val next = copy(failures = (failures + 1).coerceAtMost(10))
        return next.copy(boot = currentBoot, retryAt = if (next.delay == 0L) 0 else now + next.delay)
    }

    fun remaining(now: Long) = (retryAt - now).coerceAtLeast(0)
}
