package tv.velvet.ui.home

import android.view.KeyEvent as Key
import android.view.ViewConfiguration
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.*

/** Resolve Select on release so holding OK never starts playback underneath the menu. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.orbitSelectable(click: () -> Unit, hold: () -> Unit): Modifier {
    var held by remember { mutableStateOf(false) }
    return onPreviewKeyEvent { event ->
        val key = event.nativeKeyEvent
        if (key.keyCode != Key.KEYCODE_DPAD_CENTER && key.keyCode != Key.KEYCODE_ENTER) {
            return@onPreviewKeyEvent false
        }
        if (event.type == KeyEventType.KeyDown) {
            if (key.repeatCount == 0) held = false
            if (key.isLongPress) held = true
        } else if (!key.isCanceled) {
            if (held || key.eventTime - key.downTime >= ViewConfiguration.getLongPressTimeout()) hold() else click()
        }
        true
    }.combinedClickable(interactionSource = null, indication = null, onClick = click, onLongClick = hold)
}
