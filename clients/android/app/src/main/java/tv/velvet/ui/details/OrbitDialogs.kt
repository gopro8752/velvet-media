package tv.velvet.ui.details

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.Text
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first
import tv.velvet.data.model.Season
import tv.velvet.ui.home.*
import tv.velvet.ui.theme.VelvetFonts

@Composable
private fun Sheet(title: String, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Dialog(onDismissRequest = close) {
        val shape = RoundedCornerShape(24.dp)
        Column(Modifier.width(520.dp).heightIn(max = 430.dp)
            .background(Brush.linearGradient(listOf(Color(0xff21333b), Ink)), shape)
            .border(1.dp, Color.White.copy(.2f), shape).padding(26.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(title, fontFamily = VelvetFonts.Display, fontWeight = FontWeight.SemiBold,
                color = Color.White, fontSize = 24.sp, maxLines = 2)
            content()
        }
    }
}

@Composable
internal fun OrbitSynopsis(title: String, overview: String, close: () -> Unit) {
    Sheet(title, close) {
        val focus = remember { FocusRequester() }
        val scroll = rememberScrollState()
        val scope = rememberCoroutineScope()
        Text(overview, Modifier.weight(1f, fill = false).verticalScroll(scroll),
            color = Color.White.copy(.9f), fontSize = 16.sp, lineHeight = 23.sp)
        OrbitButton(Icons.Default.Close, "Close", Modifier.focusRequester(focus).onPreviewKeyEvent {
            if (it.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
            val step = when (it.key) {
                Key.DirectionDown -> 1
                Key.DirectionUp -> -1
                else -> return@onPreviewKeyEvent false
            }
            scope.launch { scroll.scrollTo(scroll.value + step * scroll.viewportSize * 2 / 3) }
            true
        }, action = close)
        LaunchedEffect(Unit) { focus.requestFocus() }
    }
}

@Composable
internal fun OrbitSeasons(seasons: List<Season>, current: Int?, close: () -> Unit,
                          choose: (Int) -> Unit, actions: (Season) -> Unit) {
    Sheet("Seasons", close) {
        val selected = seasons.indexOfFirst { it.number == current }.coerceAtLeast(0)
        val grid = rememberLazyGridState(initialFirstVisibleItemIndex = selected / 3 * 3)
        val focus = remember { FocusRequester() }
        LazyVerticalGrid(GridCells.Fixed(3), state = grid, modifier = Modifier.weight(1f, fill = false),
            horizontalArrangement = Arrangement.spacedBy(9.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            itemsIndexed(seasons, key = { _, season -> season.number }) { index, season ->
                var focused by remember { mutableStateOf(false) }
                Column(Modifier.then(if (selected == index) Modifier.focusRequester(focus) else Modifier)
                    .onFocusChanged { focused = it.isFocused }
                    .background(if (focused) Mint else Color.White.copy(.09f), RoundedCornerShape(12.dp))
                    .orbitSelectable(click = { choose(season.number) }, hold = { actions(season) })
                    .padding(13.dp)) {
                    Text("Season ${season.number}", fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                        color = if (focused) Ink else if (selected == index) Mint else Color.White)
                    Text("${season.episodeCount} episodes", fontSize = 12.sp,
                        color = (if (focused) Ink else Color.White).copy(.72f))
                }
            }
        }
        Text("Hold OK for season options", fontSize = 13.sp, color = Color.White.copy(.72f))
        LaunchedEffect(Unit) {
            snapshotFlow { grid.layoutInfo.visibleItemsInfo.any { it.index == selected } }
                .first { it }
            focus.requestFocus()
        }
    }
}
