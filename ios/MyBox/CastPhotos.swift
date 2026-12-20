import Foundation

/// 演职人员照片：豆瓣移动端 rexxar 接口（免 key，2026-12-20 实测可用）。
/// 按片名搜索条目 -> /movie/{id}/celebrities 取导演/演员头像，
/// 按姓名匹配源站演职名单；查不到保留首字圆圈，不假造。
struct CastPerson: Identifiable, Hashable {
    var name: String
    var role: String
    var avatar: String
    var id: String { role + name }
}

enum CastPhotos {
    private static var cache: [String: [CastPerson]] = [:]
    private static let lock = NSLock()

    /// 姓名规范化：去空格、统一间隔号，方便源站名与豆瓣名对齐
    static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .replacingOccurrences(of: "•", with: "·")
            .replacingOccurrences(of: "・", with: "·")
            .trimmingCharacters(in: .whitespaces)
    }

    static func fetch(title: String, year: String) async -> [CastPerson] {
        let key = norm(title) + "|" + year
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let result = await fetchRemote(title: title, year: year)
        lock.lock(); cache[key] = result; lock.unlock()
        return result
    }

    static func get(_ urlString: String) async -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.douban.com/movie/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }

    private static func fetchRemote(title: String, year: String) async -> [CastPerson] {
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        guard !cleanTitle.isEmpty,
              let q = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let search = await get("https://m.douban.com/rexxar/api/v2/search/subjects?q=\(q)&type=movie"),
              let subjects = search["subjects"] as? [String: Any],
              let items = subjects["items"] as? [[String: Any]]
        else { return [] }
        // 候选条目：id 为数字；优先片名完全一致，其次年份一致，再取第一条
        let targets: [[String: Any]] = items.compactMap { $0["target"] as? [String: Any] }
            .filter { (($0["id"] as? String) ?? "").allSatisfy(\.isNumber) && !(($0["id"] as? String) ?? "").isEmpty }
        guard !targets.isEmpty else { return [] }
        let picked = targets.first { norm(($0["title"] as? String) ?? "") == norm(cleanTitle) && yearMatch($0, year) }
            ?? targets.first { norm(($0["title"] as? String) ?? "") == norm(cleanTitle) }
            ?? targets.first { yearMatch($0, year) }
            ?? targets[0]
        guard let id = picked["id"] as? String,
              let celeb = await get("https://m.douban.com/rexxar/api/v2/movie/\(id)/celebrities")
        else { return [] }
        var out: [CastPerson] = []
        for (field, role) in [("directors", "导演"), ("actors", "演员")] {
            for person in (celeb[field] as? [[String: Any]]) ?? [] {
                guard let name = person["name"] as? String, !name.isEmpty else { continue }
                let avatar = ((person["avatar"] as? [String: Any])?["normal"] as? String) ?? ""
                out.append(CastPerson(name: name, role: role, avatar: avatar))
            }
        }
        return out
    }

    static func yearMatch(_ target: [String: Any], _ year: String) -> Bool {
        guard !year.isEmpty else { return false }
        if let y = target["year"] as? String { return y == year }
        if let y = target["year"] as? Int { return String(y) == year }
        return false
    }
}

/// Hero 高清图：豆瓣剧照大图（横版优先，large 约 1600 宽），
/// 其次豆瓣海报大图（1080 宽）；查不到返回 nil，界面回落采集站海报+模糊底衬。
enum HeroArtwork {
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func fetch(title: String, year: String) async -> String? {
        let key = CastPhotos.norm(title) + "|" + year
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit.isEmpty ? nil : hit }
        lock.unlock()
        let result = await fetchRemote(title: title, year: year) ?? ""
        lock.lock(); cache[key] = result; lock.unlock()
        return result.isEmpty ? nil : result
    }

    private static func fetchRemote(title: String, year: String) async -> String? {
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        guard !cleanTitle.isEmpty,
              let q = cleanTitle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let search = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/search/subjects?q=\(q)&type=movie"),
              let subjects = search["subjects"] as? [String: Any],
              let items = subjects["items"] as? [[String: Any]]
        else { return nil }
        let targets: [[String: Any]] = items.compactMap { $0["target"] as? [String: Any] }
            .filter { (($0["id"] as? String) ?? "").allSatisfy(\.isNumber) && !(($0["id"] as? String) ?? "").isEmpty }
        guard !targets.isEmpty else { return nil }
        let picked = targets.first { CastPhotos.norm(($0["title"] as? String) ?? "") == CastPhotos.norm(cleanTitle) && CastPhotos.yearMatch($0, year) }
            ?? targets.first { CastPhotos.norm(($0["title"] as? String) ?? "") == CastPhotos.norm(cleanTitle) }
            ?? targets.first { CastPhotos.yearMatch($0, year) }
            ?? targets[0]
        guard let id = picked["id"] as? String else { return nil }
        // 剧照：横版大图优先（宽>=1000 且宽>高），其次任意大图
        if let photosObj = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/movie/\(id)/photos?count=20"),
           let photos = photosObj["photos"] as? [[String: Any]] {
            var bestAny: String?
            for photo in photos {
                guard let large = (photo["image"] as? [String: Any])?["large"] as? [String: Any],
                      let url = large["url"] as? String, !url.isEmpty else { continue }
                let w = (large["width"] as? Int) ?? 0
                let h = (large["height"] as? Int) ?? 0
                if w >= 1000 && w > h { return url }
                if bestAny == nil && w >= 1000 { bestAny = url }
            }
            if let bestAny { return bestAny }
        }
        // 海报大图兜底（cover.image.large，约 1080 宽）
        if let detail = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/movie/\(id)"),
           let cover = detail["cover"] as? [String: Any],
           let large = (cover["image"] as? [String: Any])?["large"] as? [String: Any],
           let url = large["url"] as? String, !url.isEmpty {
            return url
        }
        return nil
    }
}
