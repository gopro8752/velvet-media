package tv.velvet.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.outlined.Info
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.type
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import tv.velvet.VelvetApp
import tv.velvet.data.categories.Category
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import tv.velvet.data.model.PlayTarget
import tv.velvet.ui.components.MediaAction
import tv.velvet.ui.components.MediaActionsSheet
import tv.velvet.ui.theme.VelvetColors

@Composable
fun HomeScreen(
    onItemClick: (MediaItem) -> Unit,
    onPlay: (PlayTarget) -> Unit,
    onProfile: () -> Unit,
    onSearch: () -> Unit,
    launcherRequest: tv.velvet.data.launcher.LauncherRequest? = null,
    onLauncherRequestHandled: () -> Unit = {},
) {
    val app = LocalContext.current.applicationContext as VelvetApp
    val vm: HomeViewModel = viewModel(
        factory = viewModelFactory { initializer { HomeViewModel(app.container) } }
    )

    val categoryProfileId by vm.categoryProfileId.collectAsStateWithLifecycle()
    val generatedCategories by vm.generatedCategories.collectAsStateWithLifecycle()
    val queuePreparing by vm.queuePreparing.collectAsStateWithLifecycle()
    val queueError by vm.queueError.collectAsStateWithLifecycle()
    val categoryBusy by vm.categoryBusy.collectAsStateWithLifecycle()
    val categoryError by vm.categoryError.collectAsStateWithLifecycle()
    var categoryDialog by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(launcherRequest?.id) {
        val request = launcherRequest ?: return@LaunchedEffect
        when (request.destination) {
            "create" -> categoryDialog = true
            "category" -> request.categoryId?.let { vm.playCategoryById(it, request.shuffle, onPlay) }
        }
        onLauncherRequestHandled()
    }
    var categoryActions by remember(categoryProfileId) { mutableStateOf<Pair<Category, CategoryItem>?>(null) }
    var categoryToDelete by remember(categoryProfileId) { mutableStateOf<Category?>(null) }
    var categoryDeleting by remember(categoryProfileId) { mutableStateOf(false) }
    var categoryDeleteError by remember(categoryProfileId) { mutableStateOf<String?>(null) }
    var restoreCreateFocus by remember(categoryProfileId) { mutableStateOf(false) }
    val createCategoryFocus = remember { FocusRequester() }
    LaunchedEffect(restoreCreateFocus, categoryToDelete) {
        if (restoreCreateFocus && categoryToDelete == null) {
            withFrameNanos { }
            createCategoryFocus.requestFocus()
            restoreCreateFocus = false
        }
    }
    val continueWatching by vm.continueWatching.collectAsStateWithLifecycle()
    val myList by vm.myList.collectAsStateWithLifecycle()
    val tmdbRows by vm.tmdbRows.collectAsStateWithLifecycle()
    val rowStates by vm.rowStates.collectAsStateWithLifecycle()
    val homeUnavailable by vm.homeUnavailable.collectAsStateWithLifecycle()
    val actionsFor by vm.actionsFor.collectAsStateWithLifecycle()
    val activeProfile by vm.activeProfile.collectAsStateWithLifecycle()

    // Cross-device resume: pull watch state the moment Home becomes visible (he may have
    // walked up to a TV that never left this screen), and keep the pull cadence tight
    // while it stays visible. Leaving Home hands the cadence back to the 60s default.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> vm.onHomeResumed()
                Lifecycle.Event.ON_PAUSE -> vm.onHomePaused()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            vm.onHomePaused()
        }
    }

    Box(Modifier.fillMaxSize().background(VelvetColors.Background).onPreviewKeyEvent { event ->
        // Some remotes route mic/search through the app; others reserve it for the system.
        if (event.type == KeyEventType.KeyUp && event.nativeKeyEvent.keyCode in setOf(
                android.view.KeyEvent.KEYCODE_VOICE_ASSIST, android.view.KeyEvent.KEYCODE_SEARCH)) {
            categoryDialog = true
            true
        } else false
    }) {
        OrbitHome(
            vm, categoryProfileId, continueWatching, myList, generatedCategories,
            tmdbRows.mapNotNull { spec ->
                val items = (rowStates[spec.id] as? RowUiState.Loaded)?.items
                if (items.isNullOrEmpty()) null else OrbitShelf(spec.id, spec.title, items)
            },
            activeProfile, createCategoryFocus, onProfile, onSearch,
            onCreate = { vm.categoryError.value = null; categoryDialog = true },
            onItemClick = onItemClick, onPlay = onPlay,
            onCategoryActions = { category, item -> categoryActions = category to item },
            onDelete = { categoryDeleteError = null; categoryToDelete = it },
            unavailable = homeUnavailable,
        )
        if (queuePreparing || queueError != null) {
            QueuePreparationDialog(queuePreparing, queueError, vm::dismissQueuePreparation)
        }
        if (categoryDialog) CreateCategoryDialog(categoryBusy, categoryError,
            onCreate = { prompt -> vm.createCategory(prompt) { categoryDialog = false } },
            onDismiss = { categoryDialog = false })
        categoryActions?.let { (category, item) ->
            MediaActionsSheet(title = item.title,
                subtitle = item.episodeTitle,
                actions = buildList {
                    add(MediaAction(Icons.Filled.PlayArrow, "Play") { onPlay(item.playTarget()) })
                    add(MediaAction(Icons.Outlined.Info, "Go to details") { onItemClick(item.mediaItem()) })
                    add(MediaAction(Icons.Filled.Delete, "Delete category") {
                        categoryDeleteError = null
                        categoryToDelete = category
                    })
                }, onDismiss = { categoryActions = null })
        }
        categoryToDelete?.let { category ->
            DeleteCategoryDialog(title = category.title, deleting = categoryDeleting, error = categoryDeleteError,
                onDismiss = { categoryToDelete = null },
                onDelete = {
                    if (!categoryDeleting) {
                        categoryDeleting = true
                        categoryDeleteError = null
                        vm.removeCategory(category.id,
                            onRemoved = {
                                categoryDeleting = false
                                categoryToDelete = null
                                // The deleted rail no longer has a focus target. Restore to
                                // the permanent creation button, never a detached card.
                                restoreCreateFocus = true
                            },
                            onError = { categoryDeleting = false; categoryDeleteError = it })
                    }
                })
        }
        // Long-press context menu. Renders in its own window, so the browser keeps
        // its scroll/focus state and the long-pressed card regains focus on dismiss.
        actionsFor?.let { subject ->
            MediaActionsSheet(
                title = subject.item.title,
                // Continue Watching long-presses carry their progress line
                // ("S4 E5 · 41m left") into the sheet header.
                subtitle = subject.cwEntry?.label,
                actions = homeMediaActions(subject, vm, onItemClick, onPlay),
                onDismiss = vm::dismissActions,
            )
        }


    }
}

/**
 * Builds the action set for a long-pressed Home card. The My List label uses the
 * membership resolved by [HomeViewModel.openActions] before the sheet opened.
 */
private fun homeMediaActions(
    subject: ActionsFor,
    vm: HomeViewModel,
    onItemClick: (MediaItem) -> Unit,
    onPlay: (PlayTarget) -> Unit,
): List<MediaAction> {
    val item = subject.item
    val isShow = item.type == MediaType.SHOW
    val myListToggle = MediaAction(
        icon = if (subject.inMyList) Icons.Filled.Remove else Icons.Filled.Add,
        label = if (subject.inMyList) "Remove from My List" else "Add to My List",
    ) { vm.toggleMyList(item) }
    val goToDetails = MediaAction(icon = Icons.Outlined.Info, label = "Go to details") {
        onItemClick(item)
    }
    // Plain target: shows resolve to the next unwatched episode downstream.
    val play = MediaAction(icon = Icons.Filled.PlayArrow, label = "Play") {
        onPlay(PlayTarget(mediaId = item.id, type = item.type))
    }
    val cwEntry = subject.cwEntry
    return when {
        subject.source == ActionsSource.CONTINUE_WATCHING && cwEntry != null -> buildList {
            add(MediaAction(icon = Icons.Filled.PlayArrow, label = "Resume") {
                onPlay(cwEntry.target)
            })
            add(
                MediaAction(
                    icon = Icons.Filled.Replay,
                    label = if (isShow) "Start episode over" else "Start over",
                ) { vm.startOver(cwEntry, onPlay) }
            )
            add(goToDetails.copy(label = if (isShow) "Go to show" else "Go to movie"))
            add(
                MediaAction(
                    icon = Icons.Filled.Close,
                    label = "Remove from Continue Watching",
                    destructive = true,
                ) { vm.removeFromContinueWatching(item) }
            )
            if (isShow) {
                add(
                    MediaAction(
                        icon = Icons.Filled.Delete,
                        label = "Clear watch progress",
                        destructive = true,
                    ) { vm.clearAllProgress(item) }
                )
            }
            add(myListToggle)
        }
        subject.source == ActionsSource.MY_LIST -> listOf(
            goToDetails,
            play,
            MediaAction(
                icon = Icons.Filled.Delete,
                label = "Remove from My List",
                destructive = true,
            ) { vm.removeFromMyList(item) },
        )
        else -> listOf(goToDetails, play, myListToggle)
    }
}
