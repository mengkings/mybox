import SwiftUI
import UIKit

/// 自定义封面加载：相对路径拼接、协议相对、http 放行（ATS 已开）、
/// Referer/UA 防盗链头、失败重试一次、内存缓存。
struct RemoteImage: View {
    let urlString: String
    var placeholderIcon: Bool = true
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        // Color.clear 占位定尺寸，图片只作 overlay：原图 intrinsic 宽度
        // 绝不参与布局，防止 scaledToFill 撑爆父容器导致左右溢出遮挡。
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                } else {
                    Rectangle().fill(Color(white: 0.15))
                        .overlay(placeholderIcon
                            ? Image(systemName: "film").foregroundColor(.gray)
                            : nil)
                }
            }
            .clipped()
            .task(id: urlString) { await load() }
    }

    static func normalizedURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("/") { s = "https://tyyswimg3.com" + s }
        if !s.hasPrefix("http") { s = "https://" + s }
        return URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s)
    }

    private func load() async {
        guard let url = Self.normalizedURL(urlString) else { return }
        if let cached = ImageCache.shared.object(forKey: url.absoluteString as NSString) {
            image = cached; return
        }
        for attempt in 0..<2 {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
            if let host = url.host {
                req.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
            }
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let img = UIImage(data: data) {
                ImageCache.shared.setObject(img, forKey: url.absoluteString as NSString)
                image = img; return
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
        }
    }
}

final class ImageCache {
    static let shared = NSCache<NSString, UIImage>()
}
