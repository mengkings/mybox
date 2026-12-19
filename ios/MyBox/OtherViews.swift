import SwiftUI

struct LiveView: View {
    @EnvironmentObject var store: Store
    @State private var channels: [LiveChannel] = []
    @State private var loading = false
    @State private var error: String?
    @State private var playing: PlayingItem?
    @State private var sourceIndex: [String: Int] = [:]

    var groups: [(String, [LiveChannel])] {
        var order: [String] = []
        var map: [String: [LiveChannel]] = [:]
        for ch in channels {
            if map[ch.group] == nil { order.append(ch.group) }
            map[ch.group, default: []].append(ch)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.effectiveLiveURL.isEmpty {
                    Text("先在首页填源地址，直播会随源带入；或到「我的」单独填直播地址")
                        .foregroundColor(.gray).padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if loading && channels.isEmpty {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error, channels.isEmpty {
                    VStack(spacing: 12) {
                        Text(error).foregroundColor(.red)
                        Button("重试") { Task { await load() } }
                            .foregroundColor(.white)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(groups, id: \.0) { group, list in
                            Section {
                                ForEach(list) { ch in
                                    HStack {
                                        Button {
                                            let idx = sourceIndex[ch.id] ?? 0
                                            if let url = ch.urls[safe: idx] ?? ch.urls.first {
                                                playing = PlayingItem(title: ch.name, url: url)
                                            }
                                        } label: {
                                            HStack {
                                                Image(systemName: "tv").foregroundColor(.white)
                                                Text(ch.name).foregroundColor(.white)
                                                Spacer()
                                                Text("\(ch.urls.count) 源")
                                                    .font(.caption).foregroundColor(.gray)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        if ch.urls.count > 1 {
                                            Button("换源") {
                                                let cur = sourceIndex[ch.id] ?? 0
                                                sourceIndex[ch.id] = (cur + 1) % ch.urls.count
                                            }
                                            .font(.caption)
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(Color.white.opacity(0.14), in: Capsule())
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .listRowBackground(Color.white.opacity(0.06))
                                }
                            } header: {
                                Text(group).foregroundColor(.gray)
                            }
                        }
                        Color.clear.frame(height: 90)
                            .listRowBackground(Color.clear)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color.black)
            .navigationTitle("直播")
            .task { if channels.isEmpty { await load() } }
            .refreshable { await load() }
            .fullScreenCover(item: $playing) { item in
                PlayerView(url: item.url).ignoresSafeArea()
                    .overlay(alignment: .topLeading) {
                        Button { playing = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title).foregroundColor(.white.opacity(0.85))
                        }.padding()
                    }
            }
        }
    }

    private func load() async {
        guard !store.effectiveLiveURL.isEmpty else { return }
        loading = true
        error = nil
        do {
            channels = try await API.loadLive(store.effectiveLiveURL)
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct SearchView: View {
    @EnvironmentObject var store: Store
    @State private var keyword = ""
    @State private var results: [(Site, Vod)] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            Group {
                if searching {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if results.isEmpty {
                    Text(keyword.isEmpty ? "搜全部采集站" : "没搜到")
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                            GridItem(.flexible(), spacing: 14),
                                            GridItem(.flexible(), spacing: 14)],
                                  spacing: 18) {
                            ForEach(Array(results.enumerated()), id: \.offset) { _, pair in
                                NavigationLink {
                                    DetailView(site: pair.0, vodId: pair.1.vodId)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        PosterCard(vod: pair.1)
                                        Text(pair.0.cleanName).font(.caption2).foregroundColor(.gray)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 120)
                    }
                }
            }
            .background(Color.black)
            .navigationTitle("搜索")
            .searchable(text: $keyword, prompt: "片名")
            .onSubmit(of: .search) { Task { await search() } }
        }
    }

    private func search() async {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        searching = true
        results = []
        let sites = Array(store.supportedSites.prefix(10))
        await withTaskGroup(of: [(Site, Vod)].self) { group in
            for site in sites {
                group.addTask {
                    let vods = (try? await API.search(site: site, keyword: kw)) ?? []
                    return vods.map { (site, $0) }
                }
            }
            for await batch in group { results += batch }
        }
        searching = false
    }
}

struct MineView: View {
    @EnvironmentObject var store: Store
    @State private var configInput = ""
    @State private var liveInput = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("https://…/config.json", text: $configInput)
                        .autocapitalization(.none).keyboardType(.URL)
                        .foregroundColor(.white)
                    Button("保存并重新加载") {
                        store.configURL = configInput.trimmingCharacters(in: .whitespaces)
                        Task { await store.loadConfig() }
                    }
                    .foregroundColor(.white)
                    if store.loadingConfig { ProgressView().tint(.white) }
                    if let e = store.configError { Text(e).foregroundColor(.red).font(.footnote) }
                    Text("可用采集站 \(store.supportedSites.count) 个，爬虫站 \(store.unsupportedCount) 个 iOS 不支持")
                        .font(.footnote).foregroundColor(.gray)
                } header: {
                    Text("点播源地址").foregroundColor(.gray)
                }
                Section {
                    TextField("https://…/live.txt 或 .m3u", text: $liveInput)
                        .autocapitalization(.none).keyboardType(.URL)
                        .foregroundColor(.white)
                    Button("保存直播地址") {
                        store.liveURL = liveInput.trimmingCharacters(in: .whitespaces)
                    }
                    .foregroundColor(.white)
                } header: {
                    Text("直播源地址（留空用点播源自带）").foregroundColor(.gray)
                }
                Section {
                    if store.favorites.isEmpty { Text("暂无").foregroundColor(.gray) }
                    ForEach(store.favorites) { item in savedRow(item) }
                } header: {
                    Text("收藏").foregroundColor(.gray)
                }
                Section {
                    if store.history.isEmpty { Text("暂无").foregroundColor(.gray) }
                    ForEach(store.history) { item in savedRow(item) }
                    if !store.history.isEmpty {
                        Button("清空历史", role: .destructive) { store.clearHistory() }
                    }
                } header: {
                    Text("历史").foregroundColor(.gray)
                }
                Section {
                    Text("mybox iOS 1.0.0 · 孟伟 · mengkings\n采集站可用，爬虫站（type 3）iOS 不支持，电视版可用。")
                        .font(.footnote).foregroundColor(.gray)
                }
                Color.clear.frame(height: 90)
                    .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("我的")
            .onAppear {
                configInput = store.configURL
                liveInput = store.liveURL
            }
        }
    }

    @ViewBuilder
    private func savedRow(_ item: SavedItem) -> some View {
        if let site = store.supportedSites.first(where: { $0.key == item.siteKey }) {
            NavigationLink {
                DetailView(site: site, vodId: item.vodId)
            } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: item.vodPic)) { phase in
                        switch phase {
                        case .success(let img): img.resizable().scaledToFill()
                        default: Rectangle().fill(Color(white: 0.2))
                        }
                    }
                    .frame(width: 44, height: 62).clipped().cornerRadius(6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.vodName).foregroundColor(.white).lineLimit(1)
                        Text("\(item.siteName) · \(item.remarks)")
                            .font(.caption).foregroundColor(.gray).lineLimit(1)
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.06))
        } else {
            Text(item.vodName).foregroundColor(.white)
                .listRowBackground(Color.white.opacity(0.06))
        }
    }
}
