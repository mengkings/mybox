import Foundation

/// TMDB 密钥只保存在本机 UserDefaults。设置页没有常驻入口，
/// 在「关于」版本号上连点 5 次或长按才会弹出输入框。
enum TMDBSettings {
    static let defaultsKey = "tmdbAPIKey"

    static var apiKey: String {
        (UserDefaults.standard.string(forKey: defaultsKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var hasKey: Bool { !apiKey.isEmpty }

    static func save(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        } else {
            UserDefaults.standard.set(value, forKey: defaultsKey)
        }
        CastPhotos.clearCache()
        HeroArtwork.clearCache()
    }

    /// 仅用于区分内存缓存，不记录、不展示密钥本身。
    static var cacheTag: String {
        let key = apiKey
        guard !key.isEmpty else { return "douban" }
        var hash: UInt64 = 1469598103934665603
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "tmdb-\(hash)"
    }
}

/// TMDB 客户端：同时支持 v3 API Key 与 v4 Read Access Token。
/// 只在用户填了密钥时启用；任何失败都返回空，由豆瓣兜底。
enum TMDBClient {
    private struct Match {
        var mediaType: String
        var id: Int
        var backdropPath: String?
        var posterPath: String?
    }

    static func cast(title: String, year: String) async -> [CastPerson] {
        // 清洗变体逐个试：源站名带后缀时原名匹配不到，核心名能匹配
        for variant in CastPhotos.cleanTitleVariants(title) {
            let people = await castOnce(title: variant, year: year)
            if !people.isEmpty { return people }
        }
        return []
    }

    private static func castOnce(title: String, year: String) async -> [CastPerson] {
        guard let match = await search(title: title, year: year),
              let credits = await get(path: "/3/\(match.mediaType)/\(match.id)/credits")
        else { return [] }

        var out: [CastPerson] = []
        let crew = (credits["crew"] as? [[String: Any]]) ?? []
        for person in crew where (person["job"] as? String) == "Director" {
            if let person = castPerson(person, role: "导演") { out.append(person) }
        }
        let cast = ((credits["cast"] as? [[String: Any]]) ?? [])
            .sorted { (($0["order"] as? Int) ?? 999) < (($1["order"] as? Int) ?? 999) }
        for person in cast {
            if let person = castPerson(person, role: "演员") { out.append(person) }
        }
        return out
    }

    static func hero(title: String, year: String) async -> String? {
        guard let match = await search(title: title, year: year) else { return nil }
        if let images = await get(
            path: "/3/\(match.mediaType)/\(match.id)/images",
            queryItems: [URLQueryItem(name: "include_image_language", value: "zh,null,en")]
        ), let backdrops = images["backdrops"] as? [[String: Any]] {
            let sorted = backdrops.sorted { lhs, rhs in
                let lw = (lhs["width"] as? Int) ?? 0
                let rw = (rhs["width"] as? Int) ?? 0
                if lw != rw { return lw > rw }
                return ((lhs["vote_average"] as? Double) ?? 0)
                    > ((rhs["vote_average"] as? Double) ?? 0)
            }
            if let path = sorted.first?["file_path"] as? String, !path.isEmpty {
                return imageURL(path: path, size: "w1280")
            }
        }
        if let path = match.backdropPath, !path.isEmpty {
            return imageURL(path: path, size: "w1280")
        }
        if let path = match.posterPath, !path.isEmpty {
            return imageURL(path: path, size: "w780")
        }
        return nil
    }

    private static func castPerson(_ raw: [String: Any], role: String) -> CastPerson? {
        guard let name = raw["name"] as? String, !name.isEmpty else { return nil }
        let avatar: String
        if let path = raw["profile_path"] as? String, !path.isEmpty {
            avatar = imageURL(path: path, size: "w185")
        } else {
            avatar = ""
        }
        return CastPerson(name: name, role: role, avatar: avatar,
                          character: (raw["character"] as? String) ?? "")
    }

    private static func imageURL(path: String, size: String) -> String {
        "https://image.tmdb.org/t/p/\(size)\(path.hasPrefix("/") ? path : "/" + path)"
    }

    private static func search(title: String, year: String) async -> Match? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TMDBSettings.hasKey, !cleanTitle.isEmpty,
              let obj = await get(
                path: "/3/search/multi",
                queryItems: [
                    URLQueryItem(name: "query", value: cleanTitle),
                    URLQueryItem(name: "include_adult", value: "false"),
                    URLQueryItem(name: "page", value: "1"),
                ]
              ),
              let results = obj["results"] as? [[String: Any]]
        else { return nil }

        let query = CastPhotos.norm(cleanTitle)
        var best: (score: Double, match: Match)?
        for result in results {
            guard let mediaType = result["media_type"] as? String,
                  mediaType == "movie" || mediaType == "tv",
                  let id = result["id"] as? Int
            else { continue }
            let names = ["title", "name", "original_title", "original_name"]
                .compactMap { result[$0] as? String }
                .map(CastPhotos.norm)
                .filter { !$0.isEmpty }
            let exact = names.contains(query)
            let partial = names.contains { $0.contains(query) || query.contains($0) }
            let date = (result["release_date"] as? String)
                ?? (result["first_air_date"] as? String) ?? ""
            let yearMatches = !year.isEmpty && date.hasPrefix(year)
            // 宁可回落豆瓣，也不要把同名/近似的另一部片的图贴上来。
            guard exact || (partial && yearMatches) else { continue }
            var score = exact ? 100.0 : 55.0
            if yearMatches { score += 40 }
            if let backdrop = result["backdrop_path"] as? String, !backdrop.isEmpty { score += 5 }
            score += min((result["popularity"] as? Double) ?? 0, 100) / 100
            let match = Match(
                mediaType: mediaType,
                id: id,
                backdropPath: result["backdrop_path"] as? String,
                posterPath: result["poster_path"] as? String
            )
            if best == nil || score > best!.score { best = (score, match) }
        }
        return best?.match
    }

    private static func get(path: String, queryItems: [URLQueryItem] = []) async -> [String: Any]? {
        let key = TMDBSettings.apiKey
        guard !key.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.themoviedb.org"
        components.path = path
        var items = [URLQueryItem(name: "language", value: "zh-CN")] + queryItems
        let isBearerToken = key.hasPrefix("eyJ")
        if !isBearerToken {
            items.append(URLQueryItem(name: "api_key", value: key))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if isBearerToken {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }
}

/// 演职人员照片：有 TMDB 密钥时优先 TMDB，豆瓣补齐；
/// 无密钥走豆瓣移动端 rexxar 接口（免 key，2026-12-20 实测可用）。
/// 按姓名匹配源站演职名单；查不到保留首字圆圈，不假造。
struct CastPerson: Identifiable, Hashable {
    var name: String
    var role: String
    var avatar: String
    /// 饰演角色名（TMDB credits character / 豆瓣 roles），无数据为空不造假
    var character: String = ""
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

    /// 片名清洗变体：源站名常带年份/季数/画质/括号后缀，
    /// 直接拿去搜 TMDB/豆瓣会匹配不到（演职不显示的主因之一）。
    /// 依次生成：原名、去括号段、去季/集后缀、去年份画质词、纯中文核心名。
    static func cleanTitleVariants(_ raw: String) -> [String] {
        var out: [String] = []
        func add(_ v: String) {
            let t = v.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: "·-—_：:，,。.")))
            if t.count >= 2, !out.contains(t) { out.append(t) }
        }
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        add(original)
        var t = original
        // 去掉 [..] 【..】 (..) （..） 段
        t = t.replacingOccurrences(of: "[\\[【(（][^\\]】)）]*[\\]】)）]",
                                   with: " ", options: .regularExpression)
        add(t)
        // 去季/集/全集/完结后缀
        t = t.replacingOccurrences(
            of: "(第[0-9一二三四五六七八九十]+[季部]|Season\\s*\\d+|S\\d{1,2}([Ee]\\d{1,3})?|全\\d+集|更新至.*|完结|全集).*$",
            with: "", options: [.regularExpression, .caseInsensitive])
        add(t)
        // 去年份与画质/来源词
        t = t.replacingOccurrences(
            of: "\\b(19|20)\\d{2}\\b|4K|1080[Pp]?|720[Pp]?|2160[Pp]?|HDR|杜比|蓝光|原盘|高清|超清|国语|中字|双字|WEB-?DL|BluRay|REMUX",
            with: " ", options: [.regularExpression, .caseInsensitive])
        add(t)
        // 纯中文核心名（去掉英文/数字/标点后剩下的中文串）
        let han = String(t.unicodeScalars.filter {
            (0x4E00...0x9FFF).contains(Int($0.value))
        }.map(Character.init))
        add(han)
        // 首段（分隔符前）
        if let first = t.components(separatedBy: CharacterSet(charactersIn: "·-—_：:|/")).first {
            add(first)
        }
        return out
    }

    /// 合并两路演职：primary 顺序为准（豆瓣中文名+角色名更准），
    /// secondary 按姓名补头像/角色名，独有的人追加在后。
    static func mergeCast(primary: [CastPerson], secondary: [CastPerson]) -> [CastPerson] {
        var out = primary
        var indexByKey: [String: Int] = [:]
        for (i, person) in out.enumerated() {
            indexByKey[norm(person.name) + "|" + person.role] = i
        }
        for person in secondary {
            let key = norm(person.name) + "|" + person.role
            if let i = indexByKey[key] {
                if out[i].avatar.isEmpty { out[i].avatar = person.avatar }
                if out[i].character.isEmpty { out[i].character = person.character }
            } else {
                indexByKey[key] = out.count
                out.append(person)
            }
        }
        return out
    }

    static func clearCache() {
        lock.lock(); cache.removeAll(); lock.unlock()
    }

    static func fetch(title: String, year: String) async -> [CastPerson] {
        let key = TMDBSettings.cacheTag + "|" + norm(title) + "|" + year
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        // 三路兜底里的两路刮削并行跑：豆瓣（中文名/角色名精确）为主，
        // TMDB credits 补头像与独有人员；任一路空了另一路顶上。
        async let doubanTask = fetchRemote(title: title, year: year)
        async let tmdbTask: [CastPerson] = TMDBSettings.hasKey
            ? TMDBClient.cast(title: title, year: year) : []
        let douban = await doubanTask
        let tmdb = await tmdbTask
        let result = mergeCast(primary: douban, secondary: tmdb)
        // 空结果不缓存：网络抖动/匹配失败后下次进详情还能重试，
        // 旧版把空结果缓存住，整个会话演职永远不显示。
        if !result.isEmpty {
            lock.lock(); cache[key] = result; lock.unlock()
        }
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
        // 按清洗变体逐个搜，任一变体命中带演职的条目即用
        for variant in cleanTitleVariants(title) {
            let people = await fetchRemoteOnce(query: variant, year: year)
            if !people.isEmpty { return people }
        }
        return []
    }

    private static func fetchRemoteOnce(query: String, year: String) async -> [CastPerson] {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let search = await get("https://m.douban.com/rexxar/api/v2/search/subjects?q=\(q)&type=movie"),
              let subjects = search["subjects"] as? [String: Any],
              let items = subjects["items"] as? [[String: Any]]
        else { return [] }
        let targets: [[String: Any]] = items.compactMap { $0["target"] as? [String: Any] }
            .filter { (($0["id"] as? String) ?? "").allSatisfy(\.isNumber) && !(($0["id"] as? String) ?? "").isEmpty }
        // 打分选条目：片名完全一致+年份 > 完全一致 > 包含+年份 > 包含；
        // 完全不相干的不选（旧版兜底取第一条，会贴错片的演职）。
        let queryNorm = norm(query)
        func score(_ t: [String: Any]) -> Int {
            let name = norm((t["title"] as? String) ?? "")
            guard !name.isEmpty else { return -1 }
            var sc = -1
            if name == queryNorm { sc = 100 }
            else if name.contains(queryNorm) || queryNorm.contains(name) { sc = 60 }
            if sc >= 0, yearMatch(t, year) { sc += 40 }
            return sc
        }
        let ranked = targets.map { (score($0), $0) }.filter { $0.0 >= 0 }
            .sorted { $0.0 > $1.0 }
        // 依次试前 3 个候选：第一个 celebrities 为空就试下一个
        for (_, target) in ranked.prefix(3) {
            guard let id = target["id"] as? String,
                  let celeb = await get("https://m.douban.com/rexxar/api/v2/movie/\(id)/celebrities")
            else { continue }
            let people = parseCelebrities(celeb)
            if !people.isEmpty { return people }
        }
        return []
    }

    /// 豆瓣 celebrities 解析：头像 normal/large/small 兜底，
    /// roles 可能是字符串数组，也可能是带 name 的字典数组。
    static func parseCelebrities(_ celeb: [String: Any]) -> [CastPerson] {
        var out: [CastPerson] = []
        for (field, role) in [("directors", "导演"), ("actors", "演员")] {
            for person in (celeb[field] as? [[String: Any]]) ?? [] {
                guard let name = person["name"] as? String, !name.isEmpty else { continue }
                let avatarObj = person["avatar"] as? [String: Any]
                let avatar = (avatarObj?["normal"] as? String)
                    ?? (avatarObj?["large"] as? String)
                    ?? (avatarObj?["small"] as? String) ?? ""
                var character = ""
                if let roles = person["roles"] as? [String] {
                    character = roles.first ?? ""
                } else if let roles = person["roles"] as? [[String: Any]] {
                    character = (roles.first?["name"] as? String) ?? ""
                }
                out.append(CastPerson(name: name, role: role, avatar: avatar,
                                      character: character))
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

/// Hero 高清图：有 TMDB 密钥时优先 TMDB 横版剧照；
/// 无密钥或 TMDB 查不到时走豆瓣剧照/海报大图；
/// 都查不到返回 nil，界面回落采集站海报+模糊底衬。
enum HeroArtwork {
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func clearCache() {
        lock.lock(); cache.removeAll(); lock.unlock()
    }

    static func fetch(title: String, year: String) async -> String? {
        let key = TMDBSettings.cacheTag + "|" + CastPhotos.norm(title) + "|" + year
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit.isEmpty ? nil : hit }
        lock.unlock()
        var result = ""
        if TMDBSettings.hasKey {
            result = await TMDBClient.hero(title: title, year: year) ?? ""
        }
        if result.isEmpty {
            result = await fetchRemote(title: title, year: year) ?? ""
        }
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

/// 海报补图：源站海报为空/加载失败时按片名查豆瓣封面（免 key）。
enum PosterArtwork {
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()
    static func fetch(title: String, year: String) async -> String? {
        let key = CastPhotos.norm(title) + "|" + year
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit.isEmpty ? nil : hit }
        lock.unlock()
        var result = ""
        let clean = title.trimmingCharacters(in: .whitespaces)
        if !clean.isEmpty,
           let q = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let search = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/search/subjects?q=\(q)&type=movie"),
           let items = (search["subjects"] as? [String: Any])?["items"] as? [[String: Any]] {
            let targets = items.compactMap { $0["target"] as? [String: Any] }
            let picked = targets.first { CastPhotos.norm(($0["title"] as? String) ?? "") == CastPhotos.norm(clean) && CastPhotos.yearMatch($0, year) }
                ?? targets.first { CastPhotos.norm(($0["title"] as? String) ?? "") == CastPhotos.norm(clean) }
                ?? targets.first
            if let cover = picked?["cover"] as? [String: Any] {
                result = (cover["url"] as? String) ?? ""
            }
            if result.isEmpty, let id = picked?["id"] as? String,
               let detail = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/movie/\(id)"),
               let cover = detail["cover"] as? [String: Any],
               let large = (cover["image"] as? [String: Any])?["large"] as? [String: Any] {
                result = (large["url"] as? String) ?? ""
            }
        }
        lock.lock(); cache[key] = result; lock.unlock()
        return result.isEmpty ? nil : result
    }
}

/// 详情页元数据（MiraPlay 同款详情用）：日期/类型/时长/简介/演职角色名/
/// 分集剧照/类似作品。TMDB 有密钥时取 TMDB；无密钥返回空，
/// 界面回落源站字段与豆瓣图，缺数据不造假。
struct SimilarItem: Identifiable, Hashable {
    var title: String
    var poster: String
    var rating: Double
    var year: String
    var id: String { title + year }
}

struct DetailMeta {
    var title: String = ""
    var poster: String = ""
    var logo: String = ""
    var rating: Double = 0
    var date: String = ""
    var genres: [String] = []
    var runtimeMinutes: Int = 0
    var overview: String = ""
    var backdrop: String = ""
    /// 集序 -> 分集剧照（TMDB tv season 1 still_path）
    var episodeStills: [Int: String] = [:]
    var similar: [SimilarItem] = []
}

extension TMDBClient {
    static func detailMeta(title: String, year: String) async -> DetailMeta {
        guard let match = await search(title: title, year: year) else { return DetailMeta() }
        return await detailMeta(mediaType: match.mediaType, id: match.id)
    }

    static func detailMeta(mediaType: String, id: Int) async -> DetailMeta {
        var meta = DetailMeta()
        let match = Match(mediaType: mediaType, id: id, backdropPath: nil, posterPath: nil)
        guard let obj = await get(
                path: "/3/\(match.mediaType)/\(match.id)",
                queryItems: [URLQueryItem(name: "append_to_response",
                                          value: "similar,recommendations")])
        else { return meta }
        meta.date = (obj["release_date"] as? String)
            ?? (obj["first_air_date"] as? String) ?? ""
        meta.genres = ((obj["genres"] as? [[String: Any]]) ?? [])
            .compactMap { $0["name"] as? String }
        if let runtime = obj["runtime"] as? Int, runtime > 0 {
            meta.runtimeMinutes = runtime
        } else if let runtimes = obj["episode_run_time"] as? [Int],
                  let first = runtimes.first, first > 0 {
            meta.runtimeMinutes = first
        }
        meta.title = (obj["title"] as? String) ?? (obj["name"] as? String) ?? ""
        meta.rating = (obj["vote_average"] as? Double) ?? 0
        if let path = obj["poster_path"] as? String, !path.isEmpty {
            meta.poster = imageURL(path: path, size: "w780")
        }
        meta.overview = (obj["overview"] as? String) ?? ""
        if let path = obj["backdrop_path"] as? String, !path.isEmpty {
            meta.backdrop = imageURL(path: path, size: "w1280")
        }
        // 类似作品：similar 优先，空了用 recommendations
        for key in ["similar", "recommendations"] where meta.similar.isEmpty {
            let results = ((obj[key] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
            meta.similar = results.compactMap { r in
                let t = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
                guard !t.isEmpty else { return nil }
                let posterPath = (r["poster_path"] as? String) ?? ""
                let date = (r["release_date"] as? String)
                    ?? (r["first_air_date"] as? String) ?? ""
                return SimilarItem(
                    title: t,
                    poster: posterPath.isEmpty ? "" : imageURL(path: posterPath, size: "w342"),
                    rating: (r["vote_average"] as? Double) ?? 0,
                    year: String(date.prefix(4)))
            }.prefix(15).map { $0 }
        }
        // Logo 图（片名字体图，MiraPlay 详情顶部同款）：中文优先
        if let images = await get(
            path: "/3/\(match.mediaType)/\(match.id)/images",
            queryItems: [URLQueryItem(name: "include_image_language", value: "zh,null,en")]),
           let logos = images["logos"] as? [[String: Any]], !logos.isEmpty {
            let sorted = logos.sorted {
                let la = ($0["iso_639_1"] as? String) ?? ""
                let lb = ($1["iso_639_1"] as? String) ?? ""
                let rank = { (l: String) in l == "zh" ? 0 : (l.isEmpty ? 1 : 2) }
                if rank(la) != rank(lb) { return rank(la) < rank(lb) }
                return (($0["width"] as? Int) ?? 0) > (($1["width"] as? Int) ?? 0)
            }
            if let path = sorted.first?["file_path"] as? String, !path.isEmpty {
                meta.logo = imageURL(path: path, size: "w500")
            }
        }
        // 分集剧照（剧集类）：season 1 每集 still_path，按集序对位
        if match.mediaType == "tv",
           let season = await get(path: "/3/tv/\(match.id)/season/1"),
           let episodes = season["episodes"] as? [[String: Any]] {
            for ep in episodes {
                guard let n = ep["episode_number"] as? Int, n >= 1,
                      let still = ep["still_path"] as? String, !still.isEmpty
                else { continue }
                meta.episodeStills[n - 1] = imageURL(path: still, size: "w500")
            }
        }
        return meta
    }
}


/// 手动匹配元信息候选（MiraPlay 同款弹窗）：TMDB 有密钥走 TMDB，
/// 无密钥走豆瓣。点选后记住，下次进详情直接应用。
struct MetaCandidate: Identifiable {
    var source: String      // tmdb / douban
    var mediaType: String   // movie / tv / douban
    var refId: String
    var title: String
    var year: String
    var rating: Double
    var poster: String
    var castLine: String
    var overview: String
    var id: String { source + mediaType + refId }
}

enum MetaMatch {
    static var scrapeEnabled: Bool {
        UserDefaults.standard.object(forKey: "meta_scrape") as? Bool ?? true
    }
    static func setScrape(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "meta_scrape")
    }
    private static func storeKey(siteKey: String, vodId: String) -> String {
        "meta_match|\(siteKey)|\(vodId)"
    }
    static func saved(siteKey: String, vodId: String) -> MetaCandidate? {
        guard let data = UserDefaults.standard.data(forKey: storeKey(siteKey: siteKey, vodId: vodId)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String]
        else { return nil }
        return MetaCandidate(source: obj["source"] ?? "", mediaType: obj["mediaType"] ?? "",
                             refId: obj["refId"] ?? "", title: obj["title"] ?? "",
                             year: obj["year"] ?? "", rating: Double(obj["rating"] ?? "") ?? 0,
                             poster: obj["poster"] ?? "", castLine: "", overview: "")
    }
    static func save(_ c: MetaCandidate, siteKey: String, vodId: String) {
        let obj = ["source": c.source, "mediaType": c.mediaType, "refId": c.refId,
                   "title": c.title, "year": c.year, "rating": String(c.rating),
                   "poster": c.poster]
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            UserDefaults.standard.set(data, forKey: storeKey(siteKey: siteKey, vodId: vodId))
        }
    }
    static func clear(siteKey: String, vodId: String) {
        UserDefaults.standard.removeObject(forKey: storeKey(siteKey: siteKey, vodId: vodId))
    }

    static func candidates(keyword: String) async -> [MetaCandidate] {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return [] }
        if TMDBSettings.hasKey {
            let list = await TMDBClient.candidates(keyword: kw)
            if !list.isEmpty { return list }
        }
        return await doubanCandidates(keyword: kw)
    }

    static func apply(_ c: MetaCandidate) async -> (meta: DetailMeta, cast: [CastPerson]) {
        if c.source == "tmdb", let id = Int(c.refId) {
            let meta = await TMDBClient.detailMeta(mediaType: c.mediaType, id: id)
            let cast = await TMDBClient.castById(mediaType: c.mediaType, id: id)
            return (meta, cast)
        }
        return await doubanMeta(id: c.refId, fallback: c)
    }

    private static func doubanCandidates(keyword: String) async -> [MetaCandidate] {
        guard let q = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let search = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/search/subjects?q=\(q)&type=movie"),
              let items = (search["subjects"] as? [String: Any])?["items"] as? [[String: Any]]
        else { return [] }
        return items.compactMap { item -> MetaCandidate? in
            guard let t = item["target"] as? [String: Any],
                  let id = t["id"] as? String, !id.isEmpty, id.allSatisfy(\.isNumber),
                  let title = t["title"] as? String, !title.isEmpty else { return nil }
            let year: String
            if let y = t["year"] as? String { year = y }
            else if let y = t["year"] as? Int { year = String(y) } else { year = "" }
            let rating = ((t["rating"] as? [String: Any])?["value"] as? Double) ?? 0
            let poster = ((t["cover"] as? [String: Any])?["url"] as? String) ?? ""
            let subtitle = (t["card_subtitle"] as? String) ?? ""
            return MetaCandidate(source: "douban", mediaType: "douban", refId: id,
                                 title: title, year: year, rating: rating, poster: poster,
                                 castLine: subtitle, overview: "")
        }
    }

    private static func doubanMeta(id: String, fallback: MetaCandidate)
        async -> (meta: DetailMeta, cast: [CastPerson]) {
        var meta = DetailMeta()
        meta.title = fallback.title
        meta.poster = fallback.poster
        meta.rating = fallback.rating
        meta.date = fallback.year
        if let d = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/movie/\(id)") {
            meta.title = (d["title"] as? String) ?? meta.title
            meta.overview = (d["intro"] as? String) ?? ""
            if let y = d["year"] as? String, !y.isEmpty { meta.date = y }
            else if let y = d["year"] as? Int { meta.date = String(y) }
            meta.genres = (d["genres"] as? [String]) ?? []
            if let rating = ((d["rating"] as? [String: Any])?["value"] as? Double), rating > 0 {
                meta.rating = rating
            }
            if let cover = d["cover"] as? [String: Any],
               let large = (cover["image"] as? [String: Any])?["large"] as? [String: Any],
               let url = large["url"] as? String, !url.isEmpty {
                meta.poster = url
            }
            if let durations = d["durations"] as? [String], let first = durations.first,
               let mins = Int(first.filter(\.isNumber)), mins > 0 {
                meta.runtimeMinutes = mins
            }
        }
        var cast: [CastPerson] = []
        if let celeb = await CastPhotos.get("https://m.douban.com/rexxar/api/v2/movie/\(id)/celebrities") {
            cast = CastPhotos.parseCelebrities(celeb)
        }
        return (meta, cast)
    }
}

extension TMDBClient {
    static func candidates(keyword: String) async -> [MetaCandidate] {
        guard let obj = await get(path: "/3/search/multi", queryItems: [
            URLQueryItem(name: "query", value: keyword),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: "1"),
        ]), let results = obj["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { r -> MetaCandidate? in
            guard let type = r["media_type"] as? String, type == "movie" || type == "tv",
                  let id = r["id"] as? Int else { return nil }
            let title = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
            guard !title.isEmpty else { return nil }
            let date = (r["release_date"] as? String) ?? (r["first_air_date"] as? String) ?? ""
            let posterPath = (r["poster_path"] as? String) ?? ""
            return MetaCandidate(
                source: "tmdb", mediaType: type, refId: String(id), title: title,
                year: String(date.prefix(4)),
                rating: (r["vote_average"] as? Double) ?? 0,
                poster: posterPath.isEmpty ? "" : imageURL(path: posterPath, size: "w342"),
                castLine: type == "tv" ? "剧集" : "电影",
                overview: (r["overview"] as? String) ?? "")
        }
    }

    static func castById(mediaType: String, id: Int) async -> [CastPerson] {
        guard let credits = await get(path: "/3/\(mediaType)/\(id)/credits") else { return [] }
        var out: [CastPerson] = []
        for person in (credits["crew"] as? [[String: Any]]) ?? []
        where (person["job"] as? String) == "Director" {
            if let p = castPerson(person, role: "导演") { out.append(p) }
        }
        let cast = ((credits["cast"] as? [[String: Any]]) ?? [])
            .sorted { (($0["order"] as? Int) ?? 999) < (($1["order"] as? Int) ?? 999) }
        for person in cast {
            if let p = castPerson(person, role: "演员") { out.append(p) }
        }
        return out
    }
}
