package com.github.avbox.osc.ui

import com.github.avbox.osc.BuildConfig

internal const val FlatHeroMinSmallestWidthDp = 600

internal fun flatHeroLayout(smallestWidthDp: Int, widthDp: Int, heightDp: Int): Boolean =
    (BuildConfig.TV_MODE || smallestWidthDp >= FlatHeroMinSmallestWidthDp) && widthDp > heightDp
