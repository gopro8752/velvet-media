package tv.velvet.ui.home

import android.view.KeyEvent as Key
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Info
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import tv.velvet.data.categories.Category
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.local.ProfileEntity
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.PlayTarget
import tv.velvet.ui.profile.ProfileAvatar

internal data class OrbitShelf(
    val id: String,
    val title: String,
    val items: List<MediaItem>,
    val category: Category? = null,
    val resumes: List<ContinueWatchingUi> = emptyList(),
) {
    fun identity(index: Int) = category?.items?.get(index)?.key
        ?: items[index].let { "${it.type.key}:${it.id}" }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
internal fun OrbitHome(
    vm: HomeViewModel, profileId: String?, watching: List<ContinueWatchingUi>,
    saved: List<MediaItem>, categories: List<Category>, rows: List<OrbitShelf>,
    profile: ProfileEntity?, create: FocusRequester, onProfile: () -> Unit, onSearch: () -> Unit,
    onCreate: () -> Unit, onItemClick: (MediaItem) -> Unit, onPlay: (PlayTarget) -> Unit,
    onCategoryActions: (Category, CategoryItem) -> Unit, onDelete: (Category) -> Unit,
    unavailable: Boolean,
) {
    val shelves = remember(watching, saved, categories, rows) {
        buildList {
            if (watching.isNotEmpty()) add(OrbitShelf("resume", "Continue watching", watching.map { it.item }, resumes = watching))
            val mixes = orbitMixes(rows.map { it.id to it.items }, saved, watching.map { it.item })
                .filter { it.items.isNotEmpty() }.map { OrbitShelf("mix:" + it.id, it.title, it.items) }
            addAll(mixes.take(1))
            if (saved.isNotEmpty()) add(OrbitShelf("saved", "My List", saved))
            categories.filter { it.items.isNotEmpty() }.forEach { category ->
                add(OrbitShelf("custom:" + category.id, category.title, category.items.map { it.mediaItem() }, category))
            }
            addAll(mixes.drop(1))
            addAll(rows.filter { row -> mixes.none { it.id == "mix:" + row.id || it.items == row.items } })
        }
    }
    val deck = remember { FocusRequester() }
    val play = remember { FocusRequester() }
    val search = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    var directory by rememberSaveable { mutableStateOf(false) }
    var selected by rememberSaveable(profileId) { mutableStateOf("") }
    var positions by rememberSaveable(profileId) { mutableStateOf(hashMapOf<String, String>()) }
    fun currentRow() = shelves.indexOfFirst { it.id == selected }.coerceAtLeast(0)
    fun currentIndex(collection: OrbitShelf) = collection.items.indices.firstOrNull {
        collection.identity(it) == positions[collection.id]
    } ?: 0
    val row = currentRow()
    val shelf = shelves.getOrNull(row)
    val index = shelf?.let(::currentIndex) ?: 0
    val item = shelf?.items?.get(index)
    val enriched by vm.hero.collectAsStateWithLifecycle()
    val preview = enriched?.takeIf { it.id == item?.id && it.type == item.type } ?: item
    LaunchedEffect(item) {
        if (item != null) {
            delay(140)
            vm.onHeroCandidateFocused(item)
        }
    }
    LaunchedEffect(shelf != null) {
        if (shelf != null && !vm.initialFocusPlaced) {
            vm.initialFocusPlaced = deck.requestFocus()
        }
    }
    fun move(to: Int) {
        shelves.getOrNull(to)?.let { selected = it.id }
    }
    fun step(delta: Int) {
        val shelf = shelves.getOrNull(currentRow()) ?: return
        val to = currentIndex(shelf) + delta
        if (to < 0) directory = true
        if (to !in shelf.items.indices) return
        selected = shelf.id
        positions = HashMap(positions).apply { put(shelf.id, shelf.identity(to)) }
    }
    Box(Modifier.fillMaxSize().background(Ink)) {
        OrbitArt(preview?.backdropUrl ?: preview?.posterUrl)
        if (shelf != null && item != null && preview != null) {
            val category = shelf.category
            val episode = category?.items?.get(index)
            val resume = shelf.resumes.getOrNull(index)
            val listed = saved.any { it.id == item.id && it.type == item.type }
            fun activate(playNow: Boolean) {
                val collection = shelves[currentRow()]
                val position = currentIndex(collection)
                val target = collection.items[position]
                val entry = collection.category?.items?.get(position)
                val progress = collection.resumes.getOrNull(position)
                when {
                    entry != null -> onPlay(entry.playTarget())
                    progress != null -> onPlay(progress.target)
                    playNow -> vm.play(target, onPlay)
                    else -> onItemClick(target)
                }
            }
            fun menu() {
                when {
                    episode != null -> onCategoryActions(requireNotNull(category), episode)
                    resume != null -> vm.openActions(item, ActionsSource.CONTINUE_WATCHING, resume)
                    else -> vm.openActions(item, if (shelf.id == "saved") ActionsSource.MY_LIST else ActionsSource.ROW)
                }
            }
            Column(Modifier.align(Alignment.BottomStart).padding(start = 42.dp, bottom = 185.dp)) {
                OrbitTitle(preview, resume?.label, episode)
                Spacer(Modifier.height(16.dp))
                Row(Modifier.focusProperties { down = deck; up = search }.onPreviewKeyEvent {
                    if (row > 0 && it.type == KeyEventType.KeyDown && it.nativeKeyEvent.keyCode == Key.KEYCODE_DPAD_UP) {
                        move(row - 1)
                        deck.requestFocus()
                        true
                    } else false
                }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OrbitButton(Icons.Default.PlayArrow, if (resume != null) "Resume" else "Play",
                        Modifier.focusRequester(play), primary = true, action = { activate(true) })
                    OrbitButton(Icons.Outlined.Info, "Details") { onItemClick(item) }
                    if (category != null) {
                        OrbitButton(Icons.Default.PlaylistPlay, "Play all") { vm.playCategory(category, false, onPlay) }
                        OrbitButton(Icons.Default.Shuffle, "Shuffle") { vm.playCategory(category, true, onPlay) }
                        OrbitButton(Icons.Default.Delete, "Delete", compact = true) { onDelete(category) }
                    } else {
                        OrbitButton(if (listed) Icons.Default.Check else Icons.Default.Add,
                            if (listed) "In My List" else "My List") { vm.toggleMyList(item) }
                    }
                    OrbitButton(Icons.Default.MoreHoriz, "More options", compact = true, action = ::menu)
                    if (focused) Text("Hold OK for controls", Modifier.align(Alignment.CenterVertically).padding(start = 4.dp),
                        fontSize = 11.sp,
                        color = Color.White.copy(.74f))
                }
            }
            var longSelect by remember { mutableStateOf(false) }
            // The deck stays focused while its contents move, including during network refreshes.
            Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 24.dp)
                .fillMaxWidth().height(143.dp)
                .focusRequester(deck).onFocusChanged { focused = it.isFocused }
                .onPreviewKeyEvent { event ->
                    val key = event.nativeKeyEvent
                    if (key.keyCode == Key.KEYCODE_DPAD_CENTER || key.keyCode == Key.KEYCODE_ENTER) {
                        if (event.type == KeyEventType.KeyDown) {
                            if (key.repeatCount == 0) longSelect = false
                            if (key.isLongPress) longSelect = true
                        } else if (!key.isCanceled) {
                            val duration = key.eventTime - key.downTime
                            if (longSelect || duration >= android.view.ViewConfiguration.getLongPressTimeout()) {
                                play.requestFocus()
                            } else {
                                activate(false)
                            }
                        }
                        return@onPreviewKeyEvent true
                    }
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.nativeKeyEvent.keyCode) {
                        Key.KEYCODE_DPAD_UP -> if (currentRow() == 0) play.requestFocus() else move(currentRow() - 1)
                        Key.KEYCODE_DPAD_DOWN -> move(currentRow() + 1)
                        Key.KEYCODE_DPAD_LEFT -> step(-1)
                        Key.KEYCODE_DPAD_RIGHT -> step(1)
                        Key.KEYCODE_MENU -> directory = !directory
                        Key.KEYCODE_MEDIA_PLAY, Key.KEYCODE_MEDIA_PLAY_PAUSE -> if (event.nativeKeyEvent.repeatCount == 0) activate(true)
                        else -> return@onPreviewKeyEvent false
                    }
                    true
                }
                .semantics { contentDescription = "${shelf.title}, ${item.title}, ${index+1} of ${shelf.items.size}" }
                .combinedClickable(interactionSource = null, indication = null,
                    onLongClick = { play.requestFocus() }, onClick = { activate(false) })) {
                OrbitDeck(shelves, row, index, focused)
            }
            if (directory) OrbitDirectory(shelves, row, close = { directory = false }) {
                move(it)
                directory = false
                deck.requestFocus()
            }
        } else if (unavailable) {
            Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("Couldn’t load your library", color = Color.White)
                Spacer(Modifier.height(16.dp))
                OrbitButton(Icons.Default.Refresh, "Try again", action = vm::retryFailedRows)
            }
        } else androidx.compose.material3.CircularProgressIndicator(Modifier.align(Alignment.Center), color = Mint)
        Row(Modifier.fillMaxWidth().padding(horizontal = 42.dp, vertical = 22.dp)
            .focusProperties { if (shelf != null) down = deck },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            OrbitWordmark()
            Spacer(Modifier.weight(1f))
            if (shelf != null) OrbitButton(Icons.Default.GridView, "Collections", compact = true) { directory = true }
            OrbitButton(Icons.Default.Search, "Search", Modifier.focusRequester(search), compact = true, action = onSearch)
            OrbitButton(Icons.Default.Add, "Create", Modifier.focusRequester(create), action = onCreate)
            if (profile != null) {
                var active by remember { mutableStateOf(false) }
                Box(Modifier.size(34.dp).clip(CircleShape).background(if (active) Color.White else Color.Transparent)
                    .onFocusChanged { active = it.isFocused }.semantics { contentDescription = "Switch profile" }
                    .combinedClickable(onClick = onProfile), contentAlignment = Alignment.Center) {
                    Box(Modifier.clip(CircleShape)) { ProfileAvatar(profile, size = 29.dp) }
                }
            }
        }
    }
}
