package tv.velvet.data.streams

import tv.velvet.core.VelvetCore

/**
 * Bounds buffering waits independently of the player's HTTP retry policy.
 * Call on the player thread with monotonic time; reset on each source or explicit seek.
 * The caller owns candidate selection, retry limits and handoff/queue eligibility.
 */
internal class StreamFailoverWatchdog {
    private var bufferingStartedAt: Long? = null
    private var lastProgressAt = 0L
    private var lastPositionMs = 0L
    private var lastBufferedPositionMs = 0L
    private var hasPlayed = false
    private var triggered = false
    private var metadataSeen = false
    var fastStartup = false
        private set

    fun reset(
        nowMs: Long,
        positionMs: Long = 0,
        bufferedPositionMs: Long = 0,
        durationMs: Long = 0,
        establishedPlayback: Boolean = false,
        fastStartup: Boolean = false,
    ) {
        bufferingStartedAt = nowMs
        lastProgressAt = nowMs
        recordPosition(positionMs, bufferedPositionMs)
        hasPlayed = establishedPlayback
        metadataSeen = durationMs > 0
        this.fastStartup = fastStartup && !establishedPlayback && !metadataSeen &&
            positionMs <= 0 && bufferedPositionMs <= 0
        triggered = false
    }

    /** A real track can arrive before duration is available for progressive media. */
    fun metadataReceived(nowMs: Long) {
        fastStartup = false
        if (!metadataSeen && !hasPlayed) lastProgressAt = nowMs
        metadataSeen = true
    }

    /** Returns true once per stalled buffering window, never while paused or ineligible. */
    fun shouldFailover(
        nowMs: Long,
        positionMs: Long,
        bufferedPositionMs: Long,
        durationMs: Long,
        buffering: Boolean,
        isPlaying: Boolean,
        playWhenReady: Boolean,
        suppressed: Boolean,
        eligible: Boolean,
        inPlaceRetryUntilMs: Long = 0,
        fallbackAvailable: Boolean = true,
    ): Boolean {
        val progressed = positionMs > lastPositionMs ||
            bufferedPositionMs > lastBufferedPositionMs ||
            (durationMs > 0 && !metadataSeen)
        if (durationMs > 0) metadataSeen = true
        // Losing a timeline or draining a buffer must never re-arm a shorter timeout.
        if (progressed || isPlaying || !fallbackAvailable) fastStartup = false
        recordPosition(positionMs, bufferedPositionMs)
        if (isPlaying) hasPlayed = true

        if (!eligible || !playWhenReady || suppressed || !buffering || isPlaying) {
            bufferingStartedAt = null
            lastProgressAt = nowMs
            triggered = false
            return false
        }

        val startedAt = bufferingStartedAt ?: nowMs.also {
            bufferingStartedAt = it
            lastProgressAt = it
        }
        if (progressed) lastProgressAt = nowMs
        if (triggered) return false

        return VelvetCore.failover(nowMs, startedAt, lastProgressAt, inPlaceRetryUntilMs, hasPlayed, fastStartup)
            .also { if (it) triggered = true }
    }

    private fun recordPosition(positionMs: Long, bufferedPositionMs: Long) {
        lastPositionMs = positionMs.coerceAtLeast(0)
        lastBufferedPositionMs = bufferedPositionMs.coerceAtLeast(0)
    }
}
