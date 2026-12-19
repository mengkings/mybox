package com.github.catvod.crawler

import android.util.Log
import com.github.catvod.crawler.python.IPyLoader

/**
 * Legacy (Android 5.1 / minSdk 22) stub: Chaquopy requires minSdk 24+, so the
 * Python spider engine is disabled on the legacy build. Python (.py) sites
 * return an empty spider; JS/JAR/采集站 sites are unaffected.
 */
class pyLoader : IPyLoader {
    override fun clear() {}

    override fun setConfig(jsonStr: String?) {}

    override fun setRecentPyKey(key: String?) {}

    override fun getSpider(key: String, cls: String?, ext: String?): Spider {
        Log.w("PyLoader", "Python spider disabled on legacy build: $key")
        return SpiderNull()
    }

    override fun proxyInvoke(params: Map<String, String>?): Array<Any?>? = null

    override fun proxyInvoke(params: Map<String, String>?, key: String?): Array<Any?>? = null
}
