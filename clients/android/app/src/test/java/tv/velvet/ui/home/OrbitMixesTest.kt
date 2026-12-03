package tv.velvet.ui.home

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType

class OrbitMixesTest {
    private fun movie(id: Int, genre: String) =
        MediaItem(id, MediaType.MOVIE, "Film $id", genres = listOf(genre))

    @Test fun profileSignalsWorkWithoutStoredGenresAndIdsStayScopedToType() {
        val watching = MediaItem(1, MediaType.SHOW, "Series", year = "2004–2012")
        val older = movie(1, "Adventure").copy(year = "2005")
        val recent = movie(2, "Comedy").copy(year = "2024")
        val rows = listOf(
            "popular_now" to listOf(recent, watching, older, older),
            "coming_soon" to listOf(movie(3, "Adventure")),
            "in_theaters" to listOf(movie(4, "Comedy")),
        )
        val forYou = orbitMixes(rows, emptyList(), listOf(watching)).first()
        assertEquals(listOf(older, recent), forYou.items)
        val favorites = listOf(movie(5, "Comedy"))
        assertEquals(recent, orbitMixes(rows, favorites, listOf(watching)).first().items.first())
    }

    @Test fun collectionsStayDistinctAndOnlyCountKnownMovieRuntimes() {
        val discovery = (1..14).map { movie(it, "Genre $it").copy(rating = 9.0) }
        val short = (21..24).map { movie(it, "Comedy").copy(runtimeMinutes = 99) }
        val other = listOf(
            movie(25, "Comedy").copy(runtimeMinutes = 100),
            movie(26, "Comedy").copy(runtimeMinutes = 0),
            movie(27, "Comedy"),
            movie(28, "Comedy").copy(type = MediaType.SHOW, runtimeMinutes = 30),
        )
        val mixes = orbitMixes(
            listOf("popular_now" to discovery, "comedy" to (short + other)),
            favorites = emptyList(),
            watching = emptyList(),
        )
        val all = mixes.flatMap { it.items }
        assertEquals(all.distinct(), all)
        assertEquals(short, mixes.single { it.id == "short_films" }.items)
        assertEquals(other, mixes.single { it.id == "comic_relief" }.items)
        assertTrue(orbitMixes(emptyList(), emptyList(), emptyList()).isEmpty())
    }
}
