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
    @Published var favorites: [SavedItem] = []
    @Published var history: [SavedItem] = []
    @Published var sourceHistory: [SavedSource] = []

    init() {
        favorites = Self.load("favorites")
        history = Self.load("history")
        if let data = UserDefaults.standard.data(forKey: "sourceHistory"),
           let items = try? JSONDecoder().decode([SavedSource].self, from: data) {
            sourceHistory = items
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
        config = nil
        siteKey = ""
        Task { await loadConfig() }
    }

    private func persistSources() {
        if let data = try? JSONEncoder().encode(sourceHistory) {
            UserDefaults.standard.set(data, forKey: "sourceHistory")
        }
    }

    /// 播放验通的采集站优先（百度/红牛/360/茅台/量子 m3u8 云端实测 200）
    var supportedSites: [Site] {
        let pref = ["百度", "红牛", "360", "茅台", "量子"]
        return (config?.sites ?? []).filter { $0.supported }.sorted { a, b in
            let ia = pref.firstIndex { a.name.contains($0) } ?? 99
            let ib = pref.firstIndex { b.name.contains($0) } ?? 99
            return ia < ib
        }
    }
    var unsupportedCount: Int { (config?.sites ?? []).filter { !$0.supported }.count }
    var currentSite: Site? {
        supportedSites.first { $0.key == siteKey } ?? supportedSites.first
    }
    var effectiveLiveURL: String {
        if !liveURL.isEmpty { return liveURL }
        return config?.lives.first?.url ?? ""
    }

    func loadConfig() async {
        guard !configURL.isEmpty else { return }
        loadingConfig = true
        configError = nil
        do {
            config = try await API.loadConfig(configURL)
            // 一次性迁移：旧默认站（电影天堂/天涯，CDN 常拦截）换到验通的百度采集
            if !UserDefaults.standard.bool(forKey: "playFixV2") {
                UserDefaults.standard.set(true, forKey: "playFixV2")
                // 默认站强制切验通站（百度等）；荐片云转换分享页线路多，不作默认
                if let good = supportedSites.first { siteKey = good.key }
            }
            if currentSite == nil, let first = supportedSites.first { siteKey = first.key }
        } catch {
            configError = error.localizedDescription
        }
        loadingConfig = false
    }

    func isFavorite(_ item: SavedItem) -> Bool { favorites.contains { $0.id == item.id } }

    func toggleFavorite(_ item: SavedItem) {
        if isFavorite(item) { favorites.removeAll { $0.id == item.id } }
        else { favorites.insert(item, at: 0) }
        Self.save(favorites, key: "favorites")
    }

    func addHistory(_ item: SavedItem) {
        history.removeAll { $0.id == item.id }
        history.insert(item, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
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
