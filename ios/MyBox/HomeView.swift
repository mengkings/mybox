import SwiftUI
import Combine

/// 首页按 Apple TV 手机版对齐：全屏沉浸 Hero 轮播（片名大标题居中、类型元数据行、
/// 白胶囊「播放/详情」+ 圆形「+」收藏、轮播圆点），下方榜单横滑海报行带排名大数字，
/// 再接分类胶囊与海报网格。深色底，内容避开悬浮毛玻璃底栏。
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
                categoryChips
                if let error {
                    Text(error).foregroundColor(.red).padding(.horizontal, 20)
                }
                if vods.count > 3 { rankingRow }
                posterGrid
                if loading {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding()
                }
                Spacer(minLength: 110)
            }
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
            AsyncImage(url: URL(string: vod.vodPic)) { phase in
                switch phase {
                case .success(let img):
                    img.resizable().scaledToFill()
                default:
                    Rectangle().fill(Color(white: 0.14))
                        .overlay(Image(systemName: "film").font(.largeTitle).foregroundColor(.gray))
                }
            }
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
                Text(metadataLine(vod))
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                heroButtons(vod)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 52)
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

    // MARK: - 分类 / 榜单 / 网格

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                chip("更新推荐", selected: selectedType == nil) {
                    selectedType = nil
                    Task { await reload() }
                }
                ForEach(categories) { cat in
                    chip(cat.typeName, selected: selectedType == cat.typeId) {
                        selectedType = cat.typeId
                        Task { await reload() }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var rankingRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("热门榜单").font(.title3.bold()).foregroundColor(.white)
                Text("当前站点最新更新").font(.caption).foregroundColor(.gray)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 20) {
                    ForEach(Array(vods.prefix(10).enumerated()), id: \.element.id) { i, vod in
                        NavigationLink {
                            if let site = store.currentSite {
                                DetailView(site: site, vodId: vod.vodId)
                            }
                        } label: {
                            RankedPosterCard(rank: i + 1, vod: vod)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var posterGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedType == nil ? "全部推荐" : "分类列表")
                .font(.title3.bold()).foregroundColor(.white)
                .padding(.horizontal, 20)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                GridItem(.flexible(), spacing: 14),
                                GridItem(.flexible(), spacing: 14)],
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

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(selected ? Color.white : Color.white.opacity(0.14), in: Capsule())
            .foregroundColor(selected ? .black : .white)
            .buttonStyle(.plain)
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
