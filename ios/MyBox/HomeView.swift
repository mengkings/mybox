import SwiftUI
import Combine

/// 首页按孟伟截图风格：沉浸 Hero 轮播（片名大标题、评分徽章有数据才显示、
/// 简介两行、白胶囊「播放/详情」+ 圆形「+」收藏、轮播圆点），下方「全部分类」
/// 横滑卡（热门电影/热播剧集/热播综艺等），再接「推荐」海报行与海报网格
/// （滚动加载保留）。深色底，内容避开悬浮毛玻璃底栏。
struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var categories: [VodCategory] = []
    @State private var selectedType: String? = nil
    @State private var vods: [Vod] = []
    @State private var page = 1
    @State private var loading = false
    @State private var error: String?
    @State private var showSitePicker = false
    @State private var heroIndex = 0

    private var heroVods: [Vod] { Array(vods.prefix(6)) }
    private let heroTimer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            Group {
                if store.configURL.isEmpty {
                    EmptySourceView()
                } else if store.currentSite == nil {
                    VStack(spacing: 12) {
                        if store.loadingConfig { ProgressView().tint(.white) }
                        Text(store.configError ?? "没有可用的采集站源（爬虫站 iOS 不支持）")
                            .foregroundColor(.gray).multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content
                }
            }
            .background(Color.black)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSitePicker) {
                SitePickerView { site in
                    store.siteKey = site.key
                    showSitePicker = false
                    Task { await reload() }
                }
            }
            .task {
                if store.config == nil { await store.loadConfig() }
                if vods.isEmpty { await reload() }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroCarousel
                allCategoriesRow
                if let error {
                    Text(error).foregroundColor(.red).padding(.horizontal, 20)
                }
                if !vods.isEmpty { recommendRow }
                posterGrid
                if loading {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding()
                }
                Color.clear.frame(height: 140)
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

    // MARK: - Hero 轮播

    private var heroCarousel: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $heroIndex) {
                ForEach(Array(heroVods.enumerated()), id: \.element.id) { i, vod in
                    heroPage(vod).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: UIScreen.main.bounds.height * 0.82)

            if heroVods.count > 1 {
                HStack(spacing: 7) {
                    ForEach(heroVods.indices, id: \.self) { i in
                        Circle()
                            .fill(i == heroIndex ? Color.white : Color.white.opacity(0.35))
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.bottom, 20)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) { topBar }
    }

    private var topBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("mybox").font(.system(size: 22, weight: .heavy)).foregroundColor(.white)
                if let site = store.currentSite {
                    Text(site.cleanName).font(.caption).foregroundColor(.white.opacity(0.75))
                }
            }
            Spacer()
            Button {
                showSitePicker = true
            } label: {
                Label("换站", systemImage: "arrow.left.arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 56)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }

    private func heroPage(_ vod: Vod) -> some View {
        ZStack(alignment: .bottom) {
            RemoteImage(urlString: vod.vodPic)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.45), location: 0),
                    .init(color: .clear, location: 0.28),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(0.72), location: 0.78),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)

            VStack(spacing: 10) {
                Text(vod.vodName)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                HStack(spacing: 8) {
                    // 评分徽章：源站有有效评分才显示，没有就不占位
                    if let rating = vod.ratingText {
                        RatingBadge(text: rating)
                    }
                    Text(metadataLine(vod))
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                }
                if !vod.synopsis.isEmpty {
                    Text(vod.synopsis)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.82))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .lineSpacing(3)
                        .padding(.horizontal, 6)
                }
                heroButtons(vod)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity)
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
                    DetailView(site: site, vodId: vod.vodId, autoplay: true)
                } label: {
                    Label("播放", systemImage: "play.fill")
                        .font(.headline)
                        .foregroundColor(.black)
                        .padding(.horizontal, 30).padding(.vertical, 13)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)

                NavigationLink {
                    DetailView(site: site, vodId: vod.vodId)
                } label: {
                    Text("详情")
                        .font(.headline)
                        .foregroundColor(.black)
                        .padding(.horizontal, 30).padding(.vertical, 13)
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
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.isFavorite(vod.saved(site: site)) ? "取消收藏" : "收藏")
            }
        }
    }

    // MARK: - 全部分类 / 推荐 / 网格

    /// 「全部分类」横滑卡：首卡更新推荐，其余为当前站全部分类；
    /// 电影/电视剧/综艺等大类按截图叫法显示（热门电影/热播剧集/热播综艺…），
    /// 子类保留原名。点卡切换分类并刷新（原分类胶囊功能不变）。
    private var allCategoriesRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("全部分类").font(.title3.bold()).foregroundColor(.white)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    categoryCard(title: "更新推荐", subtitle: "最新更新",
                                 icon: "sparkles", index: 0,
                                 selected: selectedType == nil) {
                        selectedType = nil
                        Task { await reload() }
                    }
                    ForEach(Array(categories.enumerated()), id: \.element.id) { i, cat in
                        categoryCard(title: categoryDisplayName(cat.typeName),
                                     subtitle: categoryDisplayName(cat.typeName) == cat.typeName
                                         ? "点击查看" : cat.typeName,
                                     icon: categoryIcon(cat.typeName),
                                     index: i + 1,
                                     selected: selectedType == cat.typeId) {
                            selectedType = cat.typeId
                            Task { await reload() }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func categoryDisplayName(_ name: String) -> String {
        if name.contains("短剧") { return "热播短剧" }
        if name.contains("电影") { return "热门电影" }
        if name.contains("电视剧") || name.contains("剧集") || name.contains("连续剧") {
            return "热播剧集"
        }
        if name.contains("综艺") { return "热播综艺" }
        if name.contains("动漫") || name.contains("动画") { return "热门动漫" }
        if name.contains("纪录") { return "热门纪录" }
        return name
    }

    private func categoryIcon(_ name: String) -> String {
        if name.contains("短剧") { return "iphone" }
        if name.contains("电影") { return "film.fill" }
        if name.contains("电视剧") || name.contains("剧集") || name.contains("连续剧") {
            return "tv.fill"
        }
        if name.contains("综艺") { return "party.popper.fill" }
        if name.contains("动漫") || name.contains("动画") { return "wand.and.stars" }
        if name.contains("纪录") { return "globe.asia.australia.fill" }
        if name.contains("体育") { return "sportscourt.fill" }
        if name.contains("音乐") { return "music.note" }
        if name.contains("少儿") || name.contains("儿童") { return "teddybear.fill" }
        return "square.grid.2x2.fill"
    }

    private func categoryCard(title: String, subtitle: String, icon: String,
                              index: Int, selected: Bool,
                              action: @escaping () -> Void) -> some View {
        // 卡面底图借当前列表海报（按序轮换）压暗，列表为空时只剩渐变，不假造图
        let poster = vods.isEmpty ? "" : vods[index % vods.count].vodPic
        let palettes: [[Color]] = [
            [Color(red: 0.85, green: 0.25, blue: 0.35), Color(red: 0.45, green: 0.12, blue: 0.45)],
            [Color(red: 0.15, green: 0.45, blue: 0.95), Color(red: 0.10, green: 0.20, blue: 0.55)],
            [Color(red: 0.95, green: 0.55, blue: 0.15), Color(red: 0.70, green: 0.20, blue: 0.25)],
            [Color(red: 0.15, green: 0.70, blue: 0.55), Color(red: 0.08, green: 0.35, blue: 0.45)],
            [Color(red: 0.60, green: 0.35, blue: 0.95), Color(red: 0.30, green: 0.15, blue: 0.60)],
            [Color(red: 0.90, green: 0.35, blue: 0.65), Color(red: 0.50, green: 0.15, blue: 0.40)],
        ]
        return Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: palettes[index % palettes.count],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if !poster.isEmpty {
                    RemoteImage(urlString: poster, placeholderIcon: false)
                        .opacity(0.45)
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.72)],
                                   startPoint: .top, endPoint: .bottom)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text(title)
                        .font(.headline).foregroundColor(.white).lineLimit(1)
                    Text(subtitle)
                        .font(.caption).foregroundColor(.white.opacity(0.78)).lineLimit(1)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 148, height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(selected ? Color.white : Color.white.opacity(0.14),
                            lineWidth: selected ? 2 : 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.white)
                        .padding(8)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected ? "\(title)，已选中" : title)
    }

    /// 「推荐」海报行：横滑海报卡（评分徽章有数据才显示、备注胶囊、片名/年份）。
    private var recommendRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("推荐").font(.title3.bold()).foregroundColor(.white)
                Text(selectedType == nil ? "当前站点最新更新" : "当前分类推荐")
                    .font(.caption).foregroundColor(.gray)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(vods.prefix(15))) { vod in
                        NavigationLink {
                            if let site = store.currentSite {
                                DetailView(site: site, vodId: vod.vodId)
                            }
                        } label: {
                            RecommendPosterCard(vod: vod)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var posterGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedType == nil ? "更多推荐" : "分类列表")
                .font(.title3.bold()).foregroundColor(.white)
                .padding(.horizontal, 20)
            LazyVGrid(columns: [GridItem(.fixed(PosterCard.gridWidth), spacing: 12),
                                GridItem(.fixed(PosterCard.gridWidth), spacing: 12),
                                GridItem(.fixed(PosterCard.gridWidth), spacing: 12)],
                      spacing: 18) {
                ForEach(vods) { vod in
                    NavigationLink {
                        if let site = store.currentSite {
                            DetailView(site: site, vodId: vod.vodId)
                        }
                    } label: {
                        PosterCard(vod: vod)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if vod.id == vods.last?.id { Task { await loadMore() } }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func reload() async {
        guard let site = store.currentSite else { return }
        page = 1
        heroIndex = 0
        loading = true
        error = nil
        do {
            let resp = try await API.home(site: site, typeId: selectedType, page: 1)
            vods = resp.list
            if !resp.class.isEmpty { categories = resp.class }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func loadMore() async {
        guard let site = store.currentSite, !loading else { return }
        loading = true
        page += 1
        if let resp = try? await API.home(site: site, typeId: selectedType, page: page),
           !resp.list.isEmpty {
            vods += resp.list
        }
        loading = false
    }
}

/// 「推荐」行海报卡：圆角海报 + 评分徽章（有数据才显示）+ 备注胶囊 + 片名/年份。
struct RecommendPosterCard: View {
    let vod: Vod
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                RemoteImage(urlString: vod.vodPic)
                    .frame(width: 122, height: 183)
                    .clipped()
                if !vod.vodRemarks.isEmpty {
                    Text(vod.vodRemarks)
                        .font(.caption2.weight(.medium)).foregroundColor(.white)
                        .lineLimit(1)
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
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
            Text(vod.vodName)
                .font(.subheadline.weight(.medium)).foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 122, alignment: .leading)
            Text([vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray).lineLimit(1)
                .frame(width: 122, alignment: .leading)
        }
        .frame(width: 122)
    }
}

struct SitePickerView: View {
    @EnvironmentObject var store: Store
    var onPick: (Site) -> Void
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.supportedSites) { site in
                        Button(site.cleanName) { onPick(site) }
                            .foregroundColor(.white)
                            .listRowBackground(Color.white.opacity(0.07))
                    }
                } header: {
                    Text("采集站（iOS 可用）").foregroundColor(.gray)
                }
                if store.unsupportedCount > 0 {
                    Section {
                        Text("另有 \(store.unsupportedCount) 个爬虫站，iOS 不支持（电视版可用）")
                            .foregroundColor(.gray).font(.footnote)
                            .listRowBackground(Color.white.opacity(0.07))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("选择站点")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct EmptySourceView: View {
    @EnvironmentObject var store: Store
    @State private var input = ""
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56)).foregroundColor(.white)
            Text("mybox").font(.largeTitle).bold().foregroundColor(.white)
            Text("空壳，先填点播源地址").foregroundColor(.gray)
            TextField("https://…/config.json", text: $input)
                .autocapitalization(.none)
                .keyboardType(.URL)
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            Button {
                store.configURL = input.trimmingCharacters(in: .whitespaces)
                Task { await store.loadConfig() }
            } label: {
                Text("添加并加载").font(.headline).foregroundColor(.black)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            Button("使用自用源") {
                store.configURL = "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json"
                Task { await store.loadConfig() }
            }
            .foregroundColor(.white)
            if store.loadingConfig { ProgressView().tint(.white) }
            if let e = store.configError { Text(e).foregroundColor(.red).font(.footnote) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
