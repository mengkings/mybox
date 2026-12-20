import Foundation
import CryptoKit
import NodeMobile

/// 猫爪（CatVod）JS 源引擎：内嵌 Node.js 运行时（NodeMobile）跑源脚本，
/// 脚本在本机 127.0.0.1:9988 起 HTTP 服务，App 再按 CatVod 协议调
/// /config 与 /spider/:key/:type/{home,category,search,detail,play}。
/// 注意：node_start 一个进程只能跑一次，换另一个猫爪源需重启 App。
///
/// 1.5.0 闪退防护（1.4.0 输入猫爪源即闪退）：
/// - 拦截 process.exit：源脚本报错调 exit 会直接退掉整个 App，看起来像闪退。
/// - chdir 到可写目录 + HOME/TMPDIR 环境：默认 cwd 是沙盒根，脚本写缓存
///   失败同样可能 exit/抛错。
/// - stdout/stderr 重定向到日志文件：console.log 写关闭的管道可能 SIGPIPE，
///   且日志落盘后下次启动可在设置「引擎日志」查看。
/// - 信号/未捕获异常落盘标记，区分真崩溃与脚本退出。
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
                return "猫爪引擎启动超时，详情见设置「引擎日志」"
            }
        }
    }

    // MARK: - 日志落盘

    static var workDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("catvod", isDirectory: true)
    }
    static var logURL: URL { workDir.appendingPathComponent("engine.log") }

    static func log(_ msg: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }

    static func readLog() -> String {
        guard let s = try? String(contentsOf: logURL, encoding: .utf8), !s.isEmpty else {
            return "暂无日志。填猫爪源启动引擎后，日志会记录在这里。"
        }
        return String(s.suffix(20000))
    }

    private static var crashHandlersInstalled = false
    private static func installCrashHandlers() {
        guard !crashHandlersInstalled else { return }
        crashHandlersInstalled = true
        NSSetUncaughtExceptionHandler { e in
            CatNodeEngine.log("未捕获异常: \(e.name.rawValue) \(e.reason ?? "")")
        }
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGPIPE] {
            signal(sig) { s in
                // 异步信号安全：只 write 固定标记到日志 fd
                let msg = "[crash] signal received\n"
                msg.withCString { _ = write(2, $0, strlen($0)) }
                signal(s, SIG_DFL)
                raise(s)
            }
        }
        signal(SIGPIPE, SIG_IGN)
    }

    /// 从 index.js.md5 文本里取第一个 32 位十六进制校验值
    static func firstMD5(in text: String) -> String? {
        let lower = text.lowercased()
        var run = ""
        for ch in lower {
            if ch.isHexDigit { run.append(ch) } else {
                if run.count == 32 { return run }
                run = ""
            }
        }
        return run.count == 32 ? run : nil
    }

    /// 地址是猫爪源：index.js.md5（校验文件，同目录 index.js 为脚本）或直填 index.js
    static func isCatSource(_ urlString: String) -> Bool {
        let u = urlString.trimmingCharacters(in: .whitespaces).lowercased()
        let path = u.components(separatedBy: "?").first ?? u
        return path.hasSuffix(".js.md5") || path.hasSuffix(".js")
    }

    func ensureStarted(sourceURL: String,
                       onPhase: @MainActor @escaping (String) -> Void = { _ in }) async throws {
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
        let task = Task { try await self.boot(sourceURL: sourceURL, onPhase: onPhase) }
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

    private func boot(sourceURL: String,
                      onPhase: @MainActor @escaping (String) -> Void) async throws {
        Self.installCrashHandlers()
        Self.log("=== 引擎启动 source=\(sourceURL)")
        let fm = FileManager.default
        let dir = Self.workDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let scriptFile = dir.appendingPathComponent("index.js")

        var scriptURL = sourceURL.trimmingCharacters(in: .whitespaces)
        let isMD5 = scriptURL.lowercased().hasSuffix(".md5")
        // 猫爪源先对比 MD5：本地缓存脚本与远端校验值一致就不重复下载
        var cacheFresh = false
        if isMD5 {
            await onPhase("正在对比 MD5")
            if let md5Data = try? await API.fetchData(scriptURL),
               let text = String(data: md5Data, encoding: .utf8),
               let remote = Self.firstMD5(in: text),
               let local = try? Data(contentsOf: scriptFile), local.count > 100 {
                let localMD5 = Insecure.MD5.hash(data: local)
                    .map { String(format: "%02x", $0) }.joined()
                cacheFresh = (localMD5 == remote)
                Self.log("MD5 对比 remote=\(remote) local=\(localMD5) fresh=\(cacheFresh)")
            }
            scriptURL = String(scriptURL.dropLast(4))
        }
        if cacheFresh {
            await onPhase("文件已是最新，正在启动引擎")
            Self.log("脚本缓存未变，跳过下载")
        } else {
            await onPhase("正在下载文件")
            let data: Data
            do {
                data = try await API.fetchData(scriptURL)
            } catch {
                Self.log("脚本下载失败: \(error.localizedDescription)")
                throw EngineError.downloadFailed(error.localizedDescription)
            }
            guard data.count > 100 else { throw EngineError.downloadFailed("脚本为空") }
            Self.log("脚本下载成功 \(data.count) 字节")
            try data.write(to: scriptFile)
            await onPhase("正在启动引擎")
        }
        let bootstrap = dir.appendingPathComponent("bootstrap.js")
        try Self.bootstrapJS.write(to: bootstrap, atomically: true, encoding: .utf8)

        // 环境与工作目录：脚本写缓存/临时文件必须落在沙盒可写区
        setenv("HOME", dir.path, 1)
        setenv("TMPDIR", NSTemporaryDirectory(), 1)
        setenv("PORT", "\(Self.port)", 1)
        fm.changeCurrentDirectoryPath(dir.path)

        // stdout/stderr → 日志文件（防 SIGPIPE + 落盘可查）
        let logPath = Self.logURL.path
        if !fm.fileExists(atPath: logPath) { fm.createFile(atPath: logPath, contents: nil) }
        freopen(logPath, "a", stdout)
        freopen(logPath, "a", stderr)
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)
        Self.log("node_start 线程启动")

        let thread = Thread {
            var args: [UnsafeMutablePointer<CChar>?] = [
                strdup("node"),
                strdup(bootstrap.path),
                nil,
            ]
            let rc = node_start(2, &args)
            CatNodeEngine.log("node_start 返回 rc=\(rc)")
        }
        thread.stackSize = 16 * 1024 * 1024
        thread.name = "catvod-node"
        thread.start()

        for i in 0..<180 {
            if await Self.healthOK() {
                Self.log("健康检查通过，引擎就绪（约 \(Double(i) * 0.5) 秒）")
                return
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        Self.log("启动超时 90 秒，health 未通")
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

    /// 引导脚本：拦截 process.exit（防脚本退掉整个 App）、定 cwd/端口、
    /// 兼容引导壳（下载真身 bundle 再 require）。
    private static let bootstrapJS = """
    'use strict';
    const fs = require('fs');
    const path = require('path');
    try { process.chdir(__dirname); } catch (e) {}
    process.env.PORT = '\(port)';
    process.env.HOST = '127.0.0.1';
    process.env.CATPAW_CACHE_DIR = __dirname;
    process.env.HOME = __dirname;
    const realExit = process.exit.bind(process);
    process.exit = function (code) {
      console.log('[catvod] process.exit 被拦截 code=' + code);
    };
    process.on('uncaughtException', (e) =>
      console.log('[catvod] uncaught', e && e.stack || e));
    process.on('unhandledRejection', (e) =>
      console.log('[catvod] rejection', e && e.stack || e));
    console.log('[catvod] bootstrap cwd=' + process.cwd());
    const Module = require('module');
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (/real-[0-9a-f]+\\.cjs$/i.test(String(request))) {
        process.argv[1] = path.join(__dirname, 'index.js');
        delete process.env.CATVOD_DISABLE_AUTOSTART;
        console.log('[catvod] 加载真身 ' + request);
      }
      return origLoad.apply(this, arguments);
    };
    try {
      const m = require('./index.js');
      console.log('[catvod] index.js 已加载 exports=' + Object.keys(m || {}).join(','));
      if (m && typeof m.start === 'function') {
        Promise.resolve(m.start()).catch((e) =>
          console.log('[catvod] start settled:', e && e.message));
      }
    } catch (e) {
      console.log('[catvod] require failed:', e && e.stack || e);
    }
    """
}
