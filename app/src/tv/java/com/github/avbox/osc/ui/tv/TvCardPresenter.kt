package com.github.avbox.osc.ui.tv

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.view.Gravity
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.leanback.widget.DiffCallback
import androidx.leanback.widget.Presenter
import com.github.avbox.osc.bean.Movie
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal data class TvCommand(val title: String, val run: () -> Unit)

internal object TvItemDiff : DiffCallback<Any>() {
    override fun areItemsTheSame(oldItem: Any, newItem: Any): Boolean = when {
        oldItem is Movie.Video && newItem is Movie.Video ->
            oldItem.id == newItem.id && oldItem.sourceKey == newItem.sourceKey
        oldItem is TvCommand && newItem is TvCommand -> oldItem.title == newItem.title
        else -> false
    }
    override fun areContentsTheSame(oldItem: Any, newItem: Any): Boolean = oldItem === newItem
}

internal fun tvFocusBackground(radius: Int, stroke: Int = Color.WHITE) = StateListDrawable().apply {
    fun shape(focused: Boolean) = GradientDrawable().apply {
        cornerRadius = radius.toFloat()
        setColor(Color.TRANSPARENT)
        setStroke(if (focused) 3 else 0, stroke)
    }
    addState(intArrayOf(android.R.attr.state_focused), shape(true))
    addState(intArrayOf(), shape(false))
}

internal class TvCardPresenter(
    private val scope: CoroutineScope,
    private val dp: (Int) -> Int,
    private val onLongClick: (Movie.Video) -> Unit,
) : Presenter() {
    private class Card(val root: LinearLayout, val image: ImageView, val title: TextView, val badge: TextView) : ViewHolder(root) {
        var job: Job? = null
    }
    override fun onCreateViewHolder(parent: ViewGroup): ViewHolder {
        val root = LinearLayout(parent.context).apply {
            orientation = LinearLayout.VERTICAL
            isFocusable = true
            isFocusableInTouchMode = true
            setPadding(dp(3), dp(3), dp(3), dp(3))
            layoutParams = ViewGroup.LayoutParams(dp(138), ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        val image = ImageView(parent.context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply { cornerRadius = dp(12).toFloat(); setColor(0xFF1A1D24.toInt()) }
            clipToOutline = true
            isDuplicateParentStateEnabled = true
            foreground = tvFocusBackground(dp(12), Color.WHITE)
        }
        val title = TextView(parent.context).apply {
            setTextColor(0xCCFFFFFF.toInt())
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, dp(17).toFloat())
            gravity = Gravity.CENTER
            maxLines = 1
            minLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(dp(4), dp(7), dp(4), dp(4))
        }
        val badge = TextView(parent.context).apply {
            setTextColor(Color.WHITE)
            setTypeface(null, android.graphics.Typeface.BOLD)
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, dp(13).toFloat())
            gravity = Gravity.CENTER
            setPadding(dp(7), dp(2), dp(7), dp(2))
            background = GradientDrawable().apply {
                cornerRadius = dp(6).toFloat()
                setColor(0xF2F59E0B.toInt())
            }
            visibility = android.view.View.GONE
        }
        val posterFrame = FrameLayout(parent.context)
        posterFrame.addView(image, FrameLayout.LayoutParams(-1, -1))
        posterFrame.addView(badge, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.END).apply {
            topMargin = dp(6); rightMargin = dp(6)
        })
        root.addView(posterFrame, LinearLayout.LayoutParams(-1, dp(200)))
        root.addView(title, LinearLayout.LayoutParams(-1, -2))
        root.setOnFocusChangeListener { _, focused ->
            root.animate().scaleX(if (focused) 1.07f else 1f).scaleY(if (focused) 1.07f else 1f)
                .setDuration(180).start()
            root.elevation = if (focused) dp(18).toFloat() else 0f
            title.setTextColor(if (focused) Color.WHITE else 0xCCFFFFFF.toInt())
            title.setTypeface(null, if (focused) android.graphics.Typeface.BOLD else android.graphics.Typeface.NORMAL)
        }
        return Card(root, image, title, badge)
    }
    override fun onBindViewHolder(viewHolder: ViewHolder, item: Any?) {
        val card = viewHolder as Card
        card.job?.cancel()
        card.image.setImageDrawable(null)
        card.image.visibility = if (item is Movie.Video) android.view.View.VISIBLE else android.view.View.GONE
        card.title.text = when (item) {
            is Movie.Video -> item.name.orEmpty()
            is TvCommand -> item.title
            else -> ""
        }
        val rating = (item as? Movie.Video)?.let { video ->
            video.doubanScore?.takeIf { it > 0 && it <= 10 }
                ?: Regex("评分[:：]?\\s*(\\d+(?:\\.\\d+)?)").find(video.note.orEmpty())
                    ?.groupValues?.get(1)?.toDoubleOrNull()?.takeIf { it > 0 && it <= 10 }
        }
        card.badge.visibility = if (rating != null) android.view.View.VISIBLE else android.view.View.GONE
        if (rating != null) card.badge.text = "评分:" + if (rating % 1.0 == 0.0) rating.toInt().toString()
            else String.format(java.util.Locale.ROOT, "%.1f", rating)
        if (item is Movie.Video) card.job = scope.launch {
            TvArtworkRepository.poster(item)?.let(card.image::setImageBitmap)
        }
        card.root.setOnLongClickListener {
            if (item is Movie.Video) { onLongClick(item); true } else false
        }
    }
    override fun onUnbindViewHolder(viewHolder: ViewHolder) {
        val card = viewHolder as Card
        card.job?.cancel()
        card.image.setImageDrawable(null)
        card.root.setOnLongClickListener(null)
    }
}
