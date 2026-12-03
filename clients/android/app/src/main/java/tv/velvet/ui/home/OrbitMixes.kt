package tv.velvet.ui.home

import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import kotlin.math.abs

internal data class OrbitMix(val id: String, val title: String, val items: List<MediaItem>)

private val MediaItem.identity get() = type to id
private val MediaItem.releaseYear get() = year?.take(4)?.toIntOrNull()

private val holidayTitles = mapOf(
    "holiday_christmas" to "Holiday lights",
    "holiday_halloween" to "Midnight movies",
    "holiday_thanksgiving" to "Home for the holidays",
    "holiday_newyear" to "After midnight",
    "holiday_valentines" to "Love stories",
)

// The saved cards usually carry a year and format but no genres. Use those
// signals even on a cold launch, without fetching details for an entire library.
private class Taste(seeds: List<MediaItem>) {
    private val genres = seeds.flatMap { it.genres }.groupingBy { it }.eachCount()
    private val years = seeds.mapNotNull { it.releaseYear }
    private val formats = seeds.groupingBy { it.type }.eachCount()

    fun affinity(item: MediaItem): Double {
        val genre = item.genres.maxOfOrNull { genres[it] ?: 0 } ?: 0
        val year = item.releaseYear
        val nearby = if (year == null) 0 else years.count { abs(it - year) <= 4 }
        val format = formats[item.type] ?: 0
        return genre.coerceAtMost(3) * 1.5 + nearby.coerceAtMost(4) * 0.45 + format * 0.14
    }
}

/** Recompose from the enabled catalog in display order. Row keys are TMDB row IDs. */
internal fun orbitMixes(
    rows: List<Pair<String, List<MediaItem>>>,
    favorites: List<MediaItem>,
    watching: List<MediaItem>,
): List<OrbitMix> {
    val seeds = (watching.take(8) + favorites.take(8)).distinctBy { it.identity }
    val taste = Taste(seeds)
    val saved = (watching + favorites).mapTo(hashSetOf()) { it.identity }
    val availableRows = rows.filterNot { (id, _) -> id == "coming_soon" || id == "in_theaters" }
    // Reward the first few titles in each source so a long genre row cannot
    // displace every other source. Stable ties keep remote navigation repeatable.
    val ranked = availableRows.flatMap { (id, items) ->
        items.mapIndexedNotNull { index, item ->
            if (item.identity in saved) return@mapIndexedNotNull null
            val priority = when (id) {
                "top10_today", "trending_shows", "popular_now" -> 1.0
                "new_to_stream", "acclaimed", "hidden_gems" -> 0.5
                else -> 0.0
            }
            val score = taste.affinity(item) + priority + (item.rating ?: 6.0) * 0.5 +
                (if (item.backdropUrl != null) 0.65 else 0.0) - index * 0.11
            item to score
        }
    }.sortedByDescending { it.second }.map { it.first }.distinctBy { it.identity }
    if (ranked.isEmpty()) return emptyList()

    val result = mutableListOf<OrbitMix>()
    // Avoid a wall of near-identical picks. Lead with different genres and
    // formats, then fill from the rest when the catalog is narrow.
    val counts = mutableMapOf<Pair<MediaType, String?>, Int>()
    val varied = ranked.filter { item ->
        val key = item.type to item.genres.firstOrNull()
        val count = counts.getOrDefault(key, 0)
        counts[key] = count + 1
        count < 2
    }
    val picks = (varied + ranked).distinctBy { it.identity }.take(14)
    result += OrbitMix("for_you", "For you", picks)
    val featured = picks.mapTo(hashSetOf()) { it.identity }

    // Keep only collections with a substantial fresh selection. A title belongs
    // to at most one editorial collection, even if it matches several moods.
    fun collect(id: String, title: String, matches: (MediaItem) -> Boolean) {
        val items = ranked.filter { it.identity !in featured && matches(it) }.take(16)
        if (items.size < 4) return
        result += OrbitMix(id, title, items)
        items.mapTo(featured) { it.identity }
    }

    for ((id, items) in availableRows) {
        val title = holidayTitles[id] ?: continue
        val seasonal = items.mapTo(hashSetOf()) { it.identity }
        collect(id, title) { it.identity in seasonal }
    }
    collect("short_films", "Under 100 minutes") {
        it.type == MediaType.MOVIE && (it.runtimeMinutes ?: 0) in 1..99
    }
    collect("after_dark", "After dark") {
        it.genres.any { genre -> genre == "Horror" || genre == "Mystery" || genre == "Thriller" }
    }
    collect("other_worlds", "Other worlds") {
        it.genres.any { genre -> genre == "Sci-Fi" || genre == "Fantasy" || genre == "Sci-Fi & Fantasy" }
    }
    collect("comic_relief", "Comic relief") { "Comedy" in it.genres }
    collect("rewind", "Y2K rewind") { (it.releaseYear ?: 0) in 1998..2009 }
    collect("high_stakes", "High stakes") {
        it.genres.any { genre -> genre == "Crime" || genre == "Action" || genre == "Action & Adventure" }
    }
    collect("true_stories", "True stories") { "Documentary" in it.genres }
    return result
}
