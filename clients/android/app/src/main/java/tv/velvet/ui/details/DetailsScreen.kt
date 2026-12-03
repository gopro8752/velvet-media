package tv.velvet.ui.details

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.DoneAll
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlaylistRemove
import androidx.compose.material.icons.filled.RemoveDone
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import tv.velvet.VelvetApp
import tv.velvet.data.model.Episode
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import tv.velvet.data.model.PlayTarget
import tv.velvet.data.model.Season
import tv.velvet.ui.components.MediaAction
import tv.velvet.ui.components.MediaActionsSheet
import tv.velvet.ui.theme.VelvetColors

/**
 * Which long-press actions sheet is open, if any — one at a time, owned by
 * [DetailsScreen]. SimilarActions carries the My List membership resolved by the
 * VM *before* the sheet opens, so the toggle row renders the right label/icon.
 */
private sealed interface DetailsSheet {
    data class EpisodeActions(val episode: Episode) : DetailsSheet
    data class SeasonActions(val season: Season) : DetailsSheet
    data class SimilarActions(val item: MediaItem, val inList: Boolean) : DetailsSheet
}

/**
 * Details screen — full-bleed backdrop hero with scrims, logo-or-title, meta line,
 * Play/Resume + My List (+ Start Over) buttons; shows get season chips + episode
 * list; everyone gets a cast row and a "More Like This" poster row.
 * Long-pressing (holding d-pad center on) an episode row, season chip, or More
 * Like This card opens a [MediaActionsSheet] overlay with contextual actions.
 */
@Composable
fun DetailsScreen(
    type: MediaType,
    id: Int,
    onPlay: (PlayTarget) -> Unit,
    onItemClick: (MediaItem) -> Unit,
    onBack: () -> Unit,
) {
    val app = LocalContext.current.applicationContext as VelvetApp
    val vm: DetailsViewModel = viewModel(
        key = "details_${type.key}_$id",
        factory = viewModelFactory { initializer { DetailsViewModel(app.container, type, id) } },
    )
    val state by vm.state.collectAsStateWithLifecycle()
    var sheet by remember { mutableStateOf<DetailsSheet?>(null) }

    Box(Modifier.fillMaxSize().background(VelvetColors.Background)) {
        val error = state.error
        when {
            state.loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                VelvetSpinner()
            }
            error != null -> DetailsError(message = error, onRetry = vm::load, onBack = onBack)
            state.details != null -> OrbitDetails(
                state = state,
                onPlay = onPlay,
                onItemClick = onItemClick,
                onToggleMyList = vm::toggleMyList,
                onStartOver = { vm.startOver(onPlay) },
                onSelectSeason = vm::selectSeason,
                onEpisodeLongClick = { episode -> sheet = DetailsSheet.EpisodeActions(episode) },
                onSeasonLongClick = { season -> sheet = DetailsSheet.SeasonActions(season) },
                onSimilarLongClick = { item ->
                    // Resolve My List membership first so the sheet's toggle row is correct.
                    vm.resolveInMyList(item) { inList ->
                        sheet = DetailsSheet.SimilarActions(item, inList)
                    }
                },
            )
        }

        // ── long-press actions sheet (drawn over everything, one at a time) ──
        val details = state.details
        val activeSheet = sheet
        if (details != null && activeSheet != null) {
            when (activeSheet) {
                is DetailsSheet.EpisodeActions -> EpisodeActionsSheet(
                    state = state,
                    showTitle = details.item.title,
                    showId = details.item.id,
                    episode = activeSheet.episode,
                    vm = vm,
                    onPlay = onPlay,
                    onDismiss = { sheet = null },
                )
                is DetailsSheet.SeasonActions -> {
                    val season = activeSheet.season
                    MediaActionsSheet(
                        title = details.item.title,
                        subtitle = season.name.ifBlank { "Season ${season.number}" },
                        actions = listOf(
                            MediaAction(Icons.Default.DoneAll, "Mark season watched") {
                                sheet = null
                                vm.markSeasonWatched(season.number)
                            },
                            MediaAction(Icons.Default.Delete, "Clear season history", destructive = true) {
                                sheet = null
                                vm.clearSeasonHistory(season.number)
                            },
                        ),
                        onDismiss = { sheet = null },
                    )
                }
                is DetailsSheet.SimilarActions -> {
                    val item = activeSheet.item
                    MediaActionsSheet(
                        title = item.title,
                        subtitle = item.year,
                        actions = listOf(
                            MediaAction(Icons.Default.Info, "Go to details") {
                                sheet = null
                                onItemClick(item)
                            },
                            MediaAction(Icons.Default.PlayArrow, "Play") {
                                sheet = null
                                // No season/episode: the player resolves next unwatched / S1 E1.
                                onPlay(PlayTarget(item.id, item.type))
                            },
                            if (activeSheet.inList) {
                                MediaAction(Icons.Default.PlaylistRemove, "Remove from My List") {
                                    sheet = null
                                    vm.toggleMyListFor(item, currentlyInList = true)
                                }
                            } else {
                                MediaAction(Icons.AutoMirrored.Filled.PlaylistAdd, "Add to My List") {
                                    sheet = null
                                    vm.toggleMyListFor(item, currentlyInList = false)
                                }
                            },
                        ),
                        onDismiss = { sheet = null },
                    )
                }
            }
        }
    }
}

/**
 * Episode long-press sheet. Watched/in-progress flags are read from [state] at
 * composition time, so the toggle row's label is current even if the watched set
 * changed since the long-press.
 */
@Composable
private fun EpisodeActionsSheet(
    state: DetailsUiState,
    showTitle: String,
    showId: Int,
    episode: Episode,
    vm: DetailsViewModel,
    onPlay: (PlayTarget) -> Unit,
    onDismiss: () -> Unit,
) {
    val watched = episode.coveredEpisodes.all { (it.season to it.episode) in state.watchedEpisodes }
    val isInProgress = state.progress
        ?.let { it.season != null && it.episode != null && episode.covers(it.season, it.episode) } == true
    val actions = buildList {
        add(MediaAction(Icons.Default.PlayArrow, "Play this episode") {
            onDismiss()
            onPlay(PlayTarget(showId, MediaType.SHOW, episode.season, episode.number))
        })
        if (watched) {
            add(MediaAction(Icons.Default.RemoveDone, "Mark unwatched") {
                onDismiss()
                vm.unmarkEpisodeWatched(episode)
            })
        } else {
            add(MediaAction(Icons.Default.Check, "Mark watched") {
                onDismiss()
                vm.markEpisodeWatched(episode)
            })
        }
        add(MediaAction(Icons.Default.DoneAll, "Mark all up to here watched") {
            onDismiss()
            vm.markWatchedUpTo(episode)
        })
        // Only the episode that owns the saved resume position can clear it.
        if (isInProgress) {
            add(MediaAction(Icons.Default.Delete, "Clear episode progress", destructive = true) {
                onDismiss()
                vm.clearEpisodeProgress()
            })
        }
    }
    MediaActionsSheet(
        title = showTitle,
        subtitle = "S${episode.season} E${episode.number} — ${episode.title}",
        actions = actions,
        onDismiss = onDismiss,
    )
}

@Composable
private fun detailsButtonColors() = ButtonDefaults.colors(
    containerColor = VelvetColors.SurfaceHighlight,
    contentColor = VelvetColors.TextPrimary,
    focusedContainerColor = VelvetColors.TextPrimary,
    focusedContentColor = VelvetColors.Background,
    pressedContainerColor = VelvetColors.TextPrimary,
    pressedContentColor = VelvetColors.Background,
)

// ── loading / error states ───────────────────────────────────────────────────

@Composable
private fun VelvetSpinner(modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "detailsSpinner")
    val angle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(durationMillis = 900, easing = LinearEasing)),
        label = "detailsSpinnerAngle",
    )
    Canvas(modifier.size(44.dp)) {
        drawArc(
            color = VelvetColors.Accent,
            startAngle = angle,
            sweepAngle = 270f,
            useCenter = false,
            style = Stroke(width = 4.dp.toPx(), cap = StrokeCap.Round),
        )
    }
}

@Composable
private fun DetailsError(message: String, onRetry: () -> Unit, onBack: () -> Unit) {
    val retryFocusRequester = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { retryFocusRequester.requestFocus() } }
    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 48.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = "Something went wrong",
            style = MaterialTheme.typography.headlineMedium,
            color = VelvetColors.TextPrimary,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = message,
            style = MaterialTheme.typography.bodyMedium,
            color = VelvetColors.TextSecondary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(20.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(
                onClick = onRetry,
                colors = detailsButtonColors(),
                modifier = Modifier.focusRequester(retryFocusRequester),
            ) {
                Text(text = "Try Again", style = MaterialTheme.typography.labelLarge)
            }
            Button(onClick = onBack, colors = detailsButtonColors()) {
                Text(text = "Go Back", style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}
