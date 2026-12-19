import Foundation
import NodeMobile

/// 猫爪（CatVod）JS 源引擎：内嵌 Node.js 运行时（NodeMobile）跑源脚本，
/// 脚本在本机 127.0.0.1:9988 起 HTTP 服务，App 再按 CatVod 协议调
/// /config 与 /spider/:key/:type/{home,category,search,detail,play}。
/// MiraPlay 能直填王二小就是这个原理；此前 mybox iOS 没引擎，只能用采集站。
/// 注意：node_start 一个进程只能跑一次，换另一个猫爪源需重启 App。
final class CatNodeEngine {
    static let shared = CatNodeEngine()
    static let port = 9988
    static var baseURL: String { "http://127.0.0.1:\(port)" }

    private let lock = NSLock()
    private var startedSource: String?
    private var starting: Task<Void, Error>?

    enum EngineError: LocalizedError {
        case switchSourceNeedsRestart
        case downloadFailed(String)
        case startTimeout
        var errorDescription: String? {
            switch self {
            case .switchSourceNeedsRestart:
                return "已在运行另一个猫爪源，切换猫爪源需先退出重开 App"
            case .downloadFailed(let m):
                return "猫爪源下载失败：\(m)"
            case .startTimeout:
                return "猫爪引擎启动超时（源脚本下载或初始化太慢），稍后再试"
            }
        }
    }

    /// 地址是猫爪源：index.js.md5（校验文件，同目录 index.js 为脚本）或直填 index.js
    static func isCatSource(_ urlString: String) -> Bool {
        let u = urlString.trimmingCharacters(in: .whitespaces).lowercased()
        let path = u.components(separatedBy: "?").first ?? u
        return path.hasSuffix(".js.md5") || path.hasSuffix(".js")
    }

    func ensureStarted(sourceURL: String) async throws {
        lock.lock()
        if let started = startedSource {
            lock.unlock()
            if started == sourceURL {
                if await Self.healthOK() { return }
                throw EngineError.startTimeout
            }
            throw EngineError.switchSourceNeedsRestart
        }
        if let task = starting {
            lock.unlock()
            try await task.value
            return
        }
        let task = Task { try await self.boot(sourceURL: sourceURL) }
        starting = task
        lock.unlock()
        do {
            try await task.value
            lock.lock(); startedSource = sourceURL; starting = nil; lock.unlock()
        } catch {
            lock.lock(); starting = nil; lock.unlock()
            throw error
        }
    }

    private func boot(sourceURL: String) async throws {
        // .md5 是校验文件，脚本是同目录去掉 .md5 的 index.js
        var scriptURL = sourceURL.trimmingCharacters(in: .whitespaces)
        if scriptURL.lowercased().hasSuffix(".md5") {
            scriptURL = String(scriptURL.dropLast(4))
        }
        let data: Data
        do {
            data = try await API.fetchData(scriptURL)
        } catch {
            throw EngineError.downloadFailed(error.localizedDescription)
        }
        guard data.count > 100 else { throw EngineError.downloadFailed("脚本为空") }

        let fm = FileManager.default
        let dir = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("catvod", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: dir.appendingPathComponent("index.js"))
        let bootstrap = dir.appendingPathComponent("bootstrap.js")
        try Self.bootstrapJS.write(to: bootstrap, atomically: true, encoding: .utf8)

        // Node 需要大栈，单独线程跑 node_start（阻塞不返回）
        let thread = Thread {
            var args: [UnsafeMutablePointer<CChar>?] = [
                strdup("node"),
                strdup(bootstrap.path),
                nil,
            ]
            _ = node_start(2, &args)
        }
        thread.stackSize = 8 * 1024 * 1024
        thread.name = "catvod-node"
        thread.start()

        // 壳脚本还要下载真身 bundle（数 MB），给足 90 秒
        for _ in 0..<180 {
            if await Self.healthOK() { return }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw EngineError.startTimeout
    }

    static func healthOK() async -> Bool {
        guard let url = URL(string: "\(baseURL)/health") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 2)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(data: data, encoding: .utf8)?.contains("ok") == true
    }

    /// 引导脚本：定端口、缓存目录；兼容引导壳（下载真身 bundle 再 require）——
    /// 真身只在 argv[1] 以 index.js 结尾时自启，require 它之前把 argv 指回
    /// index.js 并清掉禁用自启标记；壳随后因真身未导出 start 抛错属预期，
    /// 服务已在起，吞掉即可。普通单文件源导出 start 则正常调用。
    private static let bootstrapJS = """
    'use strict';
    process.env.PORT = '\(port)';
    process.env.HOST = '127.0.0.1';
    process.env.CATPAW_CACHE_DIR = __dirname;
    const Module = require('module');
    const path = require('path');
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (/real-[0-9a-f]+\\.cjs$/i.test(String(request))) {
        process.argv[1] = path.join(__dirname, 'index.js');
        delete process.env.CATVOD_DISABLE_AUTOSTART;
      }
      return origLoad.apply(this, arguments);
    };
    process.on('uncaughtException', (e) => console.log('[catvod] uncaught', e && e.message));
    process.on('unhandledRejection', (e) => console.log('[catvod] rejection', e && e.message));
    try {
      const m = require('./index.js');
      if (m && typeof m.start === 'function') {
        Promise.resolve(m.start()).catch((e) =>
          console.log('[catvod] start settled:', e && e.message));
      }
    } catch (e) {
      console.log('[catvod] require failed:', e && e.message);
    }
    """
}
