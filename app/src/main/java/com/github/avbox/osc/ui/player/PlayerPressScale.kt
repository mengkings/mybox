package com.github.avbox.osc.ui.player

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp

internal class PlayerPressState {

    var pressed by mutableStateOf(false)
        private set

    fun start() {
        pressed = true
    }

    fun stop() {
        pressed = false
    }
}

internal const val PLAYER_PRESS_SCALE = 0.9f

private const val PLAYER_FOCUS_SCALE = 1.15f

private const val PLAYER_PRESS_DAMPING = 0.75f

/**
 * 播放器按钮统一交互：触摸点按（原有）+ TV 遥控焦点。
 * 聚焦时放大并加白底描边，一眼能看出选了哪个；确认键抬起触发点选，
 * 长按确认触发长按动作。焦点移动交给 Compose 焦点系统（方向键）。
 */
@Composable
internal fun Modifier.playerPressEffect(
    onTap: () -> Unit,
    onLongClick: (() -> Unit)? = null,
): Modifier {
    val state = remember { PlayerPressState() }
    var focused by remember { mutableStateOf(false) }
    var longFired by remember { mutableStateOf(false) }
    val scale = animateFloatAsState(
        targetValue = when {
            state.pressed -> PLAYER_PRESS_SCALE
            focused -> PLAYER_FOCUS_SCALE
            else -> 1f
        },
        animationSpec = spring(
            dampingRatio = PLAYER_PRESS_DAMPING,
            stiffness = Spring.StiffnessMediumLow,
        ),
        label = "playerPressScale",
    ).value
    val tap by rememberUpdatedState(onTap)
    val longClick by rememberUpdatedState(onLongClick)
    val hasLongClick = onLongClick != null
    return this
        .onFocusChanged { focused = it.isFocused }
        .onPreviewKeyEvent { event ->
            val confirm = event.key == Key.DirectionCenter ||
                event.key == Key.Enter ||
                event.key == Key.NumPadEnter
            if (!confirm) {
                false
            } else if (event.type == KeyEventType.KeyUp) {
                if (!longFired) tap()
                longFired = false
                true
            } else {
                // 长按确认（连发）触发长按动作，与触摸长按一致；抬起不再补点选。
                if (event.nativeKeyEvent.repeatCount == 1 && longClick != null) {
                    longFired = true
                    longClick?.invoke()
                }
                true
            }
        }
        .focusable()
        .then(
            if (focused) {
                Modifier
                    .background(Color.White.copy(alpha = 0.22f), RoundedCornerShape(50))
                    .border(2.dp, Color.White, RoundedCornerShape(50))
            } else {
                Modifier
            }
        )
        .graphicsLayer {
            scaleX = scale
            scaleY = scale
        }
        .pointerInput(hasLongClick) {
            detectTapGestures(
                onPress = {
                    state.start()
                    tryAwaitRelease()
                    state.stop()
                },
                onTap = { tap() },
                onLongPress = if (hasLongClick) {
                    { longClick?.invoke() }
                } else {
                    null
                },
            )
        }
}
