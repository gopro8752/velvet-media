package tv.velvet.data.streams

import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import tv.velvet.data.model.SourceReadiness
import tv.velvet.data.model.StreamOption

/** Exercise the same Rust ranking and polling policy used by the Android player. */
class StartupQualityTest {
    private val ready = SourceReadiness("ready")
    private val pending = SourceReadiness("unverified")
    private val failed = SourceReadiness("unavailable")
    private val top = StreamOption("top", "Film.2160p.REMUX.DV.HDR10.TrueHD.Atmos",
        "2160p", 60, "Test", bingeGroup = "top")
    private val mid = StreamOption("mid", "Film.2160p.WEB-DL.HDR10.AAC",
        "2160p", 60, "Test", bingeGroup = "mid")
    private val low = StreamOption("low", "Film.1080p.WEB-DL.AAC",
        "1080p", 10, "Test", bingeGroup = "low")

    @Test fun aSlowerRemuxWinsAndPollingOnlyRequestsBetterPendingOptions() = runBlocking {
        var clock = 0L
        val sources = listOf(top, mid, low)
        val calls = mutableListOf<List<String>>()
        val health = awaitQualityReadiness(sources, false, { clock }, { clock += it }) { requested, refresh ->
            assertEquals(calls.isNotEmpty(), refresh)
            calls += requested.map { it.url }
            when (clock) {
                0L -> mapOf("low" to ready, "mid" to pending, "top" to pending)
                100L -> mapOf("mid" to ready)
                200L -> mapOf("top" to pending)
                else -> mapOf("top" to ready)
            }
        }
        assertEquals(listOf(listOf("top", "mid", "low"), listOf("top", "mid"),
            listOf("top"), listOf("top")), calls)
        assertEquals(300L, clock)
        assertEquals(sources, startupCandidates(sources, health))
    }

    @Test fun autoplayRefreshReplacesStaleRanksBeforeChoosingBetweenTwoReadySources() = runBlocking {
        val old = listOf(low.copy(sourceReadiness = ready), top.copy(sourceReadiness = failed))
        val ranked = StreamRepositoryImpl.ranked(old, "2160p")
        val fresh = awaitQualityReadiness(ranked, true, { 0L }, { error("unnecessary delay") }) { requested, force ->
            assertTrue(force)
            assertEquals(listOf("top", "low"), requested.map { it.url })
            requested.associate { it.url to ready }
        }
        assertEquals("top", startupCandidates(ranked, fresh).first().url)
    }

    @Test fun aWarmBestDoesNotQueryEvenIfTheFallbackIsMissingMetadata() = runBlocking {
        val cached = top.copy(sourceReadiness = ready, readinessObservedAtMs = 50L)
        val result = awaitQualityReadiness(listOf(cached, low), false, { 60L }, { error("delay") }) { _, _ ->
            error("already have the best")
        }
        assertEquals(ready, result["top"])
    }

    @Test fun aKnownFailedUpgradeAndLastUnverifiedOptionDoNotDelayStartup() = runBlocking {
        for (remaining in listOf(ready, pending)) {
            val sources = listOf(top, low)
            val result = awaitQualityReadiness(sources, false, pause = { error("delay") }) { _, _ ->
                mapOf("top" to failed, "low" to remaining)
            }
            assertEquals(listOf(low), startupCandidates(sources, result))
        }
    }

    @Test fun aBetterResponseDoesNotResetTheOriginalReadyDeadline() = runBlocking {
        var clock = 0L
        val sources = listOf(top, mid, low)
        val result = awaitQualityReadiness(sources, false, { clock }, { clock += it }) { _, _ ->
            when {
                clock == 0L -> mapOf("low" to ready, "mid" to pending, "top" to pending)
                clock >= 500 && clock < 600 -> mapOf("mid" to ready)
                else -> mapOf("top" to pending)
            }
        }
        assertEquals(1_950L, clock)
        assertEquals(listOf(mid, low, top), startupCandidates(sources, result))
    }

    @Test fun unverifiedOptionsStopAtTheAbsoluteBudgetAndCheckOnceNearTheDeadline() = runBlocking {
        var clock = 0L
        val sources = listOf(top, mid)
        val result = awaitQualityReadiness(sources, false, { clock }, { clock += it }) { _, _ ->
            mapOf("top" to pending, "mid" to if (clock >= 3_450L) ready else pending)
        }
        assertEquals(3_450L, clock)
        assertEquals(mid, startupCandidates(sources, result).first())
    }

    @Test fun inFlightTimeoutRetainsAWorkingFallback() = runBlocking {
        var clock = 0L
        var polls = 0
        val result = awaitQualityReadiness(listOf(top, low), false, { clock }, { clock += it }) { _, _ ->
            if (++polls == 1) {
                clock = 3_490L
                mapOf("low" to ready, "top" to pending)
            } else {
                delay(1_000L)
                mapOf("top" to ready)
            }
        }
        assertEquals(2, polls)
        assertEquals(ready, result["low"])
        assertEquals(pending, result["top"])
    }

    @Test fun continuityBreaksOnlyFullQualityTiesAndNeverLowersReadiness() {
        val smaller = top.copy(url = "small", bingeGroup = "small", sizeBytes = 59)
        val tie = top.copy(url = "same", bingeGroup = "same")
        val ordered = listOf(top, tie, smaller, mid)
        assertNull(ordered.tiedGroup("small"))
        assertNull(ordered.tiedGroup("mid"))
        assertEquals(tie, ordered.tiedGroup("same"))
        assertEquals(top, startupCandidates(ordered, emptyMap(), preferred = smaller).first())
        assertEquals(top, startupCandidates(ordered, emptyMap(), preferred = mid).first())
        assertEquals(tie, startupCandidates(ordered, emptyMap(), preferred = tie).first())
        assertEquals(top, startupCandidates(ordered, mapOf("top" to ready), preferred = tie).first())
    }

    @Test fun aPendingTieDoesNotMakeTheReadySourceWait() = runBlocking {
        val tie = top.copy(url = "tie")
        val result = awaitQualityReadiness(listOf(top, tie), false, pause = { error("delay") }) { _, _ ->
            mapOf("top" to pending, "tie" to ready)
        }
        assertEquals(tie, startupCandidates(listOf(top, tie), result).first())
    }
}
