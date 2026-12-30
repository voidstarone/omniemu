package com.omniemu.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

class DialogButton(val name: String, val onClick: () -> Unit)

/**
 * Covers what is behind it, for touches too.
 * @param chosen the button a remote starts on
 */
@Composable
fun DialogView(title: String, text: String? = null, buttons: List<DialogButton> = emptyList(), chosen: Int = 0) {
    Box(
        Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f))
            .clickable(remember { MutableInteractionSource() }, indication = null) {}
            .safeDrawingPadding().padding(24.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.widthIn(max = 460.dp).fillMaxWidth().background(Palette.panel, RoundedCornerShape(20.dp))
                .verticalScroll(rememberScrollState()).padding(28.dp)
                .focusProperties { onExit = { cancelFocusChange() } }.focusGroup(),
            Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally,
        ) {
            Label(title, size = 20.sp, weight = FontWeight.Bold, align = TextAlign.Center)
            if (text != null) Label(text, color = Color.White.copy(alpha = 0.8f), align = TextAlign.Center)
            key(title, buttons.size) {
                val first = remember { FocusRequester() }
                buttons.forEachIndexed { index, button ->
                    PillButton(
                        button.name, button.onClick,
                        Modifier.fillMaxWidth().let { if (index == chosen) it.focusRequester(first) else it },
                    )
                }
                if (buttons.isNotEmpty()) LaunchedEffect(Unit) { first.requestFocus() }
            }
        }
    }
}
