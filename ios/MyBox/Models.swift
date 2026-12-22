import Foundation

struct TVBoxConfig: Codable {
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

struct Site: Codable, Identifiable, Hashable {
    var key: String
    var name: String
    var type: Int
    var api: String
    /// TVBox 通用标记：searchable=0 不参与搜索，changeable=0 不进站点列表
    /// （搜索专用站如「搜索|百度」、日期/配置等功能站靠它隐藏，MiraPlay 同理）。
    /// 缺失视为 1（显示/可搜）。
    var searchable: Int = 1
    var changeable: Int = 1
    /// CatPawOpen 协议：indexs=1 代表点击 vod 后跳搜索（豆瓣荐片类站）
    var indexs: Int = 0
    var id: String { key }
    /// 猫爪站：api 是本地 Node 引擎的 /spider/:key/:type 路径
    var isSpider: Bool { api.hasPrefix("/spider/") }
    /// 采集站 type 0/1 + 猫爪站（内嵌 Node 运行时跑爬虫脚本）可用；
    /// 其余 type 3 JAR 爬虫站仍不支持。
    /// tvOS 无 Node 运行时：猫爪站一律不可用（不进站点列表/搜索），
    /// 采集站与直播照常。
    var supported: Bool {
        #if os(tvOS)
        return (type == 0 || type == 1) && !isSpider
        #else
        return type == 0 || type == 1 || isSpider
        #endif
    }
    /// 配置中心站（登录夸克/百度等网盘 Cookie）：不进站点列表，单独入口保留
    var isConfigCenter: Bool {
        name.contains("配置") && (name.contains("中心") || key.lowercased().contains("config"))
    }
    /// 功能站不进站点列表：changeable=0，或名字一看就是搜索专用/日期标记
    /// （个别源不给标记时兜底）。配置中心走单独入口，同样不在列表里。
    var hiddenFromSiteList: Bool {
        if changeable == 0 || isConfigCenter { return true }
        let n = name.replacingOccurrences(of: " ", with: "")
        if n.hasPrefix("搜索|") || n.hasPrefix("搜索┃") || n.hasPrefix("日期:") || n.hasPrefix("日期：") {
            return true
        }
        return false
    }
    /// 参与聚合搜索：searchable=0 的不搜；配置中心/日期这类功能站也不搜
    var canSearch: Bool {
        searchable != 0 && !isConfigCenter
            && !name.replacingOccurrences(of: " ", with: "").hasPrefix("日期")
    }
    /// 荐片/推荐类站（豆瓣|首页、豆瓣荐片等）：只有推荐列表、没有可播详情，
    /// 点开按 MiraPlay 做法进搜索页按片名搜其他站，不直接进详情。
    var isRecommendationOnly: Bool {
        if indexs == 1 { return true }
        let n = name.replacingOccurrences(of: " ", with: "")
        let k = key.lowercased()
        return n.contains("荐片") || n.contains("荐影")
            || (n.contains("豆瓣") && (n.contains("首页") || n.contains("推荐")))
            || k.contains("douban") || k.contains("jianpian")
    }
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
    enum CodingKeys: String, CodingKey { case key, name, type, api, searchable, changeable, indexs }
    init(key: String, name: String, type: Int, api: String,
         searchable: Int = 1, changeable: Int = 1, indexs: Int = 0) {
        self.key = key; self.name = name; self.type = type; self.api = api
        self.searchable = searchable; self.changeable = changeable
        self.indexs = indexs
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? UUID().uuidString
        name = (try? c.decode(String.self, forKey: .name)) ?? key
        type = (try? c.decode(Int.self, forKey: .type)) ?? 3
        api = (try? c.decode(String.self, forKey: .api)) ?? ""
        // 标记可能是 0/1 数字，也可能是 true/false
        func flag(_ k: CodingKeys) -> Int {
            if let v = try? c.decode(Int.self, forKey: k) { return v }
            if let b = try? c.decode(Bool.self, forKey: k) { return b ? 1 : 0 }
            return 1
        }
        searchable = flag(.searchable)
        changeable = flag(.changeable)
        indexs = (try? c.decode(Int.self, forKey: .indexs)) ?? 0
    }
}

struct LiveSource: Codable, Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { url }
    enum CodingKeys: String, CodingKey { case name, url }
    init(name: String, url: String) { self.name = name; self.url = url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? "直播"
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
    }
}

struct VodCategory: Codable, Identifiable, Hashable {
    var typeId: String
    var typeName: String
    var id: String { typeId }
    enum CodingKeys: String, CodingKey { case type_id, type_name, id, name, title }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func str(_ k: CodingKeys) -> String {
            if let v = try? c.decode(Int.self, forKey: k) { return String(v) }
            return (try? c.decode(String.self, forKey: k)) ?? ""
        }
        typeId = [str(.type_id), str(.id)].first { !$0.isEmpty } ?? ""
        typeName = [str(.type_name), str(.name), str(.title)].first { !$0.isEmpty } ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeId, forKey: .type_id)
        try c.encode(typeName, forKey: .type_name)
    }
}

struct Vod: Codable, Identifiable, Hashable {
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
        case vod_score, vod_douban_score, vod_blurb, rating, score, douban_score, vod_rating
        case vod_actors, actor, actors, vod_directors, director, directors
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
        let rawRemarks = (try? c.decode(String.self, forKey: .vod_remarks)) ?? ""
        vodRemarks = rawRemarks
        if let v = try? c.decode(Int.self, forKey: .vod_year) { vodYear = String(v) }
        else { vodYear = (try? c.decode(String.self, forKey: .vod_year)) ?? "" }
        vodArea = (try? c.decode(String.self, forKey: .vod_area)) ?? ""
        typeName = (try? c.decode(String.self, forKey: .type_name)) ?? ""
        vodContent = (try? c.decode(String.self, forKey: .vod_content)) ?? ""
        // 演职字段各站不一：vod_actor 为主，actor/actors 等兜底；
        // 值可能是字符串，也可能是字符串数组，统一拼成逗号串
        func nameList(_ keys: [CodingKeys]) -> String {
            for key in keys {
                if let v = try? c.decode(String.self, forKey: key), !v.isEmpty { return v }
                if let v = try? c.decode([String].self, forKey: key), !v.isEmpty {
                    return v.joined(separator: ",")
                }
            }
            return ""
        }
        vodActor = nameList([.vod_actor, .vod_actors, .actor, .actors])
        vodDirector = nameList([.vod_director, .vod_directors, .director, .directors])
        vodPlayFrom = (try? c.decode(String.self, forKey: .vod_play_from)) ?? ""
        vodPlayUrl = (try? c.decode(String.self, forKey: .vod_play_url)) ?? ""
        // 评分字段各站类型不一：字符串 "8.5" / 数字 8.5 / 整数 8 都接，
        // 也有站把评分塞进 vod_remarks（「评分：8.5」「评分8.5」），专用字段
        // 无有效值时从备注兜底解析。只认 0–10 的有效分：豆瓣分常回 0.0
        // 占位，不能挡住后面的 vod_score。
        func scoreText(_ key: CodingKeys) -> String {
            if let v = try? c.decode(Double.self, forKey: key) { return String(v) }
            return (try? c.decode(String.self, forKey: key)) ?? ""
        }
        func validScore(_ raw: String) -> String? {
            // 字段值可能是纯数字，也可能是「评分：8.5」整串，统一抽数字
            let text = raw.trimmingCharacters(in: .whitespaces)
            let num = Double(text) ?? Vod.ratingInRemarks(text)?.value
            guard let v = num, v > 0, v <= 10 else { return nil }
            return String(v)
        }
        let fieldScore = [scoreText(.vod_douban_score), scoreText(.vod_score),
                          scoreText(.rating), scoreText(.score),
                          scoreText(.douban_score), scoreText(.vod_rating)]
            .compactMap(validScore).first
        if let remarksRating = Vod.ratingInRemarks(rawRemarks) {
            // 备注里的评分已抽去徽章，备注原文去掉该段，防左下备注与
            // 右上评分徽章重复显示同一分数；其余备注（集数等）保留
            vodRemarks = remarksRating.cleanedRemarks
            vodScore = fieldScore ?? remarksRating.valueText ?? ""
        } else {
            vodScore = fieldScore ?? ""
        }
        vodBlurb = (try? c.decode(String.self, forKey: .vod_blurb)) ?? ""
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(vodId, forKey: .vod_id)
        try c.encode(vodName, forKey: .vod_name)
        try c.encode(vodPic, forKey: .vod_pic)
        try c.encode(vodRemarks, forKey: .vod_remarks)
        try c.encode(vodYear, forKey: .vod_year)
        try c.encode(vodArea, forKey: .vod_area)
        try c.encode(typeName, forKey: .type_name)
        try c.encode(vodContent, forKey: .vod_content)
        try c.encode(vodActor, forKey: .vod_actor)
        try c.encode(vodDirector, forKey: .vod_director)
        try c.encode(vodPlayFrom, forKey: .vod_play_from)
        try c.encode(vodPlayUrl, forKey: .vod_play_url)
        try c.encode(vodScore, forKey: .vod_score)
        try c.encode(vodBlurb, forKey: .vod_blurb)
    }
    /// 可显示的评分（0–10 之间才算有数据）；无评分返回 nil，界面不显示徽章、不编造
    var rating: Double? {
        guard let v = Double(vodScore.trimmingCharacters(in: .whitespaces)),
              v > 0, v <= 10 else { return nil }
        return v
    }
    var ratingText: String? {
        guard let r = rating else { return nil }
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }
    /// 从备注文本里抽「评分：8.5」式评分（冒号可有可无、全半角都认，
    /// 也认「豆瓣评分：8.5」）。返回有效分（0–10 外视为无分）与去掉
    /// 评分段后的备注；文本里没有评分段返回 nil。
    static func ratingInRemarks(_ text: String)
        -> (value: Double?, valueText: String?, cleanedRemarks: String)? {
        guard let regex = try? NSRegularExpression(
            pattern: "(?:豆瓣)?评分\\s*[:：]?\\s*(\\d+(?:\\.\\d+)?)"),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              let numRange = Range(match.range(at: 1), in: text),
              let wholeRange = Range(match.range, in: text) else { return nil }
        let num = Double(text[numRange])
        let valid = (num ?? 0) > 0 && (num ?? 0) <= 10
        var cleaned = text
        cleaned.removeSubrange(wholeRange)
        // 评分段去掉后收拾残留分隔符与多余空白，如「更新至12集 · 」→「更新至12集」
        cleaned = cleaned
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·|/、,，;；-—"))
        return (valid ? num : nil,
                valid ? num.map { String($0) } : nil,
                cleaned)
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

struct CMSResponse: Codable {
    init(list: [Vod] = [], categories: [VodCategory] = []) { self.list = list; self.class = categories }
    var list: [Vod] = []
    var `class`: [VodCategory] = []
    enum CodingKeys: String, CodingKey { case list, `class` }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = (try? c.decode([Vod].self, forKey: .list)) ?? []
        `class` = (try? c.decode([VodCategory].self, forKey: .class)) ?? []
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(list, forKey: .list)
        try c.encode(`class`, forKey: .class)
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
    /// 播放历史补全（旧数据缺失为 nil）：线路/剧集/观看进度/总时长
    var lineName: String?
    var episodeName: String?
    var position: Double?
    var duration: Double?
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
