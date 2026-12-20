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
    static var orientationLock: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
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

/// MiraPlay 风悬浮玻璃底栏：发现 / 追剧 / 设置三键（视频同款，无直播），
/// 玻璃拟态胶囊，选中胶囊可拖动跟随手指滑动、图标变蓝，松手吸附切换；
/// 直播入口挪到首页顶部（tv 图标，sheet 打开）。搜索从首页顶部打开。
struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0
    @State private var showResetSource = false
    @State private var showLive = false
    /// 底栏拖动中的胶囊位置（0~2 小数），nil=停在选中位
    @State private var dragPos: CGFloat? = nil
    /// 启动 Logo 突出亮 1.6 秒带特效，再进首页（源没加载完则继续盖着显示状态）
    @State private var launchSplashDone = false
    private var showSplash: Bool {
        !launchSplashDone || (!store.configURL.isEmpty && store.config == nil)
    }
    private let tabs: [(title: String, icon: String)] = [
        ("发现", "play.rectangle.fill"),
        ("追剧", "heart.fill"),
        ("设置", "gearshape"),
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                HomeView(onLive: { showLive = true })
                    .opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                FavoritesView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                MineView().opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
            }
            // 启动页退场时首页淡入上移接住
            .opacity(showSplash ? 0 : 1)
            .offset(y: showSplash ? 26 : 0)
            floatingBar
                .opacity(showSplash ? 0 : 1)
                .offset(y: showSplash ? 18 : 0)
            if showSplash {
                SplashView(onResetSource: { showResetSource = true })
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .scale(scale: 1.18).combined(with: .opacity)))
            }
        }
        .background(Color.miraBackground)
        .animation(.easeOut(duration: 0.55), value: showSplash)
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

    /// 玻璃底栏：选中胶囊在玻璃条内滑动，拖动时跟随手指、图标按
    /// 距离渐变变蓝，松手吸附到最近一格并切换（MiraPlay 视频同款）。
    private var floatingBar: some View {
        let itemW: CGFloat = 92
        let barH: CGFloat = 68
        let pos = dragPos ?? CGFloat(tab)
        return ZStack(alignment: .leading) {
            // 选中胶囊（滑动变色层）
            Capsule()
                .fill(Color.white.opacity(0.72))
                .overlay(Capsule().stroke(Color.white.opacity(0.65), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
                .frame(width: itemW + 14, height: barH - 8)
                .offset(x: 5 + pos * itemW - 7, y: 4)
                .scaleEffect(dragPos == nil ? 1 : 1.06)
            HStack(spacing: 0) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { i, item in
                    // 距胶囊越近越蓝（拖动中实时变色）
                    let closeness = max(0, 1 - abs(pos - CGFloat(i)))
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 26, weight: .semibold))
                        Text(item.title).font(.system(size: 11, weight: .medium))
                    }
                    .frame(width: itemW, height: barH)
                    .foregroundColor(Color(
                        red: 0.10 * closeness + 0.25 * (1 - closeness),
                        green: 0.45 * closeness + 0.25 * (1 - closeness),
                        blue: 0.95 * closeness + 0.28 * (1 - closeness)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                            tab = i
                        }
                    }
                }
            }
        }
        .frame(width: itemW * 3 + 10, height: barH)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.16), radius: 20, y: 8)
        .padding(.bottom, 8)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    // 手指位置换算成胶囊位置，夹在 0~2
                    let x = v.location.x - 5 - itemW / 2
                    dragPos = min(2, max(0, x / itemW))
                }
                .onEnded { _ in
                    let target = Int((dragPos ?? CGFloat(tab)).rounded())
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        tab = min(2, max(0, target))
                        dragPos = nil
                    }
                }
        )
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
                    .frame(width: 176, height: 176)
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
                    .font(.system(size: 30, weight: .heavy))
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
                        .buttonStyle(.plain)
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
                        .buttonStyle(.plain)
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

/// 系统分享面板（源地址 + 引擎日志）
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

private struct SplashButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 26).padding(.vertical, 13)
            .background(Color(red: 0.92, green: 0.42, blue: 0.37), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
