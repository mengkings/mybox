import SwiftUI
#if !os(tvOS)
import WebKit
#endif

// MARK: - 配置中心（源自带网页：登录/设置/同步/备份全在里面）

#if !os(tvOS)
/// 打开源自带的配置中心网页。端口自动发现：2333（MiraPlay 同款源）、
/// 9988（源直占）、9989（监督代理）逐个探 /website，通的那个全屏打开。
/// 站源/网盘开关以这个网页为准，App 侧不重复造开关。
struct ConfigCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var probing = true
    @State private var webView = WKWebView()

    var body: some View {
        NavigationStack {
            ZStack {
                if let url {
                    ConfigWebView(webView: webView, url: url)
                        .ignoresSafeArea(edges: .bottom)
                } else if probing {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.3)
                        Text("正在打开配置中心…").foregroundColor(.gray)
                    }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "gearshape.2").font(.system(size: 44)).foregroundColor(.gray)
                        Text("配置中心打不开").font(.headline)
                        Text("当前源没有配置中心网页，或引擎还没启动。\n先回首页等站点加载完再试。")
                            .font(.subheadline).foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                        Button("重试") { Task { await probe() } }
                            .mbBorderedProminent()
                    }.padding(24)
                }
            }
            .navigationTitle("配置中心")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopLeading) {
                    Button { if webView.canGoBack { webView.goBack() } } label: {
                        Image(systemName: "chevron.left")
                    }
                }
                ToolbarItem(placement: .mbTopTrailing) {
                    HStack(spacing: 16) {
                        Button { webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                        Button("关闭") { dismiss() }
                    }
                }
            }
        }
        .task { await probe() }
    }

    private func probe() async {
        probing = true
        url = nil
        for port in [9989, 2333, 9988] {
            guard let u = URL(string: "http://127.0.0.1:\(port)/website") else { continue }
            var req = URLRequest(url: u)
            req.timeoutInterval = 2.5
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode < 400 {
                url = u
                probing = false
                return
            }
        }
        probing = false
    }
}

private struct ConfigWebView: UIViewRepresentable {
    let webView: WKWebView
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.insetsLayoutMarginsFromSafeArea = false
        if webView.url == nil { webView.load(URLRequest(url: url)) }
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

#else
/// tvOS 无 WKWebView，配置中心网页打不开：明说，不假装。
/// 网盘登录/站源开关请在 iPhone 版配置中心操作；采集站与直播不受影响。
struct ConfigCenterView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "gearshape.2")
                    .font(.system(size: 64)).foregroundColor(.gray)
                Text("Apple TV 版打不开配置中心")
                    .font(.system(size: 32, weight: .bold)).foregroundColor(.black)
                Text("配置中心是源自带的网页，tvOS 没有网页视图。\n登录网盘、站源/网盘开关、同步备份请在 iPhone 版操作；\n采集站与直播在电视上照常可用。")
                    .font(.system(size: 22)).foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                Button("关闭") { dismiss() }
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 40).padding(.vertical, 16)
                    .background(Color.miraBlue, in: Capsule())
                    .buttonStyle(.plain).mbFocus()
            }
            .padding(48)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .navigationTitle("配置中心")
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
#endif

// MARK: - 弹幕（本地 LogVar 弹幕 API，dandanplay 兼容协议）

struct DanmakuComment: Identifiable {
    let id = UUID()
    var time: Double
    var text: String
    var color: Color = .white
}

enum DanmakuSettings {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "dm_enabled") as? Bool ?? true
    }
    static var opacity: Double {
        UserDefaults.standard.object(forKey: "dm_opacity") as? Double ?? 0.9
    }
    static var fontSize: Double {
        UserDefaults.standard.object(forKey: "dm_fontSize") as? Double ?? 16
    }
    /// 本地弹幕 API 基址（token 路径可在设置里改，默认截图同款）
    static var apiBase: String {
        UserDefaults.standard.string(forKey: "dm_apiBase")
            ?? "http://127.0.0.1:9321/87654321"
    }
}

enum DanmakuService {
    /// 按片名+集名自动匹配弹幕；匹配不到/服务没起一律返回空，不报错。
    static func fetch(title: String, episode: String) async -> [DanmakuComment] {
        let base = DanmakuSettings.apiBase.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !title.isEmpty, URL(string: base) != nil else { return [] }
        // 1) match 接口（文件名匹配，LogVar/dandanplay 标准）
        if let id = await matchEpisode(base: base, fileName: "\(title) \(episode)") {
            let list = await comments(base: base, episodeId: id)
            if !list.isEmpty { return list }
        }
        // 2) search/episodes 兜底：按片名搜集，挑集名最像的一集
        let q = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
        guard let data = await get("\(base)/api/v2/search/episodes?anime=\(q)"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let animes = obj["animes"] as? [[String: Any]] else { return [] }
        var best: (id: Int, score: Int)?
        for anime in animes {
            for ep in (anime["episodes"] as? [[String: Any]] ?? []) {
                guard let eid = ep["episodeId"] as? Int else { continue }
                let name = ep["episodeTitle"] as? String ?? ""
                var score = 0
                if !episode.isEmpty, name.contains(episode) || episode.contains(name) { score += 2 }
                let nums = episode.filter(\.isNumber)
                if !nums.isEmpty, name.filter(\.isNumber) == nums { score += 3 }
                if best == nil || score > best!.score { best = (eid, score) }
            }
        }
        guard let best else { return [] }
        return await comments(base: base, episodeId: best.id)
    }

    private static func matchEpisode(base: String, fileName: String) async -> Int? {
        guard let url = URL(string: "\(base)/api/v2/match") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 6
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject:
            ["fileName": fileName, "matchMode": "hashAndFileName"])
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let matches = obj["matches"] as? [[String: Any]],
              let first = matches.first else { return nil }
        return first["episodeId"] as? Int
    }

    private static func comments(base: String, episodeId: Int) async -> [DanmakuComment] {
        guard let data = await get("\(base)/api/v2/comment/\(episodeId)?withRelated=true"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["comments"] as? [[String: Any]] else { return [] }
        return list.compactMap { c in
            guard let p = c["p"] as? String, let m = c["m"] as? String, !m.isEmpty else { return nil }
            let parts = p.split(separator: ",")
            guard let t = parts.first.flatMap({ Double($0) }) else { return nil }
            var color = Color.white
            if parts.count > 2, let v = Int(parts[2]) {
                color = Color(red: Double((v >> 16) & 0xFF) / 255,
                              green: Double((v >> 8) & 0xFF) / 255,
                              blue: Double(v & 0xFF) / 255)
            }
            return DanmakuComment(time: t, text: m, color: color)
        }.sorted { $0.time < $1.time }
    }

    private static func get(_ s: String) async -> Data? {
        guard let url = URL(string: s) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        return try? await URLSession.shared.data(for: req).0
    }
}

/// 弹幕层：按播放进度滚动，8 秒横穿屏幕，8 条轨道错开。
struct DanmakuOverlay: View {
    let comments: [DanmakuComment]
    let current: Double
    var body: some View {
        GeometryReader { geo in
            let visible = comments.filter { current - $0.time >= 0 && current - $0.time < 8 }
            ZStack(alignment: .topLeading) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { _, c in
                    let progress = (current - c.time) / 8
                    let lane = abs(c.text.hashValue) % 8
                    Text(c.text)
                        .font(.system(size: DanmakuSettings.fontSize
                                      * (MBPlatform.isTV ? 1.9 : 1), weight: .medium))
                        .foregroundColor(c.color.opacity(DanmakuSettings.opacity))
                        .shadow(color: .black.opacity(0.8), radius: 1, x: 1, y: 1)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(x: geo.size.width - CGFloat(progress) * (geo.size.width + 320),
                                y: 12 + CGFloat(lane) * (DanmakuSettings.fontSize
                                    * (MBPlatform.isTV ? 1.9 : 1) + 12))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct DanmakuSettingsView: View {
    @AppStorage("dm_enabled") private var enabled = true
    @AppStorage("dm_opacity") private var opacity = 0.9
    @AppStorage("dm_fontSize") private var fontSize = 16.0
    @AppStorage("dm_apiBase") private var apiBase = "http://127.0.0.1:9321/87654321"
    var body: some View {
        Form {
            Section("弹幕") {
                Toggle("显示弹幕", isOn: $enabled)
                HStack {
                    Text("透明度")
                    MBSlider(value: $opacity, range: 0.3...1)
                    Text("\(Int(opacity * 100))%").monospacedDigit()
                }
                HStack {
                    Text("字号")
                    MBSlider(value: $fontSize, range: 12...24, step: 1)
                    Text("\(Int(fontSize))").monospacedDigit()
                }
            }
            Section("弹幕 API") {
                TextField("http://127.0.0.1:9321/87654321", text: $apiBase)
                    .autocapitalization(.none).mbURLKeyboard()
                Text("本地弹幕服务地址（含 token 路径），在配置中心「弹幕设置」里看。服务没起或匹配不到时不显示弹幕、不报错。")
                    .font(.footnote).foregroundColor(.gray)
            }
        }
        .navigationTitle("弹幕设置")
        .mbInlineTitle()
    }
}
