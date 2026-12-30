package com.omniemu.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The colours of OmniEmu's Home view on the Mac. */
object Palette {
    val background = Color(0xFF171717)
    val panel = Color(0xFF2A2A2A)
    val button = Color(0x38FFFFFF)
    val quiet = Color(0x8CFFFFFF)
    val line = Color(0x1AFFFFFF)
    val gold = Color(0xFFFFCC33)
}

@Composable
fun Label(
    text: String,
    modifier: Modifier = Modifier,
    size: TextUnit = 15.sp,
    weight: FontWeight = FontWeight.Normal,
    color: Color = Color.White,
    align: TextAlign = TextAlign.Start,
    lines: Int = Int.MAX_VALUE,
) {
    BasicText(
        text, modifier,
        style = TextStyle(color = color, fontSize = size, fontWeight = weight, textAlign = align, lineHeight = size * 1.35f),
        maxLines = lines, overflow = TextOverflow.Ellipsis,
    )
}

/** Bright when it is the main one, or when a remote or keyboard is on it. */
@Composable
fun PillButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, isMain: Boolean = false) {
    val interaction = remember { MutableInteractionSource() }
    val isFocused by interaction.collectIsFocusedAsState()
    val isBright = isMain || isFocused
    Box(
        modifier
            .defaultMinSize(minHeight = 48.dp, minWidth = 96.dp)
            .border(2.dp, if (isFocused) Color.White else Color.Transparent, CircleShape)
            .padding(4.dp)
            .clip(CircleShape)
            .background(if (isBright) Color.White else Palette.button)
            .clickable(interaction, indication = null, role = Role.Button, onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 9.dp),
        contentAlignment = Alignment.Center,
    ) {
        Label(text, weight = FontWeight.SemiBold, color = if (isBright) Color.Black else Color.White, align = TextAlign.Center, lines = 2)
    }
}
