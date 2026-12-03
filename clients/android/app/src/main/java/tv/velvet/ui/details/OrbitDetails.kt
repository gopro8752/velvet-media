package tv.velvet.ui.details

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.input.key.*
import kotlinx.coroutines.launch
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import tv.velvet.data.model.*
import tv.velvet.ui.home.*
import tv.velvet.ui.theme.VelvetFonts

@Composable
internal fun OrbitDetails(
    state: DetailsUiState,
    onPlay: (PlayTarget) -> Unit,
    onItemClick: (MediaItem) -> Unit,
    onToggleMyList: () -> Unit,
    onStartOver: () -> Unit,
    onSelectSeason: (Int) -> Unit,
    onEpisodeLongClick: (Episode) -> Unit,
    onSeasonLongClick: (Season) -> Unit,
    onSimilarLongClick: (MediaItem) -> Unit,
) {
    val details = state.details ?: return
    val item = details.item
    val seasons = details.seasons.filter { it.number > 0 }
    val tabs = buildList {
        if (seasons.isNotEmpty()) add("Episodes")
        if (details.cast.isNotEmpty()) add("Cast")
        if (details.similar.isNotEmpty()) add("More like this")
    }
    var section by rememberSaveable(item.id) { mutableStateOf(tabs.firstOrNull().orEmpty()) }
    val play = remember { FocusRequester() }
    val tabFocus = remember(tabs) { tabs.associateWith { FocusRequester() } }
    val rail = remember { FocusRequester() }
    val scope = rememberCoroutineScope()
    var episode by remember { mutableStateOf<Episode?>(null) }
    var seasonsOpen by remember { mutableStateOf(false) }
    var overviewOpen by remember { mutableStateOf(false) }
    var lastFocus by rememberSaveable { mutableStateOf("play") }
    val tab = tabFocus[section]
    val populated = section != "Episodes" || state.episodes.isNotEmpty()
    val preview = episode
    LaunchedEffect(item.id) {
        val restore = when {
            lastFocus == "rail" && populated -> rail
            lastFocus == "tab" -> tab
            else -> play
        }
        if (restore?.requestFocus() != true) play.requestFocus()
    }
    Box(Modifier.fillMaxSize().background(Ink)) {
        OrbitArt(preview?.stillUrl?.replace("/w400/", "/original/") ?: item.backdropUrl ?: item.posterUrl)
        Column(Modifier.align(Alignment.BottomStart).padding(start = 42.dp, bottom = 211.dp)
            .width(445.dp)) {
            if (preview == null) {
                TitleBlock(details, seasons.size)
            } else {
                EpisodeBlock(item, preview)
            }
            val overview = preview?.overview ?: item.overview
            if (!overview.isNullOrBlank()) {
                Spacer(Modifier.height(8.dp))
                var focused by remember { mutableStateOf(false) }
                Text(overview, Modifier.focusProperties { down = play }.onFocusChanged { focused = it.isFocused }
                    .clip(RoundedCornerShape(7.dp)).background(if (focused) Mint.copy(.18f) else Color.Transparent)
                    .clickable { overviewOpen = true }.padding(vertical = 3.dp),
                    color = if (focused) Mint else Color.White.copy(.88f), fontFamily = VelvetFonts.Body,
                    fontSize = 14.sp, lineHeight = 18.sp, maxLines = 5, overflow = TextOverflow.Ellipsis)
                if (overviewOpen) OrbitSynopsis(item.title, overview) { overviewOpen = false }
            }
            Spacer(Modifier.height(15.dp))
            Row(Modifier.focusProperties { if (tab != null) down = tab }
                .onFocusChanged { if (it.hasFocus) lastFocus = "play" },
                horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                OrbitButton(Icons.Default.PlayArrow, preview?.let { "Play E${it.number}" } ?: state.playLabel,
                    Modifier.focusRequester(play), primary = true) {
                    if (preview != null) onPlay(PlayTarget(item.id, item.type, preview.season, preview.number))
                    else state.playTarget?.let(onPlay)
                }
                OrbitButton(if (state.inMyList) Icons.Default.Check else Icons.Default.Add,
                    if (state.inMyList) "In My List" else "My List", action = onToggleMyList)
                if (state.showStartOver) OrbitButton(Icons.Default.Replay, "Start over", action = onStartOver)
            }
        }
        if (tab != null) {
            Column(Modifier.fillMaxWidth().align(Alignment.BottomCenter).padding(bottom = 15.dp)) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 42.dp).height(43.dp)
                    .focusProperties { up = play }
                    .onPreviewKeyEvent { event ->
                        if (event.key != Key.DirectionDown || event.type != KeyEventType.KeyDown) {
                            return@onPreviewKeyEvent false
                        }
                        // A fast Right, Down can arrive while the previous tab still owns the row.
                        scope.launch {
                            withFrameNanos { }
                            if (section != "Episodes" || state.episodes.isNotEmpty()) rail.requestFocus()
                        }
                        true
                    },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(Modifier.clip(CircleShape).background(Color(0x9a252c38))
                        .border(.8.dp, Color.White.copy(.15f), CircleShape).padding(3.dp)) {
                        tabs.forEach { label ->
                            var focused by remember(label) { mutableStateOf(false) }
                            val surface by animateColorAsState(when {
                                focused -> Mint
                                section == label -> Color.White.copy(.16f)
                                else -> Color.Transparent
                            }, label = "Section")
                            val caption = if (label == "Episodes") "Episodes  ·  S${state.selectedSeason ?: seasons.first().number}  ▾" else label
                            Text(caption, Modifier.focusRequester(tabFocus.getValue(label)).onFocusChanged {
                                focused = it.isFocused
                                if (focused) {
                                    section = label
                                    lastFocus = "tab"
                                }
                            }.clip(CircleShape).background(surface).clickable {
                                if (label == "Episodes") seasonsOpen = true
                                else if (section == label && populated) rail.requestFocus()
                                else section = label
                            }.padding(horizontal = 16.dp, vertical = 7.dp),
                                color = if (focused) Ink else if (section == label) Mint else Color.White.copy(.76f),
                                fontFamily = VelvetFonts.Display, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    if (section == "Episodes" && populated) {
                        val hint = if (episode != null) "Hold OK for episode options" else "OK to change season"
                        Text(hint, color = Color.White.copy(.72f), fontSize = 12.sp)
                    }
                }
                Spacer(Modifier.height(7.dp))
                Box(Modifier.fillMaxWidth().height(132.dp).onFocusChanged {
                    if (it.hasFocus) lastFocus = "rail"
                }.focusGroup()) {
                    OrbitRail(state, section, tab, rail, { episode = it }, onPlay, onItemClick,
                        onEpisodeLongClick, onSimilarLongClick)
                }
            }
        }
        if (seasonsOpen) OrbitSeasons(seasons, state.selectedSeason,
            close = { seasonsOpen = false },
            choose = {
                section = "Episodes"
                onSelectSeason(it)
                seasonsOpen = false
                tabFocus["Episodes"]?.requestFocus()
            },
            actions = {
                seasonsOpen = false
                onSeasonLongClick(it)
            })
    }
}

@Composable
private fun TitleBlock(details: MediaDetails, seasonCount: Int) {
    val item = details.item
    val genre = item.genres.take(2).joinToString("  /  ")
    val kind = if (item.type == MediaType.MOVIE) "Movie" else "Series"
    Eyebrow(if (genre.isBlank()) kind else "$kind   /   $genre")
    Spacer(Modifier.height(12.dp))
    var loaded by remember(item.logoUrl) { mutableStateOf(false) }
    Box(Modifier.width(355.dp).height(85.dp), contentAlignment = Alignment.CenterStart) {
        if (!loaded) DisplayTitle(item.title)
        if (item.logoUrl != null) AsyncImage(item.logoUrl, item.title, Modifier.fillMaxSize(),
            alignment = Alignment.CenterStart, contentScale = ContentScale.Fit, onSuccess = { loaded = true })
    }
    Spacer(Modifier.height(15.dp))
    val duration = when {
        seasonCount > 0 -> if (seasonCount == 1) "1 season" else "$seasonCount seasons"
        else -> item.runtimeMinutes?.let(::formatRuntime)
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        item.rating?.takeIf { it > 0 }?.let {
            Text("★  %.1f".format(it), color = Color(0xffffdb89), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        }
        listOfNotNull(item.year, duration).forEach { Text(it, color = Color.White, fontSize = 14.sp) }
        details.certification?.takeIf { it.isNotBlank() }?.let {
            Text(it, Modifier.border(.8.dp, Color.White.copy(.42f), RoundedCornerShape(4.dp))
                .padding(horizontal = 5.dp, vertical = 1.dp), color = Color.White, fontSize = 11.sp)
        }
    }
}

@Composable
private fun EpisodeBlock(item: MediaItem, episode: Episode) {
    Eyebrow("${item.title}   /   S${episode.season} E${episode.number}")
    Spacer(Modifier.height(10.dp))
    DisplayTitle(episode.title)
    val info = listOfNotNull(episode.airDate?.let(::formatAirDate), episode.runtimeMinutes?.let(::formatRuntime))
    if (info.isNotEmpty()) Text(info.joinToString("   ·   "), Modifier.padding(top = 8.dp),
        color = Color.White.copy(.8f), fontSize = 14.sp)
}

@Composable
private fun Eyebrow(label: String) {
    Text(label.uppercase(), color = Mint, fontSize = 10.sp, letterSpacing = 1.6.sp,
        fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun DisplayTitle(title: String) {
    Text(title, color = Color.White, fontFamily = VelvetFonts.Display, fontWeight = FontWeight.SemiBold,
        fontSize = if (title.length > 22) 30.sp else 37.sp, lineHeight = 39.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
}
