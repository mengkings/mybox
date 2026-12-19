import SwiftUI
import AVKit

struct PosterCard: View {
    let vod: Vod
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: URL(string: vod.vodPic)) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    default:
                        Rectangle().fill(Color(white: 0.16))
                            .overlay(Image(systemName: "film").foregroundColor(.gray))
                    }
                }
                .frame(height: 168)
                .frame(maxWidth: .infinity)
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
            Text([vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray).lineLimit(1)
        }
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
                AsyncImage(url: URL(string: vod.vodPic)) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    default:
                        Rectangle().fill(Color(white: 0.16))
                            .overlay(Image(systemName: "film").foregroundColor(.gray))
                    }
                }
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

struct PlayerView: UIViewControllerRepresentable {
    let url: String
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        if let u = URL(string: url) {
            vc.player = AVPlayer(url: u)
            vc.player?.play()
        }
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct PlayingItem: Identifiable {
    let title: String
    let url: String
    var id: String { url }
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
                        }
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
                        .padding(.horizontal, 20)
                    }
                    if vod.lines.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 9) {
                                ForEach(Array(vod.lines.enumerated()), id: \.offset) { i, line in
                                    Button(line.name) { lineIndex = i }
                                        .font(.subheadline.weight(i == lineIndex ? .semibold : .regular))
                                        .padding(.horizontal, 16).padding(.vertical, 8)
                                        .background(i == lineIndex ? Color.white : Color.white.opacity(0.14),
                                                    in: Capsule())
                                        .foregroundColor(i == lineIndex ? .black : .white)
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    if let line = vod.lines[safe: lineIndex] ?? vod.lines.first {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("选集").font(.title3.bold()).foregroundColor(.white)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10)], spacing: 10) {
                                ForEach(line.episodes) { ep in
                                    Button(ep.name) {
                                        playing = PlayingItem(title: "\(vod.vodName) \(ep.name)", url: ep.url)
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
                        .padding(.horizontal, 20)
                    }
                    Spacer(minLength: 110)
                }
            } else {
                Text(error ?? "加载失败").foregroundColor(.gray).padding(.top, 120)
            }
        }
        .background(Color.black)
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(item: $playing) { item in
            PlayerView(url: item.url).ignoresSafeArea()
                .overlay(alignment: .topLeading) {
                    Button {
                        playing = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title).foregroundColor(.white.opacity(0.85))
                    }.padding()
                }
        }
        .task {
            do {
                vod = try await API.detail(site: site, vodId: vodId)
                if let vod {
                    store.addHistory(vod.saved(site: site))
                    if autoplay, let first = vod.lines.first?.episodes.first {
                        playing = PlayingItem(title: vod.vodName, url: first.url)
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private func hero(_ vod: Vod) -> some View {
        ZStack(alignment: .bottom) {
            AsyncImage(url: URL(string: vod.vodPic)) { phase in
                switch phase {
                case .success(let img): img.resizable().scaledToFill()
                default: Rectangle().fill(Color(white: 0.14))
                }
            }
            .frame(height: UIScreen.main.bounds.height * 0.62)
            .frame(maxWidth: .infinity)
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
                    if let first = vod.lines.first?.episodes.first {
                        Button {
                            playing = PlayingItem(title: vod.vodName, url: first.url)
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
