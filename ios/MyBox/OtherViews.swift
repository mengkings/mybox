import SwiftUI

// MARK: - 直播（浅色列表）

struct LiveView: View {
    @EnvironmentObject var store: Store
    @State private var channels: [LiveChannel] = []
    @State private var loading = false
    @State private var error: String?
    @State private var playing: PlayingItem?
    @State private var sourceIndex: [String: Int] = [:]
    @State private var selectedGroup = "全部"
    @State private var keyword = ""

    /// 分类顺序：常用类靠前，其余按源里出现顺序
    var groupNames: [String] {
        let pref = ["央视", "卫视", "体育", "地方", "电影", "少儿", "纪录", "新闻", "音乐", "港澳台", "国际", "其他"]
        var seen: [String] = []
        for ch in channels where !seen.contains(ch.group) { seen.append(ch.group) }
        return seen.sorted {
            (pref.firstIndex(of: $0) ?? 99) < (pref.firstIndex(of: $1) ?? 99)
        }
    }

    var filtered: [LiveChannel] {
        channels.filter { ch in
            (selectedGroup == "全部" || ch.group == selectedGroup)
                && (keyword.isEmpty || ch.name.localizedCaseInsensitiveContains(keyword))
        }
    }

    var groups: [(String, [LiveChannel])] {
        groupNames.compactMap { g in
            let list = filtered.filter { $0.group == g }
            return list.isEmpty ? nil : (g, list)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !channels.isEmpty {
                    // 分类栏：横滑胶囊，点选只看该类，不用一直往下拉
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["全部"] + groupNames, id: \.self) { g in
                                Button(g) { selectedGroup = g }
                                    .font(.system(size: MBPlatform.isTV ? 23 : 14, weight: .semibold))
                                    .foregroundColor(selectedGroup == g ? .white : .black)
                                    .padding(.horizontal, MBPlatform.isTV ? 24 : 14)
                                    .padding(.vertical, MBPlatform.isTV ? 12 : 7)
                                    .background(selectedGroup == g ? Color.miraBlue : Color.white,
                                                in: Capsule())
                                    .buttonStyle(.plain).mbFocus()
                            }
                        }
                        .padding(.horizontal, MBPlatform.isTV ? 64 : 16).padding(.vertical, 10)
                    }
                    .mbFocusSection()
                }
                Group {
                    if store.effectiveLiveURL.isEmpty {
                        Text("先在首页填源地址，直播会随源带入；或到「设置」单独填直播地址")
                            .foregroundColor(.gray).padding()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if loading && channels.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error, channels.isEmpty {
                        VStack(spacing: 12) {
                            Text(error).foregroundColor(.red)
                            Button("重试") { Task { await load() } }
                                .foregroundColor(.miraBlue)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if filtered.isEmpty {
                        Text("没有匹配的频道")
                            .foregroundColor(.gray)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(groups, id: \.0) { group, list in
                                Section {
                                    ForEach(list) { ch in
                                        HStack {
                                            Button {
                                                let idx = min(sourceIndex[ch.id] ?? 0, max(ch.urls.count - 1, 0))
                                                let rotated = Array(ch.urls[idx...]) + Array(ch.urls[..<idx])
                                                var it = PlayingItem(
                                                    title: ch.name,
                                                    candidates: rotated.enumerated().map { (label: "源\($0.offset + 1)", url: $0.element) })
                                                it.isLive = true
                                                playing = it
                                            } label: {
                                                HStack(spacing: 12) {
                                                    ChannelLogo(channel: ch)
                                                    Text(ch.name).foregroundColor(.black)
                                                    Spacer()
                                                    Text("\(ch.urls.count) 源")
                                                        .font(.caption).foregroundColor(.gray)
                                                }
                                            }
                                            .buttonStyle(.plain).mbFocus()
                                            if ch.urls.count > 1 {
                                                Button("换源") {
                                                    let cur = sourceIndex[ch.id] ?? 0
                                                    sourceIndex[ch.id] = (cur + 1) % ch.urls.count
                                                }
                                                .font(.caption)
                                                .foregroundColor(.miraBlue)
                                                .padding(.horizontal, 10).padding(.vertical, 5)
                                                .background(Color.black.opacity(0.06), in: Capsule())
                                                .buttonStyle(.plain).mbFocus()
                                            }
                                        }
                                    }
                                } header: {
                                    Text("\(group)（\(list.count)）")
                                }
                            }
                            Color.clear.frame(height: 90)
                                .listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .background(Color.miraBackground)
            .navigationTitle("直播")
            .searchable(text: $keyword, prompt: "搜频道，如 CCTV5 / 湖南")
            .task(id: store.effectiveLiveURL) {
                if !store.effectiveLiveURL.isEmpty { await load() }
            }
            .mbRefreshable { await load() }
            .fullScreenCover(item: $playing) { item in
                PlayerScreen(item: item) { playing = nil }
            }
        }
    }

    private func load() async {
        guard !store.effectiveLiveURL.isEmpty else { return }
        loading = true
        error = nil
        do {
            channels = try await API.loadLive(store.effectiveLiveURL)
            if selectedGroup != "全部", !groupNames.contains(selectedGroup) {
                selectedGroup = "全部"
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// 台标：有图显示图（白底圆角），查不到/加载失败显示首字徽章。
/// 台标图本身带台名小字，显示区放大到 68×42、内边距压到 1，
/// 名字才看得清（1.9.0 的 44×32 太小）。
private struct ChannelLogo: View {
    let channel: LiveChannel
    @State private var failed = false

    var body: some View {
        Group {
            if !channel.logo.isEmpty, !failed {
                RemoteImage(urlString: channel.logo, placeholderIcon: false,
                            contentMode: .fit) { failed = true }
                    .padding(1)
            } else {
                Text(String(channel.name.prefix(2)))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.miraBlue)
            }
        }
        .frame(width: MBPlatform.isTV ? 118 : 68, height: MBPlatform.isTV ? 72 : 42)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .stroke(Color.black.opacity(0.07), lineWidth: 0.5))
    }
}

// MARK: - 搜索（MiraPlay 风：左侧站点栏 + 右侧 2 列海报网格）

/// 以 sheet 打开（首页顶部搜索钮 / 详情搜索图标），带关闭钮。
/// 搜全部启用站（3.0.0 起不再只搜前 12 站）：16 并发滑动窗口限流，
/// 结果渐进追加、左侧计数实时更新；左侧栏「全部（已完成/总数）」
/// 蓝底白字（同 MiraPlay 的 83/95），站点名 + 橙色计数胶囊，
/// 点选过滤；右侧卡片右上橙色站点名徽章。
struct SearchView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var keyword: String
    @State private var results: [(Site, Vod, Bool)] = []  // Bool=相近词扩搜结果
    @State private var searching = false
    @State private var searched = false
    /// 本次搜索总站数 / 已完成站数（左侧「全部（x/95）」实时更新）
    @State private var totalSiteCount = 0
    @State private var completedSiteCount = 0
    /// 搜索代次：换词重搜/关页面时旧搜索结果作废，不串结果
    @State private var searchGeneration = 0
    /// nil = 全部
    @State private var selectedSiteKey: String? = nil
    @State private var showSiteFilter = false
    @FocusState private var fieldFocused: Bool
    /// 结果网格滚动位置（进详情返回后保持原摆放，不跳回顶部）
    @State private var gridScrollID: String? = nil

    init(initialKeyword: String = "") {
        _keyword = State(initialValue: initialKeyword)
    }

    private var siteCounts: [(site: Site, count: Int)] {
        var order: [String] = []
        var map: [String: (Site, Int)] = [:]
        for (site, _, _) in results {
            if map[site.key] == nil { order.append(site.key) }
            map[site.key] = (site, (map[site.key]?.1 ?? 0) + 1)
        }
        return order.compactMap { map[$0] }
            .map { (site: $0.0, count: $0.1) }
            .sorted { $0.count > $1.count }
    }

    private var filtered: [(Site, Vod, Bool)] {
        guard let key = selectedSiteKey else { return results }
        return results.filter { $0.0.key == key }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                if searching, totalSiteCount > 0 {
                    ProgressView(value: Double(completedSiteCount),
                                 total: Double(totalSiteCount))
                        .progressViewStyle(.linear)
                        .tint(.miraBlue)
                }
                Divider()
                if searching && results.isEmpty {
                    ProgressView()
                        .mbControlLarge()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if results.isEmpty {
                    if searched {
                        Text("没搜到，换个片名试试")
                            .foregroundColor(.gray)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        historySection
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        siteSidebar
                        Divider()
                        resultGrid
                    }
                }
            }
            .background(Color.white)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSiteFilter) {
                SearchSiteFilterView()
            }
            // 不在 onDisappear 作废搜索：点影片进详情时本页也会消失，
            // 作废会让返回后结果/进度对不上；换词重搜靠代次防串结果。
            .onAppear {
                if !keyword.trimmingCharacters(in: .whitespaces).isEmpty, !searched {
                    Task { await search() }
                } else if !searched, !MBPlatform.isTV {
                    fieldFocused = true
                }
                // 已搜过（从详情返回）：保持结果/滚动/选中站原样，键盘不弹
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain).mbFocus()
            .accessibilityLabel("关闭搜索")
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundColor(.gray)
                TextField("片名", text: $keyword)
                    .autocapitalization(.none)
                    .submitLabel(.search)
                    .focused($fieldFocused)
                    .onSubmit {
                        fieldFocused = false
                        Task { await search() }
                    }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                    }
                    .buttonStyle(.plain).mbFocus()
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.black.opacity(0.06), in: Capsule())
            Button("搜索") {
                fieldFocused = false
                Task { await search() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.miraBlue)
            .buttonStyle(.plain).mbFocus()
            Button {
                fieldFocused = false
                showSiteFilter = true
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.black)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain).mbFocus()
            .accessibilityLabel("筛选站源")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }


    /// 搜索历史胶囊（MiraPlay 风）：点胶囊直接搜，右上角垃圾桶清空
    private var historySection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("搜索历史")
                        .font(.headline).foregroundColor(.black)
                    Spacer()
                    if !store.searchHistory.isEmpty {
                        Button {
                            store.clearSearchHistory()
                        } label: {
                            Image(systemName: "trash").foregroundColor(.gray)
                        }
                        .buttonStyle(.plain).mbFocus()
                        .accessibilityLabel("清空搜索历史")
                    }
                }
                if store.searchHistory.isEmpty {
                    Text(MBPlatform.isTV ? "搜全部采集站，右上角可筛选站源（猫爪站 TV 版暂不支持）" : "搜全部站点（采集站 + 猫爪站），右上角可筛选站源")
                        .font(.subheadline).foregroundColor(.gray)
                } else {
                    FlowLayout(spacing: 10) {
                        ForEach(store.searchHistory, id: \.self) { item in
                            Button {
                                keyword = item
                                fieldFocused = false
                                Task { await search() }
                            } label: {
                                Text(item)
                                    .font(.subheadline).foregroundColor(.black)
                                    .lineLimit(1)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(Color.black.opacity(0.05), in: Capsule())
                            }
                            .buttonStyle(.plain).mbFocus()
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var siteSidebar: some View {
        ScrollView {
            VStack(spacing: 6) {
                Button {
                    selectedSiteKey = nil
                } label: {
                    Text("全部（\(completedSiteCount)/\(totalSiteCount)）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(selectedSiteKey == nil ? .white : .black)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selectedSiteKey == nil ? Color.miraBlue : Color.black.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain).mbFocus()
                ForEach(siteCounts, id: \.site.key) { entry in
                    Button {
                        selectedSiteKey = entry.site.key
                    } label: {
                        HStack(spacing: 4) {
                            Text(entry.site.cleanName)
                                .font(.system(size: MBPlatform.isTV ? 21 : 13, weight: selectedSiteKey == entry.site.key ? .bold : .regular))
                                .foregroundColor(selectedSiteKey == entry.site.key ? .miraBlue : .black)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .truncationMode(.tail)
                            Spacer(minLength: 2)
                            Text("\(entry.count)")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.miraOrange, in: Capsule())
                        }
                        .padding(.horizontal, 8).padding(.vertical, 9)
                        .background(selectedSiteKey == entry.site.key
                                        ? Color.miraBlue.opacity(0.1) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain).mbFocus()
                }
            }
            .padding(8)
        }
        .mbScrollDismissKeyboard()
        .frame(width: MBPlatform.isTV ? 300 : 134)
    }

    private var resultGrid: some View {
        // iOS 左栏 134 + 2 列；iOS 排版不变。tvOS 左栏 300 + 5 列，海报更大
        let sidebarW: CGFloat = MBPlatform.isTV ? 300 : 134
        let columns = MBPlatform.isTV ? 5 : 2
        let cardWidth = MBPlatform.isTV
            ? (UIScreen.main.bounds.width - sidebarW - 48 - 24 * 4) / 5
            : (UIScreen.main.bounds.width - 134 - 34) / 2
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth),
                                                         spacing: MBPlatform.isTV ? 24 : 10),
                                     count: columns),
                      spacing: MBPlatform.isTV ? 32 : 16) {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, pair in
                    NavigationLink {
                        DetailView(site: pair.0, vodId: pair.1.vodId, vodName: pair.1.vodName,
                                   fallbackPic: pair.1.vodPic, fallbackYear: pair.1.vodYear)
                    } label: {
                        PosterCard(vod: pair.1, width: cardWidth, showRating: false)
                            .overlay(alignment: .topLeading) {
                                if pair.2 {
                                    Text("相近")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 3)
                                        .background(Color.gray, in: RoundedRectangle(cornerRadius: 5))
                                        .padding(6)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                Text(pair.0.cleanName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Color.miraOrange,
                                                in: RoundedRectangle(cornerRadius: 5))
                                    .padding(6)
                            }
                    }
                    .buttonStyle(.plain).mbFocus()
                    .id(pair.0.key + "|" + pair.1.vodId)
                }
            }
            .padding(MBPlatform.isTV ? 24 : 12)
            .scrollTargetLayout()
        }
        .scrollPosition(id: $gridScrollID, anchor: .top)
        .mbScrollDismissKeyboard()
        .frame(maxWidth: .infinity)
    }

    /// 单站搜索带 20 秒超时竞速：慢站/死站超时直接放弃（取消请求），
    /// 不拖住全场；失败/超时都返回空，不报错。
    private static func searchOne(site: Site, keyword: String) async -> [Vod] {
        await withTaskGroup(of: [Vod]?.self) { group in
            group.addTask { try? await API.search(site: site, keyword: keyword) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                return nil
            }
            var out: [Vod] = []
            for await r in group {
                if let r { out = r }
                group.cancelAll()
                break
            }
            return out
        }
    }

    /// 相近词：去标点空格、去常见后缀、子串（去尾字），精确词结果少时扩搜
    private static func similarKeywords(_ kw: String) -> [String] {
        var out: [String] = []
        let stripped = kw.components(separatedBy: CharacterSet.punctuationCharacters.union(.whitespaces)).joined()
        if stripped != kw, stripped.count >= 2 { out.append(stripped) }
        for suffix in ["第一季", "第二季", "第三季", "全集", "电影版", "剧场版"] where kw.hasSuffix(suffix) {
            let base = String(kw.dropLast(suffix.count))
            if base.count >= 2 { out.append(base) }
        }
        if kw.count >= 3 { out.append(String(kw.dropLast())) }
        if kw.count >= 4 { out.append(String(kw.dropFirst())) }
        return out.filter { $0 != kw }
    }

    @MainActor
    private func search() async {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        // 搜索开始键盘自动收缩（MiraPlay 同款），结果区完整露出
        fieldFocused = false
        gridScrollID = nil
        searchGeneration += 1
        let generation = searchGeneration
        searching = true
        searched = true
        results = []
        selectedSiteKey = nil
        store.addSearchHistory(kw)
        let sites = store.searchSites
        totalSiteCount = sites.count
        completedSiteCount = 0
        var seen = Set<String>()

        // 一轮全站搜索：16 并发滑动窗口，结果逐站立即上屏。
        // 旧版 search() 不在 MainActor，@State 在后台线程改，SwiftUI
        // 不保证刷新——已完成 48/93 仍空白就是这么来的；整函数标
        // @MainActor 后每站回来都触发重绘，边搜边出真生效。
        func runPass(keyword: String, expanded: Bool) async {
            completedSiteCount = 0
            let maxConcurrent = 24
            await withTaskGroup(of: (Site, [Vod]).self) { group in
                var index = 0
                func addNext() {
                    guard index < sites.count else { return }
                    let site = sites[index]
                    index += 1
                    group.addTask { (site, await Self.searchOne(site: site, keyword: keyword)) }
                }
                for _ in 0..<min(maxConcurrent, sites.count) { addNext() }
                for await (site, vods) in group {
                    guard generation == searchGeneration else {
                        group.cancelAll()
                        break
                    }
                    completedSiteCount += 1
                    var fresh: [(Site, Vod, Bool)] = []
                    for vod in vods.prefix(100) {
                        let key = "\(site.key)|\(vod.vodId)"
                        if seen.insert(key).inserted {
                            fresh.append((site, vod, expanded))
                        }
                    }
                    if !fresh.isEmpty {
                        results = results + fresh
                        RemoteImage.prefetch(fresh.map { $0.1.vodPic })
                    }
                    addNext()
                }
            }
        }

        await runPass(keyword: kw, expanded: false)
        // 精确词结果少（<20）自动扩搜相近词，结果带「相近」标注
        if generation == searchGeneration, results.count < 20 {
            for alt in Self.similarKeywords(kw).prefix(2) {
                guard generation == searchGeneration else { break }
                await runPass(keyword: alt, expanded: true)
                if results.count >= 60 { break }
            }
        }
        if generation == searchGeneration { searching = false }
    }
}

// MARK: - 追剧（收藏 + 历史，浅色海报网格）

struct FavoritesView: View {
    @EnvironmentObject var store: Store
    /// 从设置页推入时为 true（复用外层导航栈，避免双导航栏）；底栏 tab 时自带导航栈
    var embedded: Bool = false
    @State private var segment = 1
    @State private var selecting = false
    @State private var selected: Set<String> = []

    private var items: [SavedItem] {
        segment == 0 ? store.favorites : store.history
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
            VStack(spacing: 14) {
                // MiraPlay 追剧页一比一：左玻璃胶囊「播放历史」
                // （点按切收藏），右胶囊「多选」。
                HStack {
                    Button {
                        segment = segment == 1 ? 0 : 1
                        selecting = false; selected = []
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: segment == 1 ? "clock" : "heart.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(.miraBlue)
                            Text(segment == 1 ? "播放历史" : "我的收藏")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(.black)
                        }
                        .padding(.horizontal, 16).frame(height: 48)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
                    }
                    .buttonStyle(.plain).mbFocus()
                    Spacer()
                    if segment == 1, !store.history.isEmpty {
                        if selecting {
                            Button("删除所选(\(selected.count))", role: .destructive) {
                                store.removeHistory(ids: selected)
                                selected = []; selecting = false
                            }
                            .font(.subheadline).disabled(selected.isEmpty)
                            Button("完成") { selecting = false; selected = [] }
                                .font(.subheadline)
                        } else {
                            Button {
                                selecting = true
                            } label: {
                                Text("多选")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 20).frame(height: 48)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
                            }
                            .buttonStyle(.plain).mbFocus()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if items.isEmpty {
                    Text(segment == 0 ? "暂无收藏，详情页点「收藏」加入" : "暂无观看历史")
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if segment == 1 {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(store.history) { item in historyRow(item) }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 40)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(PosterCard.gridWidth),
                                                                     spacing: MBPlatform.isTV ? 24 : 12),
                                                 count: MBPlatform.isTV ? 6 : 3),
                                  spacing: MBPlatform.isTV ? 32 : 18) {
                            ForEach(items) { item in
                                savedCard(item)
                            }
                        }
                        .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
                        .padding(.bottom, 40)
                    }
                }
            }
            .background(Color.white)
            .toolbar(embedded ? .automatic : .hidden, for: .navigationBar)
    }

    private func fmtTime(_ s: Double?) -> String {
        guard let s, s > 0 else { return "--:--" }
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
                         : String(format: "%02d:%02d", t / 60, t % 60)
    }

    @ViewBuilder
    private func historyRow(_ item: SavedItem) -> some View {
        let site = store.allSupportedSites.first(where: { $0.key == item.siteKey })
        // 整行可聚焦：tvOS 遥控器靠它进详情/多选；iOS 点按行为与原来一致
        Group {
            if selecting {
                Button {
                    if selected.contains(item.id) { selected.remove(item.id) }
                    else { selected.insert(item.id) }
                } label: { historyRowContent(item) }
                .buttonStyle(.plain).mbFocus(scale: 1.02)
            } else if let site {
                NavigationLink {
                    DetailView(site: site, vodId: item.vodId, vodName: item.vodName,
                               fallbackPic: item.vodPic,
                               autoplay: true,
                               resumeEpisode: item.episodeName ?? "",
                               resumePosition: item.position ?? 0)
                } label: { historyRowContent(item) }
                .buttonStyle(.plain).mbFocus(scale: 1.02)
            } else {
                historyRowContent(item)
            }
        }
    }

    private func historyRowContent(_ item: SavedItem) -> some View {
        let site = store.allSupportedSites.first(where: { $0.key == item.siteKey })
        return HStack(alignment: .top, spacing: 14) {
            if selecting {
                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(selected.contains(item.id) ? .miraBlue : .gray)
                    .padding(.top, 40)
            }
            ZStack(alignment: .topTrailing) {
                RemoteImage(urlString: item.vodPic)
                    .frame(width: MBPlatform.isTV ? 150 : 92, height: MBPlatform.isTV ? 212 : 130).clipped()
                if !item.remarks.isEmpty {
                    Text(item.remarks)
                        .font(.caption2.weight(.bold)).foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.miraOrange, in: RoundedRectangle(cornerRadius: 5))
                        .padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.vodName).font(.system(size: 18, weight: .semibold)).foregroundColor(.black).lineLimit(1)
                Text("站源：\(item.siteName)").font(.subheadline).foregroundColor(.gray)
                if let line = item.lineName, !line.isEmpty {
                    Text("线路：\(line)").font(.subheadline).foregroundColor(.gray)
                }
                if let ep = item.episodeName, !ep.isEmpty {
                    Text("剧集：\(ep)").font(.subheadline).foregroundColor(.gray).lineLimit(2)
                }
                Text("观看至：\(fmtTime(item.position))").font(.subheadline).foregroundColor(.gray)
                Text("总时长：\(fmtTime(item.duration))").font(.subheadline).foregroundColor(.gray)
                if site == nil {
                    Text("站点不在当前源").font(.caption.weight(.bold)).foregroundColor(.miraOrange)
                }
            }
            Spacer()
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func savedCard(_ item: SavedItem) -> some View {
        if let site = store.allSupportedSites.first(where: { $0.key == item.siteKey }) {
            NavigationLink {
                DetailView(site: site, vodId: item.vodId, vodName: item.vodName,
                           fallbackPic: item.vodPic)
            } label: {
                SavedPosterCard(item: item)
            }
            .buttonStyle(.plain).mbFocus()
        } else {
            SavedPosterCard(item: item)
                .opacity(0.45)
                .overlay(alignment: .top) {
                    Text("站点不在当前源")
                        .font(.caption2.weight(.bold)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.black.opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 5))
                        .padding(.top, 6)
                }
        }
    }
}

struct SavedPosterCard: View {
    let item: SavedItem
    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            RemoteImage(urlString: item.vodPic)
                .frame(width: PosterCard.gridWidth, height: PosterCard.gridWidth * 1.42)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.vodName)
                .font(.subheadline.weight(.medium)).foregroundColor(.black)
                .multilineTextAlignment(.center).lineLimit(1)
                .frame(width: PosterCard.gridWidth)
            Text([item.siteName, item.remarks].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray)
                .multilineTextAlignment(.center).lineLimit(1)
                .frame(width: PosterCard.gridWidth)
        }
        .frame(width: PosterCard.gridWidth)
    }
}

// MARK: - 设置（浅色分组白卡）

struct MineView: View {
    @EnvironmentObject var store: Store
    @State private var liveInput = ""
    @State private var showSourceSettings = false
    @State private var showTMDBSettings = false
    @State private var showEngineLog = false
    @State private var showConfigCenter = false
    @State private var versionTapCount = 0
    @State private var lastVersionTap: Date?

    private var currentSourceName: String {
        if store.configURL.isEmpty { return "未设置" }
        if let hit = store.sourceHistory.first(where: { $0.url == store.configURL }) {
            return hit.name
        }
        return EmptySourceView.defaultName(for: store.configURL)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // MiraPlay 设置页一比一：顶部白胶囊卡 + 分组大圆角白卡
                    HStack(spacing: 8) {
                        Image(systemName: "crown.fill")
                            .font(.title3).foregroundColor(.miraBlue)
                        Text("mybox").font(.system(size: 19, weight: .semibold))
                            .foregroundColor(.black)
                        Spacer()
                        Text(appVersion).foregroundColor(.gray)
                    }
                    .padding(.horizontal, 18).frame(height: 58)
                    .background(Color.white, in: Capsule())
                    .shadow(color: .black.opacity(0.05), radius: 8, y: 2)

                    sectionTitle("源地址")
                    card {
                        Button {
                            showSourceSettings = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.rectangle.fill")
                                    .font(.title3).foregroundColor(.miraBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(currentSourceName)
                                        .font(.body.weight(.medium)).foregroundColor(.miraBlue)
                                        .lineLimit(1)
                                    Text(store.configURL.isEmpty ? "点按设置视频源" : store.configURL)
                                        .font(.caption).foregroundColor(.gray)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                if store.loadingConfig {
                                    ProgressView()
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.gray)
                                }
                            }
                            .padding(16)
                        }
                        .buttonStyle(.plain).mbFocus()
                        if let e = store.configError {
                            Divider().padding(.leading, 16)
                            Text(e).foregroundColor(.red).font(.footnote)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        Divider().padding(.leading, 16)
                        Text(MBPlatform.isTV
                             ? "可用站点 \(store.supportedSites.count) 个（采集站）"
                                + (store.unsupportedCount > 0 ? "，另有 \(store.unsupportedCount) 个 Apple TV 不支持（猫爪/JAR 站）" : "")
                             : "可用站点 \(store.supportedSites.count) 个（采集站 + 猫爪站）"
                                + (store.unsupportedCount > 0 ? "，另有 \(store.unsupportedCount) 个 iOS 不支持" : ""))
                            .font(.footnote).foregroundColor(.gray)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                    }

                    sectionTitle("首页")
                    card {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("https://…/live.txt 或 .m3u（留空用视频源自带）", text: $liveInput)
                                .autocapitalization(.none).mbURLKeyboard()
                                .foregroundColor(.black)
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(Color.black.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 10))
                            HStack {
                                Text(store.effectiveLiveURL.isEmpty
                                     ? "当前无直播源" : "当前：\(store.effectiveLiveURL)")
                                    .font(.caption).foregroundColor(.gray)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("保存") {
                                    store.liveURL = liveInput.trimmingCharacters(in: .whitespaces)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.miraBlue)
                                .buttonStyle(.plain).mbFocus()
                            }
                        }
                        .padding(16)
                    }

                    sectionTitle("播放")
                    card {
                        NavigationLink {
                            PlayerSettingsHomeView()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill")
                                    .font(.title3).foregroundColor(.miraBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("播放器设置")
                                        .font(.body.weight(.medium)).foregroundColor(.black)
                                    Text("KSPlayer · 播放界面 · 播放控制")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.gray)
                            }
                            .padding(16)
                        }
                        .buttonStyle(.plain).mbFocus()
                    }

                    sectionTitle("配置")
                    card {
                        Button { showConfigCenter = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "gearshape.2")
                                    .font(.title3).foregroundColor(.miraBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("配置中心").font(.body.weight(.medium)).foregroundColor(.black)
                                    Text("登录网盘 · 站源/网盘开关 · 同步备份")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold)).foregroundColor(.gray)
                            }.padding(16)
                        }.buttonStyle(.plain).mbFocus()
                        Divider().padding(.leading, 16)
                        NavigationLink { DanmakuSettingsView() } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "captions.bubble")
                                    .font(.title3).foregroundColor(.miraOrange)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("弹幕设置").font(.body.weight(.medium)).foregroundColor(.black)
                                    Text("开关 · 透明度 · 字号 · 弹幕 API")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold)).foregroundColor(.gray)
                            }.padding(16)
                        }.buttonStyle(.plain).mbFocus()
                    }

                    sectionTitle("数据")
                    card {
                        NavigationLink {
                            FavoritesView(embedded: true)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "heart.fill")
                                    .font(.title3).foregroundColor(.miraOrange)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("收藏与历史")
                                        .font(.body.weight(.medium)).foregroundColor(.black)
                                    Text("收藏 \(store.favorites.count) · 历史 \(store.history.count)")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.gray)
                            }
                            .padding(16)
                        }
                        .buttonStyle(.plain).mbFocus()
                        Divider().padding(.leading, 16)
                        NavigationLink {
                            CacheManagerView()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "internaldrive.fill")
                                    .font(.title3).foregroundColor(.miraBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("缓存管理")
                                        .font(.body.weight(.medium)).foregroundColor(.black)
                                    Text("源缓存 · 接口缓存 · 图片缓存 · 下载文件")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.gray)
                            }
                            .padding(16)
                        }
                        .buttonStyle(.plain).mbFocus()
                        Divider().padding(.leading, 16)
                        HStack(spacing: 12) {
                            Image(systemName: "eye.slash.fill")
                                .font(.title3).foregroundColor(.gray)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("隐私模式")
                                    .font(.body.weight(.medium)).foregroundColor(.black)
                                Text("开启后不记播放历史与搜索历史")
                                    .font(.caption).foregroundColor(.gray)
                            }
                            Spacer()
                            Toggle("", isOn: $store.privacyMode)
                                .labelsHidden()
                        }
                        .padding(16)
                    }

                    sectionTitle("关于")
                    card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(MBPlatform.isTV ? "mybox Apple TV \(appVersion) · 孟伟 · mengkings" : "mybox iOS \(appVersion) · 孟伟 · mengkings")
                                .font(.subheadline.weight(.medium)).foregroundColor(.black)
                            Text(MBPlatform.isTV ? "空壳播放器，源由自己添加。采集站与直播可用；猫爪 JS 源 TV 版暂不支持。" : "空壳播放器，源由自己添加。采集站与猫爪站均可用。")
                                .font(.footnote).foregroundColor(.gray)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .contentShape(Rectangle())
                        // 隐藏入口：版本号连点 5 次或长按，弹出 TMDB 密钥输入；
                        // 平时不占设置栏，填完基本不再打开。
                        .onTapGesture { registerVersionTap() }
                        .onLongPressGesture(minimumDuration: 0.8) {
                            versionTapCount = 0
                            showTMDBSettings = true
                        }
                    }

                    if MBPlatform.isTV {
                        card {
                            Button { showTMDBSettings = true } label: {
                                HStack {
                                    Text("TMDB 密钥").foregroundColor(.black)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundColor(.gray)
                                }.padding(16)
                            }.buttonStyle(.plain).mbFocus()
                        }
                    }
                    card {
                        Button { showEngineLog = true } label: {
                            HStack {
                                Text("引擎日志").foregroundColor(.black)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(.gray)
                            }.padding(16)
                        }.buttonStyle(.plain).mbFocus()
                    }

                    Color.clear.frame(height: 110)
                }
                .padding(.horizontal, MBPlatform.isTV ? 300 : 16)
                .padding(.top, 14)
            }
            .background(Color.miraBackground)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSourceSettings) {
                SourceSettingsView()
            }
            .sheet(isPresented: $showTMDBSettings) {
                TMDBSettingsView()
            }
            .sheet(isPresented: $showEngineLog) {
                EngineLogView()
            }
            .sheet(isPresented: $showConfigCenter) {
                ConfigCenterView()
            }
            .onAppear { liveInput = store.liveURL }
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0"
    }

    private func registerVersionTap() {
        let now = Date()
        if let lastVersionTap, now.timeIntervalSince(lastVersionTap) <= 2 {
            versionTapCount += 1
        } else {
            versionTapCount = 1
        }
        lastVersionTap = now
        if versionTapCount >= 5 {
            versionTapCount = 0
            lastVersionTap = nil
            showTMDBSettings = true
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(.gray)
            .padding(.leading, 6)
            .padding(.top, 6)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 24))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
    }
}

// MARK: - TMDB 密钥（隐藏入口：关于版本号连点 5 次或长按）

struct TMDBSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var keyInput = ""
    @State private var hasSavedKey = TMDBSettings.hasKey

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SecureField(hasSavedKey ? "已保存，输入新密钥可替换" : "TMDB API 密钥",
                                text: $keyInput)
                        .autocapitalization(.none)
                        .autocorrectionDisabled()
                        .foregroundColor(.black)
                    HStack {
                        Text(hasSavedKey ? "当前已保存" : "当前未设置")
                            .font(.footnote).foregroundColor(.gray)
                        Spacer()
                        if hasSavedKey {
                            Button("清除", role: .destructive) {
                                TMDBSettings.save("")
                                keyInput = ""
                                hasSavedKey = false
                            }
                        }
                        Button("保存") {
                            TMDBSettings.save(keyInput)
                            keyInput = ""
                            hasSavedKey = TMDBSettings.hasKey
                            dismiss()
                        }
                        .font(.body.weight(.semibold))
                        .foregroundColor(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? .gray : .miraBlue)
                        .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("密钥只保存在本机。填好后大封面和演职照片优先用 TMDB 高清图；没填或查不到时自动用豆瓣。支持 TMDB v3 API Key 和 v4 Read Access Token。")
                }
            }
            .mbSettingsList()
            .background(Color.miraBackground)
            .navigationTitle("TMDB")
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 设置视频源（地址 + 名称 + 提交 + 历史记录）

struct SourceSettingsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var nameInput = ""
    @State private var urlInput = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(MBPlatform.isTV ? "视频源地址：config.json（猫爪源 TV 版暂不支持）" : "视频源地址：config.json 或猫爪 index.js.md5", text: $urlInput)
                        .autocapitalization(.none).mbURLKeyboard()
                        .foregroundColor(.black)
                    TextField("名称（可选）", text: $nameInput)
                        .foregroundColor(.black)
                    HStack {
                        Spacer()
                        Button("提交") { submit() }
                            .font(.body.weight(.semibold))
                            .foregroundColor(urlInput.trimmingCharacters(in: .whitespaces).isEmpty
                                             ? .gray : .miraBlue)
                            .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    if store.sourceHistory.isEmpty {
                        Text("暂无历史记录").foregroundColor(.gray)
                    } else {
                        ForEach(Array(store.sourceHistory.enumerated()), id: \.element.id) { _, item in
                            Button {
                                store.applySource(name: item.name, url: item.url)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name)
                                            .foregroundColor(.black).lineLimit(1)
                                        Text(item.url)
                                            .font(.caption).foregroundColor(.gray)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    if item.url == store.configURL {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.miraBlue)
                                    }
                                }
                            }
                            .buttonStyle(.plain).mbFocus()
                            .mbSwipeDelete { store.deleteSource(item.id) }
                        }
                    }
                } header: {
                    Text("历史记录")
                } footer: {
                    Text(MBPlatform.isTV ? "点选历史记录切换并加载，长按删除。" : "点选历史记录切换并加载，左滑删除。")
                }
            }
            .mbSettingsList()
            .background(Color.miraBackground)
            .navigationTitle("设置视频源")
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if urlInput.isEmpty { urlInput = store.configURL }
            }
        }
    }

    private func submit() {
        let url = urlInput.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        let name = nameInput.trimmingCharacters(in: .whitespaces)
        store.applySource(name: name.isEmpty ? EmptySourceView.defaultName(for: url) : name,
                          url: url)
        dismiss()
    }
}


// MARK: - 缓存管理（5.4.0：分类大小 + 分类清理，MiraPlay 同款位置）

/// 缓存分类：源缓存（猫爪脚本/真身，保留引擎日志）、接口缓存
/// （首页/搜索/详情落盘 + 站点表）、图片缓存（内存，重启自动清）、
/// 下载文件（详情页下载的直链文件）、其他缓存（Caches 目录其余）。
enum CacheManager {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        var bytes: Int64?
        let clear: () -> Void
    }

    private static var cachesDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
    private static var downloadsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
    }

    static func dirSize(_ url: URL, excluding: Set<String> = []) -> Int64 {
        let fm = FileManager.default
        // 单文件直接取大小（enumerator 对文件不产出子项）
        if let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
           v.isRegularFile == true {
            return excluding.contains(url.lastPathComponent) ? 0 : Int64(v.fileSize ?? 0)
        }
        guard let en = fm.enumerator(at: url,
                                     includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let f as URL in en {
            if excluding.contains(f.lastPathComponent) { continue }
            let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
        }
        return total
    }

    private static func configCacheFiles() -> [URL] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: cachesDir,
                                                 includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.lastPathComponent.hasPrefix("config-cache-") }
    }

    static func entries() -> [Entry] {
        let fm = FileManager.default
        let respDir = cachesDir.appendingPathComponent("resp-cache")
        let interfaceBytes = dirSize(respDir)
            + configCacheFiles().reduce(Int64(0)) { $0 + dirSize($1) }
        let otherBytes = max(dirSize(cachesDir) - dirSize(respDir)
                             - configCacheFiles().reduce(Int64(0)) { $0 + dirSize($1) }, 0)
        return [
            Entry(id: "source", title: "源缓存",
                  subtitle: "猫爪源脚本与数据，清理后下次加载重新下载",
                  bytes: dirSize(CatNodeEngine.workDir, excluding: ["engine.log"])) {
                CatNodeEngine.clearSourceCache()
            },
            Entry(id: "interface", title: "接口缓存",
                  subtitle: "首页/搜索/详情与站点表，清理后重新拉取",
                  bytes: interfaceBytes) {
                API.clearResponseCache()
                for f in configCacheFiles() { try? fm.removeItem(at: f) }
            },
            Entry(id: "image", title: "图片缓存",
                  subtitle: "海报内存缓存，重启 App 也会自动清",
                  bytes: nil) {
                ImageCache.shared.removeAllObjects()
                CastPhotos.clearCache()
                HeroArtwork.clearCache()
            },
            Entry(id: "downloads", title: "下载文件",
                  subtitle: "详情页下载的影片文件，清理后不可恢复",
                  bytes: dirSize(downloadsDir)) {
                try? fm.removeItem(at: downloadsDir)
            },
            Entry(id: "other", title: "其他缓存",
                  subtitle: "系统与网络临时缓存",
                  bytes: otherBytes) {
                let keep = Set(["resp-cache"]
                               + configCacheFiles().map { $0.lastPathComponent })
                let items = (try? fm.contentsOfDirectory(
                    at: cachesDir, includingPropertiesForKeys: nil)) ?? []
                for item in items where !keep.contains(item.lastPathComponent) {
                    try? fm.removeItem(at: item)
                }
                URLCache.shared.removeAllCachedResponses()
            },
        ]
    }

    static func format(_ bytes: Int64?) -> String {
        guard let bytes else { return "内存" }
        if bytes < 1024 { return "\(bytes) B" }
        let units = ["KB", "MB", "GB"]
        var v = Double(bytes) / 1024
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
    }
}

struct CacheManagerView: View {
    @State private var entries: [CacheManager.Entry] = []
    @State private var pendingClear: CacheManager.Entry?
    @State private var clearedID: String?

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).foregroundColor(.black)
                            Text(entry.subtitle)
                                .font(.caption).foregroundColor(.gray)
                        }
                        Spacer()
                        Text(clearedID == entry.id ? "已清理"
                             : CacheManager.format(entry.bytes))
                            .font(.subheadline).foregroundColor(.gray)
                            .monospacedDigit()
                        Button("清理") { pendingClear = entry }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.miraBlue)
                            .buttonStyle(.plain).mbFocus()
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text(MBPlatform.isTV ? "接口缓存清理后首页/搜索重新拉取。收藏、历史与源地址不在缓存里，不受影响。" : "源缓存清理后，当前源下次加载会重新对比 MD5 并下载；接口缓存清理后首页/搜索重新拉取。收藏、历史与源地址不在缓存里，不受影响。")
            }
            Section {
                Button(role: .destructive) {
                    pendingClear = CacheManager.Entry(
                        id: "all", title: "全部缓存", subtitle: "", bytes: nil) {
                        for e in CacheManager.entries() { e.clear() }
                    }
                } label: {
                    Text("清理全部缓存")
                }
            }
        }
        .mbSettingsList()
        .background(Color.miraBackground)
        .navigationTitle("缓存管理")
        .mbInlineTitle()
        .onAppear { refresh() }
        .confirmationDialog(pendingClear.map { "清理\($0.title)？" } ?? "",
                            isPresented: Binding(
                                get: { pendingClear != nil },
                                set: { if !$0 { pendingClear = nil } }),
                            titleVisibility: .visible) {
            Button("清理", role: .destructive) {
                if let entry = pendingClear {
                    entry.clear()
                    clearedID = entry.id == "all" ? nil : entry.id
                    pendingClear = nil
                    refresh()
                }
            }
            Button("取消", role: .cancel) { pendingClear = nil }
        }
    }

    private func refresh() {
        // 目录遍历放后台，大缓存不卡界面
        Task.detached(priority: .utility) {
            let list = CacheManager.entries()
            await MainActor.run { entries = list }
        }
    }
}

// MARK: - 引擎日志（猫爪 Node 引擎落盘日志，闪退后下次启动可看）
struct EngineLogView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(CatNodeEngine.readLog())
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .mbTextSelection()
            }
            .navigationTitle("引擎日志")
        }
    }
}

// MARK: - 推送（首页纸飞机）：输链接直接解析播放

/// MiraPlay 风推送弹窗：推送链接 + 名称（非必填）+ 提交。
/// m3u8/mp4 等直链直接播；分享页/网页链接走云转换 /parse 提取，
/// 原链接作第二候选，播放失败自动切换。
struct PushView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var playing: PlayingItem?
    @State private var error: String?
    @FocusState private var linkFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("推送")
                    .font(.system(size: 32, weight: .heavy)).foregroundColor(.black)
                VStack(spacing: 0) {
                    TextField("请输入推送链接", text: $link)
                        .autocapitalization(.none).mbURLKeyboard()
                        .focused($linkFocused)
                        .foregroundColor(.black)
                        .padding(.vertical, 14)
                    Divider()
                    TextField("名称（非必填）", text: $name)
                        .foregroundColor(.black)
                        .padding(.vertical, 14)
                    Divider()
                    HStack {
                        Button("提交") { submit() }
                            .font(.body.weight(.semibold))
                            .foregroundColor(link.trimmingCharacters(in: .whitespaces).isEmpty
                                             ? .gray : .miraBlue)
                            .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                    }
                    .padding(.vertical, 14)
                }
                .padding(.horizontal, 16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
                if let error {
                    Text(error).font(.footnote).foregroundColor(.red)
                }
                Text("支持 m3u8 / mp4 直链直接播放，分享页链接自动解析。")
                    .font(.footnote).foregroundColor(.gray)
                Spacer()
            }
            .padding(20)
            .background(Color.miraBackground)
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { if !MBPlatform.isTV { linkFocused = true } }
            .fullScreenCover(item: $playing) { item in
                PlayerScreen(item: item) { playing = nil }
            }
        }
        .mbDetents([.medium, .large])
    }

    private func submit() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else {
            error = "链接不正确，要以 http:// 或 https:// 开头（磁力链接不支持）"
            return
        }
        error = nil
        let title = name.trimmingCharacters(in: .whitespaces)
        let lower = url.lowercased()
        let direct = [".m3u8", ".mp4", ".mov", ".flv", ".ts", ".mkv", ".webm"]
            .contains { lower.contains($0) }
        let candidates: [(label: String, url: String)]
        if direct {
            candidates = [(label: "推送直链", url: url)]
        } else {
            // 分享页走云转换 /parse；当前源就是转换服务时用它的域名，
            // 否则用自有转换服务。原链接垫底作第二候选。
            var origin = "https://mybox-converter.mengweiyydsvvip.workers.dev"
            if let u = URL(string: store.configURL), let scheme = u.scheme,
               let host = u.host, host.contains("workers.dev") {
                origin = "\(scheme)://\(host)"
            }
            let enc = url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? url
            candidates = [(label: "云解析", url: "\(origin)/parse?url=\(enc)"),
                          (label: "原链接", url: url)]
        }
        playing = PlayingItem(title: title.isEmpty ? "推送" : title, candidates: candidates)
    }
}

// MARK: - 筛选站源（搜索页右上角）：每站开关，关掉的不参与搜索

struct SearchSiteFilterView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.searchableSites) { site in
                        Toggle(isOn: Binding(
                            get: { !store.disabledSearchSites.contains(site.key) },
                            set: { store.setSearchSite(site.key, enabled: $0) }
                        )) {
                            Text(site.cleanName).foregroundColor(.black)
                        }
                        .tint(.miraBlue)
                    }
                } footer: {
                    Text("关掉的站不参与搜索。开启的站全部参与搜索。")
                }
            }
            .mbSettingsList()
            .background(Color.miraBackground)
            .navigationTitle("筛选站源")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold)).foregroundColor(.black)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain).mbFocus()
                }
                ToolbarItem(placement: .mbTopTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold)).foregroundColor(.black)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain).mbFocus()
                }
            }
        }
    }
}
