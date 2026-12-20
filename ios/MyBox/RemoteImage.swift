import SwiftUI
import UIKit
import ImageIO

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
            s = CatNodeEngine.baseURL + s // 代理 9989 / 直连回落 9988，跟随引擎实际端口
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

    /// 批量预取（限 6 并发）：首页首屏海报后台先下
    static func prefetch(_ urls: [String]) {
        let list = Array(Set(urls.filter { !$0.isEmpty })).prefix(36)
        guard !list.isEmpty else { return }
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for u in list {
                    if running >= 6 { await group.next(); running -= 1 }
                    running += 1
                    group.addTask { _ = await fetchImage(u) }
                }
            }
        }
    }

    /// 在途请求去重：同一图多处同时要，只发一个请求
    private final class InFlight {
        static let shared = InFlight()
        private var tasks: [String: Task<UIImage?, Never>] = [:]
        private let lock = NSLock()
        func task(for key: String, make: () -> Task<UIImage?, Never>) -> Task<UIImage?, Never> {
            lock.lock(); defer { lock.unlock() }
            if let t = tasks[key] { return t }
            let t = make(); tasks[key] = t; return t
        }
        func clear(_ key: String) { lock.lock(); tasks[key] = nil; lock.unlock() }
    }

    static func fetchImage(_ urlString: String) async -> UIImage? {
        let resolved = resolve(urlString)
        guard let url = resolved.url else { return nil }
        if let cached = ImageCache.shared.object(forKey: url.absoluteString as NSString) {
            return cached
        }
        let key = url.absoluteString
        let task = InFlight.shared.task(for: key) {
            Task { await download(resolved: resolved, url: url) }
        }
        let img = await task.value
        InFlight.shared.clear(key)
        return img
    }

    private static func download(resolved: (url: URL?, headers: [String: String]),
                                 url: URL) async -> UIImage? {
        for attempt in 0..<2 {
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
            if let host = url.host {
                req.setValue(host.contains("doubanio.com") ? "https://m.douban.com/movie/" : "https://\(host)/",
                             forHTTPHeaderField: "Referer")
            }
            for (k, v) in resolved.headers { req.setValue(v, forHTTPHeaderField: k) }
            if let (data, resp) = try? await API.session.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let img = downsampled(data, maxPixel: 720) {
                ImageCache.shared.setObject(img, forKey: url.absoluteString as NSString,
                                            cost: Int(img.size.width * img.size.height * 4))
                return img
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        return nil
    }

    private func load() async {
        if let img = await Self.fetchImage(urlString) { image = img }
        else { onFailure?() }
    }

    /// 降采样解码：海报原图常 1600px+，显示只要 ~400px，
    /// 按 720 上限解码，内存从 ~15MB/张降到 ~1MB，滚动不卡。
    static func downsampled(_ data: Data, maxPixel: Int) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)
        else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

final class ImageCache {
    static let shared: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 120 * 1024 * 1024
        c.countLimit = 300
        return c
    }()
}
