import Foundation
import SwiftUI

/// 保存的源地址（不限条数，本地持久化）
struct SavedSource: Codable, Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { url }
}

@MainActor
final class Store: ObservableObject {
    @AppStorage("configURL") var configURL: String = ""
    @AppStorage("liveURL") var liveURL: String = ""
    @AppStorage("siteKey") var siteKey: String = ""

    @Published var config: TVBoxConfig?
    @Published var loadingConfig = false
    @Published var configError: String?
    /// 启动页状态文字（正在对比 MD5 / 正在下载文件…），加载源时实时更新
    @Published var loadPhase: String = ""
    /// 新配置刷新完成计数：首页据此在引擎就绪后自动重拉数据
    @Published var configFreshCount = 0
    private var refreshingConfig = false
    /// 搜索历史（胶囊展示，可清空）
    @Published var searchHistory: [String] = []
    /// 搜索时关掉的站 key（筛选站源开关，持久化）
    @Published var disabledSearchSites: Set<String> = []
    @Published var favorites: [SavedItem] = []
    @Published var history: [SavedItem] = []
    @Published var sourceHistory: [SavedSource] = []
    /// 隐私模式（5.4.0）：开启后不记播放历史与搜索历史，
    /// 已有历史不自动删，收藏不受影响。
    @Published var privacyMode: Bool = UserDefaults.standard.bool(forKey: "privacyMode") {
        didSet { UserDefaults.standard.set(privacyMode, forKey: "privacyMode") }
    }

    init() {
        favorites = Self.load("favorites")
        history = Self.load("history")
        if let data = UserDefaults.standard.data(forKey: "sourceHistory"),
           let items = try? JSONDecoder().decode([SavedSource].self, from: data) {
            sourceHistory = items
        }
        searchHistory = UserDefaults.standard.stringArray(forKey: "searchHistory") ?? []
        disabledSearchSites = Set(UserDefaults.standard.stringArray(forKey: "disabledSearchSites") ?? [])
        // 冷启动同步读缓存站点表：首帧就有 config，启动页只亮图标动画
        if !configURL.isEmpty, let cached = Self.cachedConfig(for: configURL) {
            config = cached
        }
        // 老版本已填的当前源补进历史，不丢
        if !configURL.isEmpty, !sourceHistory.contains(where: { $0.url == configURL }) {
            sourceHistory.insert(SavedSource(name: Self.guessName(configURL), url: configURL), at: 0)
            persistSources()
        }
    }

    static func guessName(_ url: String) -> String {
        if CatNodeEngine.isCatSource(url) { return "猫爪源" }
        return URL(string: url)?.host ?? "源"
    }

    func addSource(name: String, url: String) {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        sourceHistory.removeAll { $0.url == u }
        sourceHistory.insert(SavedSource(name: n.isEmpty ? Self.guessName(u) : n, url: u), at: 0)
        persistSources()
    }

    func deleteSource(_ id: String) {
        sourceHistory.removeAll { $0.id == id }
        persistSources()
    }

    /// 保存并切换为当前源重新加载
    func applySource(name: String, url: String) {
        addSource(name: name, url: url)
        configURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        API.resetPrewarm()
        config = nil
        siteKey = ""
        Task { await loadConfig() }
    }

    private func persistSources() {
        if let data = try? JSONEncoder().encode(sourceHistory) {
            UserDefaults.standard.set(data, forKey: "sourceHistory")
        }
    }

    /// 全部可用站（含隐藏的功能站），搜索/配置中心入口用
    var allSupportedSites: [Site] {
        let pref = ["百度", "红牛", "360", "茅台", "量子"]
        return (config?.sites ?? []).filter { $0.supported }.sorted { a, b in
            let ia = pref.firstIndex { a.name.contains($0) } ?? 99
            let ib = pref.firstIndex { b.name.contains($0) } ?? 99
            return ia < ib
        }
    }
    /// 站点列表里显示的站：changeable=0 的功能站（搜索|百度/日期/配置中心）
    /// 不进列表，与 MiraPlay 一致；播放验通的采集站优先。
    var supportedSites: [Site] {
        allSupportedSites.filter { !$0.hiddenFromSiteList }
    }
    /// 配置中心站（单独入口，登录夸克等网盘 Cookie 用）
    var configCenterSite: Site? {
        allSupportedSites.first { $0.isConfigCenter }
    }
    /// 能参与聚合搜索的站（searchable=0 与功能站除外，搜索专用站包含在内）
    var searchableSites: [Site] {
        allSupportedSites.filter { $0.canSearch }
    }
    var unsupportedCount: Int { (config?.sites ?? []).filter { !$0.supported }.count }
    var currentSite: Site? {
        // 当前站可能是配置中心（单独入口进的），先在全部可用站里找
        allSupportedSites.first { $0.key == siteKey } ?? supportedSites.first
    }
    var effectiveLiveURL: String {
        if !liveURL.isEmpty { return liveURL }
        return config?.lives.first?.url ?? ""
    }

    /// 参与搜索的站：筛选站源里关掉的不搜，其余全部参与（3.0.0 起
    /// 不再只搜前 12 站，MiraPlay 同源能搜 83/95 站，我们也全搜）
    var searchSites: [Site] {
        searchableSites.filter { !disabledSearchSites.contains($0.key) }
    }

    func setSearchSite(_ key: String, enabled: Bool) {
        if enabled { disabledSearchSites.remove(key) } else { disabledSearchSites.insert(key) }
        UserDefaults.standard.set(Array(disabledSearchSites), forKey: "disabledSearchSites")
    }

    func addSearchHistory(_ keyword: String) {
        guard !privacyMode else { return }
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        searchHistory.removeAll { $0 == kw }
        searchHistory.insert(kw, at: 0)
        if searchHistory.count > 30 { searchHistory = Array(searchHistory.prefix(30)) }
        UserDefaults.standard.set(searchHistory, forKey: "searchHistory")
    }

    func clearSearchHistory() {
        searchHistory = []
        UserDefaults.standard.removeObject(forKey: "searchHistory")
    }

    /// 清空当前源所有缓存并重新加载（失败页锤子图标）：脚本/真身/图片缓存
    /// 全清，猫爪源同进程强制重跑，普通源重新拉配置。
    func clearSourceCacheAndReload() async {
        CatNodeEngine.clearSourceCache()
        API.clearResponseCache()
        API.resetPrewarm()
        config = nil
        configError = nil
        if CatNodeEngine.isCatSource(configURL) {
            loadingConfig = true
            loadPhase = MBPlatform.isTV ? "猫爪源 TV 版暂不支持" : "正在对比 index.js.md5"
            do {
                try await CatNodeEngine.shared.forceReload(sourceURL: configURL) { [weak self] phase in
                    self?.loadPhase = phase
                }
            } catch {
                configError = error.localizedDescription
                loadingConfig = false
                return
            }
            loadingConfig = false
        }
        await loadConfig()
    }

    func loadConfig() async {
        guard !configURL.isEmpty else { return }
        // 缓存优先：上次的站点表先出首页（启动页只亮图标动画），
        // 引擎/MD5/下载在后台刷新，刷完无感替换。
        if config == nil, let cached = Self.cachedConfig(for: configURL) {
            config = cached
            if currentSite == nil, let first = supportedSites.first { siteKey = first.key }
        }
        // 有缓存：后台刷新引擎/配置，立即返回让首页先可操作；
        // 刷新完 configFreshCount+1，首页自动重拉数据。
        if config != nil {
            if !refreshingConfig {
                refreshingConfig = true
                Task { [weak self] in
                    await self?.refreshConfig()
                    self?.refreshingConfig = false
                }
            }
            return
        }
        await refreshConfig()
    }

    private func refreshConfig() async {
        loadingConfig = true
        configError = nil
        loadPhase = CatNodeEngine.isCatSource(configURL)
            ? (MBPlatform.isTV ? "猫爪源 TV 版暂不支持" : "正在对比 index.js.md5")
            : "正在下载 config.json"
        do {
            let fresh = try await API.loadConfig(configURL) { [weak self] phase in
                self?.loadPhase = phase
            }
            config = fresh
            configFreshCount += 1
            Self.cacheConfig(fresh, for: configURL)
            // 一次性迁移：旧默认站（电影天堂/天涯，CDN 常拦截）换到验通的百度采集
            if !UserDefaults.standard.bool(forKey: "playFixV2") {
                UserDefaults.standard.set(true, forKey: "playFixV2")
                // 默认站强制切验通站（百度等）；荐片云转换分享页线路多，不作默认
                if let good = supportedSites.first { siteKey = good.key }
            }
            if currentSite == nil, let first = supportedSites.first { siteKey = first.key }
            // 引擎常驻预热 + 热门站预 init：搜索/详情不再冷启动等 init
            API.prewarm(sites: searchSites)
        } catch {
            // 有缓存站点表时后台刷新失败不打断使用，只在无缓存时报错
            if config == nil { configError = error.localizedDescription }
        }
        loadingConfig = false
    }

    // MARK: - 配置缓存（站点表落盘，启动先出首页）
    private static func configCacheURL(for source: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let key = source.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        return dir.appendingPathComponent("config-cache-\(abs(key % 1_000_000_007)).json")
    }
    static func cachedConfig(for source: String) -> TVBoxConfig? {
        guard let data = try? Data(contentsOf: configCacheURL(for: source)) else { return nil }
        return try? JSONDecoder().decode(TVBoxConfig.self, from: data)
    }
    static func cacheConfig(_ cfg: TVBoxConfig, for source: String) {
        if let data = try? JSONEncoder().encode(cfg) {
            try? data.write(to: configCacheURL(for: source), options: .atomic)
        }
    }

    func isFavorite(_ item: SavedItem) -> Bool { favorites.contains { $0.id == item.id } }

    func toggleFavorite(_ item: SavedItem) {
        if isFavorite(item) { favorites.removeAll { $0.id == item.id } }
        else { favorites.insert(item, at: 0) }
        Self.save(favorites, key: "favorites")
    }

    func addHistory(_ item: SavedItem) {
        guard !privacyMode else { return }
        history.removeAll { $0.id == item.id }
        history.insert(item, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        Self.save(history, key: "history")
    }

    func updateHistoryProgress(id: String, lineName: String, episodeName: String,
                               position: Double, duration: Double) {
        guard !privacyMode else { return }
        guard let i = history.firstIndex(where: { $0.id == id }) else { return }
        history[i].lineName = lineName
        history[i].episodeName = episodeName
        history[i].position = position
        if duration > 0 { history[i].duration = duration }
        history[i].date = Date()
        let item = history.remove(at: i)
        history.insert(item, at: 0)
        Self.save(history, key: "history")
    }

    func removeHistory(ids: Set<String>) {
        history.removeAll { ids.contains($0.id) }
        Self.save(history, key: "history")
    }

    func clearHistory() {
        history = []
        Self.save(history, key: "history")
    }

    private static func load(_ key: String) -> [SavedItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([SavedItem].self, from: data)
        else { return [] }
        return items
    }

    private static func save(_ items: [SavedItem], key: String) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

extension Vod {
    func saved(site: Site) -> SavedItem {
        SavedItem(siteKey: site.key, siteName: site.cleanName, vodId: vodId,
                  vodName: vodName, vodPic: vodPic, remarks: vodRemarks, date: Date())
    }
}
