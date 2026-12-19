import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var categories: [VodCategory] = []
    @State private var selectedType: String? = nil
    @State private var vods: [Vod] = []
    @State private var page = 1
    @State private var loading = false
    @State private var error: String?
    @State private var showSitePicker = false

    var body: some View {
        NavigationStack {
            Group {
                if store.configURL.isEmpty {
                    EmptySourceView()
                } else if store.currentSite == nil {
                    VStack(spacing: 12) {
                        if store.loadingConfig { ProgressView() }
                        Text(store.configError ?? "没有可用的采集站源（爬虫站 iOS 不支持）")
                            .foregroundColor(.gray).multilineTextAlignment(.center)
                    }.padding()
                } else {
                    content
                }
            }
            .background(Color.black)
            .navigationTitle(store.currentSite?.cleanName ?? "mybox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("换站") { showSitePicker = true }
                }
            }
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
            VStack(alignment: .leading, spacing: 14) {
                if let hero = vods.first, selectedType == nil {
                    NavigationLink {
                        if let site = store.currentSite {
                            DetailView(site: site, vodId: hero.vodId)
                        }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            AsyncImage(url: URL(string: hero.vodPic)) { phase in
                                switch phase {
                                case .success(let img): img.resizable().scaledToFill()
                                default: Rectangle().fill(Color(white: 0.16))
                                }
                            }
                            .frame(height: 260).clipped()
                            LinearGradient(colors: [.clear, .black.opacity(0.9)],
                                           startPoint: .center, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hero.vodName).font(.title2).bold().foregroundColor(.white)
                                Text([hero.vodYear, hero.typeName, hero.vodRemarks]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.subheadline).foregroundColor(.white.opacity(0.85))
                            }.padding()
                        }
                        .cornerRadius(14)
                    }
                    .padding(.horizontal)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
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
                    }.padding(.horizontal)
                }

                if let error {
                    Text(error).foregroundColor(.red).padding(.horizontal)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                          spacing: 14) {
                    ForEach(vods) { vod in
                        NavigationLink {
                            if let site = store.currentSite {
                                DetailView(site: site, vodId: vod.vodId)
                            }
                        } label: {
                            PosterCard(vod: vod)
                        }
                        .onAppear {
                            if vod.id == vods.last?.id { Task { await loadMore() } }
                        }
                    }
                }.padding(.horizontal)

                if loading { ProgressView().frame(maxWidth: .infinity).padding() }
            }
            .padding(.vertical, 10)
        }
        .refreshable { await reload() }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(selected ? Color(white: 0.85) : Color(white: 0.18))
            .foregroundColor(selected ? .black : .white)
            .cornerRadius(18)
    }

    private func reload() async {
        guard let site = store.currentSite else { return }
        page = 1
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
                Section("采集站（iOS 可用）") {
                    ForEach(store.supportedSites) { site in
                        Button(site.cleanName) { onPick(site) }
                            .foregroundColor(.primary)
                    }
                }
                if store.unsupportedCount > 0 {
                    Section {
                        Text("另有 \(store.unsupportedCount) 个爬虫站，iOS 不支持（电视版可用）")
                            .foregroundColor(.gray).font(.footnote)
                    }
                }
            }
            .navigationTitle("选择站点")
        }
    }
}

struct EmptySourceView: View {
    @EnvironmentObject var store: Store
    @State private var input = ""
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 56)).foregroundColor(.red)
            Text("mybox").font(.largeTitle).bold().foregroundColor(.white)
            Text("空壳，先填点播源地址").foregroundColor(.gray)
            TextField("https://…/config.json", text: $input)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .keyboardType(.URL)
            Button("添加并加载") {
                store.configURL = input.trimmingCharacters(in: .whitespaces)
                Task { await store.loadConfig() }
            }
            .buttonStyle(.borderedProminent)
            Button("使用自用源") {
                store.configURL = "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json"
                Task { await store.loadConfig() }
            }
            .foregroundColor(.white)
            if store.loadingConfig { ProgressView() }
            if let e = store.configError { Text(e).foregroundColor(.red).font(.footnote) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
