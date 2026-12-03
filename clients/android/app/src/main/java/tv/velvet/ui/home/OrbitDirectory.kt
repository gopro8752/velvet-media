package tv.velvet.ui.home

import android.view.KeyEvent as Key
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.focus.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import tv.velvet.ui.theme.VelvetFonts

private const val Columns = 3
private const val PageSize = 9

@Composable
internal fun OrbitDirectory(shelves: List<OrbitShelf>, current: Int, close: () -> Unit, pick: (Int) -> Unit) {
    val focus = remember { FocusRequester() }
    var cursor by remember { mutableIntStateOf(current) }
    val selected = cursor.coerceIn(shelves.indices)
    val page = selected / PageSize
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Ink)
            .background(Brush.radialGradient(listOf(Color(0xff1a303a), Ink), radius = 1350f))
            .padding(horizontal = 42.dp, vertical = 25.dp)
            .focusRequester(focus)
            .onPreviewKeyEvent {
                if (it.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                val pos = cursor.coerceIn(shelves.indices)
                when (it.nativeKeyEvent.keyCode) {
                    Key.KEYCODE_DPAD_LEFT -> cursor = (pos - 1).coerceAtLeast(0)
                    Key.KEYCODE_DPAD_RIGHT -> cursor = (pos + 1).coerceAtMost(shelves.lastIndex)
                    Key.KEYCODE_DPAD_UP -> if (pos >= Columns) cursor = pos - Columns
                    Key.KEYCODE_DPAD_DOWN -> if (pos / Columns < shelves.lastIndex / Columns)
                        cursor = (pos + Columns).coerceAtMost(shelves.lastIndex)
                    Key.KEYCODE_MENU -> close()
                    else -> return@onPreviewKeyEvent false
                }
                true
            }
            .semantics { contentDescription = shelves[selected].title }
            .clickable(interactionSource = null, indication = null) { pick(cursor.coerceIn(shelves.indices)) }) {
            LaunchedEffect(Unit) { focus.requestFocus() }
            Row(Modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Layers, null, Modifier.size(24.dp), tint = Mint)
                Spacer(Modifier.width(12.dp))
                Text("Collections", fontFamily = VelvetFonts.Display, fontSize = 29.sp,
                    fontWeight = FontWeight.SemiBold, color = Color.White)
                Spacer(Modifier.weight(1f))
                for (i in 0..shelves.lastIndex / PageSize) {
                    Box(Modifier.padding(3.dp).width(if (i == page) 26.dp else 7.dp).height(5.dp)
                        .background(if (i == page) Mint else Color.White.copy(.3f), RoundedCornerShape(4.dp)))
                }
            }
            Spacer(Modifier.height(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                repeat(3) { y ->
                    Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        repeat(Columns) { x ->
                            val i = page * PageSize + y * Columns + x
                            Box(Modifier.weight(1f).fillMaxHeight()) {
                                shelves.getOrNull(i)?.let { DirectoryTile(it, i == selected) }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DirectoryTile(shelf: OrbitShelf, active: Boolean) {
    val scale by animateFloatAsState(if (active) 1f else .98f, tween(140), label = "Collection focus")
    val shape = RoundedCornerShape(16.dp)
    val context = LocalContext.current
    val art = shelf.items.firstOrNull { it.backdropUrl != null }?.backdropUrl ?: shelf.items.first().posterUrl
    val image = remember(art) { ImageRequest.Builder(context).data(art).size(640, 320).build() }
    Box(Modifier.fillMaxSize().scale(scale).clip(shape).background(Color(0xff1d2732))
        .border(if (active) 2.dp else .6.dp, if (active) Mint else Color.White.copy(.18f), shape)) {
        AsyncImage(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Ink.copy(if (active) .02f else .27f),
            Ink.copy(.16f), Ink.copy(.94f)))))
        Row(Modifier.align(Alignment.BottomStart).padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(shelf.title, Modifier.weight(1f), color = Color.White, fontFamily = VelvetFonts.Display,
                fontWeight = FontWeight.SemiBold, fontSize = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (active) Icon(Icons.Default.ArrowForward, null, Modifier.size(20.dp), tint = Mint)
        }
    }
}
