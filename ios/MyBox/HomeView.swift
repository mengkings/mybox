import SwiftUI

/// 首页 MiraPlay 一比一（5.2.0，老板定版不要大封面）：白底，
/// 顶部悬浮胶囊（左站点、右纸飞机/搜索，滚动时玻璃浮在内容上），
/// 下方按站点分类排栏目横滑行（热播/片库/Top250/榜单/片单…，
/// 橙色「评分:x.x」徽章、片名居中），点栏目名进该分类网格。
struct HomeView: View {
    @EnvironmentObject var store: Store
    /// 直播入口（换站弹窗内，顶部照截图只有纸飞机/搜索）
    var onLive: () -> Void = {}
    @State private var categories: [VodCategory] = []
    @State private var selectedType: String? = nil
    @State private var vods: [Vod] = []
    @State private var rows: [HomeRow] = []
    @State private var page = 1
    @State private var loading = false
    @State private var error: String?
    @State private var showSitePicker = false
    @State private var showSearch = false
    @State private var showPush = false
    @State private var loadToken = 0
    /// 已加载数据的站点 key；站点变化（换站/换源后配置加载完）自动重载
    @State private var loadedSiteKey: String? = nil
    @State private var topInset: CGFloat = 62

    private struct HomeRow: Identifiable {
        let title: String
        let typeId: String?
        let vods: [Vod]
        var id: String { title }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.configURL.isEmpty {
                    EmptySourceView()
                } else if store.currentSite == nil {
                    VStack(spacing: 12) {
                        if store.loadingConfig { ProgressView() }
                        Text(store.configError ?? (MBPlatform.isTV
                            ? "当前源里没有 Apple TV 可用的站点（采集站），到「设置」里换个源试试；猫爪站 TV 版暂不支持"
                            : "当前源里没有 iOS 可用的站点（采集站/猫爪站），到「设置」里换个源试试"))
                            .foregroundColor(.gray).multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content
                }
            }
            .background(Color.white)
            .background(GeometryReader { geo in
                Color.clear.onAppear { topInset = max(54, geo.safeAreaInsets.top + 2) }
            })
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSitePicker) {
                SitePickerView(onLive: onLive) { site in
                    store.siteKey = site.key
                    showSitePicker = false
                    // 站点 key 变化由 onChange 统一触发 reload
                }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
            }
            .sheet(isPresented: $showPush) {
                PushView()
            }
            .task {
                // 配置/引擎后台加载，不挡首页；数据先拉（采集站立即可用，
                // 猫爪站等引擎就绪后由 configFreshCount 触发重拉）
                Task { await store.loadConfig() }
                if vods.isEmpty { await reload() }
            }
            .onChange(of: store.configFreshCount) { _, _ in
                Task { await reload() }
            }
            .onChange(of: store.currentSite?.key) { _, newKey in
                guard let newKey, newKey != loadedSiteKey else { return }
                selectedType = nil
                categories = []
                vods = []
                rows = []
                Task { await reload() }
            }
        }
    }

    private var content: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: MBPlatform.isTV ? 40 : 24) {
                    Color.clear.frame(height: topInset + (MBPlatform.isTV ? 72 : 48))
                    if let error {
                        Text(error).foregroundColor(.red).padding(.horizontal, 16)
                    }
                    if selectedType == nil {
                        if rows.isEmpty && !loading && vods.isEmpty {
                            Text(MBPlatform.isTV ? "暂无内容，换站试试" : "暂无内容，下拉刷新或换站试试")
                                .font(.subheadline).foregroundColor(.gray)
                                .frame(maxWidth: .infinity).padding(.top, 60)
                        }
                        ForEach(rows) { row in
                            posterRow(row)
                        }
                        if rows.isEmpty && !vods.isEmpty {
                            posterGrid
                        }
                    } else {
                        categoryHeader
                        posterGrid
                    }
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                    Color.clear.frame(height: 40)
                }
                .frame(width: UIScreen.main.bounds.width)
            }
            .mbRefreshable { await reload() }
            topBar
                .padding(.top, topInset)
        }
        .background(Color.white)
        .ignoresSafeArea(edges: .top)
    }

    private var categoryHeader: some View {
        HStack(spacing: 6) {
            Button {
                selectedType = nil
                Task { await reload() }
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                    Text("全部").font(.subheadline.weight(.semibold))
                }
                .foregroundColor(.miraBlue)
            }
            .buttonStyle(.plain).mbFocus()
            Text(categories.first(where: { $0.typeId == selectedType })?.typeName ?? "分类")
                .font(.system(size: MBPlatform.isTV ? 30 : 18, weight: .bold)).foregroundColor(.black)
            Spacer()
        }
        .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
    }

    // MARK: - 顶部悬浮胶囊

    /// MiraPlay 顶部栏一比一：左玻璃胶囊（蓝图标 + 站点名）点按换站；
    /// 右玻璃胶囊纸飞机（推送）+ 搜索。滚动时悬浮在海报上（玻璃材质）。
    /// 直播入口挪进换站弹窗（照截图顶部只有纸飞机/搜索两键）。
    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                showSitePicker = true
            } label: {
                HStack(spacing: 7) {
                    VStack(spacing: 2) {
                        Capsule().stroke(Color.miraBlue, lineWidth: 1.8).frame(width: 16, height: 6.5)
                        Capsule().stroke(Color.miraBlue, lineWidth: 1.8).frame(width: 16, height: 6.5)
                    }
                    Text(siteDisplayName)
                        .font(.system(size: MBPlatform.isTV ? 25 : 17, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundColor(.black)
                .padding(.horizontal, MBPlatform.isTV ? 22 : 13).frame(height: MBPlatform.isTV ? 58 : 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
            }
            .buttonStyle(.plain).mbFocus()

            Spacer()

            HStack(spacing: 0) {
                Button {
                    showPush = true
                } label: {
                    Image(systemName: "paperplane")
                        .font(.system(size: MBPlatform.isTV ? 30 : 22, weight: .regular))
                        .foregroundColor(.black)
                        .frame(width: MBPlatform.isTV ? 76 : 52, height: MBPlatform.isTV ? 58 : 40)
                }
                .buttonStyle(.plain).mbFocus()
                .accessibilityLabel("推送")
                Button {
                    showSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: MBPlatform.isTV ? 30 : 22, weight: .regular))
                        .foregroundColor(.black)
                        .frame(width: MBPlatform.isTV ? 76 : 52, height: MBPlatform.isTV ? 58 : 40)
                }
                .buttonStyle(.plain).mbFocus()
                .accessibilityLabel("搜索")
            }
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
        }
        .padding(.horizontal, MBPlatform.isTV ? 64 : 20)
        .mbFocusSection()
    }

    private var siteDisplayName: String {
        let raw = store.currentSite?.cleanName ?? "mybox"
        return raw.replacingOccurrences(of: "|", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
    }

    /// 点开去向：荐片类站（豆瓣|首页等无详情）按 MiraPlay 进搜索页
    /// 自动搜片名（左侧站源计数），其余站进详情。
    @ViewBuilder
    private func vodDestination(_ vod: Vod, autoplay: Bool = false) -> some View {
        if let site = store.currentSite {
            if site.isRecommendationOnly {
                SearchView(initialKeyword: vod.vodName)
            } else {
                DetailView(site: site, vodId: vod.vodId, vodName: vod.vodName,
                           fallbackPic: vod.vodPic, fallbackYear: vod.vodYear,
                           autoplay: autoplay)
            }
        }
    }

    // MARK: - 栏目行 / 网格

    /// MiraPlay 栏目行一比一：粗黑标题 + 右箭头（点进该分类网格），
    /// 横滑海报 3 张整 + 露第 4 张边，橙评分徽章右上、片名居中；
    /// 榜单/片单类栏目海报带错位叠层（截图同款）。
    private func posterRow(_ row: HomeRow) -> some View {
        let cardW = UIScreen.main.bounds.width / (MBPlatform.isTV ? 7.4 : 4.4)
        let stacked = row.title.contains("榜单") || row.title.contains("片单")
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if let typeId = row.typeId {
                    selectedType = typeId
                    Task { await reload() }
                }
            } label: {
                HStack {
                    Text(row.title)
                        .font(.system(size: MBPlatform.isTV ? 30 : 18, weight: .bold))
                        .foregroundColor(.black)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.gray)
                }
                .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).mbFocus()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: MBPlatform.isTV ? 24 : 12) {
                    ForEach(row.vods) { vod in
                        NavigationLink {
                            if store.currentSite != nil {
                                vodDestination(vod)
                            }
                        } label: {
                            if stacked {
                                ZStack(alignment: .topLeading) {
                                    RemoteImage(urlString: vod.vodPic, placeholderIcon: false)
                                        .frame(width: cardW, height: cardW * 1.5)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .offset(x: 10, y: 4)
                                        .opacity(0.85)
                                    PosterCard(vod: vod, width: cardW,
                                               showSubtitle: false, showRemarks: false, homeStyle: true)
                                }
                                .frame(width: cardW + 10, alignment: .leading)
                            } else {
                                PosterCard(vod: vod, width: cardW,
                                           showSubtitle: false, showRemarks: false, homeStyle: true)
                            }
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                }
                .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
                .padding(.vertical, MBPlatform.isTV ? 14 : 0)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mbFocusSection()
    }

    private var posterGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("更多推荐")
                    .font(.system(size: MBPlatform.isTV ? 30 : 18, weight: .bold))
                    .foregroundColor(.black)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 16)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(PosterCard.gridWidth),
                                                         spacing: MBPlatform.isTV ? 24 : 12),
                                     count: MBPlatform.isTV ? 6 : 3),
                      spacing: MBPlatform.isTV ? 32 : 18) {
                ForEach(vods) { vod in
                    NavigationLink {
                        if let site = store.currentSite {
                            vodDestination(vod)
                        }
                    } label: {
                        PosterCard(vod: vod, homeStyle: true)
                    }
                    .buttonStyle(.plain).mbFocus()
                    .onAppear {
                        // 提前 6 个触发下一页，滑到底之前数据已到
                        if let idx = vods.firstIndex(where: { $0.id == vod.id }) {
                            // 预取下一屏海报：滑到之前图已下好
                            RemoteImage.prefetch(vods.dropFirst(idx + 1).prefix(12).map(\.vodPic))
                            if idx >= vods.count - 6 { Task { await loadMore() } }
                        }
                    }
                }
            }
            .padding(.horizontal, MBPlatform.isTV ? 64 : 16)
        }
        .mbFocusSection()
    }

    // MARK: - 数据

    private func reload() async {
        guard let site = store.currentSite else { return }
        loadedSiteKey = site.key
        loadToken += 1
        let token = loadToken
        page = 1
        loading = true
        error = nil
        do {
            let resp = try await API.home(site: site, typeId: selectedType, page: 1)
            guard token == loadToken else { return }
            vods = resp.list
            // 海报预取：首屏图后台先下，滑到时直接显示
            RemoteImage.prefetch(resp.list.prefix(18).map(\.vodPic))
            if !resp.class.isEmpty { categories = resp.class }
            if selectedType == nil {
                await loadRows(site: site, token: token, cats: resp.class.isEmpty ? categories : resp.class)
            }
        } catch {
            if token == loadToken, !store.loadingConfig {
                self.error = error.localizedDescription
            }
        }
        if token == loadToken { loading = false }
    }

    /// 热门电影/热播剧集/热播综艺/电影筛选四行：
    /// 按分类名匹配分类 id 拉该分类第一页；无匹配分类或拉取为空时
    /// 用首页 vods 切片兜底（真实数据，不假造片名）。
    private func loadRows(site: Site, token: Int, cats: [VodCategory]) async {
        // MiraPlay 栏目行：直接按站点分类排（热播/片库/Top250/榜单…），
        // 每类一行横滑；分类不足时用热门行名兜底切片，不假造数据。
        var jobs: [(Int, String, String?)] = []
        for (index, cat) in cats.filter({ !$0.typeName.isEmpty }).prefix(10).enumerated() {
            jobs.append((index, cat.typeName, cat.typeId))
        }
        let fetched = await withTaskGroup(of: (Int, String, String?, [Vod]).self) { group in
            for (index, title, typeId) in jobs {
                group.addTask {
                    var list: [Vod] = []
                    if let typeId,
                       let resp = try? await API.home(site: site, typeId: typeId, page: 1) {
                        list = resp.list
                    }
                    return (index, title, typeId, list)
                }
            }
            var out: [(Int, String, String?, [Vod])] = []
            for await item in group { out.append(item) }
            return out.sorted { $0.0 < $1.0 }
        }
        guard token == loadToken else { return }
        rows = fetched.compactMap { index, title, typeId, list in
            let final = list.isEmpty ? Array(vods.dropFirst(index * 6).prefix(12)) : list
            return final.isEmpty ? nil : HomeRow(title: title, typeId: typeId, vods: Array(final.prefix(15)))
        }
        RemoteImage.prefetch(rows.flatMap { $0.vods.prefix(8).map(\.vodPic) })
    }

    private func loadMore() async {
        guard let site = store.currentSite, !loading else { return }
        loading = true
        page += 1
        if let resp = try? await API.home(site: site, typeId: selectedType, page: page),
           !resp.list.isEmpty {
            vods += resp.list
            RemoteImage.prefetch(resp.list.map(\.vodPic))
        }
        loading = false
    }
}

/// 换站弹窗（浅色）：采集站与猫爪站都可用，猫爪站带橙色标记。
struct SitePickerView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var onLive: () -> Void = {}
    var onPick: (Site) -> Void
    @State private var showConfigCenter = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        dismiss()
                        onLive()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "tv").foregroundColor(.miraBlue)
                            Text("直播").foregroundColor(.black)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold)).foregroundColor(.gray)
                        }
                    }
                    .buttonStyle(.plain).mbFocus()
                }
                Section {
                    ForEach(store.supportedSites) { site in
                        Button {
                            onPick(site)
                        } label: {
                            HStack(spacing: 8) {
                                Text(site.cleanName).foregroundColor(.black)
                                if site.isSpider {
                                    Text("猫爪")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.miraOrange,
                                                    in: RoundedRectangle(cornerRadius: 4))
                                }
                                Spacer()
                                if site.key == store.currentSite?.key {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.miraBlue)
                                }
                            }
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                } header: {
                    Text(MBPlatform.isTV ? "可用站点（采集站；猫爪站 TV 版暂不支持）" : "可用站点（采集站 + 猫爪站）")
                }
                // 配置中心不进站点列表（changeable=0 功能站），单独入口保留：
                // 登录夸克/百度等网盘 Cookie 在这里，网盘线路播不了先来这登录。
                if let center = store.configCenterSite {
                    Section {
                        Button {
                            showConfigCenter = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "gearshape.2")
                                    .foregroundColor(.miraBlue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(center.cleanName).foregroundColor(.black)
                                    Text("登录网盘 · 站源/网盘开关 · 弹幕 · 同步备份")
                                        .font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                if center.key == store.currentSite?.key {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.miraBlue)
                                }
                            }
                        }
                        .buttonStyle(.plain).mbFocus()
                    } header: {
                        Text("网盘配置")
                    }
                }
                if store.unsupportedCount > 0 {
                    Section {
                        Text(MBPlatform.isTV
                                 ? "另有 \(store.unsupportedCount) 个站点 Apple TV 不支持（猫爪/JAR 爬虫站）"
                                 : "另有 \(store.unsupportedCount) 个站点 iOS 不支持（电视版可用）")
                            .foregroundColor(.gray).font(.footnote)
                    }
                }
            }
            .navigationTitle("选择站点")
            .mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showConfigCenter) { ConfigCenterView() }
        }
    }
}

/// 空源页（浅色）：可填 config.json 或猫爪 index.js.md5 地址，
/// 保留自用源一键按钮。提交走 applySource 记录历史并加载。
struct EmptySourceView: View {
    @EnvironmentObject var store: Store
    @State private var input = ""
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56)).foregroundColor(.miraBlue)
            Text("mybox").font(.largeTitle).bold().foregroundColor(.black)
            Text(MBPlatform.isTV
                 ? "空壳，先填点播源地址\n支持 config.json 采集站/直播源；猫爪 JS 源 TV 版暂不支持"
                 : "空壳，先填点播源地址\n支持 config.json，也支持猫爪 index.js.md5")
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            TextField(MBPlatform.isTV ? "https://…/config.json" : "https://…/config.json 或 …/index.js.md5", text: $input)
                .autocapitalization(.none)
                .mbURLKeyboard()
                .foregroundColor(.black)
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.black.opacity(0.08), lineWidth: 0.5))
            Button {
                let url = input.trimmingCharacters(in: .whitespaces)
                guard !url.isEmpty else { return }
                store.applySource(name: Self.defaultName(for: url), url: url)
            } label: {
                Text("添加并加载").font(.headline).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Color.miraBlue, in: Capsule())
            }
            .buttonStyle(.plain).mbFocus()
            Button("使用自用源") {
                store.applySource(
                    name: "自用源",
                    url: "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json")
            }
            .foregroundColor(.miraBlue)
            if store.loadingConfig { ProgressView() }
            if let e = store.configError { Text(e).foregroundColor(.red).font(.footnote) }
        }
        .padding(MBPlatform.isTV ? 64 : 24)
        .frame(maxWidth: MBPlatform.isTV ? 980 : .infinity, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(Color.miraBackground)
    }

    static func defaultName(for url: String) -> String {
        if url.contains(".md5") { return "猫爪源" }
        return URL(string: url)?.host ?? "自定义源"
    }
}
