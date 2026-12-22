import SwiftUI
import UIKit

/// MiraPlay 风主题色：浅色白底、蓝色选中、橙色评分/计数徽章。
extension Color {
    static let miraOrange = Color(red: 1.0, green: 0.48, blue: 0.10)
    static let miraBlue = Color(red: 0.10, green: 0.45, blue: 0.95)
    static let miraBackground = Color(red: 0.965, green: 0.965, blue: 0.975)
}

/// 方向锁：默认竖屏（首页/详情），播放页锁横屏。
/// 只靠 requestGeometryUpdate 在侧载容器环境会被拒（3.6.0 真机仍竖版），
/// 必须由 AppDelegate supportedInterfaceOrientationsFor 返回当前锁。
final class AppDelegate: NSObject, UIApplicationDelegate {
    #if !os(tvOS)
    static var orientationLock: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
    #endif
}

@main
struct MyBoxApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environment(\.locale, Locale(identifier: "zh_Hans"))
                .preferredColorScheme(.light)
                .tint(.miraBlue)
        }
    }
}

/// 发现 / 追剧 / 设置三键系统底栏（真原生液态玻璃放大镜）；
/// 4.6.0 路线：旧 SDK 编译 + 构建后 patch 主程序 sdk 版本戳到 26.0
/// 启用玻璃（scripts/patch_sdk_version.py）。新 SDK 全工程重编版
/// （4.1/4.4/4.5）在 Zeus/zContainer 容器进首页闪退；MiraPlay 是
/// App Store 原生安装所以新 SDK 不闪。旧 SDK 工具链是 4.2.0 验证过
/// 不闪退的那套，patch 只改版本戳、代码链接库不动。
/// 直播入口在首页顶部（tv 图标，sheet 打开）。搜索从首页顶部打开。
/// 闪退排除（4.1.0 教训）：TabView 用最普通结构——启动即建、无条件切换、
/// 不套 opacity/offset/scale 动画、不嵌 ZStack 切显隐；启动页只是上层
/// 覆盖、只淡出自身，绝不动画 TabView 本体（iOS 26 液态玻璃底栏是
/// UIKit 托管，动画其容器在侧载容器里是闪退嫌疑变量）。
struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0
    @State private var showResetSource = false
    @State private var showLive = false
    /// 启动 Logo 突出亮 1.6 秒带特效，再进首页（源没加载完则继续盖着显示状态）
    @State private var launchSplashDone = false
    private var showSplash: Bool {
        !launchSplashDone || (!store.configURL.isEmpty && store.config == nil)
    }

    var body: some View {
        TabView(selection: $tab) {
            HomeView(onLive: { showLive = true })
                .tabItem { Label("发现", systemImage: "play.rectangle.fill") }
                .tag(0)
            FavoritesView()
                .tabItem { Label("追剧", systemImage: "heart.fill") }
                .tag(1)
            MineView()
                .tabItem { Label("设置", systemImage: "gear") }
                .tag(2)
        }
        // 5.2.0 底栏下滑收缩成单图标（MiraPlay 截图同款）：系统原生
        // tabBarMinimizeBehavior=.onScrollDown。旧 SDK 编译没有这个
        // SwiftUI 修饰符，运行时给底层 UITabBarController 设属性
        // （rawValue 2=onScrollDown），iOS<26 无此属性自动跳过。
        .background(TabBarMinimizeInstaller())
        // tvOS：启动页盖着时禁用底下 TabView，焦点只落在启动页按钮上
        .disabled(MBPlatform.isTV && showSplash)
        // 4.5.0：启动页消失不做任何动画。4.4.0 的 .animation(value: showSplash)
        // 挂在 TabView 上，进首页那一刻会动画液态玻璃底栏的 UIKit 容器，
        // 在侧载容器里进首页即闪退；启动页改为直接移除，TabView 本体零动画。
        .overlay {
            if showSplash {
                SplashView(onResetSource: { showResetSource = true })
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            launchSplashDone = true
        }
        .sheet(isPresented: $showResetSource) {
            SourceSettingsView()
        }
        .sheet(isPresented: $showLive) {
            LiveView()
        }
    }
}

/// 启动页（MiraPlay 风）：白底居中 mybox 图标，加载源时显示状态文字
/// （正在对比 MD5 / 正在下载文件…）；失败显示「源加载失败」+
/// 重新加载 / 重设源地址按钮，左上角锤子=清缓存，右上角=分享源地址/日志。
struct SplashView: View {
    @EnvironmentObject var store: Store
    var onResetSource: () -> Void
    @State private var showClearConfirm = false
    @State private var showShare = false
    // 启动动态：图标弹性入场 → 呼吸缩放 + 光泽扫过；文字随后淡入上移
    @State private var iconIn = false
    @State private var breathing = false
    @State private var glossSweep = false
    @State private var textIn = false

    private var failed: Bool { store.configError != nil && !store.loadingConfig }

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            VStack(spacing: 26) {
                Spacer()
                // 与 App 图标一致：翠绿 m（孟伟选定，generate_icon.py 落盘 SplashIcon）
                Image("SplashIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: MBPlatform.isTV ? 260 : 176, height: MBPlatform.isTV ? 260 : 176)
                    .clipShape(RoundedRectangle(cornerRadius: 40))
                    .overlay {
                        // 光泽斜扫过图标
                        LinearGradient(
                            colors: [.white.opacity(0), .white.opacity(0.45), .white.opacity(0)],
                            startPoint: .leading, endPoint: .trailing)
                            .frame(width: 64)
                            .rotationEffect(.degrees(18))
                            .offset(x: glossSweep ? 150 : -150)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 40))
                    .shadow(color: .black.opacity(0.16), radius: 20, y: 8)
                    .scaleEffect(iconIn ? 1 : 0.55)
                    .scaleEffect(breathing ? 1.045 : 1)
                    .opacity(iconIn ? 1 : 0)
                Text("mybox")
                    .font(.system(size: MBPlatform.isTV ? 46 : 30, weight: .heavy))
                    .foregroundColor(.black)
                    .opacity(textIn ? 1 : 0)
                    .offset(y: textIn ? 0 : 14)
                Spacer()
                Group {
                if let error = store.configError, !store.loadingConfig {
                    VStack(spacing: 12) {
                        Text("源加载失败")
                            .font(.title3.weight(.bold)).foregroundColor(.black)
                        Text("请检查网络或视频源地址")
                            .font(.subheadline).foregroundColor(.gray)
                        Text(error)
                            .font(.footnote).foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 32)
                        HStack(spacing: 14) {
                            Button("重新加载") {
                                Task { await store.loadConfig() }
                            }
                            Button("重设源地址") { onResetSource() }
                        }
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                        .buttonStyle(SplashButtonStyle())
                        .mbFocus()
                        .padding(.top, 8)
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(store.loadPhase.isEmpty ? "正在加载" : store.loadPhase)
                            .font(.subheadline).foregroundColor(.gray)
                    }
                }
                }
                .opacity(textIn ? 1 : 0)
                .offset(y: textIn ? 0 : 14)
                Spacer().frame(height: 90)
            }
            if failed {
                VStack {
                    HStack {
                        Button { showClearConfirm = true } label: {
                            Image(systemName: "hammer")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundColor(.black)
                                .frame(width: 46, height: 46)
                                .background(Color.white, in: Circle())
                                .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain).mbFocus()
                        Spacer()
                        Button { showShare = true } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundColor(.black)
                                .frame(width: 46, height: 46)
                                .background(Color.white, in: Circle())
                                .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                                .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain).mbFocus()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    Spacer()
                }
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.62)) { iconIn = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.25)) { textIn = true }
            withAnimation(.easeInOut(duration: 0.9).delay(0.35)) { glossSweep = true }
            withAnimation(.easeInOut(duration: 1.3).delay(0.7).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .alert("清空缓存", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认") {
                Task { await store.clearSourceCacheAndReload() }
            }
        } message: {
            Text("即将清空当前源的所有缓存并重新加载，请确认")
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [
                "mybox 源地址：\(store.configURL)",
                CatNodeEngine.readLog(),
            ])
        }
    }
}

/// 系统分享面板（源地址 + 引擎日志）。
/// tvOS 无 UIActivityViewController/分享面板：直接把文本摆出来看。
#if os(tvOS)
struct ShareSheet: View {
    let items: [Any]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(items.compactMap { $0 as? String }.joined(separator: "\n\n"))
                    .font(.system(size: 22))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(40)
            }
            .navigationTitle("源地址 / 日志")
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
#else
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
#endif

private struct SplashButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 26).padding(.vertical, 13)
            .background(Color(red: 0.92, green: 0.42, blue: 0.37), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// 运行时给 SwiftUI TabView 底层的 UITabBarController 打开
/// tabBarMinimizeBehavior=.onScrollDown（下滑收缩成单图标、上滑展开）。
/// 旧 SDK（macos-15，容器不闪退那套）编译期没有此 API，只能运行时设；
/// 属性不存在（iOS<26）时 responds 检查挡住，绝不 KVC 抛异常。
private struct TabBarMinimizeInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { Self.install(from: view) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Self.install(from: view) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { Self.install(from: view) }
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { Self.install(from: uiView) }
    }
    private static func install(from view: UIView) {
        #if os(tvOS)
        return // tvOS 顶栏无收缩行为，不碰 UITabBarController
        #else
        guard let root = view.window?.rootViewController else { return }
        var stack: [UIViewController] = [root]
        var seen = Set<ObjectIdentifier>()
        while let vc = stack.popLast() {
            guard seen.insert(ObjectIdentifier(vc)).inserted else { continue }
            if let tab = vc as? UITabBarController {
                let setter = Selector(("setTabBarMinimizeBehavior:"))
                if tab.responds(to: setter) {
                    tab.setValue(NSNumber(value: 2), forKey: "tabBarMinimizeBehavior")
                }
                let update = Selector(("setNeedsUpdateOfTabBarMinimizeBehavior"))
                if tab.responds(to: update) { tab.perform(update) }
                return
            }
            stack.append(contentsOf: vc.children)
            if let presented = vc.presentedViewController { stack.append(presented) }
        }
        #endif
    }
}
