package tv.velvet.data.streams

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import tv.velvet.data.model.SourceReadiness
import tv.velvet.data.model.StreamOption

private const val READINESS_LIFETIME_MS = 5_000L
internal const val FAST_FALLBACK_WAIT_MS = 450L

private fun StreamOption.freshReadiness(nowMs: Long) =
    sourceReadiness?.takeIf { nowMs - readinessObservedAtMs in 0..READINESS_LIFETIME_MS }

/** Carry the server's snapshot to the next attempt without extending a cached hint's age. */
internal fun StreamOption.withObservedReadiness(
    snapshot: Map<String, SourceReadiness>,
    observedAtMs: Long,
): StreamOption {
    val result = snapshot[url]
    if (result != null && result === sourceReadiness) return this
    // Failure to poll is not evidence that an unavailable source has recovered.
    if (result == null && sourceReadiness?.status == "unavailable") return this
    return copy(sourceReadiness = result, readinessObservedAtMs = if (result == null) 0 else observedAtMs)
}

/** Filter again at the deadline, since the user or display can change during startup. */
internal fun hasStartupAlternative(
    streams: List<StreamOption>,
    currentUrl: String?,
    attempted: Set<String>,
    verdictRank: (StreamOption) -> Int,
    selectable: (StreamOption) -> Boolean,
): Boolean = streams.any { candidate ->
    candidate.url.isNotBlank() && candidate.url != currentUrl && candidate.url !in attempted &&
        candidate.sourceReadiness?.status != "unavailable" && verdictRank(candidate) != 2 && selectable(candidate)
}

/** Only an opening verified recently enough to remain warm may avoid a new poll. */
internal suspend fun fallbackReadiness(
    remaining: List<StreamOption>,
    nowMs: Long,
    fastStartup: Boolean,
    verdictRank: (StreamOption) -> Int,
    refresh: suspend (Long) -> Map<String, SourceReadiness>,
): Map<String, SourceReadiness> {
    if (remaining.isEmpty()) return emptyMap()
    // Keep negative evidence until a new server result supersedes it. Neither
    // a partial refresh nor a fresh ready neighbour can revive another release.
    val unavailable = remaining.mapNotNull { stream ->
        stream.sourceReadiness?.takeIf { it.status == "unavailable" }?.let { stream.url to it }
    }.toMap()
    if (fastStartup) {
        val cached = remaining.mapNotNull { stream ->
            stream.freshReadiness(nowMs)?.let { stream.url to it }
        }.toMap()
        if (remaining.any { cached[it.url]?.status == "ready" && verdictRank(it) != 2 }) {
            return unavailable + cached
        }
    }
    // Give the inner poll a short margin to return any partial results.
    val updates = if (fastStartup) withTimeoutOrNull(FAST_FALLBACK_WAIT_MS) {
        refresh(FAST_FALLBACK_WAIT_MS - 50L)
    }.orEmpty() else refresh(2_000L)
    return unavailable + updates
}

/** Cached server metadata only: this never opens media or starts a byte probe. */
internal suspend fun startupReadinessSnapshot(
    streams: List<StreamOption>,
    nowMs: Long,
    forceRefresh: Boolean,
    bulkQuery: (suspend (List<StreamOption>) -> Map<String, SourceReadiness>?)? = null,
    query: suspend (StreamOption) -> SourceReadiness?,
): Map<String, SourceReadiness> {
    val results = ConcurrentHashMap<String, SourceReadiness>()
    if (!forceRefresh) streams.forEach { stream ->
        stream.freshReadiness(nowMs)?.let { results[stream.url] = it }
    }
    val requested = streams.filterNot { results.containsKey(it.url) }
        // A previously ready source can sit far below many unusable remuxes.
        .sortedBy { if (it.sourceReadiness?.status == "ready") 0 else 1 }
        .distinctBy { it.url }
    if (bulkQuery != null && requested.isNotEmpty()) {
        var unsupported = false
        withTimeoutOrNull(1_000) {
            val bulk = bulkQuery(requested)
            if (bulk == null) unsupported = true else results.putAll(bulk)
        }
        // Timeouts/auth/network failures must not fan out into hundreds of requests.
        // Only an old backend's explicit unsupported response enables legacy polling.
        if (!unsupported) return results.toMap()
    }
    val slots = Semaphore(4)
    withTimeoutOrNull(1_000) {
        coroutineScope {
            requested.map { stream -> async {
                slots.withPermit { query(stream)?.let { results[stream.url] = it } }
            } }.awaitAll()
        }
    }
    // Keep completed answers when one server request missed the total deadline.
    return results.toMap()
}

/** Give the server's parallel preparation a brief head start, without opening media. */
internal suspend fun awaitStartupReadiness(
    streams: List<StreamOption>,
    forceRefresh: Boolean,
    waitForReadyMs: Long,
    snapshot: suspend (Boolean) -> Map<String, SourceReadiness>,
): Map<String, SourceReadiness> {
    if (streams.isEmpty() || waitForReadyMs <= 0) return snapshot(forceRefresh)
    var latest = emptyMap<String, SourceReadiness>()
    withTimeoutOrNull(waitForReadyMs) {
        latest = snapshot(forceRefresh)
        while (latest.values.none { it.status == "ready" } &&
            streams.any { latest[it.url]?.status != "unavailable" }) {
            delay(200)
            val fresh = snapshot(true)
            latest = latest.filterValues { it.status == "unavailable" } + fresh
        }
    }
    return latest
}

/** A mismatch stays last; confirmed and unknown episode titles share the quality tier. */
internal fun startupCandidates(
    ordered: List<StreamOption>,
    readiness: Map<String, SourceReadiness>,
    verdictRank: (StreamOption) -> Int = { 1 },
    preferred: StreamOption? = null,
    preferPreparedPosition: Boolean = false,
): List<StreamOption> {
    fun readyRank(stream: StreamOption) = if (readiness[stream.url]?.status == "ready") 0 else 1
    fun mismatchRank(stream: StreamOption) = if (verdictRank(stream) == 2) 1 else 0
    val eligible = ordered.filterNot { readiness[it.url]?.status == "unavailable" }
        .sortedWith(compareBy<StreamOption> { mismatchRank(it) }.thenBy { readyRank(it) })
    // A mid-play alternate verified at the current position is more useful than
    // a higher-quality source with only its opening warmed. Initial sticky group
    // preference stays within the best quality/readiness tier. Neither can revive
    // an unavailable source or promote an episode-title mismatch.
    val first = eligible.firstOrNull() ?: return emptyList()
    val promoted = preferred?.takeIf { wanted -> eligible.any { it.url == wanted.url } &&
        mismatchRank(wanted) == mismatchRank(first) &&
        (preferPreparedPosition || (readyRank(wanted) == readyRank(first) && wanted.quality == first.quality)) }
    return if (promoted == null) eligible else listOf(promoted) + eligible.filterNot { it.url == promoted.url }
}
