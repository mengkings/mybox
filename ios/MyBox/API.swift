import Foundation

enum APIError: LocalizedError {
    case badURL, badData
    var errorDescription: String? {
        switch self {
        case .badURL: return "地址不正确"
        case .badData: return "源返回数据无法解析"
        }
    }
}

struct API {
    static func fetchData(_ urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return data
    }

    static func loadConfig(_ urlString: String) async throws -> TVBoxConfig {
        let data = try await fetchData(urlString)
        // 配置里可能带 // 注释，粗清理
        if let cfg = try? JSONDecoder().decode(TVBoxConfig.self, from: data) { return cfg }
        guard var text = String(data: data, encoding: .utf8) else { throw APIError.badData }
        text = text.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        guard let cleaned = text.data(using: .utf8),
              let cfg = try? JSONDecoder().decode(TVBoxConfig.self, from: cleaned)
        else { throw APIError.badData }
        return cfg
    }

    static func cms(site: Site, query: [String: String]) async throws -> CMSResponse {
        var comps = URLComponents(string: site.apiBase)
        comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps?.url else { throw APIError.badURL }
        let data = try await fetchData(url.absoluteString)
        guard let resp = try? JSONDecoder().decode(CMSResponse.self, from: data) else {
            throw APIError.badData
        }
        return resp
    }

    static func home(site: Site, typeId: String?, page: Int) async throws -> CMSResponse {
        // ac=list 不返回 vod_pic（封面为空），必须用 ac=detail 才有图；
        // detail 不返回 class 分类，首页第一页再补拉 list 合并分类。
        var q = ["ac": "detail", "pg": String(page)]
        if let t = typeId, !t.isEmpty { q["t"] = t }
        var resp = try await cms(site: site, query: q)
        if resp.class.isEmpty, page == 1 {
            if let listResp = try? await cms(site: site, query: ["ac": "list", "pg": "1"]) {
                resp.class = listResp.class
            }
        }
        return resp
    }

    static func detail(site: Site, vodId: String) async throws -> Vod? {
        let resp = try await cms(site: site, query: ["ac": "detail", "ids": vodId])
        return resp.list.first
    }

    static func search(site: Site, keyword: String) async throws -> [Vod] {
        let resp = try await cms(site: site, query: ["ac": "detail", "wd": keyword])
        return resp.list
    }

    /// 直播 txt（TVBox 格式）/ m3u 解析
    static func loadLive(_ urlString: String) async throws -> [LiveChannel] {
        let data = try await fetchData(urlString)
        guard let text = String(data: data, encoding: .utf8) else { throw APIError.badData }
        if text.contains("#EXTM3U") { return parseM3U(text) }
        var group = "直播"
        var channels: [LiveChannel] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasSuffix(",#genre#") {
                group = String(line.dropLast(",#genre#".count))
                continue
            }
            let parts = line.components(separatedBy: ",")
            guard parts.count >= 2 else { continue }
            let name = parts[0]
            let urls = parts.dropFirst().joined(separator: ",")
                .components(separatedBy: "#")
                .filter { $0.hasPrefix("http") }
            if !urls.isEmpty {
                channels.append(LiveChannel(group: group, name: name, urls: urls))
            }
        }
        return channels
    }

    static func parseM3U(_ text: String) -> [LiveChannel] {
        var group = "直播"
        var name = ""
        var channels: [LiveChannel] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                if let r = line.range(of: "group-title=\"") {
                    let rest = line[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") { group = String(rest[..<end]) }
                }
                if let comma = line.lastIndex(of: ",") {
                    name = String(line[line.index(after: comma)...])
                }
            } else if line.hasPrefix("http"), !name.isEmpty {
                if let idx = channels.firstIndex(where: { $0.name == name && $0.group == group }) {
                    channels[idx].urls.append(line)
                } else {
                    channels.append(LiveChannel(group: group, name: name, urls: [line]))
                }
                name = ""
            }
        }
        return channels
    }
}
