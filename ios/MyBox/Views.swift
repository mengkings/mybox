import SwiftUI
import AVKit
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

/// Apple TV 榜单行：排名大数字压在海报左侧，海报圆角横滑。
struct RankedPosterCard: View {
    let rank: Int
    let vod: Vod
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: -16) {
                Text("\(rank)")
                    .font(.system(size: 92, weight: .black, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, .gray],
                                                    startPoint: .top, endPoint: .bottom))
                    .frame(width: rank >= 10 ? 86 : 56, alignment: .trailing)
                    .lineLimit(1)
                RemoteImage(urlString: vod.vodPic)
                .frame(width: 118, height: 176)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            }
            Text(vod.vodName)
                .font(.subheadline.weight(.medium)).foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)
            Text([vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray).lineLimit(1)
                .frame(width: 150, alignment: .leading)
        }
    }
}

struct PlayingItem: Identifiable {
    let title: String
    var candidates: [(label: String, url: String)]
    var vodName: String = ""
    var episodeName: String = ""
    var episodeIndex: Int = 0
    var excludeSiteKey: String = ""
    var fallbackSites: [Site] = []
    /// 直播直走 FFmpeg 内核（国内源多 MP2 音频，AVPlayer 解不了）；点播先系统内核、失败切 FFmpeg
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

/// 播放页：带请求头、失败自动切下一线路、显示具体错误
struct PlayerScreen: View {
    let item: PlayingItem
    var onClose: () -> Void
    @State private var index = 0
    @State private var errorText: String?
    @State private var switching = false
    @State private var extra: [(label: String, url: String)] = []
    @State private var triedFallback = false
    /// 当前线路已切到 FFmpeg 内核的下标（点播兜底）；直播恒走 FFmpeg
    @State private var ksIndex: Int?
    private var all: [(label: String, url: String)] { item.candidates + extra }
    private var useKS: Bool { item.isLive || ksIndex == index }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let cand = all[safe: index] {
                Group {
                    if useKS {
                        KSPlayerView(url: cand.url) { err in handleError(err, cand: cand) }
                    } else {
                        PlayerView(url: cand.url) { err in handleError(err, cand: cand) }
                    }
                }
                .id("\(index)-\(useKS)")
                .ignoresSafeArea()
            }
            VStack {
                HStack {
                    Button { onClose() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title).foregroundColor(.white.opacity(0.9))
                    }
                    Spacer()
                    if all.count > 1 {
                        Button("换线路 \(index + 1)/\(all.count)") {
                            errorText = nil
                            ksIndex = nil
                            index = (index + 1) % all.count
                        }
                        .font(.subheadline.weight(.medium)).foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding()
                Spacer()
                if let errorText {
                    Text(errorText)
                        .font(.footnote).foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 20).padding(.bottom, 40)
                }
            }
        }
    }

    private func handleError(_ err: String, cand: (label: String, url: String)) {
        guard !switching else { return }
        // 点播系统内核失败：先同线路切 FFmpeg 内核（MP2/特殊编码），再考虑换线路
        if !useKS {
            ksIndex = index
            errorText = "系统内核播放失败，切换兼容内核…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if ksIndex == index { errorText = nil }
            }
            return
        }
        if index + 1 < all.count {
            switching = true
            errorText = "「\(cand.label)」播放失败（\(err)），自动切下一线路…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                ksIndex = nil
                index += 1
                switching = false
            }
        } else if !triedFallback, !item.vodName.isEmpty {
            triedFallback = true
            errorText = "本线路失败，正在其他站找可播线路…"
            Task { await loadFallback(lastError: err, label: cand.label, url: cand.url) }
        } else {
            errorText = "播放失败：\(err)\n线路：\(cand.label)\n地址：\(cand.url)"
        }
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
            for c in det.candidates(episodeName: item.episodeName, episodeIndex: item.episodeIndex)
            where !c.url.contains("/share/") && !all.contains(where: { $0.url == c.url }) {
                found.append((label: "\(site.cleanName)·\(c.label)", url: c.url))
            }
        }
        if found.isEmpty {
            errorText = "播放失败：\(lastError)\n线路：\(label)\n地址：\(url)\n其他站也未找到可播线路"
        } else {
            extra = found
            errorText = "已找到其他站线路，自动切换…"
            ksIndex = nil
            index += 1
        }
    }
}

struct PlayerView: UIViewControllerRepresentable {
    let url: String
    var onError: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onError: onError) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.showsPlaybackControls = true
        guard let u = Self.normalizedURL(url) else {
            DispatchQueue.main.async { onError("地址无效") }
            return vc
        }
        let headers = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Referer": "\(u.scheme ?? "https")://\(u.host ?? "")/",
            "Accept": "*/*",
        ]
        let asset = AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 8
        let player = AVPlayer(playerItem: playerItem)
        player.automaticallyWaitsToMinimizeStalling = true
        vc.player = player
        context.coordinator.observe(item: playerItem, player: player)
        player.play()
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stop()
        vc.player?.pause()
        vc.player = nil
    }

    static func normalizedURL(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), u.scheme?.hasPrefix("http") == true { return u }
        if let enc = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let u = URL(string: enc) { return u }
        return nil
    }

    final class Coordinator {
        let onError: (String) -> Void
        private var statusObs: NSKeyValueObservation?
        private var failObs: NSObjectProtocol?
        private var timeout: DispatchWorkItem?
        private var reported = false
        init(onError: @escaping (String) -> Void) { self.onError = onError }
        func observe(item: AVPlayerItem, player: AVPlayer) {
            statusObs = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                if item.status == .failed {
                    self?.report(item.error?.localizedDescription ?? "加载失败")
                } else if item.status == .readyToPlay {
                    self?.timeout?.cancel()
                }
            }
            failObs = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
            ) { [weak self] note in
                let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self?.report(err?.localizedDescription ?? "播放中断")
            }
            let work = DispatchWorkItem { [weak self] in
                if item.status != .readyToPlay {
                    self?.report("加载超时（源站无响应或被拦截）")
                }
            }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        }
        private func report(_ msg: String) {
            guard !reported else { return }
            reported = true
            DispatchQueue.main.async { self.onError(msg) }
        }
        func stop() {
            statusObs?.invalidate()
            timeout?.cancel()
            if let failObs { NotificationCenter.default.removeObserver(failObs) }
        }
    }
}

/// FFmpeg 内核播放（KSPlayer/KSMEPlayer）：解 MP2 等 AVPlayer 不支持的音频，直播直走此内核。
/// 界面沿用播放页自有覆盖层（关闭/换线路/错误提示），点按画面暂停/继续。
struct KSPlayerView: View {
    let url: String
    var onError: (String) -> Void = { _ in }
    @StateObject private var coordinator = KSVideoPlayer.Coordinator()
    @State private var reported = false
    @State private var ready = false
    @State private var paused = false

    var body: some View {
        ZStack {
            Color.black
            if let u = PlayerView.normalizedURL(url) {
                KSVideoPlayer(coordinator: coordinator, url: u, options: Self.makeOptions(for: u))
                    .onStateChanged { _, state in
                        if state == .readyToPlay || state == .bufferFinished {
                            ready = true
                        } else if state == .error {
                            report("兼容内核加载失败")
                        }
                    }
                    .onFinish { _, error in
                        if let error { report(error.localizedDescription) }
                    }
            }
            if paused {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 64)).foregroundColor(.white.opacity(0.85))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if paused { coordinator.playerLayer?.play() } else { coordinator.playerLayer?.pause() }
            paused.toggle()
        }
        .task {
            if PlayerView.normalizedURL(url) == nil { report("地址无效"); return }
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            if !ready { report("加载超时（源站无响应或被拦截）") }
        }
        .onDisappear { coordinator.resetPlayer() }
    }

    private func report(_ msg: String) {
        guard !reported else { return }
        reported = true
        onError(msg)
    }

    private static func makeOptions(for u: URL) -> KSOptions {
        // 强制 FFmpeg 内核优先（MP2 必须），不回落 AVPlayer
        KSOptions.firstPlayerType = KSMEPlayer.self
        KSOptions.secondPlayerType = nil
        let options = KSOptions()
        options.appendHeader([
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Referer": "\(u.scheme ?? "https")://\(u.host ?? "")/",
        ])
        return options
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
