package com.omniemu.android.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.add
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.omniemu.android.R
import com.omniemu.android.protocol.Game
import com.omniemu.android.protocol.Library
import com.omniemu.android.protocol.PadPlace
import com.omniemu.android.protocol.Shelf

/** A cover before its picture is there. */
const val PLAIN_ASPECT = 0.7f
private val SIDE = 32.dp
private val CARD_WIDTH = 236.dp
private val CARD_HEIGHT = 132.dp

/**
 * @param hidden whose cover is away on its page
 * @param padPlace where the Mac's pads play; null hides the choice
 * @param onOpen with where the cover is seen
 */
@Composable
fun ShelvesView(
    library: Library,
    onlyLightGunGames: Boolean,
    hidden: Game?,
    onFilter: (Boolean) -> Unit,
    padPlace: PadPlace?,
    onPads: (PadPlace) -> Unit,
    onOpen: (Game, Origin) -> Unit,
    modifier: Modifier = Modifier,
) {
    val hasFilter = remember(library) { library.hasLightGunGames }
    val shown = remember(library, onlyLightGunGames) {
        if (hasFilter && onlyLightGunGames) library.onlyLightGunGames() else library
    }
    val insets = WindowInsets.safeDrawing.add(WindowInsets(top = 16.dp, bottom = 24.dp)).asPaddingValues()
    LazyColumn(modifier.fillMaxSize(), contentPadding = insets, verticalArrangement = Arrangement.spacedBy(24.dp)) {
        item {
            Bar {
                if (padPlace != null) PadSwitch(padPlace, onPads)
                if (hasFilter) GunFilter(onlyLightGunGames, onFilter)
            }
        }
        items(shown.shelves) { shelf -> ShelfView(shelf, hidden, onOpen) }
    }
}

@Composable
private fun Bar(choices: @Composable () -> Unit) {
    FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = SIDE),
        horizontalArrangement = Arrangement.SpaceBetween, itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Label(stringResource(R.string.app_name), size = 24.sp, weight = FontWeight.Bold)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { choices() }
    }
}

@Composable
private fun GunFilter(onlyLightGunGames: Boolean, onFilter: (Boolean) -> Unit) {
    Row(Modifier.background(Palette.line, CircleShape).padding(2.dp)) {
        FilterButton(stringResource(R.string.all_games), !onlyLightGunGames) { onFilter(false) }
        FilterButton(stringResource(R.string.light_gun_games), onlyLightGunGames) { onFilter(true) }
    }
}

@Composable
private fun PadSwitch(place: PadPlace, onPads: (PadPlace) -> Unit) {
    Row(Modifier.background(Palette.line, CircleShape).padding(2.dp), verticalAlignment = Alignment.CenterVertically) {
        Label(stringResource(R.string.controllers), Modifier.padding(horizontal = 14.dp), size = 14.sp, color = Palette.quiet, lines = 1)
        FilterButton(stringResource(R.string.pads_here), place == PadPlace.TV) { onPads(PadPlace.TV) }
        FilterButton(stringResource(R.string.pads_on_mac), place == PadPlace.MAC) { onPads(PadPlace.MAC) }
    }
}

@Composable
private fun FilterButton(text: String, isSelected: Boolean, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    Box(
        Modifier
            .clip(CircleShape)
            .background(if (isFocused) Color.White else if (isSelected) Palette.button else Color.Transparent)
            .selectable(isSelected, interaction, indication = null, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Label(text, size = 14.sp, weight = FontWeight.SemiBold, color = if (isFocused) Color.Black else Color.White, lines = 1)
    }
}

@Composable
private fun ShelfView(shelf: Shelf, hidden: Game?, onOpen: (Game, Origin) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(Modifier.padding(horizontal = SIDE), Arrangement.spacedBy(8.dp), Alignment.Bottom) {
            Label(shelf.title, size = 18.sp, weight = FontWeight.SemiBold)
            Label("${shelf.games.size}", size = 13.sp, color = Palette.quiet)
        }
        LazyRow(
            contentPadding = PaddingValues(horizontal = SIDE),
            horizontalArrangement = Arrangement.spacedBy(if (shelf.isRecent) 16.dp else 20.dp),
        ) {
            items(shelf.games) { game ->
                if (shelf.isRecent) CardView(game, onOpen) else CoverView(game, isHidden = game == hidden, onOpen)
            }
        }
    }
}

/**
 * Where a cover flies from and comes back to.
 * @property focus of what was pressed, for a remote to go on from
 */
class Origin(val bounds: Rect, val focus: FocusRequester)

/** Knows where it is. */
private class Place {
    val focus = FocusRequester()
    var coordinates: LayoutCoordinates? = null
    val bounds: Rect get() = coordinates?.takeIf { it.isAttached }?.boundsInRoot() ?: Rect.Zero
}

@Composable
private fun CardView(game: Game, onOpen: (Game, Origin) -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val picture by rememberPicture(cardPath(game.token))
    val place = remember { Place() }
    val shape = RoundedCornerShape(12.dp)
    val density = LocalDensity.current.density
    Box(
        Modifier
            .requiredSize(CARD_WIDTH, CARD_HEIGHT)
            .onGloballyPositioned { place.coordinates = it }
            .border(3.dp, if (isFocused) Color.White else Color.Transparent, shape)
            .clip(shape)
            .background(Palette.panel)
            .focusRequester(place.focus)
            .clickable(interaction, indication = null, role = Role.Button) { onOpen(game, Origin(smallCover(place.bounds, density), place.focus)) }
            .semantics { contentDescription = game.title },
    ) {
        picture?.let { Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            ?: Label(game.title, Modifier.align(Alignment.BottomStart).padding(14.dp), size = 14.sp, weight = FontWeight.SemiBold, lines = 2)
    }
}

/** The cover drawn in a card's lower left corner. */
private fun smallCover(card: Rect, density: Float): Rect {
    val height = 52 * density
    val margin = 12 * density
    return Rect(card.left + margin, card.bottom - margin - height, card.left + margin + height * PLAIN_ASPECT, card.bottom - margin)
}

@Composable
private fun CoverView(game: Game, isHidden: Boolean, onOpen: (Game, Origin) -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val growth by animateFloatAsState(if (isFocused) 1.06f else 1f, label = "growth")
    val height = COVER_HEIGHT
    val picture by rememberPicture(coverPath(game.token, height))
    val place = remember { Place() }
    val aspect = picture?.let { coverAspect(it.width, it.height, height) } ?: PLAIN_ASPECT
    Column(
        Modifier
            .width(height * aspect)
            .focusRequester(place.focus)
            .clickable(interaction, indication = null, role = Role.Button) { onOpen(game, Origin(place.bounds, place.focus)) },
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Box(
            Modifier
                .height(height)
                .aspectRatio(aspect, matchHeightConstraintsFirst = true)
                .scale(growth)
                .alpha(if (isHidden) 0f else 1f)
                .onGloballyPositioned { place.coordinates = it },
            contentAlignment = Alignment.Center,
        ) {
            val bitmap = picture
            if (bitmap == null) Box(Modifier.fillMaxSize().background(Palette.panel, RoundedCornerShape(4.dp)))
            // Its shadow reaches out of the cover.
            else Image(
                bitmap.asImageBitmap(), null,
                Modifier.requiredSize(height * aspect + PICTURE_MARGIN * 2, height + PICTURE_MARGIN * 2), contentScale = ContentScale.FillBounds,
            )
        }
        Row(Modifier.offset(y = 6.dp), Arrangement.spacedBy(4.dp)) {
            Label(game.title, Modifier.weight(1f, fill = false), size = 13.sp, weight = FontWeight.SemiBold, lines = 1)
            if (game.isFavorite) Label("★", size = 13.sp, color = Palette.gold)
        }
        Label(game.year, Modifier.offset(y = 4.dp), size = 12.sp, color = Palette.quiet, lines = 1)
    }
}

val COVER_HEIGHT: Dp = 170.dp

/** Of the box in a picture with room around it. */
fun coverAspect(pictureWidth: Int, pictureHeight: Int, height: Dp): Float {
    val margin = PICTURE_MARGIN / (height + PICTURE_MARGIN * 2) * pictureHeight
    return ((pictureWidth - margin * 2) / (pictureHeight - margin * 2)).coerceIn(0.2f, 4f)
}
