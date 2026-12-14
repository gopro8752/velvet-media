package tv.velvet.data.streams

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamFailoverWatchdogTest {
    @Test fun silentStartupHasSixSecondBudgetAndTriggersOnlyOnce() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(5_999))
        assertTrue(watchdog.check(6_000))
        assertFalse(watchdog.check(6_500))
    }

    @Test fun startupThatKeepsBufferingStillStopsAtTwelveSeconds() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        for (time in 2_000L..10_000L step 2_000L) {
            assertFalse(watchdog.check(time, buffered = time))
        }
        assertFalse(watchdog.check(11_999, buffered = 11_999))
        assertTrue(watchdog.check(12_000, buffered = 12_000))
    }

    @Test fun initialMetadataCountsAsProgressButDurationCorrectionsDoNotHideAStall() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(5_000, duration = 100_000))
        assertFalse(watchdog.check(10_999, duration = 100_100))
        assertTrue(watchdog.check(11_000, duration = 100_200))
    }

    @Test fun rebufferAfterPlaybackLeavesRoomForBoundedTransportRecovery() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(1_000, position = 1_000, buffered = 8_000,
            buffering = false, playing = true))
        assertFalse(watchdog.check(2_000, position = 2_000, buffered = 8_000))
        assertFalse(watchdog.check(16_999, position = 2_000, buffered = 8_000))
        assertTrue(watchdog.check(17_000, position = 2_000, buffered = 8_000))
    }

    @Test fun arrivingBufferDuringRebufferRestartsTheNoProgressBudget() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(1_000, position = 1_000, buffered = 2_000,
            buffering = false, playing = true))
        assertFalse(watchdog.check(2_000, position = 2_000, buffered = 2_000))
        assertFalse(watchdog.check(6_000, position = 2_000, buffered = 3_000))
        assertFalse(watchdog.check(20_999, position = 2_000, buffered = 3_000))
        assertTrue(watchdog.check(21_000, position = 2_000, buffered = 3_000))
    }

    @Test fun pausedSuppressedAndIneligibleTimeDoesNotCountTowardRecovery() {
        for (guard in listOf("paused", "suppressed", "ineligible")) {
            val watchdog = StreamFailoverWatchdog().apply { reset(0) }
            assertFalse(watchdog.check(5_000))
            assertFalse(watchdog.check(30_000,
                playWhenReady = guard != "paused", suppressed = guard == "suppressed",
                eligible = guard != "ineligible"))
            assertFalse(watchdog.check(40_000))
            assertFalse(watchdog.check(45_999))
            assertTrue(watchdog.check(46_000))
        }
    }

    @Test fun nonBufferingAndPlayingStatesNeverTriggerADeadline() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(30_000, buffering = false))
        assertFalse(watchdog.check(60_000, playing = true))
        assertFalse(watchdog.check(90_000))
        assertFalse(watchdog.check(104_999))
        assertTrue(watchdog.check(105_000))
    }

    @Test fun sourceChangeOrExplicitSeekDropsOldDeadlineAndStartsFreshGrace() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(1_000, position = 1_000, buffering = false, playing = true))
        assertFalse(watchdog.check(2_000, position = 2_000))
        watchdog.reset(6_000, positionMs = 60_000, bufferedPositionMs = 60_000, durationMs = 100_000)
        assertFalse(watchdog.check(11_999, position = 60_000, buffered = 60_000, duration = 100_000))
        assertTrue(watchdog.check(12_000, position = 60_000, buffered = 60_000, duration = 100_000))
    }

    @Test fun recoveryRearmsOnlyAfterTheBufferingWindowEnds() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertTrue(watchdog.check(6_000))
        assertFalse(watchdog.check(6_500))
        assertFalse(watchdog.check(7_000, position = 1_000, buffering = false, playing = true))
        assertFalse(watchdog.check(8_000, position = 2_000))
        assertTrue(watchdog.check(23_000, position = 2_000))
    }

    @Test fun unacknowledgedHandoffCannotFailOverButGetsFreshBudgetOnceEligible() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0, positionMs = 120_000) }
        assertFalse(watchdog.check(60_000, position = 120_000, eligible = false))
        assertFalse(watchdog.check(90_000, position = 120_000, eligible = false))
        assertFalse(watchdog.check(91_000, position = 120_000))
        assertFalse(watchdog.check(96_999, position = 120_000))
        assertTrue(watchdog.check(97_000, position = 120_000))
    }

    @Test fun inPlaceRetryGetsAFiniteGraceAndCannotDelayStartup() {
        val startup = StreamFailoverWatchdog().apply { reset(0) }
        assertTrue(startup.check(6000, retryUntil = Long.MAX_VALUE))
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        assertFalse(watchdog.check(1000, position = 1000, buffering = false, playing = true))
        assertFalse(watchdog.check(2000, position = 2000))
        assertFalse(watchdog.check(17_000, position = 2000, retryUntil = 23_000))
        assertFalse(watchdog.check(22_999, position = 2000, retryUntil = 23_000))
        assertTrue(watchdog.check(23_000, position = 2000, retryUntil = 23_000))
    }

    @Test fun establishedPlaybackSeekRetainsTheMidstreamRetryBudget() {
        val watchdog = StreamFailoverWatchdog().apply {
            reset(1000, positionMs = 120_000, establishedPlayback = true)
        }
        assertFalse(watchdog.check(7000, position = 120_000, retryUntil = 22_000))
        assertFalse(watchdog.check(21_999, position = 120_000, retryUntil = 22_000))
        assertTrue(watchdog.check(22_000, position = 120_000, retryUntil = 22_000))
    }

    @Test fun evenAnInvalidRetryDeadlineCannotKeepTheSpinnerForever() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0) }
        watchdog.check(1000, position = 1000, buffering = false, playing = true)
        watchdog.check(2000, position = 2000)
        assertFalse(watchdog.check(31_999, position = 2000, retryUntil = Long.MAX_VALUE))
        assertTrue(watchdog.check(32_000, position = 2000, retryUntil = Long.MAX_VALUE))
    }

    @Test fun automaticSilentAttemptWithBackupStopsAtTwoSecondsOnce() {
        val watchdog = StreamFailoverWatchdog().apply { reset(100, fastStartup = true) }
        assertFalse(watchdog.check(2_099))
        assertTrue(watchdog.check(2_100))
        assertFalse(watchdog.check(2_600))
    }

    @Test fun startupProgressPermanentlyDisarmsShortDeadlineForThisAttempt() {
        for (kind in listOf("duration", "position", "buffer", "track")) {
            val watchdog = StreamFailoverWatchdog().apply { reset(0, fastStartup = true) }
            when (kind) {
                "duration" -> assertFalse(watchdog.check(1_900, duration = 100_000))
                "position" -> assertFalse(watchdog.check(1_900, position = 50))
                "buffer" -> assertFalse(watchdog.check(1_900, buffered = 50))
                else -> watchdog.metadataReceived(1_900)
            }
            assertFalse(watchdog.fastStartup)
            assertFalse(watchdog.check(2_000))
            assertFalse(watchdog.check(7_899))
            assertTrue(watchdog.check(7_900))
        }
    }

    @Test fun repeatedTrackMetadataDoesNotPostponeAStall() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0, fastStartup = true) }
        watchdog.metadataReceived(1_000)
        watchdog.metadataReceived(6_000)
        assertTrue(watchdog.check(7_000, duration = 90_000))
    }

    @Test fun removingTheOnlyBackupOrSeekingRestoresNormalStartupGrace() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0, fastStartup = true) }
        assertFalse(watchdog.check(2_000, fallbackAvailable = false))
        assertFalse(watchdog.check(5_999))
        assertTrue(watchdog.check(6_000))
        watchdog.reset(8_000, positionMs = 5_000, fastStartup = true)
        assertFalse(watchdog.check(10_000, position = 5_000))
        assertTrue(watchdog.check(14_000, position = 5_000))
        watchdog.reset(16_000, fastStartup = true)
        watchdog.reset(17_000)
        assertFalse(watchdog.check(19_000))
        assertTrue(watchdog.check(23_000))
    }

    @Test fun quickStartupStillHonorsAbsoluteCapAndEstablishedPlaybackGrace() {
        val watchdog = StreamFailoverWatchdog().apply { reset(0, fastStartup = true) }
        for (time in 1_000L..11_000L step 1_000L) assertFalse(watchdog.check(time, buffered = time))
        assertTrue(watchdog.check(12_000, buffered = 12_000))
        watchdog.reset(13_000, establishedPlayback = true, fastStartup = true)
        assertFalse(watchdog.check(27_999))
        assertTrue(watchdog.check(28_000))
    }

    private fun StreamFailoverWatchdog.check(
        now: Long,
        position: Long = 0,
        buffered: Long = 0,
        duration: Long = 0,
        buffering: Boolean = true,
        playing: Boolean = false,
        playWhenReady: Boolean = true,
        suppressed: Boolean = false,
        eligible: Boolean = true,
        retryUntil: Long = 0,
        fallbackAvailable: Boolean = true,
    ) = shouldFailover(now, position, buffered, duration, buffering, playing, playWhenReady, suppressed, eligible, retryUntil, fallbackAvailable)
}
