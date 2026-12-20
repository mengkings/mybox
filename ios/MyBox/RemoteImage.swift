import SwiftUI
import UIKit

/// 自定义封面加载：相对路径拼接、协议相对、http 放行（ATS 已开）、
/// Referer/UA 防盗链头、失败重试一次、内存缓存。
struct RemoteImage: View {
    let urlString: String
    var placeholderIcon: Bool = true
    var contentMode: ContentMode = .fill
    var onFailure: (() -> Void)? = nil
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
        if s.hasPrefix("/imageProxy") || s.hasPrefix("/proxy") || s.hasPrefix("/spider") {
            s = "http://127.0.0.1:9988" + s
        } else if s.hasPrefix("/") { s = "https://tyyswimg3.com" + s }
        if !s.hasPrefix("http") { s = "https://" + s }
        return URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s)
    }

    /// 猫爪引擎海报走 /imageProxy?url=<双重编码的真实图>&customHeaders=<JSON>，
    /// 引擎对双重编码回 400。解出内层真实图直连，并带上 customHeaders。
    static func resolve(_ raw: String) -> (url: URL?, headers: [String: String]) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.contains("imageProxy") else { return (normalizedURL(s), [:]) }
        // 手工拆 query：URLComponents 只解一层，内层仍是 %253A 形式
        var params: [String: String] = [:]
        if let q = s.split(separator: "?", maxSplits: 1).last {
            for pair in q.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { params[String(kv[0])] = String(kv[1]) }
            }
        }
        func fullyDecode(_ v: String?) -> String? {
            guard var cur = v else { return nil }
            for _ in 0..<3 {
                guard let dec = cur.removingPercentEncoding, dec != cur else { break }
                cur = dec
            }
            return cur
        }
        var headers: [String: String] = [:]
        if let hRaw = fullyDecode(params["customHeaders"]),
           let data = hRaw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in obj { headers[k] = "\(v)" }
        }
        if let inner = fullyDecode(params["url"]), inner.hasPrefix("http") {
            return (normalizedURL(inner), headers)
        }
        // 解不出内层就把单次编码的代理地址发给引擎（不再双重编码）
        return (normalizedURL(s), headers)
    }

    /// 预加载进缓存（大封面高清图先下好再显示，避免先闪低清再换图）
    static func preload(_ urlString: String) async -> Bool {
        await fetchImage(urlString) != nil
    }

    static func fetchImage(_ urlString: String) async -> UIImage? {
        let resolved = resolve(urlString)
        guard let url = resolved.url else { return nil }
        if let cached = ImageCache.shared.object(forKey: url.absoluteString as NSString) {
            return cached
        }
        for attempt in 0..<2 {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
            if let host = url.host {
                req.setValue(host.contains("doubanio.com") ? "https://m.douban.com/movie/" : "https://\(host)/",
                             forHTTPHeaderField: "Referer")
            }
            for (k, v) in resolved.headers { req.setValue(v, forHTTPHeaderField: k) }
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let img = UIImage(data: data) {
                ImageCache.shared.setObject(img, forKey: url.absoluteString as NSString)
                return img
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
        }
        return nil
    }

    private func load() async {
        if let img = await Self.fetchImage(urlString) { image = img }
        else { onFailure?() }
    }
}

final class ImageCache {
    static let shared = NSCache<NSString, UIImage>()
}
