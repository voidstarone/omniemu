package com.omniemu.android.ui

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.omniemu.android.mac.Pictures
import kotlin.math.roundToInt

val LocalPictures = staticCompositionLocalOf<Pictures> { error("No pictures") }

/** Changes when the pictures on the Mac may have. */
val LocalRevision = staticCompositionLocalOf { "" }

/** Room around a box in its picture, for the shadow. */
val PICTURE_MARGIN = 14.dp

/** Pixels per point the Mac should draw with. */
@Composable
fun pictureScale(): Float = LocalDensity.current.density.coerceIn(1f, 3f)

@Composable
fun rememberPicture(path: String): State<Bitmap?> {
    val pictures = LocalPictures.current
    return produceState(pictures.cached(path), path, LocalRevision.current) { value = pictures.load(path) ?: value }
}

@Composable
fun coverPath(token: String, height: Dp) = "/cover/$token?height=${height.value.roundToInt()}&scale=${pictureScale()}"

@Composable
fun cardPath(token: String) = "/card/$token?scale=${pictureScale()}"

@Composable
fun backdropPath(token: String, width: Dp, height: Dp) =
    "/backdrop/$token?width=${width.value.roundToInt()}&height=${height.value.roundToInt()}&scale=1"
