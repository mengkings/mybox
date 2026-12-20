import Foundation

struct TVBoxConfig: Decodable {
    var sites: [Site] = []
    var lives: [LiveSource] = []
    init(sites: [Site], lives: [LiveSource]) {
        self.sites = sites
        self.lives = lives
    }
    enum CodingKeys: String, CodingKey { case sites, lives }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sites = (try? c.decode([Site].self, forKey: .sites)) ?? []
        lives = (try? c.decode([LiveSource].self, forKey: .lives)) ?? []
    }
}

struct Site: Decodable, Identifiable, Hashable {
    var key: String
    var name: String
    var type: Int
    var api: String
    var id: String { key }
    /// 猫爪站：api 是本地 Node 引擎的 /spider/:key/:type 路径
    var isSpider: Bool { api.hasPrefix("/spider/") }
    /// 采集站 type 0/1 + 猫爪站（内嵌 Node 运行时跑爬虫脚本）可用；
    /// 其余 type 3 JAR 爬虫站仍不支持
    var supported: Bool { type == 0 || type == 1 || isSpider }
    var cleanName: String {
        name.replacingOccurrences(of: "┃", with: " ").trimmingCharacters(in: .whitespaces)
    }
    /// 规范化采集接口地址：去 query、去 /at/xml 等后缀
    var apiBase: String {
        var s = api.trimmingCharacters(in: .whitespaces)
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        for suf in ["/at/xml", "/at/josn", "/at/json"] where s.hasSuffix(suf) {
            s = String(s.dropLast(suf.count))
        }
        return s
    }
    enum CodingKeys: String, CodingKey { case key, name, type, api }
    init(key: String, name: String, type: Int, api: String) {
        self.key = key; self.name = name; self.type = type; self.api = api
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? UUID().uuidString
        name = (try? c.decode(String.self, forKey: .name)) ?? key
        type = (try? c.decode(Int.self, forKey: .type)) ?? 3
        api = (try? c.decode(String.self, forKey: .api)) ?? ""
    }
}

struct LiveSource: Decodable, Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { url }
    enum CodingKeys: String, CodingKey { case name, url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? "直播"
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
    }
}

struct VodCategory: Decodable, Identifiable, Hashable {
    var typeId: String
    var typeName: String
    var id: String { typeId }
    enum CodingKeys: String, CodingKey { case type_id, type_name }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(Int.self, forKey: .type_id) { typeId = String(v) }
        else { typeId = (try? c.decode(String.self, forKey: .type_id)) ?? "" }
        typeName = (try? c.decode(String.self, forKey: .type_name)) ?? ""
    }
}

struct Vod: Decodable, Identifiable, Hashable {
    var vodId: String
    var vodName: String
    var vodPic: String
    var vodRemarks: String
    var vodYear: String
    var vodArea: String
    var typeName: String
    var vodContent: String
    var vodActor: String
    var vodDirector: String
    var vodPlayFrom: String
    var vodPlayUrl: String
    /// 评分原始值（采集站 vod_score / vod_douban_score，可能是字符串或数字，缺失为空）
    var vodScore: String
    /// 一句话简介（vod_blurb），缺失时回落 vod_content
    var vodBlurb: String
    var id: String { vodId }
    enum CodingKeys: String, CodingKey {
        case vod_id, vod_name, vod_pic, vod_remarks, vod_year, vod_area
        case type_name, vod_content, vod_actor, vod_director, vod_play_from, vod_play_url
        case vod_score, vod_douban_score, vod_blurb
        case pic, img, cover, poster, vod_poster, id, name, title
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(Int.self, forKey: .vod_id) { vodId = String(v) }
        else { vodId = (try? c.decode(String.self, forKey: .vod_id))
            ?? (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString }
        vodName = (try? c.decode(String.self, forKey: .vod_name))
            ?? (try? c.decode(String.self, forKey: .name))
            ?? (try? c.decode(String.self, forKey: .title)) ?? ""
        // 猫爪各站海报字段不一：vod_pic 为主，pic/img/cover/poster 兜底；
        // 值可能是 imageProxy 代理地址，RemoteImage 负责解包直连
        vodPic = [(try? c.decode(String.self, forKey: .vod_pic)),
                  (try? c.decode(String.self, forKey: .pic)),
                  (try? c.decode(String.self, forKey: .img)),
                  (try? c.decode(String.self, forKey: .cover)),
                  (try? c.decode(String.self, forKey: .poster)),
                  (try? c.decode(String.self, forKey: .vod_poster))]
            .compactMap { $0 }.first { !$0.isEmpty } ?? ""
        vodRemarks = (try? c.decode(String.self, forKey: .vod_remarks)) ?? ""
        if let v = try? c.decode(Int.self, forKey: .vod_year) { vodYear = String(v) }
        else { vodYear = (try? c.decode(String.self, forKey: .vod_year)) ?? "" }
        vodArea = (try? c.decode(String.self, forKey: .vod_area)) ?? ""
        typeName = (try? c.decode(String.self, forKey: .type_name)) ?? ""
        vodContent = (try? c.decode(String.self, forKey: .vod_content)) ?? ""
        vodActor = (try? c.decode(String.self, forKey: .vod_actor)) ?? ""
        vodDirector = (try? c.decode(String.self, forKey: .vod_director)) ?? ""
        vodPlayFrom = (try? c.decode(String.self, forKey: .vod_play_from)) ?? ""
        vodPlayUrl = (try? c.decode(String.self, forKey: .vod_play_url)) ?? ""
        // 评分字段各站类型不一：字符串 "8.5" / 数字 8.5 / 整数 8 都接
        func scoreText(_ key: CodingKeys) -> String {
            if let v = try? c.decode(Double.self, forKey: key) { return String(v) }
            return (try? c.decode(String.self, forKey: key)) ?? ""
        }
        let douban = scoreText(.vod_douban_score)
        vodScore = douban.isEmpty ? scoreText(.vod_score) : douban
        vodBlurb = (try? c.decode(String.self, forKey: .vod_blurb)) ?? ""
    }
    /// 可显示的评分（0–10 之间才算有数据）；无评分返回 nil，界面不显示徽章、不编造
    var rating: Double? {
        guard let v = Double(vodScore.trimmingCharacters(in: .whitespaces)),
              v > 0, v <= 10 else { return nil }
        return v
    }
    var ratingText: String? {
        guard let r = rating else { return nil }
        return String(format: "%.1f", r)
    }
    /// 首页 Hero 两行简介：优先 vod_blurb，其次 vod_content，去标签、解码 HTML 实体、压空白
    var synopsis: String {
        let raw = vodBlurb.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? cleanContent : vodBlurb
        return raw.htmlDecoded
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var cleanContent: String {
        vodContent.htmlDecoded
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 线路名 -> 集列表
    var lines: [(name: String, episodes: [Episode])] {
        let froms = vodPlayFrom.components(separatedBy: "$$$")
        let groups = vodPlayUrl.components(separatedBy: "$$$")
        return groups.enumerated().map { i, g in
            let eps = g.components(separatedBy: "#").compactMap { part -> Episode? in
                let kv = part.components(separatedBy: "$")
                // 猫爪站集地址是播放 token（非 http），点播时经 play 接口换真实地址
                guard kv.count >= 2, !kv[1].isEmpty else { return nil }
                return Episode(name: kv[0].isEmpty ? "播放" : kv[0], url: kv[1])
            }
            return (name: i < froms.count && !froms[i].isEmpty ? froms[i] : "线路\(i + 1)", episodes: eps)
        }.filter { !$0.episodes.isEmpty }
        .sorted { a, b in
            // 真 m3u8/mp4 直链优先，分享页/网页线路垫底（AVPlayer 播不了）
            let sa = a.episodes.map(\.playScore).max() ?? 0
            let sb = b.episodes.map(\.playScore).max() ?? 0
            return sa > sb
        }
    }
}

struct Episode: Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { url + name }
    /// 可播性打分：m3u8/mp4 直链最高，分享页/网页最低
    var playScore: Int {
        let u = url.lowercased()
        if u.contains(".m3u8") { return 100 }
        if u.contains(".mp4") || u.contains(".mov") { return 80 }
        if u.contains("/share/") || u.hasSuffix(".html") || u.contains("youku.com") || u.contains("iqiyi.com") || u.contains("qq.com") { return 0 }
        return 40
    }
    var playable: Bool { playScore >= 40 }
}

extension Vod {
    /// 同一集在各线路的候选地址（可播优先），播放失败自动切下一条
    func candidates(episodeName: String, episodeIndex: Int) -> [(label: String, url: String)] {
        var out: [(String, String, Int)] = []
        for line in lines {
            let ep = line.episodes.first { $0.name == episodeName }
                ?? line.episodes[safe: episodeIndex]
                ?? line.episodes.first
            if let ep, !out.contains(where: { $0.1 == ep.url }) {
                out.append((line.name, ep.url, ep.playScore))
            }
        }
        let sorted = out.sorted { $0.2 > $1.2 }
        // 分享页/网页线路不直接播；有可播线路时直接剔除，无可播时保留待跨站兜底
        let playable = sorted.filter { $0.2 >= 40 || $0.1.contains("/parse?url=") }
        return (playable.isEmpty ? sorted : playable).map { (label: $0.0, url: $0.1) }
    }
    var firstPlayable: (name: String, index: Int)? {
        for line in lines {
            if let i = line.episodes.firstIndex(where: { $0.playable }) {
                return (line.episodes[i].name, i)
            }
        }
        if let first = lines.first?.episodes.first { return (first.name, 0) }
        return nil
    }
}

struct CMSResponse: Decodable {
    var list: [Vod] = []
    var `class`: [VodCategory] = []
    enum CodingKeys: String, CodingKey { case list, `class` }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = (try? c.decode([Vod].self, forKey: .list)) ?? []
        `class` = (try? c.decode([VodCategory].self, forKey: .class)) ?? []
    }
}

struct LiveChannel: Identifiable, Hashable {
    var group: String
    var name: String
    var urls: [String]
    var logo: String = ""
    var id: String { group + name }
}

struct SavedItem: Codable, Identifiable, Hashable {
    var siteKey: String
    var siteName: String
    var vodId: String
    var vodName: String
    var vodPic: String
    var remarks: String
    var date: Date
    var id: String { siteKey + vodId }
}

extension String {
    /// 解码 HTML 实体（&quot; &amp; &#39; &#x27; &nbsp; 等），简介显示用
    var htmlDecoded: String {
        guard contains("&") else { return self }
        let named: [String: String] = [
            "quot": "\"", "amp": "&", "lt": "<", "gt": ">", "apos": "'",
            "nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–",
            "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
            "middot": "·", "copy": "©", "reg": "®", "trade": "™",
            "laquo": "«", "raquo": "»", "deg": "°", "plusmn": "±",
            "times": "×", "divide": "÷", "frac12": "½", "eacute": "é",
        ]
        var out = ""
        var rest = Substring(self)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            guard let semi = tail.firstIndex(of: ";"),
                  tail.distance(from: tail.startIndex, to: semi) <= 10 else {
                out += "&"
                rest = tail
                continue
            }
            let body = String(tail[..<semi])
            if let v = named[body] {
                out += v
            } else if body.hasPrefix("#x") || body.hasPrefix("#X"),
                      let n = UInt32(body.dropFirst(2), radix: 16),
                      let scalar = Unicode.Scalar(n) {
                out += String(scalar)
            } else if body.hasPrefix("#"),
                      let n = UInt32(body.dropFirst()),
                      let scalar = Unicode.Scalar(n) {
                out += String(scalar)
            } else {
                out += "&" + body + ";"
            }
            rest = tail[tail.index(after: semi)...]
        }
        out += rest
        return out
    }
}
