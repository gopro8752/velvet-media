package tv.velvet.ui.home

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.imageLoader
import coil.request.SuccessResult
import coil.request.ImageRequest
import android.graphics.drawable.BitmapDrawable
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import tv.velvet.ui.theme.VelvetFonts
import kotlinx.coroutines.delay

internal val Ink = Color(0xff080b12)
internal val Mint = Color(0xffa4f5de)
private val Smoke = Color(0xffb9bfcf)

@Composable
internal fun OrbitWordmark() {
    Canvas(Modifier.size(23.dp)) {
        val w = size.width
        fun blade(points: List<Pair<Float, Float>>, color: Color) {
            drawPath(Path().apply {
                points.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(x*w,y*w) else lineTo(x*w,y*w) }
                close()
            }, color)
        }
        blade(listOf(0f to .12f, .26f to .12f, .63f to .89f, .4f to .89f), Color.White)
        blade(listOf(.74f to .12f, 1f to .12f, .63f to .89f, .4f to .89f), Mint)
    }
    Text("VELVET", fontFamily = VelvetFonts.Display, fontSize = 15.sp, letterSpacing = 4.sp,
        fontWeight = FontWeight.SemiBold, color = Color.White)
}

@Composable
internal fun OrbitArt(url: String?) {
    val context = LocalContext.current
    var shown by remember { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(url) {
        if (shown != null) delay(85)
        if (url == null) {
            shown = null
            return@LaunchedEffect
        }
        // Keep the previous frame visible until the new backdrop is decoded.
        val request = ImageRequest.Builder(context).data(url).size(1920, 1080).build()
        val result = context.imageLoader.execute(request) as? SuccessResult
        shown = (result?.drawable as? BitmapDrawable)?.bitmap?.asImageBitmap()
    }
    Crossfade(shown, Modifier.fillMaxSize(), tween(310), label = "Artwork") { frame ->
        if (frame != null) Image(frame, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
            alignment = Alignment.TopCenter)
    }
    Box(Modifier.fillMaxSize()
        .background(Brush.horizontalGradient(0f to Ink.copy(.96f), .31f to Ink.copy(.76f), .69f to Ink.copy(.02f)))
        .background(Brush.verticalGradient(0f to Ink.copy(.58f), .23f to Color.Transparent,
            .48f to Ink.copy(.03f), .77f to Ink.copy(.89f), 1f to Ink)))
}

@Composable
internal fun OrbitTitle(item: MediaItem, resume: String?, episode: CategoryItem?) {
    val runtime = item.runtimeMinutes?.let { if (it >= 60) "${it/60}h ${it%60}m" else "${it}m" }
    val episodeLabel = if (episode?.episode != null) "S${episode.season} E${episode.episode}" else null
    val kicker = listOfNotNull(resume ?: episodeLabel ?: if (item.type == MediaType.SHOW) "Series" else "Movie",
        item.genres.firstOrNull()).joinToString("   /   ")
    Text(kicker.uppercase(), color = Mint, fontSize = 10.sp, fontFamily = VelvetFonts.Body,
        fontWeight = FontWeight.Bold, letterSpacing = 1.65.sp)
    Spacer(Modifier.height(9.dp))
    Box(Modifier.width(370.dp).height(76.dp), contentAlignment = Alignment.CenterStart) {
        var loaded by remember(item.logoUrl) { mutableStateOf(false) }
        if (!loaded) Text(item.title, fontFamily = VelvetFonts.Display, fontSize = if (item.title.length > 19) 31.sp else 39.sp,
            lineHeight = 36.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis, color = Color.White)
        if (item.logoUrl != null) AsyncImage(item.logoUrl, item.title, Modifier.fillMaxHeight().width(305.dp),
            alignment = Alignment.CenterStart, contentScale = ContentScale.Fit, onSuccess = { loaded = true })
    }
    Spacer(Modifier.height(12.dp))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (item.rating != null) {
            Icon(Icons.Default.Star, null, Modifier.size(13.dp), tint = Color(0xffffda8a))
            Text("%.1f".format(item.rating), fontSize = 13.sp, color = Color.White)
        }
        Text(listOfNotNull(item.year, runtime, item.genres.drop(1).firstOrNull()).joinToString("   ·   "),
            fontSize = 13.sp, color = Color.White.copy(.85f))
    }
    Spacer(Modifier.height(7.dp))
    Text(episode?.episodeTitle ?: item.overview.orEmpty(), Modifier.width(374.dp).height(39.dp),
        color = Color.White.copy(.8f), fontFamily = VelvetFonts.Body, fontSize = 13.sp, lineHeight = 18.sp,
        maxLines = 2, overflow = TextOverflow.Ellipsis)
}

@Composable
internal fun OrbitButton(icon: ImageVector, label: String, modifier: Modifier = Modifier,
                         primary: Boolean = false, compact: Boolean = false, action: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val fill by animateColorAsState(if (focused) Mint else if (primary) Color.White else Color(0x90313643),
        tween(130), label = "Button")
    val color = if (primary || focused) Ink else Color.White
    Row(modifier.height(34.dp).clip(CircleShape).background(fill)
        .border(.7.dp, Color.White.copy(.19f), CircleShape).onFocusChanged { focused = it.isFocused }
        .clickable(onClick = action).padding(horizontal = if (compact) 8.dp else 15.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, if (compact) label else null, Modifier.size(18.dp), tint = color)
        if (!compact) Text(label, fontSize = 13.sp, fontFamily = VelvetFonts.Body, fontWeight = FontWeight.SemiBold, color = color)
    }
}

@Composable
internal fun OrbitDeck(shelves: List<OrbitShelf>, row: Int, index: Int, focused: Boolean) {
    val shelf = shelves[row]
    val visible = 3
    val first = (row - visible/2).coerceIn(0, (shelves.size - visible).coerceAtLeast(0))
    Row(Modifier.fillMaxSize().padding(start = 30.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.width(183.dp).fillMaxHeight().clip(RoundedCornerShape(20.dp))
            .background(Brush.linearGradient(listOf(Color(0xc428303b),Color(0x9a171925))))
            .border(1.dp, Color.White.copy(.13f), RoundedCornerShape(20.dp))
            .padding(horizontal = 12.dp, vertical = 9.dp), verticalArrangement = Arrangement.Center) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.GridView, null, Modifier.size(13.dp), tint = Mint)
                Spacer(Modifier.width(7.dp))
                Text("COLLECTIONS", fontSize = 9.sp, letterSpacing = 1.5.sp, fontWeight = FontWeight.Bold, color = Mint)
                Spacer(Modifier.weight(1f))
                Icon(Icons.Default.UnfoldMore, null, Modifier.size(15.dp), tint = Smoke)
            }
            Spacer(Modifier.height(5.dp))
            for (i in first until minOf(first + visible, shelves.size)) {
                val active = i == row
                Row(Modifier.height(31.dp).fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (active) {
                        Box(Modifier.width(2.5.dp).height(14.dp).background(Mint, CircleShape))
                        Spacer(Modifier.width(7.dp))
                    }
                    Text(shelves[i].title, Modifier.weight(1f), fontFamily = VelvetFonts.Display,
                        fontSize = if (active) 15.sp else 13.sp, fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) Color.White else Smoke.copy(.72f), maxLines = 1, overflow = TextOverflow.Ellipsis)

                }
            }
        }
        Spacer(Modifier.width(16.dp))
        val anchor = minOf(index, (shelf.items.size - 4).coerceAtLeast(0))
        val start = (anchor - 1).coerceAtLeast(0)
        val offset by key(shelf.id) { animateDpAsState((anchor * 169).dp, tween(180), label = "Filmstrip") }
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds()) {
            for (i in start..minOf(index + 5, shelf.items.lastIndex)) {
                val selected = i == index
                val position = (i * 169).dp - offset
                key(shelf.id, shelf.identity(i)) {
                    Box(Modifier.offset(x = position + 4.dp, y = 5.dp)) {
                        OrbitCard(shelf, i, selected, focused)
                    }
                }
            }
        }
    }
}

@Composable
private fun OrbitCard(shelf: OrbitShelf, index: Int, selected: Boolean, focused: Boolean) {
    val item = shelf.items[index]
    val ep = shelf.category?.items?.get(index)
    val progress = shelf.resumes.getOrNull(index)?.progressFraction
    val shape = RoundedCornerShape(12.dp)
    val context = LocalContext.current
    val art = item.backdropUrl ?: item.posterUrl
    val image = remember(art) { ImageRequest.Builder(context).data(art).size(480,270).build() }
    Column(Modifier.width(159.dp)) {
        Box(Modifier.fillMaxWidth().height(94.dp)
            .border(if (selected && focused) 2.dp else 1.dp,
                if (selected && focused) Mint else Color.White.copy(if (selected) .7f else .12f), shape)
            .padding(4.dp).clip(RoundedCornerShape(9.dp)).background(Color(0xff222733))) {
            AsyncImage(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            if (!selected) Box(Modifier.fillMaxSize().background(Ink.copy(.23f)))
            if (progress != null) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(progress.coerceIn(0f,1f))
                .height(3.dp).background(Mint))
            if (selected) Text("${index+1} / ${shelf.items.size}", Modifier.align(Alignment.BottomEnd).padding(6.dp)
                .background(Ink.copy(.8f), CircleShape).padding(horizontal = 7.dp, vertical = 3.dp),
                fontSize = 9.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
        }
        Spacer(Modifier.height(6.dp))
        Text(ep?.episodeTitle ?: item.title, Modifier.padding(horizontal = 4.dp), fontFamily = VelvetFonts.Display,
            fontSize = 13.sp, fontWeight = FontWeight.Medium, color = if (selected) Color.White else Smoke,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
