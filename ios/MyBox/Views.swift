import SwiftUI
import UIKit
import KSPlayer

struct PosterCard: View {
    let vod: Vod
    /// 3 列网格卡宽：屏宽减左右边距 20×2 与列距 12×2 后均分，写死防封面原图撑爆溢出。
    static var gridWidth: CGFloat {
        (UIScreen.main.bounds.width - 40 - 24) / 3
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(urlString: vod.vodPic)
                .frame(width: Self.gridWidth, height: Self.gridWidth * 1.5)
                .clipped()
                if !vod.vodRemarks.isEmpty {
                    Text(vod.vodRemarks)
                        .font(.caption2.weight(.medium)).foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(7)
                }
            }
            .overlay(alignment: .topLeading) {
                if let rating = vod.ratingText {
                    RatingBadge(text: rating).padding(7)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(vod.vodName).font(.subheadline).lineLimit(1).foregroundColor(.white)
                .frame(width: Self.gridWidth, alignment: .leading)
            Text([vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray).lineLimit(1)
                .frame(width: Self.gridWidth, alignment: .leading)
        }
        .frame(width: Self.gridWidth)
    }
}

/// 评分徽章：只有源站给了有效评分（0–10）才显示，无数据不占位、不编造。
struct RatingBadge: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "star.fill")
            .font(.caption.weight(.bold))
            .foregroundColor(.black)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color(red: 1, green: 0.78, blue: 0.18), in: Capsule())
            .accessibilityLabel("评分 \(text)")
    }
}

struct EpisodeOption: Identifiable {
    let name: String
    let candidates: [(label: String, url: String)]
    var id: String { name + (candidates.first?.url ?? "") }
}

struct PlayingItem: Identifiable {
    let title: String
    var candidates: [(label: String, url: String)]
    var vodName: String = ""
    var episodeName: String = ""
    var episodeIndex: Int = 0
    var excludeSiteKey: String = ""
    var fallbackSites: [Site] = []
    var episodes: [EpisodeOption] = []
    var isLive: Bool = false
    var id: String { title + (candidates.first?.url ?? "") }
    init(title: String, url: String) {
        self.title = title
        self.candidates = [(label: "线路1", url: url)]
    }
    init(title: String, candidates: [(label: String, url: String)]) {
        self.title = title
        self.candidates = candidates
    }
}

/// 播放页：点播/直播统一走 KSPlayer FFmpeg 内核（解 MP2/特殊编码），
/// 不再先系统内核失败再切换（黑屏干等）。自有控制层：点屏幕出/隐。
struct PlayerScreen: View {
    let item: PlayingItem
    var onClose: () -> Void
    @StateObject private var coordinator = KSVideoPlayer.Coordinator()
    @State private var index = 0
    @State private var extra: [(label: String, url: String)] = []
    @State private var triedFallback = false
    @State private var statusText: String?
    @State private var switching = false
    @State private var showControls = true
    @State private var isPlaying = false
    @State private var isReady = false
    @State private var isBuffering = true
    @State private var current: Double = 0
    @State private var total: Double = 0
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var rate: Float = 1.0
    @State private var showEpisodes = false
    @State private var showLines = false
    @State private var episodeName: String = ""
    @State private var episodeCandidates: [(label: String, url: String)]?
    @State private var hideTask: Task<Void, Never>?

    private var base: [(label: String, url: String)] { episodeCandidates ?? item.candidates }
    private var all: [(label: String, url: String)] { base + extra }
    private var title: String {
        episodeName.isEmpty ? item.title : "\(item.vodName) \(episodeName)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let cand = all[safe: index], let u = Self.normalizedURL(cand.url) {
                KSVideoPlayer(coordinator: coordinator, url: u, options: Self.makeOptions(for: u))
                    .onStateChanged { _, state in handleState(state) }
                    .onPlay { cur, tot in
                        if !scrubbing { current = cur }
                        if tot > 0, tot < 1e9 { total = tot }
                    }
                    .onFinish { _, error in
                        if let error { handleError(error.localizedDescription) }
                    }
                    .id(index)
                    .ignoresSafeArea()
            }
            // 点屏幕出/隐控制栏（控制栏按钮在其上层，互不干扰）
            Color.clear.contentShape(Rectangle())
                .onTapGesture { toggleControls() }
            if isBuffering || !isReady {
                VStack(spacing: 12) {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    Text(statusText ?? "正在加载「\(all[safe: index]?.label ?? "")」…")
                        .font(.subheadline).foregroundColor(.white)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 32)
            } else if let statusText {
                VStack {
                    Spacer()
                    Text(statusText)
                        .font(.footnote).foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(12)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 20).padding(.bottom, 110)
                }
            }
            if showControls { controls }
        }
        .onAppear {
            episodeName = item.episodeName
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            coordinator.resetPlayer()
            setOrientation(.portrait)
        }
        .task(id: index) {
            // 加载超时判定：20 秒未就绪自动换线路，不黑屏干等
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, !isReady {
                handleError("加载超时（源站无响应或被拦截）")
            }
        }
        .sheet(isPresented: $showEpisodes) { episodeSheet }
        .sheet(isPresented: $showLines) { lineSheet }
    }

    private var controls: some View {
        VStack {
            HStack(spacing: 12) {
                Button { onClose() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title).foregroundColor(.white.opacity(0.92))
                }
                Text(title).font(.headline).foregroundColor(.white).lineLimit(1)
                Spacer()
                if all.count > 1 {
                    Button("换线路 \(index + 1)/\(all.count)") { showLines = true }
                        .font(.subheadline.weight(.medium)).foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .padding(.horizontal).padding(.top, 8)
            Spacer()
            HStack(spacing: 34) {
                Button { seekBy(-15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 30))
                }
                Button { togglePlay() } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 58))
                }
                Button { seekBy(15) } label: {
                    Image(systemName: "goforward.15").font(.system(size: 30))
                }
            }
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.6), radius: 6)
            Spacer()
            VStack(spacing: 8) {
                if !item.isLive {
                    HStack(spacing: 10) {
                        Text(Self.fmt(scrubbing ? scrubValue : current))
                        Slider(value: Binding(
                            get: { scrubbing ? scrubValue : current },
                            set: { scrubValue = $0 }),
                               in: 0...max(total, 1)) { editing in
                            scrubbing = editing
                            if !editing {
                                coordinator.seek(time: scrubValue)
                                current = scrubValue
                                scheduleHide()
                            }
                        }
                        .tint(.white)
                        Text(Self.fmt(total))
                    }
                    .font(.caption.monospacedDigit()).foregroundColor(.white)
                }
                HStack(spacing: 18) {
                    if item.episodes.count > 1 {
                        Button { showEpisodes = true } label: {
                            Label("选集", systemImage: "list.bullet")
                        }
                    }
                    Menu {
                        ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                            Button {
                                rate = r
                                coordinator.playbackRate = r
                                scheduleHide()
                            } label: {
                                if rate == r { Label("\(Self.rateText(r))x", systemImage: "checkmark") }
                                else { Text("\(Self.rateText(r))x") }
                            }
                        }
                    } label: {
                        Label("\(Self.rateText(rate))x", systemImage: "gauge.with.dots.needle.50percent")
                    }
                    Spacer()
                    Button { toggleOrientation() } label: {
                        Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                .font(.subheadline.weight(.medium)).foregroundColor(.white)
            }
            .padding(.horizontal, 18).padding(.bottom, 14).padding(.top, 10)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.72)],
                                       startPoint: .top, endPoint: .bottom))
        }
    }

    private var episodeSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(item.episodes) { ep in
                        Button(ep.name) {
                            showEpisodes = false
                            playEpisode(ep)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background(ep.name == episodeName ? Color.white : Color.white.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .foregroundColor(ep.name == episodeName ? .black : .white)
                    }
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("选集").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private var lineSheet: some View {
        NavigationStack {
            List(Array(all.enumerated()), id: \.offset) { i, cand in
                Button {
                    showLines = false
                    switchTo(i)
                } label: {
                    HStack {
                        Text(cand.label).foregroundColor(.white)
                        Spacer()
                        if i == index { Image(systemName: "checkmark").foregroundColor(.white) }
                    }
                }
                .listRowBackground(Color.white.opacity(0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("换线路").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }

    // MARK: - 状态与控制

    private func handleState(_ state: KSPlayerState) {
        switch state {
        case .preparing, .buffering:
            isBuffering = true
        case .readyToPlay:
            isReady = true
            // 显式 play：不依赖自动播放默认值（此前黑屏根因）
            coordinator.playerLayer?.play()
            coordinator.playbackRate = rate
        case .bufferFinished:
            isReady = true
            isBuffering = false
            isPlaying = true
            statusText = nil
            scheduleHide()
        case .paused:
            isPlaying = false
            isBuffering = false
        case .error:
            handleError("兼容内核加载失败")
        case .playedToTheEnd:
            isPlaying = false
        default:
            break
        }
    }

    private func togglePlay() {
        if isPlaying { coordinator.playerLayer?.pause() }
        else { coordinator.playerLayer?.play() }
        isPlaying.toggle()
        scheduleHide()
    }

    private func seekBy(_ delta: Double) {
        let target = min(max(current + delta, 0), max(total, current + delta))
        coordinator.seek(time: target)
        current = target
        scheduleHide()
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, isPlaying, !scrubbing {
                withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
            }
        }
    }

    private func switchTo(_ i: Int) {
        guard i != index, all[safe: i] != nil else { return }
        resetForSwitch(status: "切换到「\(all[i].label)」…")
        index = i
    }

    private func playEpisode(_ ep: EpisodeOption) {
        episodeName = ep.name
        episodeCandidates = ep.candidates
        extra = []
        triedFallback = false
        resetForSwitch(status: "正在加载 \(ep.name)…")
        index = 0
        // index 未变时强制重建播放器
        coordinator.resetPlayer()
    }

    private func resetForSwitch(status: String) {
        isReady = false
        isBuffering = true
        isPlaying = false
        current = 0
        total = 0
        statusText = status
        showControls = true
        scheduleHide()
    }

    private func handleError(_ err: String) {
        guard !switching else { return }
        let cand = all[safe: index]
        if index + 1 < all.count {
            switching = true
            let next = all[index + 1]
            statusText = "「\(cand?.label ?? "")」播放失败（\(err)），自动切「\(next.label)」…"
            isReady = false
            isBuffering = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                index += 1
                switching = false
            }
        } else if !triedFallback, !item.vodName.isEmpty {
            triedFallback = true
            statusText = "本线路失败，正在其他站找可播线路…"
            isBuffering = true
            Task { await loadFallback(lastError: err, label: cand?.label ?? "", url: cand?.url ?? "") }
        } else {
            isBuffering = false
            statusText = "播放失败：\(err)\n线路：\(cand?.label ?? "")\n地址：\(cand?.url ?? "")"
            showControls = true
        }
    }

    private func toggleOrientation() {
        let isLandscape = UIScreen.main.bounds.width > UIScreen.main.bounds.height
        setOrientation(isLandscape ? .portrait : .landscapeRight)
        scheduleHide()
    }

    private func setOrientation(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    static func fmt(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "00:00" }
        let s = Int(t)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func rateText(_ r: Float) -> String {
        r == 1 ? "1.0" : String(format: "%g", r)
    }

    static func normalizedURL(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), u.scheme?.hasPrefix("http") == true { return u }
        if let enc = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let u = URL(string: enc) { return u }
        return nil
    }

    private static func makeOptions(for u: URL) -> KSOptions {
        // 强制 FFmpeg 内核 + 自动播放（isAutoPlay 默认不可靠，必须显式开）
        KSOptions.firstPlayerType = KSMEPlayer.self
        KSOptions.secondPlayerType = nil
        KSOptions.isAutoPlay = true
        let options = KSOptions()
        options.appendHeader([
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Referer": "\(u.scheme ?? "https")://\(u.host ?? "")/",
        ])
        return options
    }
}

extension PlayerScreen {
    /// 跨站兜底：同片名搜其他采集站，取可播线路追加
    @MainActor func loadFallback(lastError: String, label: String, url: String) async {
        var found: [(label: String, url: String)] = []
        for site in item.fallbackSites where site.key != item.excludeSiteKey {
            if found.count >= 6 { break }
            guard let hits = try? await API.search(site: site, keyword: item.vodName),
                  let hit = hits.first(where: { $0.vodName == item.vodName }) ?? hits.first,
                  let det = try? await API.detail(site: site, vodId: hit.vodId) else { continue }
            for c in det.candidates(episodeName: episodeName, episodeIndex: item.episodeIndex)
            where !c.url.contains("/share/") && !all.contains(where: { $0.url == c.url }) {
                found.append((label: "\(site.cleanName)·\(c.label)", url: c.url))
            }
        }
        if found.isEmpty {
            isBuffering = false
            statusText = "播放失败：\(lastError)\n线路：\(label)\n地址：\(url)\n其他站也未找到可播线路"
            showControls = true
        } else {
            extra = found
            statusText = "已找到其他站线路，自动切换…"
            isReady = false
            isBuffering = true
            index += 1
        }
    }
}

/// 流式换行布局：子视图从左到右排，超宽自动折到下一排，完整显示不横滑。
struct FlowLayout: Layout {
    var spacing: CGFloat = 9
    var lineSpacing: CGFloat = 9

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth,
                      height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 详情按 Apple TV 对齐：全屏剧照 Hero、片名居中、元数据行、白胶囊播放 + 圆形收藏。
struct DetailView: View {
    @EnvironmentObject var store: Store
    let site: Site
    let vodId: String
    var autoplay: Bool = false
    @State private var vod: Vod?
    @State private var loading = true
    @State private var error: String?
    @State private var lineIndex = 0
    @State private var playing: PlayingItem?

    var body: some View {
        ScrollView {
            if loading {
                ProgressView().tint(.white).padding(.top, 120)
            } else if let vod {
                VStack(alignment: .leading, spacing: 20) {
                    hero(vod)
                    if !vod.cleanContent.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("简介").font(.title3.bold()).foregroundColor(.white)
                            Text(vod.cleanContent)
                                .font(.body).foregroundColor(.white.opacity(0.88))
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                    }
                    if !vod.vodActor.isEmpty || !vod.vodDirector.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            if !vod.vodActor.isEmpty {
                                Text("主演：\(vod.vodActor)")
                            }
                            if !vod.vodDirector.isEmpty {
                                Text("导演：\(vod.vodDirector)")
                            }
                        }
                        .font(.subheadline).foregroundColor(.gray)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                    }
                    if vod.lines.count > 1 {
                        // 线路胶囊流式换行：两三排内完整显示，不横滑
                        FlowLayout(spacing: 9, lineSpacing: 9) {
                            ForEach(Array(vod.lines.enumerated()), id: \.offset) { i, line in
                                Button(line.name) { lineIndex = i }
                                    .lineLimit(1).fixedSize()
                                    .font(.subheadline.weight(i == lineIndex ? .semibold : .regular))
                                    .padding(.horizontal, 16).padding(.vertical, 8)
                                    .background(i == lineIndex ? Color.white : Color.white.opacity(0.14),
                                                in: Capsule())
                                    .foregroundColor(i == lineIndex ? .black : .white)
                                    .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                    }
                    if let line = vod.lines[safe: lineIndex] ?? vod.lines.first {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("选集").font(.title3.bold()).foregroundColor(.white)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10)], spacing: 10) {
                                ForEach(Array(line.episodes.enumerated()), id: \.offset) { epIndex, ep in
                                    Button(ep.name) {
                                        playing = makeItem(vod, name: ep.name, idx: epIndex)
                                    }
                                    .font(.subheadline).lineLimit(1)
                                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                                    .background(Color.white.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 10))
                                    .foregroundColor(.white)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                    }
                    Spacer(minLength: 110)
                }
                .frame(width: UIScreen.main.bounds.width)
            } else {
                Text(error ?? "加载失败").foregroundColor(.gray).padding(.top, 120)
            }
        }
        .background(Color.black)
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(item: item) { playing = nil }
        }
        .task {
            do {
                vod = try await API.detail(site: site, vodId: vodId)
                if let vod {
                    store.addHistory(vod.saved(site: site))
                    if autoplay, let first = vod.firstPlayable {
                        playing = makeItem(vod, name: first.name, idx: first.index)
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private func makeItem(_ vod: Vod, name: String, idx: Int) -> PlayingItem {
        // 分享页改走云转换 /parse 提取 m3u8，不直接播
        let origin = URL(string: store.configURL).flatMap { u in
            u.scheme.map { "\($0)://\(u.host ?? "")" } } ?? ""
        let cands = vod.candidates(episodeName: name, episodeIndex: idx).map { c -> (label: String, url: String) in
            if c.url.contains("/share/"), origin.contains("workers.dev"),
               let enc = c.url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                return (label: c.label, url: "\(origin)/parse?url=\(enc)")
            }
            return c
        }
        var it = PlayingItem(title: "\(vod.vodName) \(name)", candidates: cands)
        it.vodName = vod.vodName; it.episodeName = name; it.episodeIndex = idx
        // 选集入口：集数最多的一条线路的集名表，每集带各线路候选
        if let main = vod.lines.max(by: { $0.episodes.count < $1.episodes.count }) {
            it.episodes = main.episodes.enumerated().map { i, ep in
                EpisodeOption(name: ep.name,
                              candidates: vod.candidates(episodeName: ep.name, episodeIndex: i))
            }
        }
        it.excludeSiteKey = site.key; it.fallbackSites = store.supportedSites
        return it
    }

    private func hero(_ vod: Vod) -> some View {
        ZStack(alignment: .bottom) {
            RemoteImage(urlString: vod.vodPic)
            .frame(width: UIScreen.main.bounds.width,
                   height: UIScreen.main.bounds.height * 0.62)
            .clipped()
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.4), location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(0.75), location: 0.8),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                Text(vod.vodName)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                Text([vod.typeName, vod.vodYear, vod.vodArea, vod.vodRemarks]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    if let first = vod.firstPlayable {
                        Button {
                            playing = makeItem(vod, name: first.name, idx: first.index)
                        } label: {
                            Label("播放", systemImage: "play.fill")
                                .font(.headline).foregroundColor(.black)
                                .padding(.horizontal, 34).padding(.vertical, 13)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        store.toggleFavorite(vod.saved(site: site))
                    } label: {
                        Image(systemName: store.isFavorite(vod.saved(site: site)) ? "checkmark" : "plus")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 47, height: 47)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.isFavorite(vod.saved(site: site)) ? "取消收藏" : "收藏")
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
