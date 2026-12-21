import SwiftUI
import Combine

/// 首页 MiraPlay 风：浅色白底，顶部白胶囊「站点|首页」+ 纸飞机/搜索，
/// 保留沉浸大图 Hero（约 0.58 屏），下方热门电影/热播剧集/热播综艺/
/// 电影筛选横滑海报行（橙色「评分：x.x」徽章、片名居中），
/// 分类胶囊行与更多推荐网格浅色版。
struct HomeView: View {
    @EnvironmentObject var store: Store
    /// 直播入口（底栏改三键后挪到首页顶部 tv 图标）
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
    @State private var heroIndex = 0
    @State private var loadToken = 0
    /// 已加载数据的站点 key；站点变化（换站/换源后配置加载完）自动重载
    @State private var loadedSiteKey: String? = nil
    @State private var topInset: CGFloat = 62

    private struct HomeRow: Identifiable {
        let title: String
        let vods: [Vod]
        var id: String { title }
    }

    private var heroVods: [Vod] { Array(vods.prefix(6)) }
    private let heroTimer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            Group {
                if store.configURL.isEmpty {
                    EmptySourceView()
                } else if store.currentSite == nil {
                    VStack(spacing: 12) {
                        if store.loadingConfig { ProgressView() }
                        Text(store.configError ?? "当前源里没有 iOS 可用的站点（采集站/猫爪站），到「设置」里换个源试试")
                            .foregroundColor(.gray).multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content
                }
            }
            .background(Color.miraBackground)
            .background(GeometryReader { geo in
                Color.clear.onAppear { topInset = max(62, geo.safeAreaInsets.top + 10) }
            })
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSitePicker) {
                SitePickerView { site in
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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // MiraPlay 式排版：顶部站点胶囊独立一行（不压状态栏），
                // 下方圆角大封面卡，再分类胶囊与各分类横滑行。
                topBar
                    .padding(.top, topInset)
                heroCarousel
                    .padding(.horizontal, 16)
                categoryCapsules
                if let error {
                    Text(error).foregroundColor(.red).padding(.horizontal, 20)
                }
                if selectedType == nil {
                    ForEach(rows) { row in
                        posterRow(row)
                    }
                    // 全部页照 MiraPlay 只排横滑栏目行；网格只在选了
                    // 分类、或栏目行拉不到时兜底，不再留空白「更多推荐」。
                    if rows.isEmpty && !vods.isEmpty {
                        posterGrid
                    }
                } else {
                    posterGrid
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
                Color.clear.frame(height: 120)
            }
            .frame(width: UIScreen.main.bounds.width)
        }
        .ignoresSafeArea(edges: .top)
        .refreshable { await reload() }
        .onReceive(heroTimer) { _ in
            guard heroVods.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.5)) {
                heroIndex = (heroIndex + 1) % heroVods.count
            }
        }
    }

    // MARK: - 顶部栏 + Hero

    private var heroCarousel: some View {
        ZStack(alignment: .bottom) {
            if heroVods.isEmpty {
                ZStack {
                    LinearGradient(stops: [
                        .init(color: Color(white: 0.88), location: 0),
                        .init(color: Color(white: 0.82), location: 0.7),
                        .init(color: Color.miraBackground, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                    if loading {
                        ProgressView()
                    } else {
                        Text("暂无内容，下拉刷新或换站试试")
                            .font(.subheadline).foregroundColor(.gray)
                    }
                }
                .frame(height: 220)
            } else {
                TabView(selection: $heroIndex) {
                    ForEach(Array(heroVods.enumerated()), id: \.element.id) { i, vod in
                        heroPage(vod).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: UIScreen.main.bounds.height * 0.46)

                if heroVods.count > 1 {
                    HStack(spacing: 7) {
                        ForEach(heroVods.indices, id: \.self) { i in
                            Circle()
                                .fill(i == heroIndex ? Color.black.opacity(0.65) : Color.black.opacity(0.2))
                                .frame(width: 7, height: 7)
                        }
                    }
                    .padding(.bottom, 26)
                    .allowsHitTesting(false)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 4)
    }

    /// MiraPlay 顶部栏：左白胶囊「站点|首页」点按换站；
    /// 右白胶囊纸飞机（推送链接直接播放）+ 搜索（sheet 打开搜索页）。
    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                showSitePicker = true
            } label: {
                HStack(spacing: 5) {
                    Text(store.currentSite?.cleanName ?? "mybox")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("|").foregroundColor(.gray)
                    Text("首页").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold)).foregroundColor(.gray)
                }
                .foregroundColor(.black)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Color.white, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            }
            .buttonStyle(.plain)

            Spacer()

            HStack(spacing: 0) {
                Button {
                    onLive()
                } label: {
                    Image(systemName: "tv")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(width: 42, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("直播")
                Rectangle().fill(Color.black.opacity(0.1))
                    .frame(width: 0.5, height: 20)
                Button {
                    showPush = true
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(width: 42, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("推送")
                Rectangle().fill(Color.black.opacity(0.1))
                    .frame(width: 0.5, height: 20)
                Button {
                    showSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(width: 42, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")
            }
            .background(Color.white, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
        .padding(.horizontal, 16)
    }

    private func heroPage(_ vod: Vod) -> some View {
        ZStack(alignment: .bottom) {
            HeroBackdrop(vod: vod)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            // 底部渐隐到页面浅色底，与下方分类栏无硬边衔接
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: .clear, location: 0.42),
                    .init(color: .black.opacity(0.62), location: 0.72),
                    .init(color: .black.opacity(0.38), location: 0.86),
                    .init(color: Color.miraBackground.opacity(0.85), location: 0.96),
                    .init(color: Color.miraBackground, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)

            VStack(spacing: 9) {
                Text(vod.vodName)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                HStack(spacing: 8) {
                    if let rating = vod.ratingText {
                        RatingBadge(text: rating)
                    }
                    Text(metadataLine(vod))
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                }
                if !vod.synopsis.isEmpty {
                    Text(vod.synopsis)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .lineSpacing(3)
                        .padding(.horizontal, 6)
                }
                heroButtons(vod)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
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

    private func metadataLine(_ vod: Vod) -> String {
        let parts = [vod.typeName, vod.vodYear, vod.vodArea, vod.vodRemarks]
            .filter { !$0.isEmpty }
        return parts.isEmpty ? (store.currentSite?.cleanName ?? "mybox") : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func heroButtons(_ vod: Vod) -> some View {
        if let site = store.currentSite {
            HStack(spacing: 12) {
                NavigationLink {
                    vodDestination(vod, autoplay: true)
                } label: {
                    Label("播放", systemImage: "play.fill")
                        .font(.headline)
                        .foregroundColor(.black)
                        .padding(.horizontal, 32).padding(.vertical, 13)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)

                NavigationLink {
                    vodDestination(vod)
                } label: {
                    Text("详情")
                        .font(.headline)
                        .foregroundColor(.black)
                        .padding(.horizontal, 28).padding(.vertical, 13)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    store.toggleFavorite(vod.saved(site: site))
                } label: {
                    Image(systemName: store.isFavorite(vod.saved(site: site)) ? "checkmark" : "plus")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 47, height: 47)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isFavorite(vod.saved(site: site)) ? "取消收藏" : "收藏")
            }
        }
    }

    // MARK: - 分类胶囊 / 海报行 / 网格

    private var categoryCapsules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                capsule(title: "全部", selected: selectedType == nil) {
                    selectedType = nil
                    Task { await reload() }
                }
                ForEach(categories) { cat in
                    capsule(title: cat.typeName, selected: selectedType == cat.typeId) {
                        selectedType = cat.typeId
                        Task { await reload() }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func capsule(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : .black)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(selected ? Color.miraBlue : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Color.black.opacity(selected ? 0 : 0.08), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    /// MiraPlay 海报行：粗黑标题 + 右箭头，横滑海报（宽约屏宽/3.4），
    /// 橙色评分徽章在海报右上，片名居中在下（PosterCard 已居中）。
    private func posterRow(_ row: HomeRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(row.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.black)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(row.vods) { vod in
                        NavigationLink {
                            if let site = store.currentSite {
                                vodDestination(vod)
                            }
                        } label: {
                            PosterCard(vod: vod, width: UIScreen.main.bounds.width / 3.4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var posterGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(selectedType == nil ? "更多推荐" : "分类列表")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.black)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 16)
            LazyVGrid(columns: [GridItem(.fixed(PosterCard.gridWidth), spacing: 12),
                                GridItem(.fixed(PosterCard.gridWidth), spacing: 12),
                                GridItem(.fixed(PosterCard.gridWidth), spacing: 12)],
                      spacing: 18) {
                ForEach(vods) { vod in
                    NavigationLink {
                        if let site = store.currentSite {
                            vodDestination(vod)
                        }
                    } label: {
                        PosterCard(vod: vod)
                    }
                    .buttonStyle(.plain)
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
            .padding(.horizontal, 16)
        }
    }

    // MARK: - 数据

    private func reload() async {
        guard let site = store.currentSite else { return }
        loadedSiteKey = site.key
        loadToken += 1
        let token = loadToken
        page = 1
        heroIndex = 0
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
                await loadRows(site: site, token: token)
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
    private func loadRows(site: Site, token: Int) async {
        // MiraPlay 栏目行：直接按站点分类排（热播/片库/Top250/榜单…），
        // 每类一行横滑；分类不足时用热门行名兜底切片，不假造数据。
        var jobs: [(Int, String, String?)] = []
        if categories.count >= 2 {
            for (index, cat) in categories.prefix(6).enumerated() {
                jobs.append((index, cat.typeName, cat.typeId))
            }
        } else {
            let defs: [(title: String, match: (String) -> Bool)] = [
                ("热门电影", { $0.contains("电影") }),
                ("热播剧集", { ($0.contains("电视剧") || $0.contains("剧集") || $0.contains("连续剧")) && !$0.contains("短剧") }),
                ("热播综艺", { $0.contains("综艺") }),
                ("电影筛选", { $0.contains("片") && !$0.contains("纪录") }),
            ]
            var usedIds = Set<String>()
            for (index, def) in defs.enumerated() {
                let cat = categories.first { def.match($0.typeName) && !usedIds.contains($0.typeId) }
                if let cat { usedIds.insert(cat.typeId) }
                jobs.append((index, def.title, cat?.typeId))
            }
        }
        let fetched = await withTaskGroup(of: (Int, String, [Vod]).self) { group in
            for (index, title, typeId) in jobs {
                group.addTask {
                    var list: [Vod] = []
                    if let typeId,
                       let resp = try? await API.home(site: site, typeId: typeId, page: 1) {
                        list = resp.list
                    }
                    return (index, title, list)
                }
            }
            var out: [(Int, String, [Vod])] = []
            for await item in group { out.append(item) }
            return out.sorted { $0.0 < $1.0 }
        }
        guard token == loadToken else { return }
        rows = fetched.compactMap { index, title, list in
            let final = list.isEmpty ? Array(vods.dropFirst(index * 6).prefix(12)) : list
            return final.isEmpty ? nil : HomeRow(title: title, vods: Array(final.prefix(15)))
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
    var onPick: (Site) -> Void
    @State private var showConfigCenter = false
    var body: some View {
        NavigationStack {
            List {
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
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("可用站点（采集站 + 猫爪站）")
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
                        .buttonStyle(.plain)
                    } header: {
                        Text("网盘配置")
                    }
                }
                if store.unsupportedCount > 0 {
                    Section {
                        Text("另有 \(store.unsupportedCount) 个站点 iOS 不支持（电视版可用）")
                            .foregroundColor(.gray).font(.footnote)
                    }
                }
            }
            .navigationTitle("选择站点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
            Text("空壳，先填点播源地址\n支持 config.json，也支持猫爪 index.js.md5")
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            TextField("https://…/config.json 或 …/index.js.md5", text: $input)
                .autocapitalization(.none)
                .keyboardType(.URL)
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
            .buttonStyle(.plain)
            Button("使用自用源") {
                store.applySource(
                    name: "自用源",
                    url: "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json")
            }
            .foregroundColor(.miraBlue)
            if store.loadingConfig { ProgressView() }
            if let e = store.configError { Text(e).foregroundColor(.red).font(.footnote) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.miraBackground)
    }

    static func defaultName(for url: String) -> String {
        if url.contains(".md5") { return "猫爪源" }
        return URL(string: url)?.host ?? "自定义源"
    }
}

/// Hero 背景：TMDB 高清剧照优先，无密钥时用豆瓣大图填满；
/// 查不到高清图时采集站小海报不拉伸（fit 居中）+ 同图模糊底衬，避免糊成一片。
private struct HeroBackdrop: View {
    let vod: Vod
    @AppStorage(TMDBSettings.defaultsKey) private var tmdbAPIKey = ""
    @State private var shownURL: String?
    @State private var shownFit = false

    var body: some View {
        ZStack {
            // 高清图预加载完成前只显示深色底，不先闪原封面再换第二张
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10)],
                           startPoint: .top, endPoint: .bottom)
            if let shownURL {
                if shownFit {
                    RemoteImage(urlString: shownURL, placeholderIcon: false)
                        .blur(radius: 28)
                        .overlay(Color.black.opacity(0.25))
                }
                RemoteImage(urlString: shownURL, placeholderIcon: false,
                            contentMode: shownFit ? .fit : .fill)
                    .transition(.opacity)
            }
        }
        .animation(.easeIn(duration: 0.35), value: shownURL)
        // 密钥保存/清除后立即重拉，TMDB 与豆瓣优先级随之切换。
        .task(id: "\(vod.vodId)|\(tmdbAPIKey.hashValue)") {
            shownURL = nil
            shownFit = false
            if let hd = await HeroArtwork.fetch(title: vod.vodName, year: vod.vodYear),
               await RemoteImage.preload(hd) {
                shownFit = false
                shownURL = hd
            } else if !vod.vodPic.isEmpty, await RemoteImage.preload(vod.vodPic) {
                // 查不到高清图才用原封面（fit + 模糊底衬），同样只出现一次
                shownFit = true
                shownURL = vod.vodPic
            }
        }
    }
}
