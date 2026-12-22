import Foundation
#if !os(tvOS)
import CryptoKit
import NodeMobile

/// 猫爪（CatVod）JS 源引擎：内嵌 Node.js 运行时（NodeMobile）跑源脚本。
///
/// 2.0.0 直接换源（不退 App）：node_start 一个进程只能跑一次，旧版换猫爪源
/// 必须退出重开。现在 bootstrap 是监督代理：它占 9988 对外转发，源服务在
/// 后端端口（CatPaw 系源从 9988 起自动找空闲端口，9988 被占就顺延）；
/// 换源时 Swift 把新脚本下载好，POST /__mybox/switch 让监督层在同进程里
/// require 新源、等它 health 通、代理切过去、再 stop 旧源。切失败旧源
/// 不受影响。源若写死 9988 不肯让端口，首次启动会回落直连模式（源自己
/// 占 9988），那种源换源仍需重启，界面会明说。
///
/// 1.5.0 闪退防护保留：
/// - 拦截 process.exit：源脚本报错调 exit 会直接退掉整个 App，看起来像闪退。
/// - chdir 到可写目录 + HOME/TMPDIR 环境：默认 cwd 是沙盒根，脚本写缓存
///   失败同样可能 exit/抛错。
/// - stdout/stderr 重定向到日志文件：console.log 写关闭的管道可能 SIGPIPE，
///   且日志落盘后下次启动可在设置「引擎日志」查看。
/// - 信号/未捕获异常落盘标记，区分真崩溃与脚本退出。
final class CatNodeEngine {
    static let shared = CatNodeEngine()
    static let port = 9989 // 监督代理端口；源服务直占 9988（写死端口的源也能起）
    /// 实际连的端口：正常走监督代理 9989；监督模式启动失败回落直连时
    /// 代理已关、源自己占 9988——旧版 Swift 仍连 9989，报「无法连接
    /// 服务器」。探活发现只有 9988 通时切过去（2.8.0 根因修复）。
    private static var activePort = 9989
    private static let portLock = NSLock()
    static var baseURL: String {
        portLock.lock(); defer { portLock.unlock() }
        return "http://127.0.0.1:\(activePort)"
    }
    static var currentPort: Int {
        portLock.lock(); defer { portLock.unlock() }
        return activePort
    }
    private static func setActivePort(_ p: Int) {
        portLock.lock(); activePort = p; portLock.unlock()
    }

    private let lock = NSLock()
    private var startedSource: String?
    private var starting: Task<Void, Error>?
    /// node_start 已调用过（一个进程只能一次）：首启失败重试走监督层热切换，
    /// 不再二次 node_start。
    private var nodeStarted = false

    /// 清当前源缓存：脚本/真身 bundle/源数据文件全删（保留引擎日志），
    /// 下次加载重新对比 MD5、重新下载。
    static func clearSourceCache() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent != "engine.log" {
                try? fm.removeItem(at: item)
            }
        }
        ImageCache.shared.removeAllObjects()
        log("已清空源缓存")
    }

    enum EngineError: LocalizedError {
        case switchFailed(String)
        case downloadFailed(String)
        case startTimeout
        var errorDescription: String? {
            switch self {
            case .switchFailed(let m):
                return "换源失败，旧源还在运行：\(m)。可从历史记录点回旧源，或退出重开 App 再换"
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

    /// 每个源一个脚本文件（换源时不覆盖正在跑的旧脚本）
    private static func scriptFileName(for sourceURL: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(sourceURL.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "index-\(digest.prefix(16)).js"
    }

    func ensureStarted(sourceURL: String,
                       onPhase: @MainActor @escaping (String) -> Void = { _ in }) async throws {
        lock.lock()
        if let started = startedSource {
            lock.unlock()
            if started == sourceURL {
                if await Self.healthOK() { return }
                // 引擎可能还在起/刚回落直连：等探活恢复，别直接报超时
                if await Self.waitReady(seconds: 10) { return }
                // 代理在、后端死了：监督层强制重跑当前源恢复
                if await Self.proxyAlive() {
                    Self.log("health 不通但代理在，强制重跑当前源恢复")
                    try await switchSource(to: sourceURL, onPhase: onPhase, force: true)
                    if await Self.waitReady(seconds: 10) { return }
                }
                throw EngineError.startTimeout
            }
            // 已有源在跑：同进程热换，不退 App
            try await switchSource(to: sourceURL, onPhase: onPhase)
            lock.lock(); startedSource = sourceURL; lock.unlock()
            return
        }
        if let task = starting {
            lock.unlock()
            try await task.value
            // 并发首启的是别的源时，再热换到目标源
            lock.lock(); let started = startedSource; lock.unlock()
            if let started, started != sourceURL {
                try await ensureStarted(sourceURL: sourceURL, onPhase: onPhase)
            }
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

    /// 下载/校验脚本到本地（MD5 一致跳过下载），返回脚本文件名
    private func prepareScript(sourceURL: String,
                               onPhase: @MainActor @escaping (String) -> Void) async throws -> String {
        let fm = FileManager.default
        let dir = Self.workDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = Self.scriptFileName(for: sourceURL)
        let scriptFile = dir.appendingPathComponent(fileName)

        // 本地已有脚本：立即用它启动引擎（不等网络 MD5 对比，冷启动省
        // 0.5~3 秒）；MD5 对比+更新下载放后台，变了再热切换到新版。
        if let local = try? Data(contentsOf: scriptFile), local.count > 100 {
            Self.log("本地脚本先启动，后台对比 MD5 \(fileName)")
            Task { [weak self] in
                await self?.backgroundUpdateCheck(sourceURL: sourceURL, fileName: fileName)
            }
            return fileName
        }
        var scriptURL = sourceURL.trimmingCharacters(in: .whitespaces)
        let isMD5 = scriptURL.lowercased().hasSuffix(".md5")
        let displayName = URL(string: scriptURL)?.lastPathComponent ?? "index.js"
        var cacheFresh = false
        if isMD5 {
            await onPhase("正在对比 \(displayName)")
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
            await onPhase("\(displayName) 已是最新，正在启动引擎")
            Self.log("脚本缓存未变，跳过下载 \(fileName)")
        } else {
            let jsName = URL(string: scriptURL)?.lastPathComponent ?? "index.js"
            await onPhase("正在下载 \(jsName)")
            let data: Data
            do {
                // 带大小显示：正在下载 index.js (9.1M)，总大小未知时显示已下量
                var lastShown = ""
                data = try await API.fetchDataProgress(scriptURL) { received, total in
                    let bytes = total > 0 ? total : received
                    let text = String(format: "正在下载 %@ (%.1fM)",
                                      jsName, Double(bytes) / 1_000_000)
                    if text != lastShown {
                        lastShown = text
                        Task { @MainActor in onPhase(text) }
                    }
                }
            } catch {
                Self.log("脚本下载失败: \(error.localizedDescription)")
                throw EngineError.downloadFailed(error.localizedDescription)
            }
            guard data.count > 100 else { throw EngineError.downloadFailed("脚本为空") }
            Self.log("脚本下载成功 \(data.count) 字节 -> \(fileName)")
            try data.write(to: scriptFile)
        }
        return fileName
    }

    /// 后台 MD5 对比：脚本变了下载新版并热切换，不挡启动。
    private func backgroundUpdateCheck(sourceURL: String, fileName: String) async {
        var scriptURL = sourceURL.trimmingCharacters(in: .whitespaces)
        guard scriptURL.lowercased().hasSuffix(".md5") else { return }
        guard let md5Data = try? await API.fetchData(scriptURL, timeout: 8),
              let text = String(data: md5Data, encoding: .utf8),
              let remote = Self.firstMD5(in: text) else { return }
        let scriptFile = Self.workDir.appendingPathComponent(fileName)
        guard let local = try? Data(contentsOf: scriptFile) else { return }
        let localMD5 = Insecure.MD5.hash(data: local)
            .map { String(format: "%02x", $0) }.joined()
        guard localMD5 != remote else {
            Self.log("后台 MD5 对比：已是最新")
            return
        }
        scriptURL = String(scriptURL.dropLast(4))
        guard let data = try? await API.fetchData(scriptURL, timeout: 30),
              data.count > 100 else { return }
        // 写到临时名再热切换，避免覆盖正在 require 的文件
        let newName = fileName.replacingOccurrences(of: ".js", with: "-new.js")
        let newFile = Self.workDir.appendingPathComponent(newName)
        guard (try? data.write(to: newFile)) != nil else { return }
        Self.log("后台发现新版脚本，热切换 \(newName)")
        // 等引擎就绪再切（首启可能还在 boot）
        for _ in 0..<200 {
            if await Self.healthOK() { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        // switch 接口只在监督代理 9989 上；直连模式 baseURL 是源的 9988，
        // 打过去只会吃源的 404（Route POST /__mybox/switch not found）
        if let url = URL(string: "http://127.0.0.1:9989/__mybox/switch") {
            var req = URLRequest(url: url, timeoutInterval: 150)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(
                withJSONObject: ["file": newName, "force": true])
            _ = try? await URLSession.shared.data(for: req)
            // 切完把新版落回正式文件名，下次冷启动直接用
            try? FileManager.default.removeItem(at: scriptFile)
            try? FileManager.default.copyItem(at: newFile, to: scriptFile)
        }
    }

    /// 清缓存后强制重加载当前源：重新下载脚本，监督层同进程重跑该源。
    /// 引擎还没起过时只清缓存，正常首启会重新下载。
    func forceReload(sourceURL: String,
                     onPhase: @MainActor @escaping (String) -> Void = { _ in }) async throws {
        lock.lock(); let started = nodeStarted; lock.unlock()
        guard started else { return }
        try await switchSource(to: sourceURL, onPhase: onPhase, force: true)
        lock.lock(); startedSource = sourceURL; lock.unlock()
    }

    /// 热换源：脚本备好后通知监督层同进程加载新源并切代理
    private func switchSource(to sourceURL: String,
                              onPhase: @MainActor @escaping (String) -> Void,
                              force: Bool = false) async throws {
        Self.log("=== 热换源 -> \(sourceURL) force=\(force)")
        let fileName = try await prepareScript(sourceURL: sourceURL, onPhase: onPhase)
        await onPhase("正在切换源")
        // switch 接口只在监督代理 9989 上。旧版直连模式 baseURL=9988，
        // 请求打到源本身吃 404 Route POST /__mybox/switch not found。
        // 3.3.0 起监督代理常驻不关（直连也保留），直连换源由监督层同
        // 进程 stop 旧源→require 新源 start→探活切后端，失败恢复旧源。
        func postSwitch() async throws -> (Int, String) {
            let url = URL(string: "http://127.0.0.1:9989/__mybox/switch")!
            var req = URLRequest(url: url, timeoutInterval: 150)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(
                withJSONObject: ["file": fileName, "force": force])
            let (data, resp) = try await URLSession.shared.data(for: req)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0,
                    String(data: data, encoding: .utf8) ?? "")
        }
        do {
            var (code, text) = try await postSwitch()
            Self.log("switch 响应 HTTP \(code) \(text.prefix(200))")
            if code == 404 {
                // 代理刚恢复/旧监督层残留：探活后重试一次同一接口
                Self.log("switch 404，探活监督代理后重试")
                _ = await Self.waitReady(seconds: 5)
                (code, text) = try await postSwitch()
                Self.log("switch 重试响应 HTTP \(code) \(text.prefix(200))")
            }
            guard code == 200 else {
                throw EngineError.switchFailed(String(text.prefix(160)))
            }
            Self.setActivePort(9989)
        } catch let e as EngineError {
            throw e
        } catch {
            throw EngineError.switchFailed("监督层无响应（\(error.localizedDescription)），退出重开 App 一次再换")
        }
        // 代理切完再确认一遍 health
        for _ in 0..<130 {
            if await Self.healthOK() { return }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        throw EngineError.switchFailed("新源 health 未通，详情见设置「引擎日志」")
    }

    private func boot(sourceURL: String,
                      onPhase: @MainActor @escaping (String) -> Void) async throws {
        Self.installCrashHandlers()
        // 首启失败后重试/清缓存重加载：Node 已在跑，走监督层热切换，
        // 不能二次 node_start（一个进程只能一次，二次调用会崩）。
        lock.lock(); let alreadyStarted = nodeStarted; lock.unlock()
        if alreadyStarted {
            Self.log("=== 引擎已在运行，热切换加载 source=\(sourceURL)")
            try await switchSource(to: sourceURL, onPhase: onPhase)
            return
        }
        Self.log("=== 引擎启动 source=\(sourceURL)")
        let fm = FileManager.default
        let dir = Self.workDir
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = try await prepareScript(sourceURL: sourceURL, onPhase: onPhase)
        await onPhase("正在启动引擎")
        let bootstrap = dir.appendingPathComponent("bootstrap.js")
        try Self.bootstrapJS.write(to: bootstrap, atomically: true, encoding: .utf8)

        // 环境与工作目录：脚本写缓存/临时文件必须落在沙盒可写区
        setenv("HOME", dir.path, 1)
        setenv("TMPDIR", NSTemporaryDirectory(), 1)
        setenv("PORT", "9988", 1)
        fm.changeCurrentDirectoryPath(dir.path)

        // stdout/stderr → 日志文件（防 SIGPIPE + 落盘可查）
        let logPath = Self.logURL.path
        if !fm.fileExists(atPath: logPath) { fm.createFile(atPath: logPath, contents: nil) }
        freopen(logPath, "a", stdout)
        freopen(logPath, "a", stderr)
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)
        Self.log("node_start 线程启动，初始脚本 \(fileName)")
        lock.lock(); nodeStarted = true; lock.unlock()

        let thread = Thread {
            // --security-revert=CVE-2023-46809：恢复 RSA_PKCS1_PADDING 私钥解密
            // （瓜子等站依赖，Node 18.19+ 默认禁用会报 no longer supported）
            var args: [UnsafeMutablePointer<CChar>?] = [
                strdup("node"),
                strdup("--security-revert=CVE-2023-46809"),
                strdup(bootstrap.path),
                strdup(fileName),
                nil,
            ]
            let rc = node_start(4, &args)
            CatNodeEngine.log("node_start 返回 rc=\(rc)")
        }
        thread.stackSize = 16 * 1024 * 1024
        thread.name = "catvod-node"
        thread.start()

        for i in 0..<1500 {
            if await Self.healthOK() {
                Self.log("健康检查通过，引擎就绪（约 \(Double(i) * 0.08) 秒）")
                return
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        Self.log("启动超时 120 秒，health 未通")
        throw EngineError.startTimeout
    }

    private static func probe(port: Int, path: String) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 0.6)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.contains("ok") || text.contains("\"run\":true") || text.contains("\"run\": true")
    }

    /// 监督代理是否活着（/__mybox/status 只有代理有，直连源没有）
    static func proxyAlive() async -> Bool {
        await probe(port: 9989, path: "/__mybox/status")
    }

    /// 探活并校准实际端口：9989 代理 health 通走代理；
    /// 只有 9988 通说明回落直连，切 9988；都不通返回 false。
    static func healthOK() async -> Bool {
        if await probe(port: 9989, path: "/health") {
            setActivePort(9989); return true
        }
        let healthAlive = await probe(port: 9988, path: "/health")
        let checkAlive = healthAlive ? false : await probe(port: 9988, path: "/check")
        if healthAlive || checkAlive {
            if currentPort != 9988 {
                log("探活：代理 9989 不通、源直连 9988 通，切换 baseURL 到 9988")
            }
            setActivePort(9988); return true
        }
        return false
    }

    /// 等引擎就绪（启动中/回落切换中）：轮询探活，通了返回 true。
    static func waitReady(seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await healthOK() { return true }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return await healthOK()
    }

    /// 监督层引导脚本：占 9988 做代理 + /__mybox/switch 热换源。
    /// 源服务在后端端口（CatPaw 系从 9988 起自动顺延找空闲端口）；
    /// 换源同进程 require 新脚本、health 通后切代理、stop 旧源。
    /// 首次加载失败（源写死 9988）回落直连：关代理让源自己占 9988。
    private static let bootstrapJS = """
    'use strict';
    const fs = require('fs');
    const path = require('path');
    const http = require('http');
    try { process.chdir(__dirname); } catch (e) {}
    process.env.HOST = '127.0.0.1';
    process.env.CATPAW_CACHE_DIR = __dirname;
    process.env.HOME = __dirname;
    process.env.NODE_PATH = __dirname;
    // MyCatPaw/豆儿系源要求宿主注入（MiraPlay 同款）：不注入 start() 直接
    // 报 catServerFactory is not defined，引擎永远起不来（4.8.0 根因）。
    global.catServerFactory = (handler) => http.createServer(handler);
    // CatPawOpen 宿主桥（MiraPlay 同款协议）：源经 messageToDart 调壳子
    // Action：toast/danmuPush/openInternalWebview/openExternalWebview/
    // saveProfile/queryProfile/urlPush/getPlayInfo。
    // save/queryProfile 落盘 profile.json 真实现；其余进队列由壳子轮询
    // /__mybox/actions 执行；getPlayInfo 回壳子最近上报的播放信息。
    const profileFile = path.join(__dirname, 'profile.json');
    global.__myboxActions = [];
    global.__myboxPlayInfo = {};
    global.catDartServerPort = () => 9989;
    global.messageToDart = async (action, opt) => {
      try {
        if (typeof action === 'object' && action) { opt = action.opt; action = action.action; }
        opt = opt || {};
        if (action === 'saveProfile') {
          let cur = {};
          try { cur = JSON.parse(fs.readFileSync(profileFile, 'utf8')); } catch (e) {}
          fs.writeFileSync(profileFile, JSON.stringify(Object.assign(cur, opt)));
          return true;
        }
        if (action === 'queryProfile') {
          try { return JSON.parse(fs.readFileSync(profileFile, 'utf8')); }
          catch (e) { return {}; }
        }
        if (action === 'getPlayInfo') return global.__myboxPlayInfo || {};
        global.__myboxActions.push({ action: String(action || ''), opt, at: Date.now() });
        if (global.__myboxActions.length > 100) global.__myboxActions.shift();
        console.log('[catvod] action ' + action + ' ' + JSON.stringify(opt).slice(0, 200));
        return true;
      } catch (e) { console.log('[catvod] messageToDart 失败 ' + e.message); return null; }
    };
    const realExit = process.exit.bind(process);
    process.exit = function (code) {
      console.log('[catvod] process.exit 被拦截 code=' + code);
    };
    process.on('uncaughtException', (e) =>
      console.log('[catvod] uncaught', e && e.stack || e));
    process.on('unhandledRejection', (e) =>
      console.log('[catvod] rejection', e && e.stack || e));
    const PROXY_PORT = 9989;
    const SOURCE_PORT = 9988;
    let nextBackend = 9990;
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    function log() { console.log('[catvod]', ...arguments); }
    log('supervisor cwd=' + process.cwd());

    // 引导壳下载真身 bundle（real-*.cjs）时，真身靠 argv[1] 以 index.js
    // 结尾自启；加载真身前把 argv 指回去并清禁用标记（1.4.0 起的兼容）。
    const Module = require('module');
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (/real-[0-9a-f]+\\.cjs$/i.test(String(request))) {
        process.argv[1] = path.join(__dirname, 'index.js');
        delete process.env.CATVOD_DISABLE_AUTOSTART;
        log('加载真身 ' + request);
      }
      return origLoad.apply(this, arguments);
    };

    let backendPort = 0;
    let current = null; // {file, mod, port}
    let switching = null;

    function clearCache() {
      for (const k of Object.keys(require.cache)) {
        if (k.startsWith(__dirname) && !k.endsWith('bootstrap.js')) {
          delete require.cache[k];
        }
      }
    }
    function health(port) {
      // CatPaw 协议探活是 /check {"run":true}，部分源只有 /health ok；
      // 豆儿源无 /health（404），只探 /health 会误判引擎没起来。
      const probePath = (path) => new Promise((resolve) => {
        const r = http.get({ host: '127.0.0.1', port, path, timeout: 250 },
          (resp) => {
            let d = '';
            resp.on('data', (c) => { d += c; });
            resp.on('end', () => resolve(resp.statusCode === 200 &&
              (d.includes('ok') || /"run"\\s*:\\s*true/.test(d))));
          });
        r.on('error', () => resolve(false));
        r.on('timeout', () => { r.destroy(); resolve(false); });
      });
      return probePath('/check').then((ok) => ok || probePath('/health'));
    }
    async function waitHealth(port, exclude, ms) {
      const t0 = Date.now();
      while (Date.now() - t0 < ms) {
        if (port) {
          if (await health(port)) return port;
        } else {
          // 并行扫后端端口（旧版逐个串行、每口等超时，最坏几十秒）
          const ports = [];
          // 豆儿/MyCatPaw 系固定从 2333 起监听（忽略传入 port），一并扫
          for (let p = 2333; p <= 2343; p++) if (p !== exclude) ports.push(p);
          for (let p = SOURCE_PORT; p <= SOURCE_PORT + 40; p++) {
            if (p !== exclude && p !== PROXY_PORT) ports.push(p);
          }
          const hit = await Promise.any(ports.map(async (p) => {
            if (await health(p)) return p;
            throw new Error('no');
          })).catch(() => 0);
          if (hit) return hit;
        }
        await sleep(80);
      }
      return 0;
    }
    function extractPort(ret) {
      if (!ret) return 0;
      if (typeof ret === 'number') return ret;
      if (typeof ret === 'object') {
        if (ret.port) return +ret.port;
        if (ret.address && ret.address.port) return ret.address.port;
        const srv = ret.server || ret;
        if (srv && typeof srv.address === 'function') {
          try { const a = srv.address(); if (a && a.port) return a.port; } catch (e) {}
        }
      }
      return 0;
    }
    async function loadSource(file, wantedPort, excludePort) {
      log('loadSource ' + file);
      clearCache();
      // 先不让引导壳自启（argv 指回 bootstrap），由我们显式调 start()
      process.argv[1] = path.join(__dirname, 'bootstrap.js');
      process.env.PORT = String(wantedPort);
      let m = require(path.join(__dirname, file));
      log(file + ' exports=' + Object.keys(m || {}).join(','));
      if (!m || typeof m.start !== 'function') {
        // 无 start 导出的源靠 require 副作用自启：清缓存、argv 指回 index.js 重载
        clearCache();
        process.argv[1] = path.join(__dirname, 'index.js');
        delete process.env.CATVOD_DISABLE_AUTOSTART;
        m = require(path.join(__dirname, file));
      } else {
        const ret = await Promise.race([
          Promise.resolve(m.start({ port: wantedPort, host: '127.0.0.1' })),
          sleep(90000).then(() => { throw new Error('start 超时'); }),
        ]);
        const p = extractPort(ret) || wantedPort;
        log('start 返回 port=' + p);
        const ok = await waitHealth(0, excludePort || 0, 45000);
        if (ok) return { file, mod: m, port: ok };
      }
      const port = await waitHealth(0, excludePort || 0, 45000);
      if (!port) throw new Error('源服务未就绪（health 不通）');
      return { file, mod: m, port };
    }
    async function stopMod(entry) {
      if (entry && entry.mod && typeof entry.mod.stop === 'function') {
        try { await entry.mod.stop(); log('源已 stop ' + entry.file); }
        catch (e) { log('源 stop 失败 ' + (e && e.message)); }
      }
    }
    async function waitFree(port, ms) {
      const t0 = Date.now();
      while (Date.now() - t0 < ms) {
        if (!(await health(port))) return true;
        await sleep(100);
      }
      return !(await health(port));
    }
    async function switchTo(file, force) {
      if (!force && current && current.file === file && await health(current.port)) return current;
      const prev = current;
      const wanted = prev ? nextBackend++ : SOURCE_PORT;
      let next;
      try {
        next = await loadSource(file, wanted, prev && prev.port); // 先起新源，失败 prev 仍在跑
      } catch (e1) {
        if (!prev || !fs.existsSync(path.join(__dirname, file))) throw e1;
        // 直连/写死端口源：新源起不来多半是旧源占着 9988。
        // 同进程 stop 旧源 → require 新源 start（旧端口）→ 探活；
        // 新源也失败则把旧源重新 start 恢复，不留死引擎。
        log('新源直起失败，停旧源重试 ' + (e1 && e1.message));
        await stopMod(prev);
        await waitFree(prev.port, 5000);
        try {
          next = await loadSource(file, prev.port);
        } catch (e2) {
          log('新源重试失败，恢复旧源 ' + (e2 && e2.message));
          await waitFree(prev.port, 3000);
          try {
            const restored = await loadSource(prev.file, prev.port);
            backendPort = restored.port;
            current = restored;
            log('旧源已恢复 backend=' + restored.port);
          } catch (e3) {
            backendPort = 0;
            current = null;
            log('旧源恢复也失败 ' + (e3 && e3.message));
          }
          throw e2;
        }
        backendPort = next.port;
        current = next;
        log('已切换到 ' + file + ' backend=' + next.port + '（停旧起新）');
        return next;
      }
      backendPort = next.port;
      current = next;
      log('已切换到 ' + file + ' backend=' + next.port);
      if (prev && prev !== next) await stopMod(prev);
      return next;
    }
    function sendJSON(res, code, obj) {
      const body = JSON.stringify(obj);
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(body);
    }
    const proxy = http.createServer((req, res) => {
      if (req.url === '/__mybox/status') {
        return sendJSON(res, 200, { ok: true, file: current && current.file, backendPort });
      }
      if (req.url === '/__mybox/switch' && req.method === 'POST') {
        let body = '';
        req.on('data', (c) => { body += c; });
        req.on('end', async () => {
          try {
            const parsed = JSON.parse(body || '{}');
            const file = parsed.file;
            if (!file || !/^[\\w.-]+\\.js$/.test(file)) throw new Error('脚本文件名不正确');
            if (!switching) {
              switching = switchTo(file, !!parsed.force)
                .finally(() => { switching = null; });
            }
            const next = await switching;
            sendJSON(res, 200, { ok: true, file: next.file, backendPort: next.port });
          } catch (e) {
            log('switch 失败 ' + (e && e.stack || e));
            sendJSON(res, 500, { ok: false, error: String(e && e.message || e) });
          }
        });
        return;
      }
      if (req.url === '/__mybox/actions') {
        const acts = global.__myboxActions || [];
        global.__myboxActions = [];
        return sendJSON(res, 200, { ok: true, actions: acts });
      }
      if (req.url === '/__mybox/playinfo' && req.method === 'POST') {
        let body = '';
        req.on('data', (c) => { body += c; });
        req.on('end', () => {
          try { global.__myboxPlayInfo = JSON.parse(body || '{}'); } catch (e) {}
          sendJSON(res, 200, { ok: true });
        });
        return;
      }
      if (req.url === '/check') {
        // 协议探活：后端通回 {run:true}，与源自身 /check 语义一致
        return sendJSON(res, 200, { run: !!backendPort });
      }
      if (req.url === '/health') {
        return backendPort
          ? sendJSON(res, 200, { ok: true, backendPort })
          : sendJSON(res, 502, { error: '引擎启动中' });
      }
      if (!backendPort) return sendJSON(res, 502, { error: '引擎启动中' });
      const port = backendPort;
      const headers = Object.assign({}, req.headers, { host: '127.0.0.1:' + port });
      const up = http.request(
        { host: '127.0.0.1', port, path: req.url, method: req.method, headers },
        (upRes) => {
          const ct = String(upRes.headers['content-type'] || '');
          const outHeaders = Object.assign({}, upRes.headers);
          if (outHeaders.location) {
            outHeaders.location = String(outHeaders.location)
              .split('127.0.0.1:' + port).join('127.0.0.1:' + PROXY_PORT)
              .split('localhost:' + port).join('127.0.0.1:' + PROXY_PORT);
          }
          if (/json|text|html|javascript/.test(ct)) {
            // 文本响应里源写死的后端端口地址改回 9988（如配置中心 website 链接）
            const chunks = [];
            upRes.on('data', (c) => chunks.push(c));
            upRes.on('end', () => {
              let text = Buffer.concat(chunks).toString('utf8');
              text = text.split('127.0.0.1:' + port).join('127.0.0.1:' + PROXY_PORT)
                         .split('localhost:' + port).join('127.0.0.1:' + PROXY_PORT);
              delete outHeaders['content-length'];
              delete outHeaders['content-encoding'];
              res.writeHead(upRes.statusCode || 502, outHeaders);
              res.end(text);
            });
          } else {
            res.writeHead(upRes.statusCode || 502, outHeaders);
            upRes.pipe(res);
          }
        });
      up.on('error', (e) => {
        if (!res.headersSent) sendJSON(res, 502, { error: '后端连接失败 ' + e.message });
        else res.destroy();
      });
      req.pipe(up);
    });
    proxy.on('error', (e) => log('proxy error ' + e.message));
    proxy.listen(PROXY_PORT, '127.0.0.1', () => log('supervisor proxy on ' + PROXY_PORT));

    const initFile = process.argv[2] || 'index.js';
    switching = switchTo(initFile)
      .catch(async (e) => {
        // 回落直连：源自己占 9988。监督代理 9989 常驻不关——旧版关掉
        // 代理后 /__mybox/switch 消失，换源请求打到源本身吃 404。
        // 直连源登记为 current，换源走 switchTo 停旧起新。
        log('监督模式启动失败，回落直连（代理保留） ' + (e && e.message));
        clearCache();
        process.argv[1] = path.join(__dirname, 'index.js');
        delete process.env.CATVOD_DISABLE_AUTOSTART;
        process.env.PORT = String(SOURCE_PORT);
        const m = require(path.join(__dirname, initFile));
        if (m && typeof m.start === 'function') {
          Promise.resolve(m.start({ port: SOURCE_PORT })).catch((err) =>
            log('直连 start settled: ' + (err && err.message)));
        }
        const port = await waitHealth(0, 0, 60000);
        if (port) {
          backendPort = port;
          current = { file: initFile, mod: m, port };
          log('直连源就绪 backend=' + port);
        } else {
          log('直连源 health 未通');
        }
      })
      .finally(() => { switching = null; });
    """
}

#else

// MARK: - tvOS 桩（Apple TV 版 1.0.0）
//
// 官方 NodeMobile（nodejs-mobile）只有 iOS slice，没有 tvOS 版，
// 社区 fork 未验证不用。所以 Apple TV 版暂不支持猫爪 JS 源：
// isCatSource 照常识别，ensureStarted/forceReload 直接抛明确错误，
// 界面明说。采集站（config.json type 0/1）、CMS、直播不受影响，
// Site.supported 在 tvOS 已把猫爪站排除出可用站点/搜索。

final class CatNodeEngine {
    static let shared = CatNodeEngine()
    static let port = 9989
    static var baseURL: String { "http://127.0.0.1:\(port)" }
    static var currentPort: Int { port }

    enum EngineError: LocalizedError {
        case unsupportedOnTV
        var errorDescription: String? {
            "Apple TV 版暂不支持猫爪 JS 源（官方 Node 运行时没有 tvOS 版）。"
                + "请填 config.json 采集站/直播源；猫爪源请在 iPhone 版使用。"
        }
    }

    /// tvOS 只能可靠写 Caches（Documents 会被系统清理），桩日志放这里
    static var workDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("catvod", isDirectory: true)
    }
    static var logURL: URL { workDir.appendingPathComponent("engine.log") }

    static func clearSourceCache() {
        try? FileManager.default.removeItem(at: workDir)
        ImageCache.shared.removeAllObjects()
    }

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
        if let s = try? String(contentsOf: logURL, encoding: .utf8), !s.isEmpty {
            return String(s.suffix(20000))
        }
        return "Apple TV 版没有猫爪引擎（官方 Node 运行时无 tvOS 版），"
            + "猫爪 JS 源暂不支持；采集站与直播可用。"
    }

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

    /// 与 iOS 同判定：index.js.md5 或直填 index.js
    static func isCatSource(_ urlString: String) -> Bool {
        let u = urlString.trimmingCharacters(in: .whitespaces).lowercased()
        let path = u.components(separatedBy: "?").first ?? u
        return path.hasSuffix(".js.md5") || path.hasSuffix(".js")
    }

    func ensureStarted(sourceURL: String,
                       onPhase: @MainActor @escaping (String) -> Void = { _ in }) async throws {
        Self.log("tvOS 拒绝猫爪源：\(sourceURL)")
        throw EngineError.unsupportedOnTV
    }

    func forceReload(sourceURL: String,
                     onPhase: @MainActor @escaping (String) -> Void = { _ in }) async throws {
        throw EngineError.unsupportedOnTV
    }

    static func proxyAlive() async -> Bool { false }
    static func healthOK() async -> Bool { false }
    static func waitReady(seconds: Double) async -> Bool { false }
}
#endif
