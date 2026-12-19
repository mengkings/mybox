import Foundation
import SwiftUI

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

    init() {
        favorites = Self.load("favorites")
        history = Self.load("history")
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
            if !UserDefaults.standard.bool(forKey: "playFixV1") {
                UserDefaults.standard.set(true, forKey: "playFixV1")
                if let cur = supportedSites.first(where: { $0.key == siteKey }),
                   cur.name.contains("电影天堂") || cur.name.contains("天涯"),
                   let good = supportedSites.first {
                    siteKey = good.key
                }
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
