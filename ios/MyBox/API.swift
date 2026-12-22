import Foundation
import Darwin

enum APIError: LocalizedError {
    case badURL, badData
    case http(Int, String)
    case message(String)
    var errorDescription: String? {
        switch self {
        case .badURL: return "地址不正确"
        case .badData: return "源返回数据无法解析"
        case .http(let code, let body):
            return "引擎返回 HTTP \(code)" + (body.isEmpty ? "" : "：\(body)")
        case .message(let m): return m
        }
    }
}


/// 原生 socket HTTP 下载（仅 http 明文）：绕开 URLSession 的 ATS，
/// 统一剥 URL 内嵌 userinfo 转 Authorization Basic 头，手动跟随
/// 重定向（每跳重新剥 userinfo；跳 https 时回落 URLSession）。
/// 支持 chunked 与 Content-Length；请求 Accept-Encoding: identity。
enum RawHTTP {
    static func get(_ urlString: String, timeout: TimeInterval,
                    headers: [String: String] = [:],
                    onSize: ((Int64, Int64) -> Void)? = nil) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    cont.resume(returning: try getSync(urlString, timeout: timeout,
                                                       headers: headers, onSize: onSize))
                } catch { cont.resume(throwing: error) }
            }
        }
    }

    private static func getSync(_ urlString: String, timeout: TimeInterval,
                                headers: [String: String],
                                onSize: ((Int64, Int64) -> Void)?) throws -> Data {
        var current = urlString
        var auth: String? = nil
        var authHost: String? = nil
        for _ in 0..<10 {
            guard var comps = URLComponents(string: current),
                  let host = comps.host, !host.isEmpty else { throw APIError.badURL }
            if let user = comps.percentEncodedUser.flatMap({ $0.removingPercentEncoding }) ?? comps.user,
               !user.isEmpty {
                let pass = comps.percentEncodedPassword.flatMap { $0.removingPercentEncoding } ?? comps.password ?? ""
                auth = "Basic " + Data("\(user):\(pass)".utf8).base64EncodedString()
                authHost = host
            }
            comps.user = nil; comps.password = nil
            comps.percentEncodedUser = nil; comps.percentEncodedPassword = nil
            if comps.scheme?.lowercased() == "https" {
                // 跳到 https：回落 URLSession（同步等待，当前在后台线程）
                guard let url = comps.url else { throw APIError.badURL }
                var req = URLRequest(url: url, timeoutInterval: timeout)
                req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                             forHTTPHeaderField: "User-Agent")
                if let auth, authHost == host { req.setValue(auth, forHTTPHeaderField: "Authorization") }
                for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
                let sem = DispatchSemaphore(value: 0)
                var result: Result<Data, Error> = .failure(APIError.badData)
                API.session.dataTask(with: req) { data, _, error in
                    if let data { result = .success(data) }
                    else { result = .failure(error ?? APIError.badData) }
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + timeout + 5)
                return try result.get()
            }
            let port = comps.port ?? 80
            var path = comps.percentEncodedPath.isEmpty ? "/" : comps.percentEncodedPath
            if let q = comps.percentEncodedQuery, !q.isEmpty { path += "?" + q }
            var lines = ["GET \(path) HTTP/1.1",
                         "Host: \(port == 80 ? host : "\(host):\(port)")",
                         "User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         "Accept: */*",
                         "Accept-Encoding: identity",
                         "Connection: close"]
            if let auth, authHost == host { lines.append("Authorization: \(auth)") }
            for (k, v) in headers where k.lowercased() != "authorization" {
                lines.append("\(k): \(v)")
            }
            let request = lines.joined(separator: "\r\n") + "\r\n\r\n"
            let raw = try exchange(host: host, port: port, request: request,
                                   timeout: timeout, onSize: onSize)
            guard let split = raw.range(of: Data("\r\n\r\n".utf8)) else {
                throw APIError.message("源服务器返回无法解析")
            }
            let head = String(data: raw[..<split.lowerBound], encoding: .utf8) ?? ""
            var body = Data(raw[split.upperBound...])
            let headLines = head.components(separatedBy: "\r\n")
            let status = headLines.first.flatMap { Int(String($0.split(separator: " ").dropFirst().first ?? "")) } ?? 0
            var respHeaders: [String: String] = [:]
            for line in headLines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                respHeaders[k] = v
            }
            if [301, 302, 303, 307, 308].contains(status),
               let location = respHeaders["location"],
               let next = URL(string: location, relativeTo: comps.url)?.absoluteString {
                current = next
                continue
            }
            if (respHeaders["transfer-encoding"] ?? "").lowercased().contains("chunked") {
                body = dechunk(body)
            } else if let len = respHeaders["content-length"].flatMap({ Int($0) }), body.count > len {
                body = Data(body.prefix(len))
            }
            return body
        }
        throw APIError.message("源地址重定向次数过多")
    }

    private static func dechunk(_ data: Data) -> Data {
        var out = Data()
        var rest = data
        while let eol = rest.range(of: Data("\r\n".utf8)) {
            let sizeText = String(data: rest[..<eol.lowerBound], encoding: .utf8) ?? ""
            let size = Int(sizeText.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? "", radix: 16) ?? 0
            rest = Data(rest[eol.upperBound...])
            if size <= 0 { break }
            out.append(rest.prefix(size))
            rest = Data(rest.dropFirst(min(size + 2, rest.count)))
        }
        return out.isEmpty ? data : out
    }

    private static func exchange(host: String, port: Int, request: String,
                                 timeout: TimeInterval,
                                 onSize: ((Int64, Int64) -> Void)?) throws -> Data {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
                             ai_protocol: IPPROTO_TCP, ai_addrlen: 0, ai_canonname: nil,
                             ai_addr: nil, ai_next: nil)
        var info: UnsafeMutablePointer<addrinfo>? = nil
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let first = info else {
            throw APIError.message("无法解析源地址域名 \(host)")
        }
        defer { freeaddrinfo(info) }
        var fd: Int32 = -1
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let cur = node {
            let s = socket(cur.pointee.ai_family, cur.pointee.ai_socktype, cur.pointee.ai_protocol)
            if s >= 0 {
                let flags = fcntl(s, F_GETFL, 0)
                _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
                let rc = connect(s, cur.pointee.ai_addr, cur.pointee.ai_addrlen)
                if rc == 0 {
                    fd = s
                } else if errno == EINPROGRESS {
                    var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
                    if poll(&pfd, 1, Int32(min(timeout, 15) * 1000)) > 0 {
                        var err: Int32 = 0
                        var errLen = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &errLen)
                        if err == 0 { fd = s }
                    }
                }
                if fd >= 0 {
                    _ = fcntl(s, F_SETFL, flags)
                    break
                }
                close(s)
            }
            node = cur.pointee.ai_next
        }
        guard fd >= 0 else { throw APIError.message("无法连接源服务器 \(host):\(port)") }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let reqData = Data(request.utf8)
        try reqData.withUnsafeBytes { buf in
            var sent = 0
            while sent < reqData.count {
                let n = send(fd, buf.baseAddress!.advanced(by: sent), reqData.count - sent, 0)
                guard n > 0 else { throw APIError.message("向源服务器发送请求失败") }
                sent += n
            }
        }
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        var total: Int64 = -1
        var headerBytes = 0
        while true {
            let n = recv(fd, &chunk, chunk.count, 0)
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                if out.isEmpty { throw APIError.message("读取源服务器数据失败（\(errno)）") }
                break
            }
            out.append(contentsOf: chunk[..<n])
            if let onSize {
                if headerBytes == 0, let split = out.range(of: Data("\r\n\r\n".utf8)) {
                    headerBytes = split.upperBound
                    let head = String(data: out[..<split.lowerBound], encoding: .utf8) ?? ""
                    for line in head.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                        total = Int64(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? -1
                    }
                }
                if headerBytes > 0 {
                    onSize(Int64(max(0, out.count - headerBytes)), total)
                }
            }
        }
        return out
    }
}

struct API {
    /// 共用会话：同主机 8 并发连接、等连接不无限排队，聚合搜索/多行并发不堵
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 24 // 猫爪搜索全是 127.0.0.1 同主机，8 会把 95 站搜索堵在队列里
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    /// 结果缓存（首页/分类/搜索/详情）：内存 + 落盘两级。
    /// 落盘后杀进程重开，二次搜索/详情直接命中秒出，不再全站重搜。
    private final class RespCache {
        static let shared = RespCache()
        private var store: [String: (Date, CMSResponse)] = [:]
        private let lock = NSLock()
        private struct DiskEntry: Codable { var at: Date; var resp: CMSResponse }
        private var dir: URL {
            let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("resp-cache")
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            return d
        }
        private func fileURL(_ key: String) -> URL {
            let h = key.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
            return dir.appendingPathComponent("\(abs(h % 1_000_000_007)).json")
        }
        func get(_ key: String, ttl: TimeInterval) -> CMSResponse? {
            lock.lock()
            if let (at, resp) = store[key], Date().timeIntervalSince(at) < ttl {
                lock.unlock(); return resp
            }
            lock.unlock()
            guard let data = try? Data(contentsOf: fileURL(key)),
                  let entry = try? JSONDecoder().decode(DiskEntry.self, from: data),
                  Date().timeIntervalSince(entry.at) < ttl else { return nil }
            lock.lock(); store[key] = (entry.at, entry.resp); lock.unlock()
            return entry.resp
        }
        func set(_ key: String, _ resp: CMSResponse) {
            lock.lock(); store[key] = (Date(), resp)
            if store.count > 200 { store.removeAll() }
            lock.unlock()
            let url = fileURL(key)
            Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(DiskEntry(at: Date(), resp: resp)) {
                    try? data.write(to: url, options: .atomic)
                }
                Self.prune()
            }
        }
        /// 落盘缓存封顶：超过 300 个文件删最旧的，防无限膨胀
        private static func prune() {
            let fm = FileManager.default
            let d = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("resp-cache")
            guard let files = try? fm.contentsOfDirectory(
                at: d, includingPropertiesForKeys: [.contentModificationDateKey]),
                  files.count > 300 else { return }
            let sorted = files.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return a < b
            }
            for f in sorted.prefix(files.count - 300) { try? fm.removeItem(at: f) }
        }
        func clearAll() {
            lock.lock(); store.removeAll(); lock.unlock()
            try? FileManager.default.removeItem(at: dir)
        }
    }

    static func clearResponseCache() { RespCache.shared.clearAll() }

    // MARK: - 引擎常驻预热 + 热门站预 init
    /// 已预 init 的猫爪站：搜索时不用再补 init 重搜一轮。
    private final class PrewarmState {
        static let shared = PrewarmState()
        var inited: Set<String> = []
        var keepAlive: Task<Void, Never>?
        let lock = NSLock()
    }
    static func resetPrewarm() {
        let s = PrewarmState.shared
        s.lock.lock(); s.inited.removeAll(); s.lock.unlock()
    }
    /// 配置加载完后台预热：当前站 + 前 24 个可搜猫爪站并发 init，
    /// 并每 45 秒探活保活引擎（常驻不冷）。不阻塞界面，失败静默。
    static func prewarm(sites: [Site]) {
        let spiders = sites.filter { $0.isSpider && $0.canSearch }
        guard !spiders.isEmpty else { return }
        let s = PrewarmState.shared
        if s.keepAlive == nil {
            s.keepAlive = Task.detached(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 45_000_000_000)
                    _ = await CatNodeEngine.healthOK()
                }
            }
        }
        Task.detached(priority: .utility) {
            // 4.5.0：预热延后 6 秒、并发 8→4。进首页瞬间 24 站并发 init
            // 会把 Node 引擎内存/CPU 打满，与液态玻璃底栏首帧渲染叠加是
            // 进首页闪退的另一嫌疑；延后后首页先站稳，搜索前仍已预热。
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            let targets = Array(spiders.prefix(24))
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for site in targets {
                    s.lock.lock(); let done = s.inited.contains(site.key); s.lock.unlock()
                    if done { continue }
                    if running >= 4 { await group.next(); running -= 1 }
                    running += 1
                    group.addTask {
                        if (try? await spiderCall(site: site, action: "init", body: [:])) != nil {
                            s.lock.lock(); s.inited.insert(site.key); s.lock.unlock()
                        }
                    }
                }
            }
        }
    }

    /// URL 内嵌账号密码（http://user:pass@host/...）转 Authorization Basic 头
    /// 并从 URL 剥掉 userinfo：iOS 对带 userinfo 的 http 地址会按 ATS
    /// 拦截报 secure connection（即使 NSAllowsArbitraryLoads 已开），
    /// MiraPlay 能用的 wexfnw 这类源就是卡在这里。下载 md5/js、config、
    /// 直播、采集站全走 fetchData，统一在这里处理。
    static func authenticatedRequest(_ urlString: String, timeout: TimeInterval) -> URLRequest? {
        guard var comps = URLComponents(string: urlString) else { return nil }
        let user = comps.percentEncodedUser.flatMap { $0.removingPercentEncoding } ?? comps.user
        let pass = comps.percentEncodedPassword.flatMap { $0.removingPercentEncoding } ?? comps.password
        comps.user = nil
        comps.password = nil
        comps.percentEncodedUser = nil
        comps.percentEncodedPassword = nil
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        if let user, !user.isEmpty {
            let raw = "\(user):\(pass ?? "")"
            req.setValue("Basic \(Data(raw.utf8).base64EncodedString())",
                         forHTTPHeaderField: "Authorization")
        }
        return req
    }

    static func fetchData(_ urlString: String, timeout: TimeInterval = 12,
                          headers: [String: String] = [:]) async throws -> Data {
        // http 明文走原生 socket 下载：URLSession 受 ATS 管辖，侧载/容器
        // 环境下即使 Info.plist 已 NSAllowsArbitraryLoads=true，带账号的
        // http 源及 302 跳 http 明文地址仍被拦报 secure connection
        // （3.1.0 真机实测 wexfnw 源）。socket 不受 ATS 管辖。
        if URLComponents(string: urlString)?.scheme?.lowercased() == "http" {
            return try await RawHTTP.get(urlString, timeout: timeout, headers: headers)
        }
        guard var req = authenticatedRequest(urlString, timeout: timeout) else { throw APIError.badURL }
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await session.data(for: req)
        return data
    }

    /// 带大小回调的下载：onSize(已下字节, 总字节[未知为-1])，
    /// 启动页显示「正在下载 index.js (9.1M)」用。
    static func fetchDataProgress(_ urlString: String,
                                  onSize: @escaping (Int64, Int64) -> Void) async throws -> Data {
        if URLComponents(string: urlString)?.scheme?.lowercased() == "http" {
            return try await RawHTTP.get(urlString, timeout: 60, onSize: onSize)
        }
        guard var req = authenticatedRequest(urlString, timeout: 60) else { throw APIError.badURL }
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let delegate = ProgressDelegate(onSize: onSize)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { cont in
            delegate.continuation = cont
            session.dataTask(with: req).resume()
        }
    }


    static func loadConfig(_ urlString: String,
                           onPhase: @MainActor @escaping (String) -> Void = { _ in })
        async throws -> TVBoxConfig {
        // 猫爪源（index.js.md5 / index.js）：起内嵌 Node 引擎跑脚本，
        // 再从本地服务 /config 拿站点表
        if CatNodeEngine.isCatSource(urlString) {
            try await CatNodeEngine.shared.ensureStarted(sourceURL: urlString, onPhase: onPhase)
            await onPhase("正在加载站点")
            return try await loadCatConfig()
        }
        await onPhase("正在下载 \(URL(string: urlString)?.lastPathComponent ?? "config.json")")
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

    // MARK: - 猫爪站（本地 Node 引擎）

    private static func loadCatConfig() async throws -> TVBoxConfig {
        let data: Data
        do {
            data = try await fetchData("\(CatNodeEngine.baseURL)/config")
        } catch {
            // 端口可能刚回落直连（9988）或引擎还在起：探活校准后重试一次
            guard await CatNodeEngine.waitReady(seconds: 10) else {
                throw APIError.message("引擎连不上（127.0.0.1:9989 代理与 9988 直连均无响应，引擎未启动或已退出）：\(error.localizedDescription)。到设置看「引擎日志」，或加载失败页锤子清缓存重载")
            }
            data = try await fetchData("\(CatNodeEngine.baseURL)/config")
        }
        var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // /config 站点为空时回落 /full-config（CatPawOpen 完整配置）
        if ((obj?["video"] as? [String: Any])?["sites"] as? [[String: Any]])?.isEmpty != false,
           let full = try? await fetchData("\(CatNodeEngine.baseURL)/full-config"),
           let fullObj = (try? JSONSerialization.jsonObject(with: full)) as? [String: Any] {
            obj = fullObj
        }
        guard let obj, let video = obj["video"] as? [String: Any],
              let rawSites = video["sites"] as? [[String: Any]] else {
            throw APIError.badData
        }
        // 协议字段 danmuSearchUrl：弹幕搜索页地址，存下供弹幕设置/搜索用
        if let d = video["danmuSearchUrl"] as? String, !d.isEmpty {
            UserDefaults.standard.set(d, forKey: "dm_searchUrl")
        }
        let sites = rawSites.compactMap { s -> Site? in
            guard let api = s["api"] as? String, api.hasPrefix("/spider/") else { return nil }
            let key = (s["key"] as? String) ?? api
            let name = (s["name"] as? String) ?? key
            let type = (s["type"] as? Int) ?? 3
            // searchable/changeable 标记：0/1 数字或 true/false，缺失按 1
            func flag(_ k: String) -> Int {
                if let v = s[k] as? Int { return v }
                if let b = s[k] as? Bool { return b ? 1 : 0 }
                if let n = s[k] as? NSNumber { return n.intValue }
                return 1
            }
            return Site(key: key, name: name, type: type, api: api,
                        searchable: flag("searchable"), changeable: flag("changeable"),
                        indexs: flag("indexs") == 1 ? 1 : ((s["indexs"] as? Int) ?? 0))
        }
        guard !sites.isEmpty else { throw APIError.badData }
        return TVBoxConfig(sites: sites, lives: [])
    }

    /// POST /spider/:key/:type/<action>，body 为 JSON，返回原始 Data。
    /// 连不上/代理 502 时先探活校准端口（回落直连 9988）并等引擎就绪，
    /// 自动重试一次；仍失败给具体原因，不再只报「无法连接服务器」。
    private static func spiderCall(site: Site, action: String,
                                   body: [String: Any]) async throws -> Data {
        #if os(tvOS)
        // tvOS 无 Node 引擎，猫爪站已在 Site.supported 排除；这里兜底明说
        throw APIError.message("Apple TV 版暂不支持猫爪 JS 源（官方 Node 运行时没有 tvOS 版），请用采集站/直播源")
        #else
        do {
            return try await spiderCallOnce(site: site, action: action, body: body)
        } catch let e as APIError {
            // 502 = 代理在、后端没就绪/已死；等探活后重试一次
            guard case .http(502, _) = e else { throw e }
            guard await CatNodeEngine.waitReady(seconds: 8) else {
                throw APIError.message("引擎后端未就绪（代理 9989 在、源服务没起来）：\(e.localizedDescription)。稍等几秒重试，或到设置看「引擎日志」")
            }
            return try await spiderCallOnce(site: site, action: action, body: body)
        } catch {
            // 任务被取消（搜索单站超时竞速/换词重搜）：直接抛，不探活重试，
            // 否则超时取消会被当连接失败再重试一轮，单站拖住全场
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw error }
            // URLError 无法连接/超时/断开：引擎可能还在起或已回落直连 9988
            guard await CatNodeEngine.waitReady(seconds: 10) else {
                throw APIError.message("引擎连不上（127.0.0.1:9989 代理与 9988 直连均无响应，引擎未启动或已退出）：\(error.localizedDescription)。到设置看「引擎日志」，或加载失败页锤子清缓存重载")
            }
            do {
                return try await spiderCallOnce(site: site, action: action, body: body)
            } catch let e as APIError {
                throw e
            } catch {
                throw APIError.message("引擎探活通但 \(action) 仍连不上（当前端口 \(CatNodeEngine.currentPort)）：\(error.localizedDescription)")
            }
        }
        #endif
    }

    private static func spiderCallOnce(site: Site, action: String,
                                       body: [String: Any]) async throws -> Data {
        guard let url = URL(string: "\(CatNodeEngine.baseURL)\(site.api)/\(action)") else {
            throw APIError.badURL
        }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code >= 400 {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw APIError.http(code, String(text.prefix(160)))
        }
        // 引擎/爬虫以 200 返回 {code:-1,msg:...} 或 {error:...} 时也算失败，带具体原因
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = (obj["msg"] as? String) ?? (obj["message"] as? String)
                ?? (obj["error"] as? String), !msg.isEmpty,
               obj["list"] == nil, obj["class"] == nil {
                throw APIError.message("\(action) 失败：\(msg)")
            }
        }
        return data
    }

    private static func spiderCMS(site: Site, action: String,
                                  body: [String: Any]) async throws -> CMSResponse {
        let data = try await spiderCall(site: site, action: action, body: body)
        guard let resp = try? JSONDecoder().decode(CMSResponse.self, from: data) else {
            throw APIError.badData
        }
        return resp
    }

    /// 预解析缓存：详情页提前解析首集/续播集，点播放直接命中秒出。
    private final class PlayCache {
        static let shared = PlayCache()
        var store: [String: (Date, String, [String: String])] = [:]
        let lock = NSLock()
    }
    /// 后台预解析（详情页打开即调用），失败静默，点播时正常解析。
    static func preResolve(site: Site, flag: String, id: String) {
        Task.detached(priority: .userInitiated) {
            _ = try? await spiderPlay(site: site, flag: flag, id: id)
        }
    }

    /// 猫爪播放解析：flag=线路名，id=集 token，返回真实地址与请求头
    static func spiderPlay(site: Site, flag: String, id: String) async throws
        -> (url: String, headers: [String: String]) {
        let cacheKey = "\(site.key)|\(flag)|\(id)"
        let pc = PlayCache.shared
        pc.lock.lock()
        if let (at, url, headers) = pc.store[cacheKey],
           Date().timeIntervalSince(at) < 600 {
            pc.lock.unlock(); return (url, headers)
        }
        pc.lock.unlock()
        let data = try await spiderCall(site: site, action: "play",
                                        body: ["flag": flag, "id": id])
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.badData
        }
        // CatPawOpen /play：url 可为字符串，或 ["原画",url,"超清",url] 画质数组；
        // push:// 前缀为链接推送，剥掉后直播。extra.danmaku 为外挂弹幕地址。
        var url = ""
        if let s = obj["url"] as? String { url = s }
        else if let arr = obj["url"] as? [Any] {
            let strs = arr.compactMap { $0 as? String }
            url = strs.first { $0.hasPrefix("http") || $0.hasPrefix("push://") } ?? ""
        }
        if url.hasPrefix("push://") { url = String(url.dropFirst(7)) }
        guard url.hasPrefix("http") else { throw APIError.badData }
        if let extra = obj["extra"] as? [String: Any],
           let dm = extra["danmaku"] as? String, dm.hasPrefix("http") {
            UserDefaults.standard.set(dm, forKey: "dm_lastExtraUrl")
        }
        var headers: [String: String] = [:]
        if let h = obj["header"] as? [String: Any] {
            for (k, v) in h { headers[k] = "\(v)" }
        }
        pc.lock.lock()
        pc.store[cacheKey] = (Date(), url, headers)
        if pc.store.count > 100 { pc.store.removeAll() }
        pc.lock.unlock()
        return (url, headers)
    }

    static func home(site: Site, typeId: String?, page: Int) async throws -> CMSResponse {
        let cacheKey = "home|\(site.key)|\(typeId ?? "")|\(page)"
        if page == 1, let hit = RespCache.shared.get(cacheKey, ttl: 600) { return hit }
        let resp = try await homeUncached(site: site, typeId: typeId, page: page)
        if page == 1, !resp.list.isEmpty { RespCache.shared.set(cacheKey, resp) }
        return resp
    }

    private static func homeUncached(site: Site, typeId: String?, page: Int) async throws -> CMSResponse {
        if site.isSpider {
            if let t = typeId, !t.isEmpty {
                return try await spiderCMS(site: site, action: "category",
                                           body: ["id": t, "page": page, "filter": true,
                                                  "filters": [String: String](),
                                                  "extend": [String: String]()])
            }
            // home 与 homeVod 并行发，不再等 home 空了才串行补
            async let homeTask = spiderCMS(site: site, action: "home", body: ["filter": true])
            let vodTask = Task { try? await spiderCMS(site: site, action: "homeVod", body: [:]) }
            var resp = try await homeTask
            if resp.list.isEmpty, let vod = await vodTask.value {
                resp.list = vod.list
            }
            // 豆儿等源豆瓣|首页站 home/homeVod 只有分类无列表，
            // 用前几个分类的 category 数据填 Hero/网格（分类行同源已验证有数据）
            if resp.list.isEmpty {
                for cat in resp.class.prefix(4) {
                    if let r = try? await spiderCMS(site: site, action: "category",
                        body: ["id": cat.typeId, "page": 1, "filter": true,
                               "filters": [String: String](),
                               "extend": [String: String]()]),
                       !r.list.isEmpty {
                        resp.list = r.list
                        break
                    }
                }
            }
            return resp
        }
        // ac=list 不返回 vod_pic（封面为空），必须用 ac=detail 才有图；
        // detail 不返回 class 分类，首页第一页再补拉 list 合并分类。
        var q = ["ac": "detail", "pg": String(page)]
        if let t = typeId, !t.isEmpty { q["t"] = t }
        // detail（带海报）与 list（带分类）并行，不串行等
        async let detailTask = cms(site: site, query: q)
        let listTask: Task<CMSResponse?, Never>? = page == 1
            ? Task { try? await cms(site: site, query: ["ac": "list", "pg": "1"]) } : nil
        var resp = try await detailTask
        if resp.class.isEmpty, let listTask, let listResp = await listTask.value {
            resp.class = listResp.class
        }
        return resp
    }

    static func detail(site: Site, vodId: String) async throws -> Vod? {
        let cacheKey = "detail|\(site.key)|\(vodId)"
        if let hit = RespCache.shared.get(cacheKey, ttl: 1800) { return hit.list.first }
        let vod = try await detailUncached(site: site, vodId: vodId)
        if let vod { RespCache.shared.set(cacheKey, CMSResponse(list: [vod])) }
        return vod
    }

    private static func detailUncached(site: Site, vodId: String) async throws -> Vod? {
        if site.isSpider {
            // 各站 detail 入参不一：三种入参并行竞速，先出详情的赢，
            // 不再串行逐个等失败；全失败抛具体错误。
            let bodies: [[String: Any]] = [["id": [vodId]], ["id": vodId], ["ids": [vodId]]]
            return try await withThrowingTaskGroup(of: (Vod?, Error?).self) { group in
                for body in bodies {
                    group.addTask {
                        do {
                            let resp = try await spiderCMS(site: site, action: "detail", body: body)
                            return (resp.list.first, nil)
                        } catch { return (nil, error) }
                    }
                }
                var lastError: Error = APIError.message("详情为空（该站可能只是推荐站，无详情）")
                for try await (vod, err) in group {
                    if let vod { group.cancelAll(); return vod }
                    if let err { lastError = err }
                }
                throw lastError
            }
        }
        let resp = try await cms(site: site, query: ["ac": "detail", "ids": vodId])
        return resp.list.first
    }

    static func search(site: Site, keyword: String) async throws -> [Vod] {
        let cacheKey = "search|\(site.key)|\(keyword)"
        if let hit = RespCache.shared.get(cacheKey, ttl: 1800) { return hit.list }
        let list = try await searchUncached(site: site, keyword: keyword)
        // 空结果不缓存：站没 init/引擎刚起时搜空，缓存 180 秒会一直空白
        if !list.isEmpty { RespCache.shared.set(cacheKey, CMSResponse(list: list)) }
        return list
    }

    private static func searchUncached(site: Site, keyword: String) async throws -> [Vod] {
        if site.isSpider {
            let resp = try await spiderCMS(site: site, action: "search",
                                           body: ["wd": keyword, "quick": false, "page": 1])
            if !resp.list.isEmpty { return resp.list }
            // 没访问过的站可能还没 init，search 直接回空（MiraPlay 先 init
            // 再搜，所以它搜得多）；补 init 后重搜一次
            _ = try? await spiderCall(site: site, action: "init", body: [:])
            let retry = try await spiderCMS(site: site, action: "search",
                                            body: ["wd": keyword, "quick": true, "page": 1])
            return retry.list
        }
        let resp = try await cms(site: site, query: ["ac": "detail", "wd": keyword])
        return resp.list
    }

    /// 频道名归一（去线路/画质后缀），台标匹配用
    static func liveBaseName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        for suffix in ["超清", "高清", "标清", "HD", "SD", "4K"] {
            if s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        }
        if let r = s.range(of: #"\s*线路\d+$"#, options: .regularExpression) {
            s = String(s[..<r.lowerBound])
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// 公开台标库按名拼地址（实测 CCTV-1/湖南卫视/山东卫视等 200），
    /// 加载失败时界面回落首字徽章。
    static func derivedLogo(_ name: String) -> String {
        var s = liveBaseName(name).replacingOccurrences(of: " ", with: "")
        if s.hasPrefix("CCTV"), !s.contains("-") {
            let rest = String(s.dropFirst(4))
            if !rest.isEmpty { s = "CCTV-" + rest }
        }
        guard !s.isEmpty,
              let enc = s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return "" }
        return "https://www.xn--rgv465a.top/tvlogo/\(enc).png"
    }

    /// 直播 txt（TVBox 格式）/ m3u 解析；txt 无台标时先试同名 .m3u 的
    /// tvg-logo 表，再按名拼公开台标库。
    static func loadLive(_ urlString: String) async throws -> [LiveChannel] {
        // txt 与同名 m3u（台标表）并行拉，不串行
        async let mainTask = fetchData(urlString)
        let m3uTask: Task<Data?, Never>? = urlString.hasSuffix(".txt")
            ? Task { try? await fetchData(String(urlString.dropLast(4)) + ".m3u") } : nil
        let data = try await mainTask
        let m3uData: Data? = await m3uTask?.value ?? nil
        guard let text = String(data: data, encoding: .utf8) else { throw APIError.badData }
        if text.contains("#EXTM3U") {
            return mergeChannels(parseM3U(text).map { ch in
                var ch = ch
                if ch.logo.isEmpty { ch.logo = derivedLogo(ch.name) }
                return ch
            })
        }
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
        // 同目录 live.m3u 带 tvg-logo（自有源即如此），按归一名补台标
        var logoMap: [String: String] = [:]
        if let m3uData,
           let m3uText = String(data: m3uData, encoding: .utf8),
           m3uText.contains("#EXTM3U") {
            for ch in parseM3U(m3uText) where !ch.logo.isEmpty {
                logoMap[liveBaseName(ch.name)] = ch.logo
            }
        }
        return mergeChannels(channels.map { ch in
            var ch = ch
            ch.logo = logoMap[liveBaseName(ch.name)] ?? derivedLogo(ch.name)
            return ch
        })
    }

    /// 同组同台的「线路2/3/4…」合并成一行多源（播放时自动切/手动换源），
    /// 列表不再一台占五行，台标和台名都看得清。
    static func mergeChannels(_ channels: [LiveChannel]) -> [LiveChannel] {
        var order: [String] = []
        var map: [String: LiveChannel] = [:]
        for ch in channels {
            let base = liveBaseName(ch.name)
            let key = ch.group + "|" + base
            if var exist = map[key] {
                for u in ch.urls where !exist.urls.contains(u) { exist.urls.append(u) }
                if exist.logo.isEmpty { exist.logo = ch.logo }
                map[key] = exist
            } else {
                order.append(key)
                map[key] = LiveChannel(group: ch.group, name: base,
                                       urls: ch.urls, logo: ch.logo)
            }
        }
        return order.compactMap { map[$0] }
    }

    static func parseM3U(_ text: String) -> [LiveChannel] {
        var group = "直播"
        var name = ""
        var logo = ""
        var channels: [LiveChannel] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                logo = ""
                if let r = line.range(of: "group-title=\"") {
                    let rest = line[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") { group = String(rest[..<end]) }
                }
                if let r = line.range(of: "tvg-logo=\"") {
                    let rest = line[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") { logo = String(rest[..<end]) }
                }
                if let comma = line.lastIndex(of: ",") {
                    name = String(line[line.index(after: comma)...])
                }
            } else if line.hasPrefix("http"), !name.isEmpty {
                if let idx = channels.firstIndex(where: { $0.name == name && $0.group == group }) {
                    channels[idx].urls.append(line)
                    if channels[idx].logo.isEmpty { channels[idx].logo = logo }
                } else {
                    channels.append(LiveChannel(group: group, name: name, urls: [line], logo: logo))
                }
                name = ""
            }
        }
        return channels
    }
}
private final class ProgressDelegate: NSObject, URLSessionDataDelegate {
    let onSize: (Int64, Int64) -> Void
    var continuation: CheckedContinuation<Data, Error>?
    private var data = Data()
    private var total: Int64 = -1
    init(onSize: @escaping (Int64, Int64) -> Void) { self.onSize = onSize }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        total = response.expectedContentLength
        onSize(0, total)
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        data.append(chunk)
        onSize(Int64(data.count), total)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { continuation?.resume(throwing: error) }
        else { continuation?.resume(returning: data) }
        continuation = nil
    }
}
