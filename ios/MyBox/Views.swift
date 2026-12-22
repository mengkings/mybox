import SwiftUI
import UIKit
import KSPlayer
import AVFoundation
import MediaPlayer
import Network
import UniformTypeIdentifiers

/// MiraPlay 风海报卡：圆角海报 + 右上橙色「评分：x.x」徽章（有评分才显示），
/// 片名居中黑字在下，年份/类型灰字居中。width 可调（网格/横滑行/搜索共用）。
struct PosterCard: View {
    let vod: Vod
    var width: CGFloat = PosterCard.gridWidth
    /// 是否显示评分徽章（搜索页右上让给站点名徽章时关掉）
    var showRating: Bool = true
    /// 首页栏目行照 MiraPlay 只显示片名（无年份/类型副行、无备注徽章）
    var showSubtitle: Bool = true
    var showRemarks: Bool = true
    /// 首页一比一量测样式（5.5.0）：海报高比1.5、片名14、徽章小一号；默认关不影响其他页
    var homeStyle: Bool = false
    @State private var fallbackPic: String?
    /// 网格卡宽：iOS 3 列（边距 16×2 + 列距 12×2）；tvOS 6 列
    /// （边距 64×2 + 列距 24×5），海报更大、一行更多。写死防原图撑爆溢出。
    static var gridWidth: CGFloat {
        #if os(tvOS)
        return (UIScreen.main.bounds.width - 128 - 120) / 6
        #else
        return (UIScreen.main.bounds.width - 32 - 24) / 3
        #endif
    }
    var body: some View {
        VStack(alignment: .center, spacing: homeStyle ? 5 : 6) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(urlString: fallbackPic ?? vod.vodPic) {
                    // 源站海报空/失效：按片名豆瓣补图
                    if fallbackPic == nil {
                        Task { fallbackPic = await PosterArtwork.fetch(title: vod.vodName, year: vod.vodYear) }
                    }
                }
                    .frame(width: width, height: width * (homeStyle ? 1.5 : 1.42))
                    .clipped()
                    .task {
                        if vod.vodPic.isEmpty, fallbackPic == nil {
                            fallbackPic = await PosterArtwork.fetch(title: vod.vodName, year: vod.vodYear)
                        }
                    }
                if showRemarks, !vod.vodRemarks.isEmpty {
                    Text(vod.vodRemarks)
                        .font(.caption2.weight(.medium)).foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if showRating, let rating = vod.ratingText {
                    RatingBadge(text: rating, compact: homeStyle).padding(homeStyle ? 4 : 6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(vod.vodName)
                .font(.system(size: MBPlatform.isTV ? 21 : (homeStyle ? 14 : 14.5)))
                .foregroundColor(.black)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .frame(width: width)
            let sub = [vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · ")
            if showSubtitle, !sub.isEmpty {
                Text(sub)
                    .font(MBPlatform.isTV ? .system(size: 17) : .caption)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(width: width)
            }
        }
        .frame(width: width)
    }
}

/// 评分徽章（MiraPlay 风橙底白字「评分：8.5」）：
/// 只有源站给了有效评分（0–10）才显示，无数据不占位、不编造。
struct RatingBadge: View {
    let text: String
    var compact: Bool = false
    var body: some View {
        Text("评分:\(text)")
            .font(.system(size: MBPlatform.isTV ? 16 : (compact ? 10 : 11), weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, compact ? 5 : 6).padding(.vertical, compact ? 2.5 : 3)
            .background(Color.miraOrange, in: RoundedRectangle(cornerRadius: 5))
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
    var stills: [Int: String] = [:]
    var poster: String = ""
    /// TMDB 影视 Logo 图（播放页进度条左上，MiraPlay 同款）
    var logo: String = ""
    var isLive: Bool = false
    /// 猫爪站解析返回的播放请求头，合并进 KSPlayer options
    var headers: [String: String] = [:]
    /// 历史续播/进度回写用
    var historyId: String = ""
    var lineName: String = ""
    var startPosition: Double = 0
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

/// 播放页：默认 KSPlayer FFmpeg 内核（解 MP2/特殊编码）；5.4.0 起
/// MP4/MOV/HLS 杜比片源自动走系统内核原生杜比通道，失败同线路
/// 自动回 KSPlayer。自有控制层：点屏幕出/隐。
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
    @State private var rate: Float = Float(PlayerSettings.defaultRate)
    @Environment(\.scenePhase) private var scenePhase
    @State private var hintText: String?
    @State private var dragStart: (time: Date, loc: CGPoint, current: Double,
                                    brightness: CGFloat, volume: Float)?
    @State private var slideMode: String?
    @State private var slideTarget: Double = 0
    @State private var longPressing = false
    @State private var lastTap: (time: Date, loc: CGPoint)?
    @State private var pendingTap: Task<Void, Never>?
    @State private var skippedIntroFor = ""
    @State private var skippedOutroFor = ""
    @State private var showEpisodes = false
    @State private var showLines = false
    @State private var showCast = false
    @State private var episodeName: String = ""
    @State private var episodeCandidates: [(label: String, url: String)]?
    @State private var hideTask: Task<Void, Never>?
    @EnvironmentObject var store: Store
    @State private var danmaku: [DanmakuComment] = []
    @State private var danmakuTask: Task<Void, Never>?
    @State private var danmakuEpisode = ""
    @State private var lastSavedAt: Double = -10
    @State private var didSeekStart = false
    /// 手动选的内核（nil=自动：杜比片源走系统原生通道，其余 KSPlayer）
    @State private var kernelOverride: String?
    /// 系统内核失败后已回落 KSPlayer 的线路下标，不再重试系统内核
    @State private var dolbyFallback: Set<Int> = []
    /// 内核回落/切换后要恢复到的进度（ready 后 seek）
    @State private var pendingSeek: Double = 0
    @State private var clockText = ""
    @State private var batteryText = ""
    @State private var speedText = "--"
    @State private var showSubtitle = false
    @State private var subtitleOn = true
    @State private var importedSubs: [(start: Double, end: Double, text: String)] = []
    @State private var showSkipSetting = false
    @State private var locked = false
    @State private var showInfo = false
    @State private var showAudio = false
    @State private var audioNames: [String] = []
    @State private var audioSelected = 0
    /// 是否要求横屏（进播放默认横屏，旋转钮可切竖屏）
    @State private var wantsLandscape = true
    // 4.7.0: scrub thumbnail / gesture feedback / skip+next / now playing
    @State private var scrubThumb: UIImage?
    @State private var thumbAssetURL = ""
    @State private var lastThumbAt = Date.distantPast
    @State private var lastThumbTime: Double = -999
    @State private var feedbackIcon = ""
    @State private var feedbackText = ""
    @State private var feedbackValue: Double? = nil
    @State private var feedbackTask: Task<Void, Never>?
    @State private var introDismissedFor = ""
    @State private var nextDismissedFor = ""
    @State private var artwork: UIImage?
    @State private var lastNowPlayingAt: Double = -999
    /// 容器环境拒绝系统旋转时的兜底：整页旋转 90° 显示横屏
    @State private var fallbackRotate = false
    /// tvOS 初始焦点落播放/暂停键，遥控器进来就能操作
    @FocusState private var playButtonFocused: Bool

    private var base: [(label: String, url: String)] { episodeCandidates ?? item.candidates }
    private var all: [(label: String, url: String)] { base + extra }

    /// 当前生效内核：手动选优先；自动时 MP4/MOV/HLS 杜比片源走
    /// 系统内核（AVPlayer 原生杜比视界/全景声，5.4.0 第一步），
    /// 其余（含 MKV 原画、直播）走 KSPlayer FFmpeg。
    private var kernel: String {
        if let kernelOverride { return kernelOverride }
        guard PlayerSettings.nativeDolby, !item.isLive,
              !dolbyFallback.contains(index),
              let cand = all[safe: index],
              Self.isDolbyNativeCandidate(label: cand.label, url: cand.url,
                                          context: "\(item.title) \(item.vodName) \(episodeName)")
        else { return "ks" }
        return "system"
    }

    /// 杜比原生通道判定：容器必须是系统内核能播的 MP4/MOV/M4V/HLS，
    /// 且线路名/文件名/集名带杜比标记。MKV 即使带杜比也不走
    /// （系统内核播不了 MKV，转封装是第二步）。
    static func isDolbyNativeCandidate(label: String, url: String,
                                       context: String) -> Bool {
        let path = url.split(separator: "?").first.map(String.init) ?? url
        let ext = (path as NSString).pathExtension.lowercased()
        guard ["mp4", "mov", "m4v", "m3u8"].contains(ext) else { return false }
        let hay = "\(label) \(context) \(path.removingPercentEncoding ?? path)"
            .lowercased()
        let marks = ["dolby", "dovi", "dvhe", "dvh1", "杜比", "atmos",
                     "全景声", "eac3", "e-ac-3", "ddp", ".dv.", " dv ",
                     "dv5", "dv7", "dv8"]
        return marks.contains { hay.contains($0) }
    }
    private var title: String {
        episodeName.isEmpty ? item.title : "\(item.vodName) \(episodeName)"
    }

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height > geo.size.width
            playerBody
                .frame(width: fallbackRotate && portrait ? geo.size.height : geo.size.width,
                       height: fallbackRotate && portrait ? geo.size.width : geo.size.height)
                .rotationEffect(.degrees(fallbackRotate && portrait ? 90 : 0))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .onChange(of: portrait) { isPortrait in
                    // 系统旋转真生效（窗口变横）后关兜底，避免双重旋转
                    if !isPortrait { fallbackRotate = false }
                }
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
    }

    private var playerBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let cand = all[safe: index], let u = Self.normalizedURL(cand.url) {
                KSVideoPlayer(coordinator: coordinator, url: u, options: Self.makeOptions(for: u, headers: item.headers, kernel: kernel))
                    .onStateChanged { _, state in handleState(state) }
                    .onPlay { cur, tot in
                        if !scrubbing { current = cur }
                        if tot > 0, tot < 1e9 { total = tot }
                        saveProgress(cur: cur, tot: tot)
                        checkSkipIntroOutro(cur: cur, tot: tot)
                        if abs(cur - lastNowPlayingAt) >= 5 {
                            lastNowPlayingAt = cur
                            updateNowPlaying()
                        }
                    }
                    .onFinish { _, error in
                        if let error { handleError(error.localizedDescription) }
                    }
                    .id("\(index)|\(kernel)")
                    .ignoresSafeArea()
            }
            // 手势层：单击/双击/长按倍速/滑动音量亮度进度（按播放控制设置）
            // tvOS 无 DragGesture/触摸手势，整层不编译，遥控器走 mbPlayerRemote
            // + 进度条 mbSeekFocus；iOS 原样。
            #if !os(tvOS)
            Color.clear.contentShape(Rectangle())
                .gesture(playerGesture)
                .allowsHitTesting(!locked)
            #endif
            if DanmakuSettings.enabled, !item.isLive, !danmaku.isEmpty {
                DanmakuOverlay(comments: danmaku, current: current)
            }
            gestureFeedbackOverlay
            scrubPreviewOverlay
            skipIntroOverlay
            nextEpisodeOverlay
            subtitleOverlay
            logoOverlay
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
            if locked {
                // 锁定态只留右上锁钮，点按解锁（MiraPlay 同款位置）
                VStack {
                    HStack {
                        Spacer()
                        Button { locked = false; showControls = true; scheduleHide() } label: {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                    Spacer()
                }
                .padding(.horizontal, 22).padding(.top, 34)
            } else if showControls { controls }
        }
        .mbPlayerRemote(onPlayPause: { togglePlay() },
                        onExit: {
                            if locked { locked = false; showControls = true }
                            else { onClose() }
                        })
        .onAppear {
            episodeName = item.episodeName
            PlayerSettings.applySubtitleStyle()
            applyOrientationSetting()
            updateNowPlaying()
            scheduleHide()
            reloadDanmaku(episode: item.episodeName)
            #if !os(tvOS)
            UIDevice.current.isBatteryMonitoringEnabled = true
            #endif
            if MBPlatform.isTV {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    playButtonFocused = true
                }
            }
            refreshStatusBar()
            setupRemoteCommands()
            loadArtwork()
        }
        .task {
            while !Task.isCancelled {
                refreshStatusBar()
                await measureSpeed()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background, PlayerSettings.autoPiP, isPlaying {
                coordinator.playerLayer?.isPipActive = true
            }
        }
        .onDisappear {
            teardownRemoteCommands()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            hideTask?.cancel()
            coordinator.resetPlayer()
            wantsLandscape = false
            fallbackRotate = false
            setOrientation(.portrait)
        }
        .task(id: "\(index)|\(kernel)") {
            // 加载超时判定：20 秒未就绪自动换线路，不黑屏干等；
            // 内核回落重建播放器时重新计时，不被上一轮超时误杀
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, !isReady {
                handleError("加载超时（源站无响应或被拦截）")
            }
        }
        .sheet(isPresented: $showEpisodes) { episodeSheet }
        .sheet(isPresented: $showLines) { lineSheet }
        .sheet(isPresented: $showSubtitle) { subtitleSheet }
        .sheet(isPresented: $showSkipSetting) { skipSettingSheet }
        .sheet(isPresented: $showInfo) { infoSheet }
        .sheet(isPresented: $showAudio) { audioSheet }
        .sheet(isPresented: $showCast) {
            CastSheet(mediaURL: all[safe: index].flatMap { Self.normalizedURL($0.url) }, title: title)
        }
    }

    /// 播放控制层严格照 MiraPlay 截图布局/大小：
    /// 顶行 时间 网速 文件名 … 电量；左上 关闭/投屏/旋转/画中画，
    /// 右上 选集/弹幕/倍速/锁定；进度条左上影视 Logo、右上信息 i；
    /// 底左暂停，底右 原画/播放器/字幕/音轨 文字键。
    private var controls: some View {
        GeometryReader { geo in
        let narrow = geo.size.width < 560
        let iconSpacing: CGFloat = narrow ? 2 : (MBPlatform.isTV ? 34 : 22)
        let pad: CGFloat = narrow ? 10 : (MBPlatform.isTV ? 64 : 22)
        VStack(spacing: 0) {
            // 顶行状态：时间 网速 文件名（截断） 电量
            HStack(spacing: 10) {
                Text(clockText)
                Text(speedText)
                Text(fileNameText)
                    .lineLimit(1).truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 4)
                if !MBPlatform.isTV {
                    Text(batteryText)
                    Image(systemName: "battery.75percent")
                        .foregroundColor(.green)
                }
            }
            .font(.system(size: MBPlatform.isTV ? 19 : 11.5, weight: .medium).monospacedDigit())
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.55), radius: 3)
            .padding(.horizontal, pad + 4).padding(.top, 10)

            // 图标行
            HStack(spacing: 0) {
                HStack(spacing: iconSpacing) {
                    ctrlIcon("xmark") { wantsLandscape = false; fallbackRotate = false; setOrientation(.portrait); onClose() }
                    ctrlIcon("airplayvideo") { showCast = true }
                    if !MBPlatform.isTV {
                        ctrlIcon("arrow.triangle.2.circlepath") { toggleOrientation() }
                    }
                    ctrlIcon("pip.enter") {
                        coordinator.playerLayer?.isPipActive = true
                        scheduleHide()
                    }
                }
                Spacer()
                HStack(spacing: iconSpacing) {
                    ctrlIcon("rectangle.on.rectangle") {
                        if item.episodes.count > 1 { showEpisodes = true }
                        else { showLines = true }
                    }
                    // 弹幕：圆圈「弹」字（截图同款）
                    Button {
                        UserDefaults.standard.set(!DanmakuSettings.enabled, forKey: "dm_enabled")
                        if DanmakuSettings.enabled, danmaku.isEmpty {
                            reloadDanmaku(episode: episodeName.isEmpty
                                          ? item.episodeName : episodeName)
                        }
                        scheduleHide()
                    } label: {
                        Text("弹")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(DanmakuSettings.enabled ? .white : .white.opacity(0.45))
                            .frame(width: 23, height: 23)
                            .overlay(Circle().stroke(
                                DanmakuSettings.enabled ? Color.white : Color.white.opacity(0.45),
                                lineWidth: 1.4))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).mbFocus()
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
                        Image(systemName: "gauge.with.dots.needle.50percent")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .mbFocus()
                    ctrlIcon("lock.open") {
                        locked = true
                        showControls = false
                    }
                }
            }
            .padding(.horizontal, pad).padding(.top, 2)
            .shadow(color: .black.opacity(0.55), radius: 3)

            Spacer()

            // 进度条上方：左影视 Logo 图，右信息 i
            HStack(alignment: .bottom) {
                if !item.logo.isEmpty {
                    RemoteImage(urlString: item.logo, placeholderIcon: false,
                                contentMode: .fit)
                        .frame(width: 92, height: 38, alignment: .leading)
                } else if !item.vodName.isEmpty {
                    Text(item.vodName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: narrow ? 180 : 320, alignment: .leading)
                        .shadow(color: .black.opacity(0.6), radius: 3)
                }
                Spacer()
                Button { showInfo = true; scheduleHide() } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).mbFocus()
            }
            .padding(.horizontal, pad + 4)

            // 进度条：当前时间 + 细条 + 总时长
            if !item.isLive {
                HStack(spacing: 12) {
                    Text(Self.fmt(scrubbing ? scrubValue : current))
                        .frame(width: 52, alignment: .leading)
                    progressBar
                        .mbSeekFocus { seekBy($0) }
                    Text(Self.fmt(total))
                        .frame(width: 52, alignment: .trailing)
                }
                .font(.system(size: MBPlatform.isTV ? 20 : 12).monospacedDigit())
                .foregroundColor(.white)
                .padding(.horizontal, pad + 4).padding(.top, 2)
            }

            // 底行：左暂停，右 原画/播放器/字幕/音轨
            HStack(spacing: 0) {
                Button { togglePlay() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: MBPlatform.isTV ? 34 : 21, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: MBPlatform.isTV ? 64 : 40,
                               height: MBPlatform.isTV ? 64 : 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 不叠 mbFocus 的 FocusState（与初始焦点绑定冲突），
                // 焦点放大直接读 playButtonFocused；iOS 该状态恒 false
                .focused($playButtonFocused)
                .scaleEffect(playButtonFocused ? 1.18 : 1)
                .shadow(color: .black.opacity(playButtonFocused ? 0.4 : 0),
                        radius: playButtonFocused ? 16 : 0)
                .animation(.easeInOut(duration: 0.18), value: playButtonFocused)
                Spacer()
                HStack(spacing: narrow ? 16 : (MBPlatform.isTV ? 48 : 30)) {
                    // 原画 = 线路/画质选择（当前线路打勾）
                    Menu {
                        ForEach(Array(all.enumerated()), id: \.offset) { i, cand in
                            Button { switchTo(i) } label: {
                                if i == index { Label(cand.label, systemImage: "checkmark") }
                                else { Text(cand.label) }
                            }
                        }
                    } label: { ctrlText("原画") }
                    .mbFocus()
                    Menu {
                        Button {
                            kernelOverride = nil
                            resetForSwitch(status: kernel == "system"
                                           ? "自动：原生杜比通道…" : "自动：KSPlayer 内核…",
                                           preservePosition: true)
                        } label: {
                            if kernelOverride == nil {
                                Label("自动（杜比原生）", systemImage: "checkmark")
                            } else { Text("自动（杜比原生）") }
                        }
                        Button {
                            kernelOverride = "ks"; resetForSwitch(status: "切换到 KSPlayer 内核…", preservePosition: true)
                        } label: {
                            if kernelOverride == "ks" { Label("KSPlayer 内核", systemImage: "checkmark") }
                            else { Text("KSPlayer 内核") }
                        }
                        Button {
                            kernelOverride = "system"; resetForSwitch(status: "切换到系统内核…", preservePosition: true)
                        } label: {
                            if kernelOverride == "system" { Label("系统内核", systemImage: "checkmark") }
                            else { Text("系统内核") }
                        }
                        Divider()
                        Button { showSkipSetting = true } label: {
                            Label("片头片尾设置", systemImage: "forward.end")
                        }
                    } label: { ctrlText("播放器") }
                    .mbFocus()
                    Button { showSubtitle = true } label: { ctrlText("字幕") }
                        .buttonStyle(.plain).mbFocus()
                    Button { loadAudioTracks(); showAudio = true } label: { ctrlText("音轨") }
                        .buttonStyle(.plain).mbFocus()
                }
            }
            .padding(.horizontal, pad).padding(.bottom, 12)
            .shadow(color: .black.opacity(0.55), radius: 3)
        }
        .background(
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.42), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 96)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.42)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 132)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        )
        .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// 自绘细进度条：3pt 轨道 + 12pt 小钮（系统 Slider 钮在真机巨大，弃用）
    private var progressBar: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let frac = total > 0
                ? min(1, max(0, (scrubbing ? scrubValue : current) / total)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.35)).frame(height: 3)
                Capsule().fill(Color.white).frame(width: w * frac, height: 3)
                Circle().fill(Color.white).frame(width: 12, height: 12)
                    .offset(x: min(max(w * frac - 6, 0), w - 12))
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            // tvOS 无 DragGesture：进度条靠 mbSeekFocus 左右键快进/退
            #if !os(tvOS)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    scrubbing = true
                    let f = min(1, max(0, v.location.x / w))
                    scrubValue = f * max(total, 0)
                    requestThumb(at: scrubValue)
                }
                .onEnded { _ in
                    // 松手才跳：拖动中只出预览，不 seek
                    scrubbing = false
                    coordinator.seek(time: scrubValue)
                    current = scrubValue
                    updateNowPlaying()
                    scheduleHide()
                })
            #endif
        }
        .frame(height: 28)
    }

    private func ctrlIcon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: MBPlatform.isTV ? 30 : 20, weight: .medium))
                .foregroundColor(.white)
                .frame(width: MBPlatform.isTV ? 60 : 40,
                       height: MBPlatform.isTV ? 60 : 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).mbFocus()
    }

    private func ctrlText(_ s: String) -> some View {
        Text(s)
            .font(.system(size: MBPlatform.isTV ? 24 : 15, weight: .medium))
            .foregroundColor(.white)
            .frame(height: MBPlatform.isTV ? 60 : 40)
            .contentShape(Rectangle())
    }

    /// 顶行文件名：优先当前线路地址的文件名，取不到用片名+集名
    private var fileNameText: String {
        if let raw = all[safe: index]?.url,
           let u = URL(string: raw), !u.lastPathComponent.isEmpty,
           u.lastPathComponent.contains(".") {
            return u.lastPathComponent.removingPercentEncoding ?? u.lastPathComponent
        }
        return title
    }

    private var infoSheet: some View {
        NavigationStack {
            List {
                LabeledContent("片名", value: title)
                LabeledContent("线路", value: all[safe: index]?.label ?? "-")
                LabeledContent("内核", value: kernel == "ks" ? "KSPlayer"
                               : (kernelOverride == nil ? "系统内核（原生杜比）" : "系统内核"))
                LabeledContent("网速", value: speedText)
                LabeledContent("时长", value: Self.fmt(total))
                LabeledContent("地址", value: all[safe: index]?.url ?? "-")
            }
            .navigationTitle("播放信息").mbInlineTitle()
        }
        .mbDetents([.medium])
    }

    /// 音轨：KSPlayer tracks(mediaType:.audio) 真列表。
    /// 2.3.4 的 select(track: some MediaPlayerTrack) 不能直接接 tracks 返回的
    /// existential，Swift 5 语言模式下泛型 helper 也不能可靠隐式打开两个
    /// existential。FFmpeg 内核把 player/track 都 cast 到公开具体类后调用
    /// select，保留其 seek/flush；系统内核按其 select 实现逐条写 isEnabled
    ///（MediaPlayerTrack.isEnabled 在 2.3.4 是 { get set }）。
    private func loadAudioTracks() {
        let tracks = coordinator.playerLayer?.player.tracks(mediaType: .audio) ?? []
        audioNames = tracks.enumerated().map { i, tr in
            let name = tr.name.isEmpty ? "音轨 \(i + 1)" : tr.name
            if let language = tr.language, !language.isEmpty {
                return "\(name) · \(language)"
            }
            return name
        }
    }

    private var audioSheet: some View {
        NavigationStack {
            Group {
                if audioNames.isEmpty {
                    Text("当前片源只有默认音轨")
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(Array(audioNames.enumerated()), id: \.offset) { i, name in
                        Button {
                            let tracks = coordinator.playerLayer?.player
                                .tracks(mediaType: .audio) ?? []
                            if tracks.indices.contains(i) {
                                if let player = coordinator.playerLayer?.player as? KSMEPlayer,
                                   let track = tracks[i] as? FFmpegAssetTrack {
                                    player.select(track: track)
                                } else {
                                    for (j, track) in tracks.enumerated() {
                                        track.isEnabled = j == i
                                    }
                                }
                                audioSelected = i
                            }
                            showAudio = false
                            scheduleHide()
                        } label: {
                            HStack {
                                Text(name).foregroundColor(.primary)
                                Spacer()
                                if i == audioSelected {
                                    Image(systemName: "checkmark").foregroundColor(.miraBlue)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("音轨").mbInlineTitle()
        }
        .mbDetents([.medium])
    }
    private var episodeSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(item.episodes) { ep in
                        Button {
                            showEpisodes = false
                            playEpisode(ep)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                RemoteImage(urlString: item.stills[item.episodes.firstIndex(where: { $0.name == ep.name }) ?? -1] ?? item.poster,
                                            placeholderIcon: false)
                                    .frame(height: 54).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Text(ep.name)
                                    .font(.system(size: 12)).lineLimit(1)
                            }
                            .padding(6)
                            .background(ep.name == episodeName ? Color.white : Color.white.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .foregroundColor(ep.name == episodeName ? .black : .white)
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("选集").mbInlineTitle()
        }
        .mbDetents([.medium, .large])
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
            .mbScrollContentHidden().background(Color.black)
            .navigationTitle("换线路").mbInlineTitle()
        }
        .mbDetents([.medium])
    }

    // MARK: - 状态栏/字幕/片头片尾

    private func refreshStatusBar() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        clockText = f.string(from: Date())
        #if os(tvOS)
        batteryText = "" // Apple TV 无电池
        #else
        let level = UIDevice.current.batteryLevel
        batteryText = level >= 0 ? "\(Int(level * 100))%" : "--"
        #endif
    }

    /// 网速实测：对当前线路发 64KB Range 请求计时（委托收到即取消，
    /// 服务器忽略 Range 也不会下完整文件）。
    private func measureSpeed() async {
        guard let cand = all[safe: index], let u = Self.normalizedURL(cand.url),
              u.scheme?.hasPrefix("http") == true else { return }
        var req = URLRequest(url: u, timeoutInterval: 6)
        req.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        for (k, v) in item.headers { req.setValue(v, forHTTPHeaderField: k) }
        let start = Date()
        let bytes = await SpeedProbe.run(req)
        let elapsed = Date().timeIntervalSince(start)
        if bytes > 1024, elapsed > 0.05 {
            let kbps = Double(bytes) / elapsed / 1024
            speedText = kbps >= 1024
                ? String(format: "%.1fMB/s", kbps / 1024)
                : String(format: "%.0fKB/s", kbps)
        }
    }

    @ViewBuilder
    private var subtitleOverlay: some View {
        if subtitleOn, !importedSubs.isEmpty,
           let line = importedSubs.first(where: { current >= $0.start && current <= $0.end }) {
            VStack {
                Spacer()
                Text(line.text)
                    .font(.system(size: PlayerSettings.subtitleFontSize, weight: .medium))
                    .foregroundColor(Color(hex: PlayerSettings.subtitleColorHex))
                    .multilineTextAlignment(.center)
                    .shadow(color: .black, radius: 3)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 86 + PlayerSettings.subtitleBottom)
            }
            .allowsHitTesting(false)
        }
    }

    private var subtitleSheet: some View {
        SubtitleSheet(subtitleOn: $subtitleOn) { subs in
            importedSubs = subs
            subtitleOn = true
        }
    }

    private var skipSettingSheet: some View {
        SkipSettingSheet()
    }

    // MARK: - 状态与控制

    private func handleState(_ state: KSPlayerState) {
        switch state {
        case .preparing, .buffering:
            isBuffering = true
        case .readyToPlay:
            isReady = true
            if pendingSeek > 5 {
                // 内核回落/手动切内核后恢复原进度，不从头播
                coordinator.seek(time: pendingSeek)
                current = pendingSeek
                pendingSeek = 0
                didSeekStart = true
            } else if !didSeekStart, item.startPosition > 5 {
                didSeekStart = true
                coordinator.seek(time: item.startPosition)
                current = item.startPosition
            }
            // 显式 play：不依赖自动播放默认值（此前黑屏根因）
            coordinator.playerLayer?.play()
            coordinator.playbackRate = rate
            updateNowPlaying()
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
            updateNowPlaying()
            if nextDismissedFor != episodeKey, let next = nextEpisode {
                playEpisode(next)
            }
        default:
            break
        }
    }

    private func saveProgress(cur: Double, tot: Double) {
        guard !item.historyId.isEmpty, cur > 0, cur - lastSavedAt >= 5 else { return }
        lastSavedAt = cur
        store.updateHistoryProgress(id: item.historyId,
                                    lineName: all[safe: index]?.label ?? item.lineName,
                                    episodeName: episodeName.isEmpty ? item.episodeName : episodeName,
                                    position: cur, duration: tot)
    }

    private func togglePlay() {
        if isPlaying { coordinator.playerLayer?.pause() }
        else { coordinator.playerLayer?.play() }
        isPlaying.toggle()
        updateNowPlaying()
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
        // tvOS 控制层不自动隐藏：隐藏会丢遥控器焦点，Menu 键退出播放
        if MBPlatform.isTV { showControls = true; return }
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

    /// 按集重新匹配弹幕（换集/自动下一集都走这里）：先清旧弹幕，
    /// 取消上一次匹配，回来时集名对不上就丢弃，不串集。
    private func reloadDanmaku(episode: String) {
        danmakuTask?.cancel()
        danmaku = []
        danmakuEpisode = episode
        guard DanmakuSettings.enabled, !item.isLive, !item.vodName.isEmpty else { return }
        let title = item.vodName
        danmakuTask = Task {
            let list = await DanmakuService.fetch(title: title, episode: episode)
            if !Task.isCancelled, danmakuEpisode == episode {
                danmaku = list
            }
        }
    }

    private func playEpisode(_ ep: EpisodeOption) {
        episodeName = ep.name
        reloadDanmaku(episode: ep.name)
        episodeCandidates = ep.candidates
        extra = []
        triedFallback = false
        resetForSwitch(status: "正在加载 \(ep.name)…")
        index = 0
        // index 未变时强制重建播放器
        coordinator.resetPlayer()
    }

    private func resetForSwitch(status: String, preservePosition: Bool = false) {
        if preservePosition, current > 5 { pendingSeek = current }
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
        // 原生杜比通道失败：同线路自动回 KSPlayer，不换线路不丢进度
        if kernel == "system", kernelOverride == nil {
            dolbyFallback.insert(index)
            resetForSwitch(status: "原生杜比通道播放失败，切回 KSPlayer 内核…",
                           preservePosition: true)
            return
        }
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

    // MARK: - 手势（按播放控制设置）

    #if !os(tvOS)
    private var playerGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if dragStart == nil {
                    dragStart = (Date(), v.startLocation, current,
                                 Self.currentBrightness,
                                 coordinator.playerLayer?.player.playbackVolume ?? 0.5)
                    slideMode = nil
                }
                guard let start = dragStart else { return }
                let dx = v.translation.width, dy = v.translation.height
                let moved = hypot(dx, dy)
                if !longPressing, slideMode == nil, moved < 10,
                   Date().timeIntervalSince(start.time) > 0.45 {
                    longPressing = true
                    coordinator.playbackRate = Float(PlayerSettings.longPressRate)
                    showFeedback(icon: "forward.fill",
                                 text: "\(Self.rateText(Float(PlayerSettings.longPressRate)))x")
                }
                if slideMode == nil, moved > 14 {
                    if abs(dx) > abs(dy), PlayerSettings.slideProgress, !item.isLive {
                        slideMode = "progress"
                    } else if abs(dy) >= abs(dx) {
                        let left = start.loc.x < UIScreen.main.bounds.width / 2
                        if left, PlayerSettings.slideBrightness { slideMode = "brightness" }
                        if !left, PlayerSettings.slideVolume { slideMode = "volume" }
                    }
                }
                switch slideMode {
                case "progress":
                    let span = max(total, 1)
                    slideTarget = min(max(start.current + Double(dx) / 300 * min(span, 600), 0), span)
                    requestThumb(at: slideTarget)
                case "brightness":
                    let b = min(max(start.brightness - dy / 350, 0.05), 1)
                    #if !os(tvOS)
                    UIScreen.main.brightness = b
                    #endif
                    showFeedback(icon: "sun.max.fill", text: "亮度 \(Int(b * 100))%",
                                 value: Double(b))
                case "volume":
                    let vol = min(max(start.volume - Float(dy) / 350, 0), 1)
                    coordinator.playerLayer?.player.playbackVolume = vol
                    showFeedback(icon: vol == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                 text: "音量 \(Int(vol * 100))%", value: Double(vol))
                default:
                    break
                }
            }
            .onEnded { v in
                let start = dragStart
                dragStart = nil
                if longPressing {
                    longPressing = false
                    coordinator.playbackRate = rate
                    clearFeedbackSoon()
                    return
                }
                if slideMode == "progress" {
                    coordinator.seek(time: slideTarget)
                    current = slideTarget
                    updateNowPlaying()
                }
                let wasSlide = slideMode != nil
                slideMode = nil
                if wasSlide { clearFeedbackSoon() }
                guard !wasSlide, let start,
                      Date().timeIntervalSince(start.time) < 0.35,
                      hypot(v.translation.width, v.translation.height) < 10
                else { return }
                handleTap(at: v.location)
            }
    }
    #endif

    private func handleTap(at loc: CGPoint) {
        let now = Date()
        if let last = lastTap, now.timeIntervalSince(last.time) < 0.36,
           hypot(loc.x - last.loc.x, loc.y - last.loc.y) < 60 {
            pendingTap?.cancel()
            lastTap = nil
            doAction(isCenter(loc) ? PlayerSettings.doubleTapCenter
                                   : PlayerSettings.doubleTapSide, at: loc, isDouble: true)
        } else {
            lastTap = (now, loc)
            pendingTap?.cancel()
            pendingTap = Task {
                try? await Task.sleep(nanoseconds: 370_000_000)
                if !Task.isCancelled {
                    doAction(isCenter(loc) ? PlayerSettings.tapCenter
                                           : PlayerSettings.tapSide, at: loc, isDouble: false)
                }
            }
        }
    }

    private func isCenter(_ loc: CGPoint) -> Bool {
        let w = UIScreen.main.bounds.width
        return loc.x > w / 3 && loc.x < w * 2 / 3
    }

    private func doAction(_ action: String, at loc: CGPoint, isDouble: Bool) {
        switch action {
        case "showHide": toggleControls()
        case "playPause":
            togglePlay()
            showFeedback(icon: isPlaying ? "play.fill" : "pause.fill",
                         text: isPlaying ? "播放" : "暂停")
            clearFeedbackSoon()
        case "seek":
            let left = loc.x < UIScreen.main.bounds.width / 2
            seekBy(left ? -PlayerSettings.seekStep : PlayerSettings.seekStep)
            showFeedback(icon: left ? "gobackward" : "goforward",
                         text: "\(left ? "-" : "+")\(Int(PlayerSettings.seekStep))秒")
            clearFeedbackSoon()
        default: break
        }
    }

    // MARK: - 设置生效辅助

    @ViewBuilder
    private var logoOverlay: some View {
        // 3.6.0 起 Logo 图固定在进度条左上（controls 内），旧浮层关闭防重复
        if false, PlayerSettings.logoPosition != "hidden", !item.vodName.isEmpty, showControls {
            VStack {
                Spacer()
                HStack {
                    if PlayerSettings.logoPosition == "right" { Spacer() }
                    Text(item.vodName)
                        .font(.headline.weight(.bold)).foregroundColor(.white)
                        .shadow(color: .black.opacity(0.7), radius: 4)
                        .lineLimit(1)
                    if PlayerSettings.logoPosition == "left" { Spacer() }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, item.isLive ? 70 : 118)
            }
            .allowsHitTesting(false)
        }
    }

    private func applyOrientationSetting() {
        if MBPlatform.isTV { return } // Apple TV 恒横屏
        // 点击播放直接横屏全屏（孟伟定，MiraPlay 同款）。
        // AppDelegate 方向锁 + requestGeometryUpdate 双管；容器环境
        // 拒绝系统旋转时，0.7 秒后仍竖屏则整页旋转兜底。
        wantsLandscape = true
        setOrientation(.landscape)
        scheduleFallbackRotate()
    }

    private func scheduleFallbackRotate() {
        if MBPlatform.isTV { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard wantsLandscape else { return }
            let b = UIScreen.main.bounds
            if b.height > b.width { fallbackRotate = true }
        }
    }

    private var episodeKey: String { "\(episodeName)-\(index)" }
    private var nextEpisode: EpisodeOption? {
        guard let i = item.episodes.firstIndex(where: { $0.name == episodeName }),
              i + 1 < item.episodes.count else { return nil }
        return item.episodes[i + 1]
    }
    private var introTarget: Double {
        PlayerSettings.skipIntro > 0 ? PlayerSettings.skipIntro : 90
    }
    private var showSkipIntroButton: Bool {
        !item.isLive && isReady && total > introTarget + 60
            && current < introTarget && introDismissedFor != episodeKey
    }
    private var nextWindow: Double {
        PlayerSettings.skipOutro > 0 ? PlayerSettings.skipOutro : 15
    }
    private var showNextCard: Bool {
        !item.isLive && nextEpisode != nil && total > 60
            && total - current <= nextWindow && total - current > 0
            && nextDismissedFor != episodeKey
    }

    @ViewBuilder
    private var gestureFeedbackOverlay: some View {
        if !feedbackText.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: feedbackIcon.isEmpty ? "hand.tap.fill" : feedbackIcon)
                    .font(.system(size: 30, weight: .semibold))
                Text(feedbackText).font(.headline).monospacedDigit()
                if let v = feedbackValue {
                    Capsule().fill(Color.white.opacity(0.3))
                        .frame(width: 120, height: 5)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.white)
                                .frame(width: 120 * min(max(v, 0), 1), height: 5)
                        }
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 22).padding(.vertical, 16)
            .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func showFeedback(icon: String, text: String, value: Double? = nil) {
        feedbackTask?.cancel()
        feedbackIcon = icon; feedbackText = text; feedbackValue = value
    }
    private func clearFeedbackSoon() {
        feedbackTask?.cancel()
        feedbackTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) { feedbackText = "" }
            }
        }
    }

    /// 拖进度缩略图预览：浮画面+时间，松手才跳。
    /// AVAssetImageGenerator 抽帧（m3u8/mp4）；抽不到回落海报，不盲拖。
    @ViewBuilder
    private var scrubPreviewOverlay: some View {
        let active = scrubbing || slideMode == "progress"
        if active, !item.isLive {
            let t = scrubbing ? scrubValue : slideTarget
            VStack {
                Spacer()
                VStack(spacing: 6) {
                    ZStack {
                        Color.black
                        if let scrubThumb {
                            Image(uiImage: scrubThumb).resizable()
                                .aspectRatio(contentMode: .fill)
                        } else if !item.poster.isEmpty {
                            RemoteImage(urlString: item.poster, placeholderIcon: false)
                        }
                    }
                    .frame(width: 168, height: 95)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                    Text("\(Self.fmt(t)) / \(Self.fmt(total))")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white)
                }
                .padding(8)
                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
                .padding(.bottom, 150)
            }
            .allowsHitTesting(false)
        }
    }

    private func requestThumb(at time: Double) {
        guard let cand = all[safe: index],
              let u = Self.normalizedURL(cand.url) else { return }
        let now = Date()
        guard now.timeIntervalSince(lastThumbAt) > 0.3,
              abs(time - lastThumbTime) > 2 else { return }
        lastThumbAt = now; lastThumbTime = time
        let headers = item.headers
        DispatchQueue.global(qos: .userInitiated).async {
            let asset = AVURLAsset(url: u, options: [
                "AVURLAssetHTTPHeaderFieldsKey": headers])
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 336, height: 190)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 5, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 5, preferredTimescale: 600)
            let cm = CMTime(seconds: max(time, 0), preferredTimescale: 600)
            if let cg = try? gen.copyCGImage(at: cm, actualTime: nil) {
                let img = UIImage(cgImage: cg)
                DispatchQueue.main.async { scrubThumb = img }
            }
        }
    }

    /// 跳过片头钮：片头区间内右下淡入，不挡字幕（字幕在中下），点按跳到片头尾
    @ViewBuilder
    private var skipIntroOverlay: some View {
        if showSkipIntroButton {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        introDismissedFor = episodeKey
                        coordinator.seek(time: introTarget)
                        current = introTarget
                        updateNowPlaying()
                        scheduleHide()
                    } label: {
                        Label("跳过片头", systemImage: "forward.end.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Color.black.opacity(0.68), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain).mbFocus()
                }
                .padding(.trailing, 26).padding(.bottom, 118)
            }
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: showSkipIntroButton)
        }
    }

    /// 下集倒计时卡：片尾窗口右下淡入（避开字幕区），到时自动连播，可取消/立即播
    @ViewBuilder
    private var nextEpisodeOverlay: some View {
        if showNextCard, let next = nextEpisode {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("下一集 \(next.name)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white).lineLimit(1)
                        Text("\(max(Int(ceil(total - current)), 0)) 秒后自动播放")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundColor(.white.opacity(0.8))
                        HStack(spacing: 10) {
                            Button("立即播放") { playEpisode(next) }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(Color.white, in: Capsule())
                            Button("取消") { nextDismissedFor = episodeKey }
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(Color.white.opacity(0.22), in: Capsule())
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                    .padding(14)
                    .frame(maxWidth: 240, alignment: .leading)
                    .background(Color.black.opacity(0.72),
                                in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(.trailing, 26).padding(.bottom, 118)
            }
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.25), value: showNextCard)
        }
    }

    private func loadArtwork() {
        guard artwork == nil, !item.poster.isEmpty else { return }
        let poster = item.poster
        Task {
            if let data = try? await API.fetchData(poster, timeout: 10),
               let img = UIImage(data: data) {
                artwork = img
                updateNowPlaying()
            }
        }
    }

    /// 锁屏大卡+控制中心小卡：标题/集名/封面/进度/速率全喂系统
    private func updateNowPlaying() {
        guard PlayerSettings.controlCenter else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.vodName.isEmpty ? title : item.vodName,
            MPMediaItemPropertyArtist: episodeName.isEmpty ? item.episodeName : episodeName,
            MPMediaItemPropertyAlbumTitle: item.vodName,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: current,
            MPNowPlayingInfoPropertyIsLiveStream: item.isLive,
        ]
        if total > 0 { info[MPMediaItemPropertyPlaybackDuration] = total }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(
                boundsSize: artwork.size) { _ in artwork }
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    private func setupRemoteCommands() {
        guard PlayerSettings.controlCenter else { return }
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.isEnabled = true
        c.pauseCommand.isEnabled = true
        c.togglePlayPauseCommand.isEnabled = true
        c.nextTrackCommand.isEnabled = nextEpisode != nil
        c.previousTrackCommand.isEnabled = true
        c.changePlaybackPositionCommand.isEnabled = !item.isLive
        c.skipForwardCommand.isEnabled = !item.isLive
        c.skipBackwardCommand.isEnabled = !item.isLive
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.playCommand.addTarget { _ in
            coordinator.playerLayer?.play(); isPlaying = true; updateNowPlaying(); return .success
        }
        c.pauseCommand.addTarget { _ in
            coordinator.playerLayer?.pause(); isPlaying = false; updateNowPlaying(); return .success
        }
        c.togglePlayPauseCommand.addTarget { _ in togglePlay(); return .success }
        c.nextTrackCommand.addTarget { _ in
            if let next = nextEpisode { playEpisode(next); return .success }
            return .noSuchContent
        }
        c.previousTrackCommand.addTarget { _ in seekBy(-15); return .success }
        c.skipForwardCommand.addTarget { _ in seekBy(15); return .success }
        c.skipBackwardCommand.addTarget { _ in seekBy(-15); return .success }
        c.changePlaybackPositionCommand.addTarget { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            coordinator.seek(time: e.positionTime)
            current = e.positionTime
            updateNowPlaying()
            return .success
        }
    }

    private func teardownRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand,
         c.nextTrackCommand, c.previousTrackCommand,
         c.changePlaybackPositionCommand, c.skipForwardCommand,
         c.skipBackwardCommand].forEach { $0.removeTarget(nil) }
    }

    private func checkSkipIntroOutro(cur: Double, tot: Double) {
        guard !item.isLive, tot > 60 else { return }
        // 片头改手动钮（skipIntroOverlay），不再自动跳；
        // 片尾倒计时卡到时自动连播（取消过则不连）
        if tot - cur <= 0.6, nextDismissedFor != episodeKey,
           let next = nextEpisode {
            playEpisode(next)
        }
    }

    private func toggleOrientation() {
        if MBPlatform.isTV { return }
        wantsLandscape.toggle()
        if wantsLandscape {
            setOrientation(.landscape)
            scheduleFallbackRotate()
        } else {
            fallbackRotate = false
            setOrientation(.portrait)
        }
        scheduleHide()
    }

    #if !os(tvOS)
    private func setOrientation(_ mask: UIInterfaceOrientationMask) {
        // 先改方向锁，再请求几何更新；root 与已呈现 VC 都通知刷新
        AppDelegate.orientationLock = mask
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        var vc = scene.keyWindow?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        vc?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // 呈现动画中请求可能被吞，延迟再请求一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard AppDelegate.orientationLock == mask else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }

    #else
    private func setOrientation(_ mask: MBOrientationMask) {} // tvOS 恒横屏，方向锁无操作
    #endif

    static func fmt(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "00:00" }
        let s = Int(t)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// 当前屏幕亮度（tvOS 无亮度 API，恒 0.5；手势层 tvOS 已禁用）
    static var currentBrightness: CGFloat {
        #if os(tvOS)
        return 0.5
        #else
        return UIScreen.main.brightness
        #endif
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

    private static func makeOptions(for u: URL, headers: [String: String] = [:],
                                    kernel: String = "ks") -> KSOptions {
        // 默认 FFmpeg 内核；可切系统内核（AVPlayer）。自动播放显式开。
        KSOptions.firstPlayerType = kernel == "system" ? KSAVPlayer.self : KSMEPlayer.self
        KSOptions.secondPlayerType = nil
        KSOptions.isAutoPlay = true
        let options = KSOptions()
        var merged: [String: String] = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Referer": "\(u.scheme ?? "https")://\(u.host ?? "")/",
        ]
        // 猫爪站解析带回的 headers 优先（Referer/UA/Cookie 等以源站要求为准）
        for (k, v) in headers { merged[k] = v }
        options.appendHeader(merged)
        options.canStartPictureInPictureAutomaticallyFromInline = PlayerSettings.autoPiP
        options.asynchronousDecompression = PlayerSettings.asyncDecode
        options.registerRemoteControll = false // 4.7.0 自有 MPRemoteCommandCenter，防双注册
        options.startPlayRate = Float(PlayerSettings.defaultRate)
        if PlayerSettings.precache {
            options.preferredForwardBufferDuration = 10
            options.maxBufferDuration = 120
        }
        return options
    }
}

extension PlayerScreen {
    /// 跨站兜底：同片名搜其他采集站，取可播线路追加
    @MainActor func loadFallback(lastError: String, label: String, url: String) async {
        // 跨站兜底并行搜（旧版逐站串行，最坏等十几站超时之和）
        let sites = Array(item.fallbackSites
            .filter { $0.key != item.excludeSiteKey && !$0.isSpider }.prefix(8))
        let name = item.vodName, epName = episodeName, epIdx = item.episodeIndex
        var found: [(label: String, url: String)] = await withTaskGroup(
            of: [(label: String, url: String)].self) { group in
            for site in sites {
                group.addTask {
                    guard let hits = try? await API.search(site: site, keyword: name),
                          let hit = hits.first(where: { $0.vodName == name }) ?? hits.first,
                          let det = try? await API.detail(site: site, vodId: hit.vodId)
                    else { return [] }
                    return det.candidates(episodeName: epName, episodeIndex: epIdx)
                        .filter { !$0.url.contains("/share/") }
                        .map { (label: "\(site.cleanName)·\($0.label)", url: $0.url) }
                }
            }
            var out: [(label: String, url: String)] = []
            for await batch in group {
                for c in batch where !out.contains(where: { $0.url == c.url }) {
                    out.append(c)
                }
                if out.count >= 6 { group.cancelAll(); break }
            }
            return Array(out.prefix(6))
        }
        found.removeAll { c in all.contains { $0.url == c.url } }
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

/// 详情 MiraPlay 风：海报放大模糊压暗取色深底 + 白字内容，
/// 海报 Hero、片名、元数据、白播放长胶囊（内含首集名小字）、
/// 搜索/收藏/更多图标行、简介、线路胶囊流式换行（选中白底黑字）、
/// 选集卡、演职人员横滑（首字圆圈占位，不假造照片）。
/// 猫爪站集地址是播放 token，点播先 spiderPlay 解析真实地址+headers。
struct DetailView: View {
    @EnvironmentObject var store: Store
    let site: Site
    let vodId: String
    var vodName: String = ""
    /// 列表页带过来的海报/年份：详情字段为空时兜底显示，不许整页黑
    var fallbackPic: String = ""
    var fallbackYear: String = ""
    var autoplay: Bool = false
    /// 历史续播：集名/进度（点历史进来自动播到上次位置）
    var resumeEpisode: String = ""
    var resumePosition: Double = 0
    @State private var vod: Vod?
    @State private var loading = true
    @State private var error: String?
    @State private var lineIndex = 0
    @State private var playing: PlayingItem?
    @State private var resolving = false
    @State private var resolveError: String?
    @State private var showSearch = false
    @State private var showMetaMatch = false
    @State private var showDownload = false
    @State private var showEpisodeGrid = false
    @State private var selectedPerson: CastPerson?
    @State private var scrapeOn = MetaMatch.scrapeEnabled
    @State private var posterFallback = ""
@State private var castPeople: [CastPerson] = []
    @State private var castLoading = false
    @State private var meta = DetailMeta()
    @State private var detailBackdrop = ""
    /// 跨站兜底时详情实际来自的站（播放 token 归它管）
    @State private var detailSite: Site?
    private var effectiveSite: Site { detailSite ?? site }

    var body: some View {
        ZStack {
            background
            ScrollView {
                if let vod {
                    content(vod)
                } else {
                    // 加载中/失败也不黑屏：先显示列表带过来的海报+片名
                    VStack(spacing: 16) {
                        RemoteImage(urlString: detailBackdrop.isEmpty
                                        ? (posterFallback.isEmpty ? fallbackPic : posterFallback)
                                        : detailBackdrop,
                                    placeholderIcon: false)
                            .frame(width: UIScreen.main.bounds.width,
                                   height: UIScreen.main.bounds.height * 0.42)
                            .clipped()
                        Text(vodName.isEmpty ? "加载中" : vodName)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        if loading {
                            ProgressView().tint(.white)
                            Text("正在加载详情…").font(.footnote)
                                .foregroundColor(.white.opacity(0.7))
                        } else {
                            Text(error ?? "加载失败")
                                .font(.footnote).foregroundColor(.white.opacity(0.8))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            Button("搜索这部片") { showSearch = true }
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 26).padding(.vertical, 11)
                                .background(Color.white, in: Capsule())
                        }
                    }
                    .padding(.bottom, 80)
                }
            }
            if resolving {
                VStack(spacing: 12) {
                    ProgressView().tint(.white).scaleEffect(1.3)
                    Text("正在解析播放地址…")
                        .font(.subheadline).foregroundColor(.white)
                }
                .padding(22)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .ignoresSafeArea(edges: .top)
        .mbInlineTitle()
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(item: item) { playing = nil }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(initialKeyword: displayName)
        }
        .sheet(isPresented: $showMetaMatch) {
            MetaMatchSheet(initialKeyword: displayName) { candidate in
                Task { await applyManualMatch(candidate) }
            }
        }
        .sheet(item: $selectedPerson) { person in
            PersonSheet(person: person, workTitle: displayName)
        }
        .sheet(isPresented: $showDownload) {
            if let vod { downloadSheet(vod) }
        }
        .sheet(isPresented: $showEpisodeGrid) {
            if let vod { episodeGridSheet(vod) }
        }
        .alert("播放失败", isPresented: Binding(
            get: { resolveError != nil },
            set: { if !$0 { resolveError = nil } }
        )) {
            Button("好", role: .cancel) { resolveError = nil }
        } message: {
            Text(resolveError ?? "")
        }
        .task {
            do {
                do {
                    vod = try await API.detail(site: site, vodId: vodId)
                } catch {
                    // 猫爪站先等引擎探活恢复再重试本详情（启动中/回落直连
                    // 时旧版直接报无法连接）；仍失败再跨站兜底。
                    if site.isSpider, await CatNodeEngine.waitReady(seconds: 8),
                       let retry = try? await API.detail(site: site, vodId: vodId) {
                        vod = retry
                    } else {
                        // 推荐站（如豆瓣荐片）无详情：按片名去其他站搜，第一条能出详情的接上
                        vod = try await crossSiteDetail(originalError: error)
                    }
                }
                if let vod {
                    store.addHistory(vod.saved(site: effectiveSite))
                    Task { await loadMeta(vod) }
                    // 预解析首集/续播集播放地址：点播放直接出画面
                    if !autoplay, effectiveSite.isSpider,
                       let first = firstEpisode(vod) {
                        var target = first
                        if !resumeEpisode.isEmpty {
                            for line in vod.lines {
                                if let i = line.episodes.firstIndex(
                                    where: { $0.name == resumeEpisode }) {
                                    target = (line, line.episodes[i], i); break
                                }
                            }
                        }
                        API.preResolve(site: effectiveSite,
                                       flag: target.line.name, id: target.ep.url)
                    }
                    if autoplay {
                        await playFirst(vod)
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    /// 显示片名：源站名优先，空了用列表带过来的，再空用元信息名
    private var displayName: String {
        if let n = vod?.vodName, !n.isEmpty { return n }
        if !vodName.isEmpty { return vodName }
        return meta.title
    }
    private var displayPic: String {
        if !detailBackdrop.isEmpty { return detailBackdrop }
        if let pic = vod?.vodPic, !pic.isEmpty { return pic }
        if !fallbackPic.isEmpty { return fallbackPic }
        if !meta.poster.isEmpty { return meta.poster }
        return posterFallback
    }

    /// 元信息刮削：手动匹配优先，其次自动（TMDB/豆瓣），失败回落源数据。
    /// 刮削关时只用源站字段。
    private func loadMeta(_ vod: Vod) async {
        let title = vod.vodName.isEmpty ? vodName : vod.vodName
        let year = vod.vodYear.isEmpty ? fallbackYear : vod.vodYear
        if vod.vodPic.isEmpty, fallbackPic.isEmpty, !title.isEmpty {
            posterFallback = await PosterArtwork.fetch(title: title, year: year) ?? ""
        }
        guard scrapeOn else { return }
        castLoading = true
        defer { castLoading = false }
        if let saved = MetaMatch.saved(siteKey: effectiveSite.key, vodId: vod.vodId) {
            let applied = await MetaMatch.apply(saved)
            meta = applied.meta
            castPeople = applied.cast.isEmpty
                ? await CastPhotos.fetch(title: saved.title, year: saved.year)
                : applied.cast
            detailBackdrop = meta.backdrop
            if detailBackdrop.isEmpty {
                detailBackdrop = await HeroArtwork.fetch(
                    title: saved.title, year: saved.year) ?? ""
            }
            return
        }
        async let castTask = CastPhotos.fetch(title: title, year: year)
        async let metaTask = TMDBClient.detailMeta(title: title, year: year)
        castPeople = await castTask
        meta = await metaTask
        detailBackdrop = meta.backdrop
        if detailBackdrop.isEmpty {
            detailBackdrop = await HeroArtwork.fetch(title: title, year: year) ?? ""
        }
    }

    private func applyManualMatch(_ candidate: MetaCandidate) async {
        guard let vod else { return }
        MetaMatch.save(candidate, siteKey: effectiveSite.key, vodId: vod.vodId)
        scrapeOn = true
        MetaMatch.setScrape(true)
        castLoading = true
        let applied = await MetaMatch.apply(candidate)
        meta = applied.meta
        castPeople = applied.cast.isEmpty
            ? await CastPhotos.fetch(title: candidate.title, year: candidate.year)
            : applied.cast
        castLoading = false
        detailBackdrop = meta.backdrop
        if detailBackdrop.isEmpty {
            detailBackdrop = await HeroArtwork.fetch(
                title: candidate.title, year: candidate.year) ?? ""
        }
    }

    private func crossSiteDetail(originalError: Error) async throws -> Vod {
        let title = vodName.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw originalError }
        // 跨站找详情并行竞速，先出详情的站赢（旧版逐站串行）
        let others = Array(store.supportedSites.filter { $0.key != site.key }.prefix(8))
        let winner: (Site, Vod)? = await withTaskGroup(of: (Site, Vod)?.self) { group in
            for other in others {
                group.addTask {
                    guard let hits = try? await API.search(site: other, keyword: title),
                          let hit = hits.first(where: {
                              CastPhotos.norm($0.vodName) == CastPhotos.norm(title)
                          }) ?? hits.first,
                          let det = try? await API.detail(site: other, vodId: hit.vodId)
                    else { return nil }
                    return (other, det)
                }
            }
            for await result in group {
                if let result { group.cancelAll(); return result }
            }
            return nil
        }
        if let (other, det) = winner {
            detailSite = other
            return det
        }
        throw APIError.message("「\(title)」详情加载失败：\(originalError.localizedDescription)；其他站也未搜到可播详情")
    }

    /// 海报取色背景：海报全屏放大模糊 + 黑遮罩压暗
    private var background: some View {
        ZStack {
            Color.black
            let pic = displayPic
            if !pic.isEmpty {
                RemoteImage(urlString: pic, placeholderIcon: false)
                    .frame(width: UIScreen.main.bounds.width,
                           height: UIScreen.main.bounds.height)
                    .clipped()
                    .blur(radius: 42)
                    .overlay(Color.black.opacity(0.58))
            }
        }
        .ignoresSafeArea()
    }

    private func content(_ vod: Vod) -> some View {
        VStack(alignment: .leading, spacing: MBPlatform.isTV ? 36 : 20) {
            hero(vod)
            // 简介：源站优先，空了用 TMDB overview
            let synopsis = vod.cleanContent.isEmpty ? meta.overview : vod.cleanContent
            if !synopsis.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("简介").font(.system(size: MBPlatform.isTV ? 28 : 17, weight: .semibold)).foregroundColor(.white)
                    Text(synopsis)
                        .font(.system(size: MBPlatform.isTV ? 21 : 13)).foregroundColor(.white.opacity(0.88))
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MBPlatform.isTV ? 64 : 20)
            }
            episodeSection(vod)
            castRow(vod)
            similarRow
            Spacer(minLength: 60)
        }
        .frame(width: UIScreen.main.bounds.width)
    }

    /// 线路下拉 + 选集横版剧照卡横滑（MiraPlay 同款）：线路名左、右侧
    /// 搜索/上集/下集/更多（剧集网格弹窗），卡下集号+集名小字。
    @ViewBuilder
    private func episodeSection(_ vod: Vod) -> some View {
        if let line = vod.lines[safe: lineIndex] ?? vod.lines.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Menu {
                        ForEach(Array(vod.lines.enumerated()), id: \.offset) { i, l in
                            Button { lineIndex = i } label: {
                                if i == lineIndex {
                                    Label(l.name, systemImage: "checkmark")
                                } else { Text(l.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(line.name).lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: MBPlatform.isTV ? 27 : 17, weight: .semibold))
                        .foregroundColor(.white)
                    }
                    .mbFocus()
                    Spacer()
                    Button { showSearch = true } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    Button {
                        if let first = line.episodes.first {
                            Task { await play(vod, line: line, ep: first, epIndex: 0) }
                        }
                    } label: { Image(systemName: "backward.end.fill") }
                    Button {
                        if let last = line.episodes.last {
                            Task { await play(vod, line: line, ep: last,
                                              epIndex: line.episodes.count - 1) }
                        }
                    } label: { Image(systemName: "forward.end.fill") }
                    Button { showEpisodeGrid = true } label: {
                        Text("更多").font(.system(size: 14))
                    }
                }
                .font(.system(size: MBPlatform.isTV ? 24 : 15))
                .foregroundColor(.white.opacity(0.9))
                .padding(.horizontal, MBPlatform.isTV ? 64 : 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(line.episodes.enumerated()), id: \.offset) { epIndex, ep in
                            Button {
                                Task { await play(vod, line: line, ep: ep, epIndex: epIndex) }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottomLeading) {
                                        RemoteImage(
                                            urlString: meta.episodeStills[epIndex] ?? displayPic,
                                            placeholderIcon: false)
                                            .frame(width: MBPlatform.isTV ? 330 : 196, height: MBPlatform.isTV ? 186 : 110)
                                            .clipped()
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 24))
                                            .foregroundColor(.white.opacity(0.92))
                                            .shadow(color: .black.opacity(0.5), radius: 6)
                                            .padding(8)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    Text(ep.name)
                                        .font(.system(size: MBPlatform.isTV ? 19 : 12))
                                        .foregroundColor(.white.opacity(0.92))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(width: MBPlatform.isTV ? 330 : 196, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain).mbFocus()
                            .disabled(resolving)
                        }
                    }
                    .padding(.horizontal, MBPlatform.isTV ? 64 : 20)
                    .padding(.vertical, MBPlatform.isTV ? 14 : 0)
                }
            }
            .mbFocusSection()
        } else {
            VStack(spacing: 10) {
                Text("暂无可播线路").font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                Button("搜索这部片") { showSearch = true }
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(.black)
                    .padding(.horizontal, 22).padding(.vertical, 9)
                    .background(Color.white, in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
        }
    }

    /// 剧集列表弹窗：网格 + 正序/倒序（MiraPlay「更多」同款）
    private func episodeGridSheet(_ vod: Vod) -> some View {
        EpisodeGridSheet(
            lineName: (vod.lines[safe: lineIndex] ?? vod.lines.first)?.name ?? "",
            episodes: (vod.lines[safe: lineIndex] ?? vod.lines.first)?.episodes ?? [],
            stills: meta.episodeStills, fallbackPic: displayPic
        ) { ep, epIndex in
            showEpisodeGrid = false
            if let line = vod.lines[safe: lineIndex] ?? vod.lines.first {
                Task { await play(vod, line: line, ep: ep, epIndex: epIndex) }
            }
        }
    }

    /// 下载剧集弹窗：直链 mp4/mov 真下载到本机；m3u8 分片流明说不支持
    private func downloadSheet(_ vod: Vod) -> some View {
        DownloadSheet(vod: vod, site: effectiveSite,
                      line: vod.lines[safe: lineIndex] ?? vod.lines.first)
    }

    /// 类似作品横滑海报（红评分徽章），点开进搜索页搜该片名；
    /// 无 TMDB 数据时整行不显示，不造假。
    @ViewBuilder
    private var similarRow: some View {
        if !meta.similar.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("类似作品").font(.system(size: MBPlatform.isTV ? 28 : 17, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, MBPlatform.isTV ? 64 : 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(meta.similar) { item in
                            NavigationLink {
                                SearchView(initialKeyword: item.title)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topLeading) {
                                        RemoteImage(urlString: item.poster,
                                                    placeholderIcon: false)
                                            .frame(width: MBPlatform.isTV ? 185 : 108, height: MBPlatform.isTV ? 262 : 153)
                                            .clipped()
                                        if item.rating > 0 {
                                            Text(String(format: "%.1f", item.rating))
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 3)
                                                .background(Color.red,
                                                            in: RoundedRectangle(cornerRadius: 5))
                                                .padding(6)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    Text(item.title)
                                        .font(.system(size: MBPlatform.isTV ? 19 : 12, weight: .medium))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                        .frame(width: MBPlatform.isTV ? 185 : 108, alignment: .leading)
                                    if !item.year.isEmpty {
                                        Text(item.year)
                                            .font(.caption).foregroundColor(.white.opacity(0.6))
                                    }
                                }
                            }
                            .buttonStyle(.plain).mbFocus()
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    /// 日期 · 类型 · 时长（居中）：TMDB 优先，缺项回落源站年份/类型/地区，
    /// 没有的项不显示、不造假。
    private func metaLine(_ vod: Vod) -> String {
        var parts: [String] = []
        if !meta.date.isEmpty { parts.append(meta.date) }
        else if !vod.vodYear.isEmpty { parts.append(vod.vodYear) }
        if !meta.genres.isEmpty { parts.append(meta.genres.prefix(3).joined(separator: "/")) }
        else if !vod.typeName.isEmpty { parts.append(vod.typeName) }
        if meta.runtimeMinutes > 0 {
            parts.append(meta.runtimeMinutes >= 60
                ? "\(meta.runtimeMinutes / 60)小时\(meta.runtimeMinutes % 60)分钟"
                : "\(meta.runtimeMinutes)分钟")
        } else if !vod.vodArea.isEmpty {
            parts.append(vod.vodArea)
        }
        if !vod.vodRemarks.isEmpty { parts.append(vod.vodRemarks) }
        return parts.joined(separator: " · ")
    }

    private func hero(_ vod: Vod) -> some View {
        VStack(spacing: 0) {
            // 顶部剧照渐变融进取色深底；下拉时剧照跟随拉伸放大、松手回弹
            // （MiraPlay 同款），内容位置不变不跳。
            GeometryReader { geo in
                let pull = max(0, geo.frame(in: .global).minY)
                let baseH = UIScreen.main.bounds.height * 0.42
                ZStack(alignment: .bottom) {
                    RemoteImage(urlString: displayPic, placeholderIcon: false)
                        .frame(width: UIScreen.main.bounds.width,
                               height: baseH + pull)
                        .clipped()
                        .offset(y: -pull)
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.45),
                            .init(color: .black.opacity(0.55), location: 0.78),
                            .init(color: .black.opacity(0.92), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                    .frame(height: baseH + pull)
                    .offset(y: -pull)
                }
            }
            .frame(height: UIScreen.main.bounds.height * 0.42)
            VStack(spacing: 8) {
                if scrapeOn, !meta.logo.isEmpty {
                    RemoteImage(urlString: meta.logo, placeholderIcon: false,
                                contentMode: .fit)
                        .frame(maxWidth: 240, maxHeight: 72)
                }
                Text(displayName)
                    .font(.system(size: MBPlatform.isTV ? 44 : 25, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                let line = metaLine(vod)
                if !line.isEmpty {
                    Text(line)
                        .font(.system(size: MBPlatform.isTV ? 21 : 13))
                        .foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if let rating = vod.ratingText {
                    RatingBadge(text: rating)
                } else if meta.rating > 0 {
                    RatingBadge(text: String(format: "%.1f", meta.rating))
                }
                if let first = firstEpisode(vod) {
                    Button {
                        Task { await play(vod, line: first.line, ep: first.ep, epIndex: first.index) }
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 8) {
                                Image(systemName: "play.fill")
                                Text("播放").font(.system(size: MBPlatform.isTV ? 26 : 16, weight: .semibold))
                            }
                            // 文件名副行：首集名（线路名在前，有则显示）
                            Text(first.line.name.isEmpty
                                    ? first.ep.name
                                    : "\(first.line.name) · \(first.ep.name)")
                                .font(.system(size: 11))
                                .foregroundColor(.black.opacity(0.55))
                                .lineLimit(1)
                        }
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain).mbFocus()
                    .disabled(resolving)
                    .padding(.horizontal, MBPlatform.isTV ? 460 : 20)
                    .padding(.top, 6)
                }
                iconRow(vod)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    /// 搜索 / 收藏 / 更多 图标行（图标 + 小字标签）
    private func iconRow(_ vod: Vod) -> some View {
        HStack(spacing: MBPlatform.isTV ? 80 : 44) {
            Button {
                showSearch = true
            } label: {
                iconLabel(icon: "magnifyingglass", title: "搜索")
            }
            .buttonStyle(.plain).mbFocus()
            Button {
                store.toggleFavorite(vod.saved(site: effectiveSite))
            } label: {
                iconLabel(icon: store.isFavorite(vod.saved(site: effectiveSite)) ? "heart.fill" : "heart",
                          title: store.isFavorite(vod.saved(site: effectiveSite)) ? "已收藏" : "收藏")
            }
            .buttonStyle(.plain).mbFocus()
            Menu {
                Button {
                    scrapeOn.toggle()
                    MetaMatch.setScrape(scrapeOn)
                    if scrapeOn { Task { await loadMeta(vod) } }
                    else { meta = DetailMeta(); castPeople = []; detailBackdrop = "" }
                } label: {
                    Label("元信息刮削：\(scrapeOn ? "开" : "关")",
                          systemImage: scrapeOn ? "checkmark.circle.fill" : "circle")
                }
                Button { showMetaMatch = true } label: {
                    Label("手动匹配元信息", systemImage: "wand.and.stars")
                }
                Button { showDownload = true } label: {
                    Label("下载剧集", systemImage: "arrow.down.circle")
                }
                #if !os(tvOS)
                Divider()
                Button {
                    UIPasteboard.general.string = displayName
                } label: {
                    Label("复制片名", systemImage: "doc.on.doc")
                }
                ShareLink(item: displayName) {
                    Label("分享片名", systemImage: "square.and.arrow.up")
                }
                #endif
            } label: {
                iconLabel(icon: "ellipsis", title: "更多")
            }
            .mbFocus()
        }
        .foregroundColor(.white)
    }

    private func iconLabel(icon: String, title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: MBPlatform.isTV ? 30 : 19, weight: .semibold))
            Text(title).font(.system(size: MBPlatform.isTV ? 18 : 11))
        }
        .frame(width: MBPlatform.isTV ? 92 : 56)
    }

    /// 演职人员横滑（MiraPlay 同款布局）：方形圆角大头像 88×88、
    /// 间距 12、左右边距 16，姓名 12pt + 角色名 11pt 小字。
    /// 数据三路兜底合并：刮削名单（豆瓣/TMDB，带头像角色名）为主，
    /// 源站 vod_actor/vod_director 独有的人补在后面；加载中先出
    /// 占位骨架，全部匹配不到也显示区块+手动匹配入口，不整块消失。
    /// 演职名单合并（普通函数：@ViewBuilder 里不许写 for 等控制流，
    /// CI run45 在此报 closure containing control flow statement）。
    private func mergedCastPeople(_ vod: Vod) -> [CastPerson] {
        func splitNames(_ raw: String) -> [String] {
            raw.components(separatedBy: CharacterSet(charactersIn: ",，、/"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.count <= 20 }
        }
        var people = castPeople
        var seen = Set(people.map { CastPhotos.norm($0.name) })
        for name in splitNames(vod.vodDirector) where seen.insert(CastPhotos.norm(name)).inserted {
            people.append(CastPerson(name: name, role: "导演", avatar: ""))
        }
        for name in splitNames(vod.vodActor) where seen.insert(CastPhotos.norm(name)).inserted {
            people.append(CastPerson(name: name, role: "演员", avatar: ""))
        }
        return people
    }

    @ViewBuilder
    private func castRow(_ vod: Vod) -> some View {
        let people = mergedCastPeople(vod)
        VStack(alignment: .leading, spacing: 12) {
            Text("演职人员").font(.system(size: MBPlatform.isTV ? 28 : 17, weight: .semibold)).foregroundColor(.white)
                .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
            if !people.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(people.prefix(30))) { person in
                            castCell(name: person.name, role: person.role,
                                     avatar: person.avatar,
                                     character: person.character)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity)
            } else if castLoading {
                // 加载占位：与真卡同尺寸的骨架，不闪跳
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(0..<5, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 6) {
                                Circle()
                                    .fill(Color.white.opacity(0.14))
                                    .frame(width: 72, height: 72)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.white.opacity(0.14))
                                    .frame(width: 52, height: 12)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.white.opacity(0.10))
                                    .frame(width: 38, height: 11)
                            }
                            .frame(width: 80)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 12) {
                    Text(scrapeOn ? "暂未匹配到演职人员" : "元信息刮削已关，源站未提供演职名单")
                        .font(.system(size: 13)).foregroundColor(.white.opacity(0.65))
                    Button("手动匹配") { showMetaMatch = true }
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.black)
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(Color.white, in: Capsule())
                }
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 圆头像+名字+角色名横滑，点进人物页；没图首字+按名取色底
    private func castCell(name: String, role: String, avatar: String = "",
                          character: String = "") -> some View {
        Button {
            selectedPerson = CastPerson(name: name, role: role,
                                        avatar: avatar, character: character)
        } label: {
            VStack(alignment: .center, spacing: 6) {
                PersonAvatar(name: name, avatar: avatar, size: MBPlatform.isTV ? 116 : 72)
                Text(name)
                    .font(.system(size: MBPlatform.isTV ? 19 : 12, weight: .medium)).foregroundColor(.white)
                    .lineLimit(1)
                    .frame(width: MBPlatform.isTV ? 128 : 80)
                Text(character.isEmpty ? role : character)
                    .font(.system(size: MBPlatform.isTV ? 17 : 11)).foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
                    .frame(width: MBPlatform.isTV ? 128 : 80)
            }
            .frame(width: MBPlatform.isTV ? 128 : 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).mbFocus()
    }

    // MARK: - 播放

    private func firstEpisode(_ vod: Vod) -> (line: (name: String, episodes: [Episode]), ep: Episode, index: Int)? {
        if effectiveSite.isSpider {
            // 猫爪站 token 无可播性可判，直接取第一条线路第一集
            guard let line = vod.lines.first, let ep = line.episodes.first else { return nil }
            return (line, ep, 0)
        }
        guard let first = vod.firstPlayable else { return nil }
        for line in vod.lines {
            if let i = line.episodes.firstIndex(where: { $0.name == first.name }) {
                return (line, line.episodes[i], i)
            }
        }
        guard let line = vod.lines.first, let ep = line.episodes.first else { return nil }
        return (line, ep, 0)
    }

    private func playFirst(_ vod: Vod) async {
        if !resumeEpisode.isEmpty {
            for line in vod.lines {
                if let i = line.episodes.firstIndex(where: { $0.name == resumeEpisode }) {
                    await play(vod, line: line, ep: line.episodes[i], epIndex: i)
                    return
                }
            }
        }
        guard let first = firstEpisode(vod) else { return }
        await play(vod, line: first.line, ep: first.ep, epIndex: first.index)
    }

    private func play(_ vod: Vod,
                      line: (name: String, episodes: [Episode]),
                      ep: Episode, epIndex: Int) async {
        if effectiveSite.isSpider {
            // 猫爪站：ep.url 是播放 token，先解析真实地址 + headers
            resolving = true
            do {
                let resolved = try await API.spiderPlay(site: effectiveSite, flag: line.name, id: ep.url)
                var it = PlayingItem(title: "\(vod.vodName) \(ep.name)",
                                     candidates: [(label: line.name, url: resolved.url)])
                it.headers = resolved.headers
                it.vodName = vod.vodName; it.episodeName = ep.name; it.episodeIndex = epIndex
                it.historyId = effectiveSite.key + vod.vodId
                it.lineName = line.name
                if ep.name == resumeEpisode { it.startPosition = resumePosition }
                // 播放器内选集的候选是 token、不能直播，猫爪站不提供；
                // 跨站兜底只用采集站（token 线路播不了）
                it.excludeSiteKey = effectiveSite.key
                it.fallbackSites = store.supportedSites.filter { !$0.isSpider }
                it.stills = meta.episodeStills
                it.poster = displayPic
                it.logo = meta.logo
                resolving = false
                playing = it
            } catch {
                resolving = false
                resolveError = "猫爪站解析失败：\(error.localizedDescription)"
            }
        } else {
            playing = makeItem(vod, name: ep.name, idx: epIndex, lineName: line.name)
        }
    }

    private func makeItem(_ vod: Vod, name: String, idx: Int, lineName: String = "") -> PlayingItem {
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
        it.historyId = effectiveSite.key + vod.vodId
        it.lineName = lineName
        if name == resumeEpisode { it.startPosition = resumePosition }
        // 选集入口：集数最多的一条线路的集名表，每集带各线路候选
        if let main = vod.lines.max(by: { $0.episodes.count < $1.episodes.count }) {
            it.episodes = main.episodes.enumerated().map { i, ep in
                EpisodeOption(name: ep.name,
                              candidates: vod.candidates(episodeName: ep.name, episodeIndex: i))
            }
        }
        it.excludeSiteKey = effectiveSite.key
        it.fallbackSites = store.supportedSites.filter { !$0.isSpider }
        it.stills = meta.episodeStills
        it.poster = displayPic
        it.logo = meta.logo
        return it
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// 手动匹配元信息弹窗（MiraPlay 同款）：搜片名、候选海报/年份/评分/
/// 主演/简介，点选应用并记住。
struct MetaMatchSheet: View {
    let initialKeyword: String
    var onPick: (MetaCandidate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""
    @State private var candidates: [MetaCandidate] = []
    @State private var searching = false
    @State private var searched = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    TextField("片名", text: $keyword)
                        .mbRoundedBorderField()
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    Button {
                        Task { await search() }
                    } label: {
                        Label("搜索", systemImage: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain).mbFocus()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                if searching {
                    ProgressView().padding(.top, 40)
                    Spacer()
                } else if candidates.isEmpty {
                    Text(searched ? "没搜到候选，换个片名试试" : "输入片名搜索元信息")
                        .font(.system(size: 13)).foregroundColor(.gray)
                        .padding(.top, 40)
                    Spacer()
                } else {
                    List(candidates) { c in
                        Button {
                            onPick(c)
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                RemoteImage(urlString: c.poster, placeholderIcon: false)
                                    .frame(width: 62, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(c.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(.black)
                                    Text([c.castLine, c.year].filter { !$0.isEmpty }
                                            .joined(separator: " · "))
                                        .font(.system(size: 12)).foregroundColor(.gray)
                                    if c.rating > 0 {
                                        Text("评分：\(String(format: "%.1f", c.rating))")
                                            .font(.system(size: 12)).foregroundColor(.gray)
                                    }
                                    if !c.overview.isEmpty {
                                        Text(c.overview)
                                            .font(.system(size: 12)).foregroundColor(.gray)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("匹配元信息")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.gray)
                }
            }
            .task {
                keyword = initialKeyword
                await search()
            }
        }
        .mbDetents([.large])
    }

    private func search() async {
        searching = true
        candidates = await MetaMatch.candidates(keyword: keyword)
        searching = false
        searched = true
    }
}

/// 剧集列表弹窗：剧照卡网格 + 正序/倒序切换
struct EpisodeGridSheet: View {
    let lineName: String
    let episodes: [Episode]
    let stills: [Int: String]
    let fallbackPic: String
    var onPick: (Episode, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reversed = false

    private var ordered: [(offset: Int, element: Episode)] {
        let list = Array(episodes.enumerated())
        return reversed ? list.reversed() : list
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16),
                                         count: MBPlatform.isTV ? 4 : 2),
                          spacing: 16) {
                    ForEach(ordered, id: \.offset) { epIndex, ep in
                        Button { onPick(ep, epIndex) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    RemoteImage(urlString: stills[epIndex] ?? fallbackPic,
                                                placeholderIcon: false)
                                        .frame(height: MBPlatform.isTV ? 180 : 96)
                                        .clipped()
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundColor(.white.opacity(0.92))
                                        .padding(7)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(ep.name)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.92))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                }
                .padding(16)
            }
            .background(Color.black)
            .navigationTitle(lineName.isEmpty ? "剧集列表" : lineName)
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopLeading) {
                    Button(reversed ? "倒序" : "正序") { reversed.toggle() }
                        .font(.system(size: 13))
                }
                ToolbarItem(placement: .mbTopTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.gray)
                }
            }
        }
        .mbDetents([.large])
    }
}

/// 下载剧集：直链 mp4/mov 真下载到 Documents/Downloads；
/// m3u8 是分片流、整集下载需逐片合并，暂不支持并明说。
struct DownloadSheet: View {
    let vod: Vod
    let site: Site
    let line: (name: String, episodes: [Episode])?
    @Environment(\.dismiss) private var dismiss
    @State private var states: [String: String] = [:]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let line, !line.episodes.isEmpty {
                        ForEach(Array(line.episodes.enumerated()), id: \.offset) { _, ep in
                            HStack {
                                Text(ep.name).font(.system(size: 13)).lineLimit(1)
                                Spacer()
                                if let state = states[ep.id] {
                                    Text(state).font(.system(size: 12)).foregroundColor(.gray)
                                } else {
                                    Button("下载") {
                                        Task { await download(ep) }
                                    }
                                    .font(.system(size: 13, weight: .semibold))
                                }
                            }
                        }
                    } else {
                        Text("暂无可下载剧集").font(.system(size: 13)).foregroundColor(.gray)
                    }
                } footer: {
                    Text(MBPlatform.isTV ? "Apple TV 版暂不支持下载剧集。" : "直链 mp4/mov 下载到本机；m3u8 分片流暂不支持整集下载。")
                        .font(.system(size: 11))
                }
            }
            .navigationTitle("下载剧集")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.gray)
                }
            }
        }
        .mbDetents([.medium, .large])
    }

    private func download(_ ep: Episode) async {
        if MBPlatform.isTV {
            states[ep.id] = "Apple TV 版暂不支持下载"
            return
        }
        states[ep.id] = "解析中…"
        do {
            var url = ep.url
            var headers: [String: String] = [:]
            if site.isSpider, let line {
                let resolved = try await API.spiderPlay(site: site, flag: line.name, id: ep.url)
                url = resolved.url
                headers = resolved.headers
            }
            let lower = url.lowercased()
            guard lower.contains(".mp4") || lower.contains(".mov") else {
                states[ep.id] = "m3u8 分片流不支持"
                return
            }
            states[ep.id] = "下载中…"
            let data = try await API.fetchData(url, timeout: 600, headers: headers)
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Downloads", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safeName = "\(vod.vodName)-\(ep.name)"
                .replacingOccurrences(of: "/", with: "-")
            let file = dir.appendingPathComponent(safeName + (lower.contains(".mov") ? ".mov" : ".mp4"))
            try data.write(to: file)
            states[ep.id] = "已下载 \(data.count / 1024 / 1024)MB"
        } catch {
            states[ep.id] = "失败：\(error.localizedDescription)"
        }
    }
}

/// 网速探针：收到 64KB 即取消，返回实际字节数
final class SpeedProbe: NSObject, URLSessionDataDelegate {
    private var received = 0
    private var continuation: CheckedContinuation<Int, Never>?
    private var session: URLSession?

    static func run(_ req: URLRequest) async -> Int {
        let probe = SpeedProbe()
        return await withCheckedContinuation { cont in
            probe.continuation = cont
            let session = URLSession(configuration: .ephemeral, delegate: probe, delegateQueue: nil)
            probe.session = session
            session.dataTask(with: req).resume()
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { probe.finish() }
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received += data.count
        if received >= 65536 { finish() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish()
    }
    private func finish() {
        guard let cont = continuation else { return }
        continuation = nil
        session?.invalidateAndCancel()
        cont.resume(returning: received)
    }
}

/// 字幕菜单：开关/样式设置/导入 srt·vtt（真解析显示）/在线搜索入口
struct SubtitleSheet: View {
    @Binding var subtitleOn: Bool
    var onImport: ([(start: Double, end: Double, text: String)]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var keyword = ""
    @State private var message = ""
    @AppStorage("ps_subFontSize") private var subFontSize = 16.0
    @AppStorage("ps_subBottom") private var subBottom = 10.0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("显示字幕", isOn: $subtitleOn)
                    HStack {
                        Text("字体大小")
                        Spacer()
                        Text("\(Int(subFontSize))").monospacedDigit()
                        MBStepper(value: $subFontSize, range: 10...28, step: 1)
                    }
                    HStack {
                        Text("底部距离")
                        Spacer()
                        Text("\(Int(subBottom))").monospacedDigit()
                        MBStepper(value: $subBottom, range: 0...80, step: 2)
                    }
                } footer: {
                    Text("内嵌字幕轨由 KSPlayer 渲染；导入的 srt/vtt 由本机解析显示。")
                        .font(.system(size: 11))
                }
                Section("导入字幕") {
                    if MBPlatform.isTV {
                        Text("Apple TV 版暂不支持文件导入字幕（内嵌字幕轨照常）")
                            .font(.system(size: 13)).foregroundColor(.gray)
                    } else {
                        Button {
                            showImporter = true
                        } label: {
                            Label("从文件导入 srt / vtt", systemImage: "doc.badge.plus")
                        }
                    }
                    if !message.isEmpty {
                        Text(message).font(.system(size: 12)).foregroundColor(.gray)
                    }
                }
                Section("搜索字幕") {
                    HStack {
                        TextField("片名", text: $keyword).mbRoundedBorderField()
                        if let url = searchURL {
                            #if os(tvOS)
                            Text(url.absoluteString)
                                .font(.system(size: 13)).foregroundColor(.gray)
                                .lineLimit(1).truncationMode(.middle)
                            #else
                            Link("搜索", destination: url)
                                .font(.system(size: 14, weight: .semibold))
                            #endif
                        }
                    }
                    Text("打开字幕站搜索页，下载 srt 后用上方导入。")
                        .font(.system(size: 11)).foregroundColor(.gray)
                }
            }
            .navigationTitle("字幕")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.gray)
                }
            }
            .onChange(of: subFontSize) { _ in PlayerSettings.applySubtitleStyle() }
            .onChange(of: subBottom) { _ in PlayerSettings.applySubtitleStyle() }
            #if !os(tvOS)
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.plainText, .data]) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let text = try? String(contentsOf: url, encoding: .utf8) {
                        let subs = Self.parse(text)
                        if subs.isEmpty {
                            message = "没解析出字幕条目（仅支持 srt/vtt）"
                        } else {
                            onImport(subs)
                            message = "已导入 \(subs.count) 条字幕"
                        }
                    } else {
                        message = "读取文件失败"
                    }
                case .failure(let error):
                    message = "导入失败：\(error.localizedDescription)"
                }
            }
            #endif
        }
        .mbDetents([.medium, .large])
    }

    private var searchURL: URL? {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty,
              let enc = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return nil }
        return URL(string: "https://subhd.tv/search/\(enc)")
    }

    static func parse(_ text: String) -> [(start: Double, end: Double, text: String)] {
        var out: [(Double, Double, String)] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let timeIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIdx].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = timestamp(parts[0]), let end = timestamp(parts[1])
            else { continue }
            let body = lines[(timeIdx + 1)...].joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !body.isEmpty { out.append((start, end, body)) }
        }
        return out
    }

    private static func timestamp(_ raw: String) -> Double? {
        let t = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: " ").first ?? ""
        let parts = t.components(separatedBy: ":")
        guard parts.count >= 2 else { return nil }
        let nums = parts.map { Double($0) ?? -1 }
        guard nums.allSatisfy({ $0 >= 0 }) else { return nil }
        if nums.count == 3 { return nums[0] * 3600 + nums[1] * 60 + nums[2] }
        return nums[0] * 60 + nums[1]
    }
}

/// 片头片尾设置（播放页内）：跳过秒数，0 关闭
struct SkipSettingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ps_skipIntro") private var skipIntro = 0.0
    @AppStorage("ps_skipOutro") private var skipOutro = 0.0
    var body: some View {
        NavigationStack {
            List {
                HStack {
                    Text("跳过片头")
                    Spacer()
                    Text("\(Int(skipIntro))秒").monospacedDigit()
                    MBStepper(value: $skipIntro, range: 0...300, step: 5)
                }
                HStack {
                    Text("跳过片尾")
                    Spacer()
                    Text("\(Int(skipOutro))秒").monospacedDigit()
                    MBStepper(value: $skipOutro, range: 0...300, step: 5)
                }
            }
            .navigationTitle("片头片尾")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.gray)
                }
            }
        }
        .mbDetents([.medium])
    }
}


/// 人物圆头像：有图用图，没图首字+按名稳定取色底（同名同色）
struct PersonAvatar: View {
    let name: String
    var avatar: String = ""
    var size: CGFloat = 72
    static let palette: [Color] = [
        Color(red: 0.85, green: 0.36, blue: 0.25), Color(red: 0.16, green: 0.55, blue: 0.85),
        Color(red: 0.18, green: 0.68, blue: 0.45), Color(red: 0.55, green: 0.36, blue: 0.85),
        Color(red: 0.90, green: 0.58, blue: 0.15), Color(red: 0.85, green: 0.30, blue: 0.55),
        Color(red: 0.15, green: 0.65, blue: 0.70), Color(red: 0.45, green: 0.52, blue: 0.20),
    ]
    static func color(for name: String) -> Color {
        var h = 0
        for u in name.unicodeScalars { h = (h &* 31 &+ Int(u.value)) & 0x7fffffff }
        return palette[h % palette.count]
    }
    var body: some View {
        ZStack {
            Circle().fill(Self.color(for: name))
            if avatar.isEmpty {
                Text(String(name.prefix(1)))
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundColor(.white)
            } else {
                RemoteImage(urlString: avatar, placeholderIcon: false)
                    .frame(width: size, height: size)
                    .clipped()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
    }
}

/// 人物页：大圆头像+名字+角色，可搜其作品（全站搜索）
struct PersonSheet: View {
    let person: CastPerson
    var workTitle: String = ""
    @Environment(\.dismiss) private var dismiss
    @State private var showWorks = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                PersonAvatar(name: person.name, avatar: person.avatar, size: 112)
                    .padding(.top, 28)
                Text(person.name)
                    .font(.system(size: 22, weight: .bold))
                Text(person.character.isEmpty ? person.role
                     : "\(person.role) · 饰 \(person.character)")
                    .font(.subheadline).foregroundColor(.gray)
                if !workTitle.isEmpty {
                    Text("出演《\(workTitle)》")
                        .font(.footnote).foregroundColor(.gray)
                }
                Button {
                    showWorks = true
                } label: {
                    Label("搜索 TA 的作品", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(Color.miraBlue, in: Capsule())
                }
                .buttonStyle(.plain).mbFocus()
                .padding(.top, 8)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .navigationTitle("人物").mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showWorks) {
                SearchView(initialKeyword: person.name)
            }
        }
        .mbDetents([.medium, .large])
    }
}
