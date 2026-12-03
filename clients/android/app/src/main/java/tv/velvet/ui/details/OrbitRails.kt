package tv.velvet.ui.details

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import tv.velvet.data.model.*
import tv.velvet.ui.components.HorizontalPivotLocal
import tv.velvet.ui.home.orbitSelectable
import tv.velvet.ui.home.Ink
import tv.velvet.ui.home.Mint
import tv.velvet.ui.theme.VelvetFonts

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun OrbitRail(
    state: DetailsUiState,
    section: String,
    tab: FocusRequester,
    rail: FocusRequester,
    onEpisodeFocus: (Episode?) -> Unit,
    onPlay: (PlayTarget) -> Unit,
    onItemClick: (MediaItem) -> Unit,
    onEpisodeLongClick: (Episode) -> Unit,
    onSimilarLongClick: (MediaItem) -> Unit,
) {
    val details = state.details ?: return
    val positions = rememberSaveableStateHolder()
    val episodes = section == "Episodes"
    val related = remember(details) {
        val genres = details.item.genres.toSet()
        details.similar.sortedByDescending { candidate ->
            candidate.genres.count { it in genres } * 2.0 + (candidate.rating ?: 0.0) +
                if (candidate.backdropUrl != null) 1.0 else 0.0
        }
    }
    val count = when (section) {
        "Episodes" -> state.episodes.size
        "Cast" -> details.cast.size
        else -> details.similar.size
    }
    val modifier = Modifier.fillMaxWidth().focusRequester(rail)
        .focusProperties { up = tab }
    if (count == 0) {
        Text(if (state.episodesLoading) "Loading episodes…" else "No episodes available",
            modifier.padding(start = 42.dp, top = 14.dp).focusable(), color = Color.White.copy(.7f))
        return
    }
    val page = if (episodes) "season-${state.selectedSeason}" else section
    positions.SaveableStateProvider(page) {
        val target = state.playTarget
        var selected by rememberSaveable {
            val start = if (episodes && target?.season != null && target.episode != null) {
                state.episodes.indexOfFirst { it.covers(target.season, target.episode) }
            } else 0
            mutableIntStateOf(start.coerceAtLeast(0))
        }
        val current = selected.coerceIn(0, count - 1)
        val row = rememberLazyListState(initialFirstVisibleItemIndex = current)
        val fallback = remember { FocusRequester() }
        HorizontalPivotLocal {
            LazyRow(
                modifier = modifier.onFocusChanged { if (!it.hasFocus && episodes) onEpisodeFocus(null) }
                    .focusRestorer(fallback),
                state = row,
                contentPadding = PaddingValues(start = 42.dp, end = 42.dp, top = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(count) { index ->
                    var active by remember { mutableStateOf(false) }
                    val card = Modifier.then(if (index == current) Modifier.focusRequester(fallback) else Modifier)
                        .focusProperties { up = tab }
                        .onFocusChanged {
                            active = it.isFocused
                            if (active) {
                                selected = index
                                if (episodes) onEpisodeFocus(state.episodes[index])
                            }
                        }
                    when (section) {
                        "Cast" -> OrbitPortrait(details.cast[index], active, card.focusable())
                        "Episodes" -> {
                            val episode = state.episodes[index]
                            val watched = episode.coveredEpisodes.all { (it.season to it.episode) in state.watchedEpisodes }
                            val progress = state.progress?.takeIf {
                                it.season != null && it.episode != null && episode.covers(it.season, it.episode) &&
                                    it.durationMs > 0 && it.positionMs > 0
                            }?.let { (it.positionMs.toFloat() / it.durationMs).coerceIn(0f, 1f) }
                            OrbitLandscape(
                                title = episode.title, art = episode.stillUrl ?: details.item.backdropUrl,
                                active = active, modifier = card, badge = "E${episode.number}",
                                watched = watched, progress = progress,
                                click = { onPlay(PlayTarget(details.item.id, MediaType.SHOW, episode.season, episode.number)) },
                                hold = { onEpisodeLongClick(episode) },
                            )
                        }
                        else -> {
                            val item = related[index]
                            OrbitLandscape(item.title, item.backdropUrl ?: item.posterUrl, active, card,
                                click = { onItemClick(item) }, hold = { onSimilarLongClick(item) })
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun OrbitPortrait(member: CastMember, active: Boolean, modifier: Modifier) {
    Column(modifier.width(114.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(76.dp).border(2.dp, if (active) Mint else Color.White.copy(.12f), CircleShape)
            .padding(4.dp).clip(CircleShape).background(Color(0xff243340)), contentAlignment = Alignment.Center) {
            Text(member.name.take(1), fontSize = 23.sp, color = Mint)
            AsyncImage(member.profileUrl, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
                alignment = Alignment.TopCenter)
        }
        Spacer(Modifier.height(5.dp))
        RailLabel(member.name, active)
        member.role?.let {
            Text(it, fontFamily = VelvetFonts.Body, fontSize = 11.sp, lineHeight = 14.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color.White.copy(.63f))
        }
    }
}

@Composable
private fun OrbitLandscape(
    title: String, art: String?, active: Boolean, modifier: Modifier,
    badge: String? = null, watched: Boolean = false, progress: Float? = null,
    click: () -> Unit, hold: () -> Unit,
) {
    val ring by animateColorAsState(if (active) Mint else Color.White.copy(.13f), tween(110), label = "Card focus")
    val context = LocalContext.current
    val image = remember(art) { ImageRequest.Builder(context).data(art).size(480, 270).build() }
    Column(modifier.width(166.dp).orbitSelectable(click, hold)) {
        Box(Modifier.fillMaxWidth().height(94.dp).border(if (active) 2.dp else 1.dp, ring, RoundedCornerShape(13.dp))
            .padding(4.dp).clip(RoundedCornerShape(9.dp)).background(Color(0xff1d2732))) {
            AsyncImage(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            if (badge != null) Text(badge, Modifier.padding(6.dp).background(Ink.copy(.82f), CircleShape)
                .padding(horizontal = 7.dp, vertical = 2.dp), fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold, color = Color.White)
            if (watched) Icon(Icons.Default.CheckCircle, "Watched", Modifier.align(Alignment.TopEnd)
                .padding(6.dp).size(17.dp).background(Ink.copy(.8f), CircleShape), tint = Mint)
            if (progress != null) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(progress)
                .height(3.dp).background(Mint))
        }
        Spacer(Modifier.height(5.dp))
        RailLabel(title, active, Modifier.padding(horizontal = 4.dp))
    }
}

@Composable
private fun RailLabel(text: String, active: Boolean, modifier: Modifier = Modifier) {
    Text(text, modifier, fontFamily = VelvetFonts.Display, fontSize = 13.sp, lineHeight = 16.sp,
        fontWeight = FontWeight.Medium, color = if (active) Mint else Color.White,
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}
