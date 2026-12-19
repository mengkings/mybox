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
                .frame(height: 170)
                .clipped()
                if !vod.vodRemarks.isEmpty {
                    Text(vod.vodRemarks)
                        .font(.caption2).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.black.opacity(0.65))
                        .cornerRadius(4).padding(6)
                }
            }
            .cornerRadius(10)
            Text(vod.vodName).font(.subheadline).lineLimit(1).foregroundColor(.white)
            Text([vod.vodYear, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundColor(.gray).lineLimit(1)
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

struct DetailView: View {
    @EnvironmentObject var store: Store
    let site: Site
    let vodId: String
    @State private var vod: Vod?
    @State private var loading = true
    @State private var error: String?
    @State private var lineIndex = 0
    @State private var playing: PlayingItem?

    var body: some View {
        ScrollView {
            if loading {
                ProgressView().padding(.top, 80)
            } else if let vod {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack(alignment: .bottomLeading) {
                        AsyncImage(url: URL(string: vod.vodPic)) { phase in
                            switch phase {
                            case .success(let img): img.resizable().scaledToFill()
                            default: Rectangle().fill(Color(white: 0.16))
                            }
                        }
                        .frame(height: 300).clipped()
                        LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vod.vodName).font(.title).bold().foregroundColor(.white)
                            Text([vod.vodYear, vod.vodArea, vod.typeName, vod.vodRemarks]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundColor(.white.opacity(0.85))
                        }.padding()
                    }
                    HStack(spacing: 12) {
                        if let first = vod.lines.first?.episodes.first {
                            Button {
                                playing = PlayingItem(title: vod.vodName, url: first.url)
                            } label: {
                                Label("播放", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                            }
                            .background(Color.white).foregroundColor(.black).cornerRadius(24)
                        }
                        Button {
                            store.toggleFavorite(vod.saved(site: site))
                        } label: {
                            Image(systemName: store.isFavorite(vod.saved(site: site)) ? "star.fill" : "star")
                                .padding(12)
                        }
                        .background(Color(white: 0.2)).foregroundColor(.white).cornerRadius(24)
                    }.padding(.horizontal)

                    if !vod.cleanContent.isEmpty {
                        Text(vod.cleanContent).font(.body).foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal)
                    }
                    if !vod.vodActor.isEmpty {
                        Text("主演：\(vod.vodActor)").font(.subheadline).foregroundColor(.gray)
                            .padding(.horizontal)
                    }
                    if vod.lines.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(Array(vod.lines.enumerated()), id: \.offset) { i, line in
                                    Button(line.name) { lineIndex = i }
                                        .padding(.horizontal, 14).padding(.vertical, 7)
                                        .background(i == lineIndex ? Color.white : Color(white: 0.2))
                                        .foregroundColor(i == lineIndex ? .black : .white)
                                        .cornerRadius(18)
                                }
                            }.padding(.horizontal)
                        }
                    }
                    if let line = vod.lines[safe: lineIndex] ?? vod.lines.first {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)], spacing: 10) {
                            ForEach(line.episodes) { ep in
                                Button(ep.name) {
                                    playing = PlayingItem(title: "\(vod.vodName) \(ep.name)", url: ep.url)
                                }
                                .font(.subheadline).lineLimit(1)
                                .frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(Color(white: 0.16)).foregroundColor(.white)
                                .cornerRadius(10)
                            }
                        }.padding(.horizontal)
                    }
                    Spacer(minLength: 30)
                }
            } else {
                Text(error ?? "加载失败").foregroundColor(.gray).padding(.top, 80)
            }
        }
        .background(Color.black)
        .navigationBarTitleDisplayMode(.inline)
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
                if let vod { store.addHistory(vod.saved(site: site)) }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
