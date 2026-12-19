package com.github.avbox.osc.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.github.avbox.osc.R
import com.github.avbox.osc.BuildConfig
import com.github.avbox.osc.bean.Movie
import com.github.avbox.osc.bean.TMDB_SOURCE_KEY
import com.github.avbox.osc.api.TmdbPoster
import com.github.avbox.osc.util.TmdbImages
import com.github.avbox.osc.util.AppLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

private const val HERO_SPOTLIGHT_PAGES_PER_SET = 100_000

// Apple TV-style immersive hero: fills most of the phone screen, rows peek below.
private const val HERO_SPOTLIGHT_HEIGHT_RATIO = 0.72f

internal val HeroSpotlightFadeStops = arrayOf(
    0.45f to 0f,
    0.55f to 0.22f,
    0.65f to 0.47f,
    0.75f to 0.70f,
    0.85f to 0.90f,
    0.93f to 0.975f,
    1f to 1f,
)

private val HeroSpotlightMinHeight = 440.dp

private val HeroSpotlightMaxHeight = 680.dp

internal fun heroSpotlightHeight(screenHeightDp: Int): Dp =
    (screenHeightDp * HERO_SPOTLIGHT_HEIGHT_RATIO).dp
        .coerceIn(HeroSpotlightMinHeight, HeroSpotlightMaxHeight)

@Composable
fun HeroSpotlight(
    videos: List<Movie.Video>,
    backdropColor: Color,
    onBackdropSeed: (Int?) -> Unit,
    onPosterPic: (String) -> Unit,
    onCardClick: (Movie.Video) -> Unit,
    modifier: Modifier = Modifier,
    fadeToBackdrop: Boolean = false,
    isCollected: suspend (Movie.Video) -> Boolean = { false },
    onToggleCollect: (Movie.Video, Boolean) -> Unit = { _, _ -> },
) {
    if (videos.isEmpty()) return
    val count = videos.size
    val pagerState = rememberPagerState(
        initialPage = count * (HERO_SPOTLIGHT_PAGES_PER_SET / 2),
        pageCount = { count * HERO_SPOTLIGHT_PAGES_PER_SET },
    )
    val heroHeight = heroSpotlightHeight(LocalConfiguration.current.screenHeightDp)
    val current = videos[pagerState.currentPage % count]
    val scope = rememberCoroutineScope()
    var pendingPic by remember { mutableStateOf<String?>(null) }
    var settledPage by remember { mutableStateOf(pagerState.settledPage) }

    LaunchedEffect(pagerState, videos) {
        snapshotFlow { pagerState.settledPage }.collect { settledPage = it }
    }

    val settledVideo = videos[settledPage % count]
    val settledPic = settledVideo.pic
    val heroSize = rememberHeroImageSizes().poster
    val settledTmdbPath = if (settledVideo.sourceKey == TMDB_SOURCE_KEY) {
        null
    } else {
        LocalTmdbPosterLookup.current(settledVideo.name, settledVideo.year, settledVideo.en)
    }
    val settledUrl = settledTmdbPath
        ?.takeIf { it.isNotEmpty() }
        ?.let { tmdbUrlOf(it, heroSize) }
        ?: settledPic

    LaunchedEffect(settledPage, settledVideo.name, settledVideo.year, settledVideo.en) {
        val hit = HomeBackdrop.has(settledPic)
        AppLog.i("echo-home-backdrop settle page=$settledPage hit=$hit pic=${settledPic.orEmpty().takeLast(24)}")
        // Prefer a real TMDB landscape backdrop; fall back to the poster when unavailable.
        // TMDB is an enhancement, never a startup requirement. Network/config errors
        // must not escape LaunchedEffect and crash the Compose screen.
        val backdropUrl = try {
            val cachedBackdrops = TmdbPoster.cachedBackdrops(
                settledVideo.name,
                settledVideo.year,
                settledVideo.en,
            )
            val backdropPath = cachedBackdrops?.firstOrNull()
                ?: if (cachedBackdrops == null) {
                    TmdbPoster.resolveBackdrops(
                        settledVideo.name,
                        settledVideo.year,
                        settledVideo.en,
                    ).firstOrNull()
                } else {
                    null
                }
            backdropPath?.takeIf { it.isNotBlank() }?.let(TmdbImages::backdropUrl)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            AppLog.e("echo-home-backdrop tmdb fallback", error)
            null
        }
        onPosterPic(backdropUrl ?: settledUrl.orEmpty())
        if (hit) {
            onBackdropSeed(HomeBackdrop.seedOf(settledPic))
        } else {
            pendingPic = settledPic
        }
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(heroHeight),
    ) {
        HorizontalPager(
            state = pagerState,
            modifier = Modifier.fillMaxSize(),
            beyondViewportPageCount = 1,
        ) { page ->
            val video = videos[page % count]
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .then(
                        if (fadeToBackdrop) {
                            Modifier
                                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                                .drawWithContent {
                                    drawContent()
                                    drawRect(
                                        brush = Brush.verticalGradient(
                                            *HeroSpotlightFadeStops
                                                .map { (position, alpha) ->
                                                    position to Color.White.copy(alpha = 1f - alpha)
                                                }
                                                .toTypedArray(),
                                        ),
                                        blendMode = BlendMode.DstIn,
                                    )
                                }
                        } else {
                            Modifier
                        },
                    )
                    .clickable { onCardClick(video) },
            ) {
                VodPoster(
                    name = video.name,
                    pic = video.pic,
                    modifier = Modifier.fillMaxSize(),
                    size = heroSize,
                    year = video.year,
                    sourceKey = video.sourceKey,
                    tmdbCacheOnly = true,
                    altName = video.en,
                    onImage = { image ->
                        val pic = video.pic
                        if (!HomeBackdrop.has(pic)) {
                            scope.launch {
                                val seed = withContext(Dispatchers.Default) { ImagePalette.seedOf(image) }
                                HomeBackdrop.put(pic, seed)
                                AppLog.i("echo-home-backdrop seed=${seed ?: -1} pic=${pic.orEmpty().takeLast(24)}")
                                if (pic == pendingPic) onBackdropSeed(seed)
                            }
                        }
                    },
                )
                if (BuildConfig.TV_MODE) {
                    // TvMovies-style readable left panel, preserving TMDB image resolution above.
                    Box(
                        modifier = Modifier.fillMaxSize().background(
                            Brush.horizontalGradient(
                                0.0f to Color.Black.copy(alpha = 0.88f),
                                0.48f to Color.Black.copy(alpha = 0.55f),
                                1.0f to Color.Transparent,
                            ),
                        ),
                    )
                } else if (!fadeToBackdrop) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.verticalGradient(
                                    *HeroSpotlightFadeStops
                                        .map { (position, alpha) ->
                                            position to backdropColor.copy(alpha = alpha)
                                        }
                                        .toTypedArray(),
                                ),
                            ),
                    )
                }
            }
        }
        if (BuildConfig.TV_MODE) {
            // This branch is compiled into the dedicated 32-bit TV APK only.
            // The focus rail drives the same pager that already resolves TMDB backdrops.
            Column(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth()
                    .padding(start = 48.dp, end = 32.dp, bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HeroSpotlightTvCaption(current)
                if (count > 1) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        videos.forEachIndexed { index, video ->
                            val selected = index == pagerState.currentPage % count
                            Box(
                                modifier = Modifier
                                    .width(134.dp)
                                    .height(40.dp)
                                    .clip(RoundedCornerShape(6.dp))
                                    .background(
                                        if (selected) Color.White.copy(alpha = 0.23f)
                                        else Color.Black.copy(alpha = 0.42f),
                                    )
                                    .border(
                                        width = if (selected) 2.dp else 1.dp,
                                        color = if (selected) Color.White else Color.White.copy(alpha = 0.24f),
                                        shape = RoundedCornerShape(6.dp),
                                    )
                                    .onFocusChanged { focus ->
                                        if (focus.isFocused && !selected) {
                                            scope.launch {
                                                val base = pagerState.currentPage
                                                val next = base + (index - base % count + count) % count
                                                pagerState.animateScrollToPage(next)
                                            }
                                        }
                                    }
                                    .clickable {
                                        scope.launch {
                                            val base = pagerState.currentPage
                                            val next = base + (index - base % count + count) % count
                                            pagerState.animateScrollToPage(next)
                                        }
                                    }
                                    .focusable()
                                    .padding(horizontal = 8.dp),
                                contentAlignment = Alignment.CenterStart,
                            ) {
                                Text(
                                    text = video.name.orEmpty(),
                                    color = Color.White,
                                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    style = MaterialTheme.typography.labelMedium,
                                )
                            }
                        }
                    }
                }
            }
        } else {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(bottom = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                HeroSpotlightCaption(
                    video = current,
                    onPlay = { onCardClick(current) },
                    isCollected = isCollected,
                    onToggleCollect = onToggleCollect,
                )
                if (count > 1) {
                    HeroSpotlightDots(
                        count = count,
                        selected = pagerState.currentPage % count,
                    )
                }
            }
        }
    }
}

@Composable
private fun HeroSpotlightTvCaption(video: Movie.Video) {
    Column(
        modifier = Modifier.width(470.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = video.name.orEmpty(),
            color = Color.White,
            fontSize = 32.sp,
            lineHeight = 38.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        val metadata = listOfNotNull(
            video.year.takeIf { it > 0 }?.toString(),
            video.area?.takeIf { it.isNotBlank() },
            video.type?.takeIf { it.isNotBlank() },
            ratingBadgeText(video.note)?.takeIf { it.isNotBlank() }?.let { "★ $it" },
        ).distinct().joinToString("   ·   ")
        if (metadata.isNotBlank()) {
            Text(
                text = metadata,
                color = Color.White.copy(alpha = 0.85f),
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 2,
            )
        }
        video.des?.takeIf { it.isNotBlank() }?.let { description ->
            Text(
                text = description,
                color = Color.White.copy(alpha = 0.78f),
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun HeroSpotlightCaption(
    video: Movie.Video,
    onPlay: () -> Unit,
    isCollected: suspend (Movie.Video) -> Boolean,
    onToggleCollect: (Movie.Video, Boolean) -> Unit,
) {
    // Apple TV phone hero: big centered title, one metadata line, white capsule
    // primary button with a circular "+" (collect) button beside it.
    Text(
        text = video.name ?: "",
        fontSize = 34.sp,
        lineHeight = 40.sp,
        fontWeight = FontWeight(800),
        color = MaterialTheme.colorScheme.onSurface,
        textAlign = TextAlign.Center,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 32.dp, end = 32.dp),
    )
    val metadata = listOfNotNull(
        video.type?.takeIf { it.isNotBlank() },
        video.year.takeIf { it > 0 }?.toString(),
        video.area?.takeIf { it.isNotBlank() },
    ).distinct().joinToString("  \u00b7  ")
    if (metadata.isNotBlank()) {
        Text(
            text = metadata,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp, start = 32.dp, end = 32.dp),
        )
    }
    // Rating badges + two-line synopsis (screenshot style). Only real data
    // is shown: Douban score from the source (vod_douban_score), TMDB vote
    // from the TMDB detail lookup, otherwise the source note rating as a
    // plain star badge. No IMDb data source exists, so none is faked.
    var tmdbRating by remember(video.name, video.year, video.en) { mutableStateOf<Double?>(null) }
    var tmdbOverview by remember(video.name, video.year, video.en) { mutableStateOf("") }
    LaunchedEffect(video.name, video.year, video.en) {
        try {
            val detail = TmdbPoster.cachedDetail(video.name, video.year, video.en)
                ?: TmdbPoster.resolveDetail(video.name, video.year, video.en)
            tmdbRating = detail?.rating?.takeIf { it > 0 }
            tmdbOverview = detail?.overview.orEmpty()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            AppLog.e("echo-home-hero tmdb detail", error)
        }
    }
    val douban = video.doubanScore?.takeIf { it > 0 }
    val noteRating = if (douban == null) {
        ratingBadgeText(video.note)?.takeIf { it.isNotBlank() && it.toDoubleOrNull() != null }
    } else {
        null
    }
    if (douban != null || tmdbRating != null || noteRating != null) {
        Row(
            modifier = Modifier.padding(top = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            douban?.let { HeroRatingBadge(label = "豆瓣", score = it, container = Color(0xFF00B51D), content = Color.White) }
            tmdbRating?.let { HeroRatingBadge(label = "TMDB", score = it, container = Color(0xFF0D253F), content = Color(0xFF01B4E4)) }
            noteRating?.let {
                HeroRatingBadge(
                    label = "\u2605",
                    score = it.toDouble(),
                    container = MaterialTheme.colorScheme.surface.copy(alpha = 0.72f),
                    content = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
    val synopsis = video.des
        ?.replace(Regex("<[^>]+>"), " ")
        ?.replace(Regex("\\s+"), " ")
        ?.trim()
        ?.takeIf { it.isNotBlank() }
        ?: tmdbOverview.takeIf { it.isNotBlank() }
    if (synopsis != null) {
        Text(
            text = synopsis,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 10.dp, start = 36.dp, end = 36.dp),
        )
    }
    var collected by remember(video.sourceKey, video.id) { mutableStateOf(false) }
    LaunchedEffect(video.sourceKey, video.id) {
        collected = try {
            isCollected(video)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            false
        }
    }
    Row(
        modifier = Modifier.padding(top = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier
                .height(46.dp)
                .shadow(10.dp, RoundedCornerShape(50))
                .clip(RoundedCornerShape(50))
                .background(Color.White)
                .border(
                    width = 1.dp,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.10f),
                    shape = RoundedCornerShape(50),
                )
                .clickable(onClick = onPlay)
                .padding(horizontal = 30.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                imageVector = Icons.Filled.PlayArrow,
                contentDescription = null,
                tint = Color.Black,
                modifier = Modifier.size(22.dp),
            )
            Text(
                text = stringResource(R.string.common_play),
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                color = Color.Black,
                maxLines = 1,
                modifier = Modifier.padding(start = 6.dp),
            )
        }
        Box(
            modifier = Modifier
                .size(46.dp)
                .shadow(10.dp, CircleShape)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.55f))
                .border(
                    width = 1.dp,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.18f),
                    shape = CircleShape,
                )
                .clickable {
                    collected = !collected
                    onToggleCollect(video, collected)
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = if (collected) Icons.Filled.Check else Icons.Filled.Add,
                contentDescription = stringResource(R.string.common_collect),
                tint = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.size(24.dp),
            )
        }
    }
}

@Composable
private fun HeroRatingBadge(label: String, score: Double, container: Color, content: Color) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(container)
            .padding(horizontal = 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            fontSize = 12.sp,
            lineHeight = 16.sp,
            fontWeight = FontWeight.Bold,
            color = content,
            maxLines = 1,
        )
        Text(
            text = String.format(Locale.US, "%.1f", score),
            fontSize = 13.sp,
            lineHeight = 16.sp,
            fontWeight = FontWeight(800),
            color = content,
            maxLines = 1,
            modifier = Modifier.padding(start = 5.dp),
        )
    }
}

@Composable
private fun HeroSpotlightDots(count: Int, selected: Int) {
    // Apple TV-style round page dots: solid active dot, dimmed inactive dots.
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 16.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        repeat(count) { index ->
            val active = index == selected
            Box(
                modifier = Modifier
                    .padding(horizontal = 3.5.dp)
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(
                        if (active) {
                            MaterialTheme.colorScheme.onSurface
                        } else {
                            MaterialTheme.colorScheme.onSurface.copy(alpha = 0.32f)
                        },
                    ),
            )
        }
    }
}
