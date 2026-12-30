package com.omniemu.android.ui

import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.omniemu.android.R
import com.omniemu.android.box.BoxGeometry
import com.omniemu.android.box.BoxQuad
import com.omniemu.android.mac.BoxPictures
import com.omniemu.android.protocol.Game
import com.omniemu.android.protocol.GamePage
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

private val SIDE = 32.dp

/** Where things are on a page, in pixels. */
private class PageLayout(private val size: Size, safe: Rect, density: Density) {
    private val side = with(density) { SIDE.toPx() }
    private val hint = with(density) { 60.dp.toPx() }

    /** Beside the details, or above them on a screen that is higher than wide. */
    val isWide = size.width > size.height
    private val column =
        if (isWide) Rect(safe.left + side, safe.top + side, safe.left + size.width * 0.36f + side, safe.bottom - side)
        else Rect(safe.left + side, safe.top + side, safe.right - side, safe.top + size.height * 0.42f)
    val details =
        if (isWide) Rect(column.right + side, safe.top, safe.right - side, safe.bottom)
        else Rect(safe.left + side, column.bottom + side, safe.right - side, safe.bottom)
    private val whole = Rect(safe.left + side, safe.top + side, safe.right - side, safe.bottom - side)

    /** Room for the longest height a cover is asked for in. */
    val coverHeight = maxOf(column.height, whole.height - hint)

    fun cover(aspect: Float) = fit(aspect, column)
    fun enlarged(aspect: Float) = fit(aspect, whole)

    /** A turned box is seen a little higher than its front. */
    private fun fit(aspect: Float, area: Rect): Rect {
        val height = minOf(area.height * 0.94f, area.width / aspect)
        val fitted = Size(height * aspect, height)
        return Rect(Offset(area.center.x - fitted.width / 2, area.center.y - fitted.height / 2), fitted)
    }
}

/**
 * A game's page, onto which its cover flies from the shelf and turns into a box.
 * @param from where the cover was on the shelf
 * @param isOpen it flies back when this ends, and [onClosed] is called
 */
@Composable
fun GamePageView(
    game: Game,
    page: GamePage?,
    from: Rect,
    isOpen: Boolean,
    onPlay: (players: Int) -> Unit,
    onBack: () -> Unit,
    onClosed: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    val turn = remember { BoxTurn(scope) }
    val opening = remember { Animatable(0f) }
    val zoom = remember { Animatable(0f) }
    var isEnlarged by remember { mutableStateOf(false) }

    BoxWithConstraints(modifier.fillMaxSize()) {
        val density = LocalDensity.current
        val pageWidth = maxWidth
        val pageHeight = maxHeight
        val safe = WindowInsets.safeDrawing.let {
            val direction = LocalLayoutDirection.current
            Rect(
                it.getLeft(density, direction).toFloat(), it.getTop(density).toFloat(),
                constraints.maxWidth - it.getRight(density, direction).toFloat(), constraints.maxHeight - it.getBottom(density).toFloat(),
            )
        }
        val layout = remember(constraints, safe) {
            PageLayout(Size(constraints.maxWidth.toFloat(), constraints.maxHeight.toFloat()), safe, density)
        }
        // In steps, so that small changes of the window do not ask for all pictures again.
        val height = with(density) { ((layout.coverHeight.toDp().value / 50).roundToInt() * 50).coerceIn(150, 700) }
        val pictures = LocalPictures.current
        val scale = pictureScale().coerceAtMost(2f)
        val small by rememberPicture(coverPath(game.token, COVER_HEIGHT))
        val box by produceState<BoxPictures?>(null, game, height) { value = pictures.box(game.token, height, scale) ?: value }
        // Games without a box stay flat; theirs has to be sharp too.
        val large by rememberPicture("/cover/${game.token}?height=$height&scale=$scale")

        LaunchedEffect(isOpen) {
            isEnlarged = false
            if (!isOpen) turn.to(0f)
            launch { zoom.animateTo(0f, BoxSpring) }
            opening.animateTo(if (isOpen) 1f else 0f, BoxSpring)
            if (!isOpen) onClosed()
        }
        LaunchedEffect(isOpen, box != null) { if (isOpen && box != null) turn.to(BoxGeometry.RESTING_YAW) }
        fun enlarge(on: Boolean) {
            isEnlarged = on
            if (!on && box != null) turn.to(BoxGeometry.RESTING_YAW)
            scope.launch { zoom.animateTo(if (on) 1f else 0f, BoxSpring) }
        }
        BackHandler(enabled = isOpen) { if (isEnlarged) enlarge(false) else onBack() }

        val aspect = box?.shape?.width ?: small?.let { coverAspect(it.width, it.height, COVER_HEIGHT) } ?: PLAIN_ASPECT
        fun front(): Rect = lerp(lerp(from, layout.cover(aspect), opening.value), layout.enlarged(aspect), zoom.value)

        Box(Modifier.fillMaxSize().graphicsLayer { alpha = opening.value.coerceIn(0f, 1f) }.background(Palette.background)) {
            Backdrop(game, width = pageWidth, height = pageHeight * 0.68f)
            Details(game, page, layout.details, layout.isWide, isOpen && !isEnlarged, onPlay)
        }
        Canvas(Modifier.fillMaxSize()) { drawRect(Color.Black.copy(alpha = 0.72f * zoom.value.coerceIn(0f, 1f))) }

        val painter = remember { BoxPainter() }
        Canvas(Modifier.fillMaxSize()) {
            val front = front()
            val strength = 0.6f * opening.value.coerceIn(0f, 1f)
            val turned = box
            if (turned != null) {
                val quads = BoxGeometry(front.width, front.height, turned.shape, turn.yaw, turn.pitch).quads
                shadow(quads.bounds().translate(front.center), strength)
                with(painter) { draw(turned, quads, front.center) }
                return@Canvas
            }
            shadow(front, strength)
            val picture = large ?: small
            if (picture == null) drawRect(Palette.panel, front.topLeft, front.size)
            else flat(picture, front, if (large != null) height.dp else COVER_HEIGHT)
        }
        if (isEnlarged) Box(Modifier.fillMaxSize().clickable(remember { MutableInteractionSource() }, indication = null) { enlarge(false) })
        if (isOpen) CoverHandle(
            area = if (isEnlarged) layout.enlarged(aspect) else layout.cover(aspect),
            isEnlarged = isEnlarged, turn = turn.takeIf { box != null }, onEnlarge = ::enlarge,
        )
        if (isOpen && !isEnlarged) BackButton(onBack)
    }
}

/** Around all of them, from the middle of the box. */
private fun List<BoxQuad>.bounds(): Rect {
    val across = flatMap { listOf(it.corners[0], it.corners[2], it.corners[4], it.corners[6]) }
    val down = flatMap { listOf(it.corners[1], it.corners[3], it.corners[5], it.corners[7]) }
    return Rect(across.min(), down.min(), across.max(), down.max())
}

private fun DrawScope.shadow(front: Rect, strength: Float) {
    // Soft edges out of a few layers: a blur is not there on every Android.
    val layers = 10
    val reach = front.height * 0.05f
    for (layer in 0 until layers) {
        val out = reach * (1 - 2f * layer / layers)
        val at = front.inflate(out).translate(0f, front.height * 0.015f)
        drawRoundRect(
            Color.Black.copy(alpha = strength * 1.6f / layers), at.topLeft, at.size,
            CornerRadius((out + reach).coerceAtLeast(1f)),
        )
    }
}

private fun DrawScope.flat(picture: Bitmap, front: Rect, askedHeight: Dp) {
    val at = front.inflate(front.height * (PICTURE_MARGIN / askedHeight))
    drawImage(
        picture.asImageBitmap(), dstOffset = IntOffset(at.left.roundToInt(), at.top.roundToInt()),
        dstSize = IntSize(at.width.roundToInt(), at.height.roundToInt()),
        filterQuality = FilterQuality.High,
    )
}

/** What a finger or a remote takes hold of. */
@Composable
private fun CoverHandle(area: Rect, isEnlarged: Boolean, turn: BoxTurn?, onEnlarge: (Boolean) -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val density = LocalDensity.current
    val label = stringResource(R.string.enlarge_cover)
    Box(
        Modifier
            .offset { IntOffset(area.left.roundToInt(), area.top.roundToInt()) }
            .size(with(density) { area.width.toDp() }, with(density) { area.height.toDp() })
            .semantics {
                contentDescription = label
                role = Role.Button
                onClick { onEnlarge(!isEnlarged); true }
            }
            .onKeyEvent { event ->
                val isDown = event.type == KeyEventType.KeyDown
                when (event.key) {
                    Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.Spacebar -> if (isDown) onEnlarge(!isEnlarged)
                    else -> {
                        val (yaw, pitch) = if (isEnlarged) TURNS[event.key] ?: return@onKeyEvent false else return@onKeyEvent false
                        if (isDown) turn?.by(yaw, pitch)
                    }
                }
                true
            }
            .focusable(interactionSource = interaction)
            .pointerInput(turn, isEnlarged) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    val speed = VelocityTracker()
                    speed.addPosition(down.uptimeMillis, down.position)
                    var way = 0f
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
                        speed.addPosition(change.uptimeMillis, change.position)
                        val moved = change.positionChange()
                        change.consume()
                        way += moved.getDistance()
                        if (way > viewConfiguration.touchSlop) turn?.drag(moved / density.density)
                        if (!change.pressed) break
                    }
                    if (way <= viewConfiguration.touchSlop) onEnlarge(!isEnlarged)
                    else speed.calculateVelocity().let { turn?.letGo(Offset(it.x, it.y) / density.density) }
                }
            },
        contentAlignment = Alignment.BottomCenter,
    ) {
        if (isFocused && !isEnlarged) Box(
            Modifier.padding(bottom = 16.dp).background(Color.White, CircleShape)
                .padding(horizontal = 20.dp, vertical = 8.dp),
        ) { Label(label, size = 14.sp, weight = FontWeight.SemiBold, color = Color.Black, lines = 1) }
    }
}

private val TURNS = mapOf(
    Key.DirectionLeft to (-30f to 0f), Key.DirectionRight to (30f to 0f), Key.DirectionUp to (0f to 15f), Key.DirectionDown to (0f to -15f),
)

@Composable
private fun BackButton(onBack: () -> Unit) {
    val padding = WindowInsets.safeDrawing.asPaddingValues()
    // A remote has its own.
    val hasTouch = LocalHasTouch.current
    if (hasTouch) Box(
        Modifier.padding(padding).padding(4.dp).size(48.dp)
            .focusProperties { canFocus = false }
            .clickable(role = Role.Button, onClick = onBack),
        contentAlignment = Alignment.Center,
    ) {
        val label = stringResource(R.string.back)
        Canvas(Modifier.size(18.dp).semantics { contentDescription = label }) {
            val tip = Offset(size.width * 0.3f, size.height / 2)
            for (end in listOf(0f, size.height)) drawLine(
                Color.White, tip, Offset(size.width * 0.75f, end), 2.5.dp.toPx(), StrokeCap.Round,
            )
        }
    }
}

@Composable
private fun Backdrop(game: Game, width: Dp, height: Dp) {
    val picture by rememberPicture(backdropPath(game.token, width, height))
    picture?.let {
        Image(
            it.asImageBitmap(), null, contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxWidth().height(height)
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    drawRect(Brush.verticalGradient(0.4f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
                },
        )
    }
}

@Composable
private fun Details(game: Game, page: GamePage?, area: Rect, isWide: Boolean, isActive: Boolean, onPlay: (Int) -> Unit) {
    val density = LocalDensity.current
    val main = remember { FocusRequester() }
    LaunchedEffect(isActive, page != null) { if (isActive && page != null) main.requestFocus() }
    Column(
        Modifier
            .offset { IntOffset(area.left.roundToInt(), area.top.roundToInt()) }
            .size(with(density) { area.width.toDp() }, with(density) { area.height.toDp() })
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        if (isWide) Spacer(Modifier.height(with(density) { (area.height * 0.3f).toDp() }))
        Label(game.title, size = 28.sp, weight = FontWeight.Bold)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val buttons = page?.buttons?.ifEmpty { null } ?: listOf(stringResource(R.string.play))
            buttons.forEachIndexed { index, name ->
                PillButton(
                    name, { onPlay(index + 1) },
                    Modifier.width(210.dp).let { if (index == 0) it.focusRequester(main) else it }, isMain = index == 0,
                )
            }
        }
        if (page == null) return@Column
        Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            page.facts.forEach { column ->
                Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                    column.forEach { Label(it, size = 14.sp, weight = FontWeight.SemiBold) }
                }
            }
        }
        page.summary?.let { Label(it, Modifier.padding(bottom = 32.dp), size = 14.sp, color = Color.White.copy(alpha = 0.85f)) }
    }
}
