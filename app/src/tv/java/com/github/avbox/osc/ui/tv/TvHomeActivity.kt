package com.github.avbox.osc.ui.tv

import com.github.avbox.osc.R

import android.content.Intent
import android.graphics.Color
import android.animation.ValueAnimator
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.animation.DecelerateInterpolator
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.widget.*
import androidx.appcompat.app.AlertDialog
import androidx.activity.OnBackPressedCallback
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.leanback.app.RowsSupportFragment
import androidx.leanback.widget.*
import com.github.avbox.osc.api.AppBootstrap
import com.github.avbox.osc.bean.Movie
import com.github.avbox.osc.ui.LivePlayActivity
import com.github.avbox.osc.ui.PartitionListActivity
import com.github.avbox.osc.ui.SearchActivity
import com.github.avbox.osc.ui.SearchViewModel
import com.github.avbox.osc.ui.base.BaseActivity
import com.github.avbox.osc.ui.page.*
import com.github.avbox.osc.util.PermissionHelper
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

class TvHomeActivity : BaseActivity() {
    private val home by lazy { ViewModelProvider(this)[HomeViewModel::class.java] }
    private val history by lazy { ViewModelProvider(this)[HistoryViewModel::class.java] }
    private val collects by lazy { ViewModelProvider(this)[CollectViewModel::class.java] }
    private val search by lazy { ViewModelProvider(this)[SearchViewModel::class.java] }
    private val config by lazy {
        ViewModelProvider(this, ConfigManageViewModel.defaultFactory())[ConfigManageViewModel::class.java]
    }
    private val rows = RowsSupportFragment()
    private val rowAdapter = ArrayObjectAdapter(ListRowPresenter(FocusHighlight.ZOOM_FACTOR_SMALL, false).apply {
        headerPresenter = TvRowHeaderPresenter { dp(it) }
        setSelectEffectEnabled(false)
    })
    private val rails = linkedMapOf<String, Pair<ListRow, ArrayObjectAdapter>>()
    private lateinit var hero: TvHeroView
    private lateinit var status: TextView
    private lateinit var navigation: LinearLayout
    private lateinit var categoryNavigation: LinearLayout
    private var categoryKeys: List<String> = emptyList()
    private lateinit var liveButton: View
    private val categoryChips = mutableListOf<TextView>()
    private var section = 0
    private var selectedSort: String? = null
    private lateinit var bottomLayout: LinearLayout
    private lateinit var rowsFrame: FrameLayout
    private var collapseAnimator: ValueAnimator? = null
    private var collapseFraction = 0f
    private var collapsed = false

    override fun keepStatusBarHidden() = true

    override fun init() {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.rgb(9, 13, 22))
        }
        hero = TvHeroView(this, lifecycleScope)
        root.addView(hero, FrameLayout.LayoutParams(-1, -1))
        navigation = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), dp(8), dp(14), dp(8))
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x4DFFFFFF, 0x26FFFFFF, 0x14FFFFFF),
            ).apply {
                cornerRadius = dp(999).toFloat()
                setStroke(dp(1), 0x59FFFFFF)
            }
            elevation = dp(16).toFloat()
        }
        // tvOS-style top tab bar: centered floating glass pill, text tabs
        liveButton = tabButton("首页") {
            section = 0; rails.clear(); rowAdapter.clear(); renderHome()
        }
        navigation.addView(liveButton, LinearLayout.LayoutParams(-2, dp(48)))
        navigation.addView(tabButton("直播") { // i18n: keep(tvOS tab label)
            startActivity(Intent(this, LivePlayActivity::class.java))
        }, LinearLayout.LayoutParams(-2, dp(48)).apply { leftMargin = dp(8) })
        navigation.addView(tabButton("搜索") { showSearch() },
            LinearLayout.LayoutParams(-2, dp(48)).apply { leftMargin = dp(8) })
        navigation.addView(tabButton("收藏") {
            section = 3; showRecords()
        }, LinearLayout.LayoutParams(-2, dp(48)).apply { leftMargin = dp(8) })
        navigation.addView(tabButton("设置") { showTopMenu() },
            LinearLayout.LayoutParams(-2, dp(48)).apply { leftMargin = dp(8) })
        root.addView(navigation, FrameLayout.LayoutParams(-2, dp(64), Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = dp(24)
        })
        navigation.visibility = View.GONE
        val bottom = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        bottomLayout = bottom
        categoryNavigation = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(48), 0, dp(48), 0)
        }
        val categories = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            isFocusable = false
            addView(categoryNavigation)
        }
        bottom.addView(categories, LinearLayout.LayoutParams(-1, dp(46)))
        status = label(getString(R.string.tv_ui_011), 16f)
        status.setPadding(dp(48), 0, dp(48), 0)
        status.setTextColor(Color.argb(165, 255, 255, 255))
        status.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, dp(13).toFloat())
        bottom.addView(status, LinearLayout.LayoutParams(-1, 0))
        val frame = FrameLayout(this).apply { id = View.generateViewId() }
        rowsFrame = frame
        bottom.addView(frame, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(bottom, FrameLayout.LayoutParams(-1, dp(324), Gravity.BOTTOM))
        setContentView(root)
        applyCollapse(0f)
        root.viewTreeObserver.addOnGlobalFocusChangeListener { _, newFocus ->
            when {
                newFocus == null -> Unit
                isDescendant(newFocus, navigation) -> { showNavigation(); setCollapsed(false) }
                isDescendant(newFocus, categoryNavigation) || isDescendant(newFocus, rowsFrame) -> {
                    hideNavigation(); setCollapsed(true)
                }
            }
        }
        if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.R &&
            !PermissionHelper.isStorageGranted(this)) {
            PermissionHelper.requestStorage(this) { _, _ -> }
        }
        rows.adapter = rowAdapter
        rows.setOnItemViewClickedListener { _, item, _, _ ->
            when (item) {
                is Movie.Video -> dispatchVodCardClick(item, home::handleAction)
                is TvCommand -> item.run()
            }
        }
        rows.setOnItemViewSelectedListener { _, item, rowHolder, _ ->
            (rowHolder as? ListRowPresenter.ViewHolder)?.gridView?.apply {
                setPadding(dp(48), dp(4), dp(48), dp(8))
                clipToPadding = false
                horizontalSpacing = dp(18)
            }
            if (item is Movie.Video) {
                hero.bind(item)
                val rec = home.rec.value.videos
                val index = rec.indexOfFirst { it.id == item.id && it.sourceKey == item.sourceKey }
                if (index >= 0) hero.setDots(rec.size, index)
            }
        }
        supportFragmentManager.beginTransaction().replace(frame.id, rows).commitNow()
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                launch {
                    combine(home.rec, home.partitions, home.pageLoading, AppBootstrap.state) { _, _, _, _ -> Unit }
                        .collect {
                            if (section == 0) renderHome()
                            else if (section == 4) renderCategory()
                        }
                }
                launch { history.items.collect { if (section == 2) showRecords() } }
                launch { collects.items.collect { if (section == 3) showRecords() } }
                launch { combine(search.results, search.running) { _, _ -> Unit }
                    .collect { if (section == 5) renderSearch() } }
                launch { home.pageErrorEvents.collect { status.text = it } }
                launch { home.actionMessages.collect { Toast.makeText(this@TvHomeActivity, it, Toast.LENGTH_LONG).show() } }
                launch { config.toastEvent.collect { message ->
                    if (message != null) {
                        Toast.makeText(this@TvHomeActivity, message, Toast.LENGTH_LONG).show()
                        config.clearToast()
                    }
                } }
            }
        }
        AppBootstrap.start()
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (section != 0) {
                    section = 0
                    rails.clear()
                    rowAdapter.clear()
                    renderHome()
                    focusContent()
                } else if (navigation.visibility == View.VISIBLE) {
                    hideNavigation(); focusContent()
                }
                else AlertDialog.Builder(this@TvHomeActivity).setMessage(getString(R.string.tv_ui_012))
                    .setPositiveButton(getString(R.string.tv_ui_013)) { _, _ -> finish() }.setNegativeButton(getString(R.string.tv_ui_014), null).show()
            }
        })
        focusContent()
        intent.getStringExtra("tv_search")?.let(::startSearch)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.getStringExtra("tv_search")?.let(::startSearch)
    }

    private fun showSearch() {
        val input = EditText(this).apply { hint = getString(R.string.tv_ui_015); setSingleLine() }
        val dialog = AlertDialog.Builder(this).setTitle(getString(R.string.tv_ui_016)).setView(input)
            .setPositiveButton(getString(R.string.tv_ui_003), null).setNegativeButton(getString(R.string.tv_ui_014), null).create()
        dialog.setOnShowListener {
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                val query = input.text.toString().trim()
                if (query.isEmpty()) input.error = getString(R.string.tv_ui_017)
                else { startSearch(query); dialog.dismiss() }
            }
        }
        dialog.show()
    }

    private fun startSearch(query: String) {
        section = 5
        rails.clear()
        rowAdapter.clear()
        search.search(query)
        renderSearch()
    }

    private fun renderSearch() {
        val results = search.results.value
        status.text = "${search.searchedTitle.value} · " +
            if (search.running.value) getString(R.string.tv_ui_018) else getString(R.string.tv_ui_019, results.sumOf { it.videos.size })
        results.filter { it.videos.isNotEmpty() }.forEach { result ->
            updateRail("search:${result.sourceKey}", result.sourceName, result.videos)
        }
    }

    private fun renderHome() {
        val boot = AppBootstrap.state.value
        status.text = when (boot) {
            is AppBootstrap.Boot.Loading -> getString(R.string.tv_ui_020)
            is AppBootstrap.Boot.Error -> getString(R.string.tv_ui_021, boot.msg)
            is AppBootstrap.Boot.Ready -> {
                val name = home.currentSource.value?.name.orEmpty()
                if (home.pageLoading.value) getString(R.string.tv_ui_022, name)
                else if (home.rec.value.videos.isEmpty() && home.partitions.value.none { it.videos.isNotEmpty() })
                    getString(R.string.tv_ui_023, name)
                else getString(R.string.tv_ui_024, name)
            }
        }
        if (boot is AppBootstrap.Boot.Error) {
            updateRail("recovery", getString(R.string.tv_ui_025), listOf(
                TvCommand(getString(R.string.tv_ui_026)) { AppBootstrap.retry() },
                TvCommand(getString(R.string.tv_ui_027)) { showSources() },
                TvCommand(getString(R.string.tv_ui_028)) { AppBootstrap.continueOffline() },
            ))
            return
        }
        removeRail("recovery")
        val sorts = home.sorts.value
        val recommended = home.rec.value.videos
        val keys = listOf("recommended:${recommended.isNotEmpty()}") + sorts.map { "${it.id}:${it.name}" }
        if (categoryKeys != keys) {
            categoryKeys = keys
            categoryNavigation.removeAllViews()
            categoryChips.clear()
            if (recommended.isNotEmpty()) {
                categoryNavigation.addView(action(getString(R.string.tv_ui_030), ::showRecommended),
                    LinearLayout.LayoutParams(-2, dp(38)).apply { rightMargin = dp(12) })
            }
            sorts.forEach { sort ->
                categoryNavigation.addView(action(sort.name.orEmpty()) {
                    openCategory(sort.id.orEmpty())
                }, LinearLayout.LayoutParams(-2, dp(38)).apply { rightMargin = dp(12) })
            }
        }
        val continueVideos = history.items.value.take(20).map { item ->
            Movie.Video().apply { id = item.id; name = item.name; pic = item.pic; sourceKey = item.sourceKey }
        }
        if (continueVideos.isNotEmpty()) updateRail("continue", "继续观看", continueVideos, first = true)
        else removeRail("continue")
        val firstPartition = home.partitions.value.firstOrNull { it.videos.isNotEmpty() }
        val videos = recommended.ifEmpty { firstPartition?.videos.orEmpty() }
        selectCategoryChip(if (recommended.isNotEmpty()) null else firstPartition?.sort?.id)
        if (videos.isNotEmpty()) updateRail("recommended", getString(R.string.tv_ui_030), videos)
        else removeRail("recommended")
        // 分组行：每个分类一行海报，Hero 收起后露出多行；Idle 分区主动加载
        val partitionKeys = mutableSetOf<String>()
        home.partitions.value.forEach { partition ->
            if (partition.state == HomeViewModel.PartitionState.Idle) {
                partition.sort.id?.let { home.ensureLoaded(it) }
            }
            if (partition.videos.isNotEmpty()) {
                val key = "partition:${partition.sort.id}"
                partitionKeys += key
                updateRail(key, partition.sort.name.orEmpty(), partition.videos)
            }
        }
        rails.keys.filter { it.startsWith("partition:") && it !in partitionKeys }
            .toList().forEach { removeRail(it) }
        val first = videos.firstOrNull()
        if (!hero.hasVideo && first != null) {
            hero.bind(first)
            hero.setDots(videos.size, 0)
        }
    }

    private fun updateRail(key: String, title: String, items: List<Any>, first: Boolean = false) {
        val existing = rails[key]
        if (existing != null) {
            existing.second.setItems(items, TvItemDiff)
        } else {
            val adapter = ArrayObjectAdapter(TvCardPresenter(lifecycleScope, ::dp, ::showVideoActions))
            adapter.addAll(0, items)
            val row = ListRow(HeaderItem(title), adapter)
            rails[key] = row to adapter
            if (first) rowAdapter.add(0, row) else rowAdapter.add(row)
        }
    }

    private fun showVideoActions(video: Movie.Video) {
        lifecycleScope.launch {
            val collected = home.isVideoCollected(video)
            AlertDialog.Builder(this@TvHomeActivity).setTitle(video.name)
                .setItems(arrayOf(getString(R.string.tv_ui_032), if (collected) getString(R.string.tv_ui_033) else getString(R.string.tv_ui_034), getString(R.string.tv_artwork_info), getString(R.string.tv_artwork_manual))) { _, index ->
                    when (index) {
                        0 -> dispatchVodCardClick(video, home::handleAction)
                        1 -> home.toggleVideoCollect(video, !collected)
                        3 -> manualMatch(video)
                        2 -> {
                            val info = TvArtworkRepository.displayedPoster(video)
                            val message = if (info == null) getString(R.string.tv_artwork_no_info) else
                                getString(R.string.tv_artwork_info_value,
                                    if (info.provider == "VOD") getString(R.string.tv_artwork_vod) else info.provider,
                                    info.width, info.height)
                            AlertDialog.Builder(this@TvHomeActivity).setTitle(R.string.tv_artwork_info)
                                .setMessage(message + "\n" + artworkStatus())
                                .setNeutralButton(R.string.tv_settings_artwork) { _, _ -> TvTmdbDialog(this@TvHomeActivity, config).show() }
                                .setPositiveButton(android.R.string.ok, null).show()
                        }
                    }
                }.show()
        }
    }

    private fun manualMatch(video: Movie.Video) {
        val input = EditText(this).apply { setSingleLine(); setText(video.name) }
        AlertDialog.Builder(this).setTitle(R.string.tv_artwork_manual).setView(input)
            .setPositiveButton(R.string.tv_ui_003) { _, _ ->
                lifecycleScope.launch {
                    try {
                        val hits = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                            com.github.avbox.osc.api.TmdbPoster.manualCandidates(input.text.toString())
                        }
                        if (isFinishing || isDestroyed) return@launch
                        if (hits.isEmpty()) {
                            AlertDialog.Builder(this@TvHomeActivity).setMessage(R.string.tv_artwork_match_empty)
                                .setPositiveButton(R.string.tv_settings_artwork) { _, _ -> TvTmdbDialog(this@TvHomeActivity, config).show() }.show()
                        } else AlertDialog.Builder(this@TvHomeActivity).setTitle(R.string.tv_artwork_manual)
                            .setItems(hits.map { "${it.title} · ${it.year} · ${it.mediaType} · #${it.id}" }.toTypedArray()) { _, index ->
                                com.github.avbox.osc.api.TmdbPoster.selectManualMatch(video.name.orEmpty(), hits[index])
                                hero.refresh(video)
                                showRecommended()
                            }.setNegativeButton(R.string.common_cancel, null).show()
                    } catch (cancelled: kotlinx.coroutines.CancellationException) {
                        throw cancelled
                    } catch (error: Exception) {
                        AlertDialog.Builder(this@TvHomeActivity).setMessage(R.string.tv_artwork_match_failed)
                            .setPositiveButton(android.R.string.ok, null).show()
                    }
                }
            }.setNegativeButton(R.string.common_cancel, null).show()
    }

    private fun artworkStatus(): String {
        val tmdb = config.tmdbState().value
        return getString(when {
            !tmdb.enabled -> R.string.tv_artwork_tmdb_disabled
            tmdb.apiKey.isBlank() -> R.string.tv_artwork_key_missing
            else -> R.string.tv_artwork_tmdb_enabled
        })
    }

    private fun showRecommended() {
        section = 0
        selectedSort = null
        rails.clear()
        rowAdapter.clear()
        renderHome()
    }

    private fun selectCategoryChip(id: String?) {
        val hasRecommended = categoryKeys.firstOrNull() == "recommended:true"
        val index = if (id == null) {
            if (hasRecommended) 0 else -1
        } else {
            val sortIndex = home.sorts.value.indexOfFirst { it.id == id }
            if (sortIndex < 0) -1 else sortIndex + if (hasRecommended) 1 else 0
        }
        for (i in 0 until categoryNavigation.childCount) {
            categoryNavigation.getChildAt(i).isSelected = i == index
        }
        refreshCategoryChips()
    }

    private fun openCategory(id: String) {
        section = 4
        selectedSort = id
        selectCategoryChip(id)
        rails.clear()
        rowAdapter.clear()
        home.ensureLoaded(id)
        renderCategory()
        rows.view?.requestFocus()
    }

    private fun renderCategory() {
        val partition = home.partitions.value.firstOrNull { it.sort.id == selectedSort } ?: return
        status.text = getString(R.string.tv_ui_035, partition.sort.name.orEmpty(), partition.videos.size)
        val items: List<Any> = partition.videos + when (partition.state) {
            HomeViewModel.PartitionState.Error -> listOf(TvCommand(getString(R.string.tv_ui_036)) { home.retryPartition(partition) })
            HomeViewModel.PartitionState.Loading -> listOf(TvCommand(getString(R.string.tv_ui_037)) {})
            else -> if (partition.hasMore) listOf(TvCommand(getString(R.string.tv_ui_038)) { home.loadMorePartition(partition) }) else emptyList()
        }
        updateRail("category", partition.sort.name.orEmpty(), items)
    }

    private fun removeRail(key: String) {
        rails.remove(key)?.let { rowAdapter.remove(it.first) }
    }

    private fun showRecords() {
        rails.clear()
        rowAdapter.clear()
        val title = if (section == 2) getString(R.string.tv_ui_039) else getString(R.string.tv_ui_040)
        val videos = if (section == 2) history.items.value.map { item ->
            Movie.Video().apply { id = item.id; name = item.name; pic = item.pic; sourceKey = item.sourceKey }
        } else collects.items.value.map { item ->
            Movie.Video().apply { id = item.vodId; name = item.name; pic = item.pic; sourceKey = item.sourceKey }
        }
        status.text = if (videos.isEmpty()) getString(R.string.tv_ui_041, title) else getString(R.string.tv_ui_035, title, videos.size)
        updateRail("records", title, videos)
    }

    private fun showSites() {
        val sites = home.sources.value
        if (sites.isEmpty()) { showSources(); return }
        AlertDialog.Builder(this).setTitle(getString(R.string.tv_ui_042))
            .setSingleChoiceItems(sites.map { it.name.orEmpty() }.toTypedArray(),
                sites.indexOfFirst { it.key == home.currentSource.value?.key }) { dialog, index ->
                section = 0
                rails.clear()
                rowAdapter.clear()
                home.switchSource(sites[index])
                dialog.dismiss()
            }.setNegativeButton(getString(R.string.tv_ui_014), null).show()
    }

    private fun showSources(vod: Boolean = true) {
        val sources = (if (vod) config.vodItems.value else config.liveItems.value).map(::parseSubscribe)
        AlertDialog.Builder(this).setTitle(if (vod) R.string.tv_ui_043 else R.string.tv_settings_live)
            .setItems((listOf(getString(R.string.tv_ui_044), getString(R.string.tv_ui_045), getString(if (vod) R.string.tv_settings_live else R.string.tv_settings_sources), getString(R.string.tv_pair_title)) + sources.map {
                (if (it.url == (if (vod) config.activeUrl.value else config.liveActiveUrl.value)) "✓ " else "") + it.name
            }).toTypedArray()) { _, index ->
                when (index) {
                    0 -> showSourcePairing(vod, { showSources(vod) }, config::commitAdd)
                    1 -> AppBootstrap.retry()
                    2 -> showSources(!vod)
                    3 -> showSourcePairing(vod, { showSources(vod) }, config::commitAdd)
                    else -> sourceActions(sources[index - 4], vod)
                }
            }.setNegativeButton(getString(R.string.tv_ui_047), null).show()
    }

    private fun sourceActions(source: SubscribeSource, vod: Boolean) {
        AlertDialog.Builder(this).setTitle(source.name)
            .setItems(arrayOf(getString(R.string.tv_ui_048), getString(R.string.tv_ui_049), getString(R.string.tv_ui_050))) { _, index ->
                when (index) {
                    0 -> {
                        if (vod) {
                            section = 0
                            rails.clear()
                            rowAdapter.clear()
                        }
                        config.requestSwitch(source, vod)
                        if (config.pendingSwitch.value != null) {
                            AlertDialog.Builder(this).setMessage(getString(R.string.tv_ui_051))
                                .setPositiveButton(getString(R.string.tv_ui_052)) { _, _ -> config.enableAndSwitch() }
                                .setNegativeButton(getString(R.string.tv_ui_014)) { _, _ -> config.cancelPendingSwitch() }.show()
                        }
                    }
                    1 -> editSource(source, vod)
                    2 -> AlertDialog.Builder(this).setMessage(getString(R.string.tv_ui_053, source.name))
                        .setPositiveButton(getString(R.string.tv_ui_054)) { _, _ ->
                            config.exitManageMode()
                            config.toggleSelected(source.name + SUBSCRIBE_SPLIT + source.url)
                            config.deleteSelected(if (vod) SubscribeMode.Vod else SubscribeMode.Live)
                            showSources(vod)
                        }.setNegativeButton(getString(R.string.tv_ui_014), null).show()
                }
            }.show()
    }

    private fun editSource(source: SubscribeSource?, vod: Boolean) {
        val fields = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(8), dp(24), dp(8))
        }
        val name = EditText(this).apply { hint = getString(R.string.tv_ui_055); setText(source?.name.orEmpty()); setSingleLine() }
        val url = EditText(this).apply {
            hint = getString(R.string.tv_ui_056)
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_URI
            setText(source?.url.orEmpty())
            setSingleLine()
        }
        fields.addView(name)
        fields.addView(url)
        val dialog = AlertDialog.Builder(this).setTitle(if (source == null) getString(R.string.tv_ui_057) else getString(R.string.tv_ui_058))
            .setView(fields).setPositiveButton(getString(R.string.tv_ui_059), null).setNegativeButton(getString(R.string.tv_ui_014), null).create()
        dialog.setOnShowListener {
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                val address = sanitizeConfigText(url.text.toString())
                if (address.isEmpty()) { url.error = getString(R.string.tv_ui_060); return@setOnClickListener }
                val title = sanitizeConfigText(name.text.toString()).ifEmpty { address }
                if (source == null) config.commitAdd(vod, title, address)
                else config.commitEdit(vod, source, title, address)
                dialog.dismiss()
                showSources(vod)
            }
        }
        dialog.show()
    }

    private fun label(value: String, size: Float) = TextView(this).apply {
        text = value
        setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, size * tvLayoutScale(this@TvHomeActivity))
        setTextColor(Color.WHITE)
        gravity = Gravity.CENTER_VERTICAL
    }

    private fun pillBackground(focused: Boolean, selected: Boolean): GradientDrawable =
        GradientDrawable().apply {
            cornerRadius = dp(999).toFloat()
            when {
                focused -> setColor(Color.WHITE)
                selected -> setColor(0xFFB9B9B9.toInt())
                else -> {
                    setColor(0x33FFFFFF)
                    setStroke(dp(1), 0x4DFFFFFF)
                }
            }
        }

    private fun refreshCategoryChips() {
        categoryChips.forEach { chip ->
            chip.setTextColor(if (chip.isFocused || chip.isSelected) Color.BLACK else Color.WHITE)
        }
    }

    private fun action(value: String, click: () -> Unit) = label(value, 17f).apply {
        gravity = Gravity.CENTER
        setPadding(dp(20), 0, dp(20), 0)
        isFocusable = true
        isClickable = true
        background = StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_focused, android.R.attr.state_selected), pillBackground(true, true))
            addState(intArrayOf(android.R.attr.state_focused), pillBackground(true, false))
            addState(intArrayOf(android.R.attr.state_selected), pillBackground(false, true))
            addState(intArrayOf(), pillBackground(false, false))
        }
        setOnFocusChangeListener { view, focused ->
            refreshCategoryChips()
            view.animate().scaleX(if (focused) 1.08f else 1f).scaleY(if (focused) 1.08f else 1f)
                .setDuration(160).start()
        }
        setOnClickListener { click() }
        categoryChips.add(this)
    }

    private fun tabButton(value: String, click: () -> Unit) = label(value, 19f).apply {
        gravity = Gravity.CENTER
        setTypeface(null, android.graphics.Typeface.BOLD)
        setPadding(dp(26), 0, dp(26), 0)
        isFocusable = true
        isClickable = true
        background = StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_focused), pillBackground(true, false))
            addState(intArrayOf(), GradientDrawable().apply { cornerRadius = dp(999).toFloat(); setColor(0x00000000) })
        }
        setOnFocusChangeListener { view, focused ->
            (view as TextView).setTextColor(if (focused) Color.BLACK else Color.WHITE)
            view.animate().scaleX(if (focused) 1.06f else 1f).scaleY(if (focused) 1.06f else 1f)
                .setDuration(160).start()
        }
        setOnClickListener { click() }
    }

    private fun livePill(click: () -> Unit): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            isFocusable = true
            isClickable = true
            contentDescription = getString(R.string.tv_ui_008)
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_focused), pillBackground(true, false))
                addState(intArrayOf(), pillBackground(false, false))
            }
            setPadding(dp(4), dp(4), dp(18), dp(4))
        }
        val badge = FrameLayout(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0x66FFFFFF)
            }
        }
        badge.addView(ImageView(this).apply {
            setImageResource(R.drawable.mybox_logo)
            scaleType = ImageView.ScaleType.CENTER_CROP
        }, FrameLayout.LayoutParams(dp(26), dp(26), Gravity.CENTER))
        root.addView(badge, LinearLayout.LayoutParams(dp(36), dp(36)))
        val text = label("直播", 17f).apply {
            gravity = Gravity.CENTER
            setTypeface(null, android.graphics.Typeface.BOLD)
            setPadding(dp(12), 0, 0, 0)
        }
        root.addView(text, LinearLayout.LayoutParams(-2, -1))
        root.setOnFocusChangeListener { view, focused ->
            text.setTextColor(if (focused) Color.BLACK else Color.WHITE)
            view.animate().scaleX(if (focused) 1.06f else 1f).scaleY(if (focused) 1.06f else 1f)
                .setDuration(160).start()
        }
        root.setOnClickListener { click() }
        return root
    }

    private fun iconButton(iconRes: Int, description: String, click: () -> Unit): View {
        val root = FrameLayout(this).apply {
            isFocusable = true
            isClickable = true
            contentDescription = description
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_focused), pillBackground(true, false))
                addState(intArrayOf(), pillBackground(false, false))
            }
        }
        val icon = ImageView(this).apply {
            setImageResource(iconRes)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
        }
        root.addView(icon, FrameLayout.LayoutParams(dp(24), dp(24), Gravity.CENTER))
        root.setOnFocusChangeListener { view, focused ->
            if (focused) icon.setColorFilter(Color.BLACK) else icon.clearColorFilter()
            view.animate().scaleX(if (focused) 1.1f else 1f).scaleY(if (focused) 1.1f else 1f)
                .setDuration(160).start()
        }
        root.setOnClickListener { click() }
        return root
    }

    private fun showSettings() {
        TvSettingsDialog(this,
            onSources = { showSources() },
            onTmdb = { TvTmdbDialog(this, config).show() },
            onLiveSources = { showSources(false) },
            sourceAddress = { vod -> if (vod) config.activeUrl.value else config.liveActiveUrl.value },
            editSource = { vod -> showSourcePairing(vod, { showSources(vod) }, config::commitAdd) },
        ).show()
    }

    private fun showTopMenu() {
        val items = arrayOf(
            getString(R.string.tv_ui_039),
            getString(R.string.tv_ui_040),
            getString(R.string.tv_ui_006),
            getString(R.string.tv_settings_live),
            getString(R.string.tv_ui_007),
            getString(R.string.tv_pair_title),
            getString(R.string.tv_ui_009),
            getString(R.string.tv_settings_artwork),
            getString(R.string.tv_ui_010),
        )
        AlertDialog.Builder(this).setTitle(getString(R.string.tv_ui_009))
            .setItems(items) { _, index ->
                when (index) {
                    0 -> { section = 2; showRecords() }
                    1 -> { section = 3; showRecords() }
                    2 -> showSources()
                    3 -> showSources(false)
                    4 -> showSites()
                    5 -> showSourcePairing(true, { showSources(true) }, config::commitAdd)
                    6 -> showSettings()
                    7 -> TvTmdbDialog(this, config).show()
                    8 -> { section = 0; rails.clear(); rowAdapter.clear(); home.reload(); renderHome() }
                }
            }.setNegativeButton(getString(R.string.tv_ui_014), null).show()
    }

    private fun isDescendant(view: View, ancestor: View): Boolean {
        var current: View? = view
        while (current != null) {
            if (current === ancestor) return true
            current = current.parent as? View
        }
        return false
    }

    private fun setCollapsed(target: Boolean) {
        if (collapsed == target && collapseAnimator == null) return
        collapsed = target
        collapseAnimator?.cancel()
        val from = collapseFraction
        val to = if (target) 1f else 0f
        if (from == to) { applyCollapse(to); return }
        collapseAnimator = ValueAnimator.ofFloat(from, to).apply {
            duration = 340
            interpolator = DecelerateInterpolator()
            addUpdateListener { applyCollapse(it.animatedValue as Float) }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    collapseAnimator = null
                }
                override fun onAnimationCancel(animation: android.animation.Animator) {
                    collapseAnimator = null
                }
            })
            start()
        }
    }

    private fun applyCollapse(fraction: Float) {
        collapseFraction = fraction
        hero.setCollapse(fraction)
        val screenHeight = resources.displayMetrics.heightPixels
        val expanded = dp(324)
        val collapsedHeight = minOf(dp(604), screenHeight - dp(116))
        val height = (expanded + (collapsedHeight - expanded) * fraction).toInt()
        bottomLayout.layoutParams = (bottomLayout.layoutParams as FrameLayout.LayoutParams).apply {
            this.height = height
        }
        // 收起时下方区域压暗，避免海报行文字与大封面重影
        bottomLayout.setBackgroundColor(
            Color.argb((235 * fraction).toInt(), 9, 13, 22)
        )
    }

    private fun showNavigation() {
        if (navigation.visibility == View.VISIBLE) return
        navigation.visibility = View.VISIBLE
        navigation.alpha = 0f
        navigation.translationY = -dp(24).toFloat()
        navigation.animate().alpha(1f).translationY(0f).setDuration(200).start()
    }

    private fun hideNavigation() {
        if (navigation.visibility != View.VISIBLE) return
        navigation.animate().alpha(0f).translationY(-dp(24).toFloat()).setDuration(180)
            .withEndAction { navigation.visibility = View.GONE }.start()
    }

    private fun focusContent() {
        (categoryNavigation.getChildAt(0) ?: rowsFrame).requestFocus()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_DPAD_UP && navigation.visibility != View.VISIBLE &&
            (categoryNavigation.hasFocus() || (!rowsFrame.hasFocus() && !navigation.hasFocus()))) {
            showNavigation()
            liveButton.requestFocus()
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN && navigation.hasFocus()) {
            hideNavigation()
            focusContent()
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_MENU) {
            if (collapsed) {
                setCollapsed(false)
                showNavigation()
                liveButton.requestFocus()
            } else {
                setCollapsed(true)
                (categoryNavigation.getChildAt(0) ?: rowsFrame).requestFocus()
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    internal fun dp(value: Int): Int = (value * tvLayoutScale(this)).toInt()
}

private class TvRowHeaderPresenter(private val dp: (Int) -> Int) : RowHeaderPresenter() {
    override fun onCreateViewHolder(parent: android.view.ViewGroup): Presenter.ViewHolder {
        val title = TextView(parent.context).apply {
            setTextColor(Color.WHITE)
            setTypeface(null, android.graphics.Typeface.BOLD)
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, dp(22).toFloat())
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(48), dp(10), dp(48), dp(2))
            isFocusable = false
            layoutParams = android.view.ViewGroup.LayoutParams(-1, dp(40))
        }
        return ViewHolder(title)
    }

    override fun onBindViewHolder(viewHolder: Presenter.ViewHolder, item: Any?) {
        val title = viewHolder.view as TextView
        title.text = when (item) {
            is ListRow -> item.headerItem?.name.orEmpty()
            is HeaderItem -> item.name.orEmpty()
            else -> ""
        }
    }

    override fun onUnbindViewHolder(viewHolder: Presenter.ViewHolder) = Unit
}

