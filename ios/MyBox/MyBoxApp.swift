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

/// 发现 / 追剧 / 设置三键自绘液态玻璃放大镜底栏（4.3.0，旧 SDK）；
/// 直播入口挪到首页顶部（tv 图标，sheet 打开）。搜索从首页顶部打开。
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
        ZStack(alignment: .bottom) {
            // 4.3.0 液态玻璃放大镜底栏（自绘，旧 SDK 可编，不升 SDK 不闪退）：
            // 不用系统 TabView，三页常驻 ZStack 切显隐（状态/滚动位置保留），
            // 底栏悬浮其上。启动页期间不建页面（4.2.0 闪退修复保留）。
            if !showSplash {
                ZStack {
                    HomeView(onLive: { showLive = true })
                        .opacity(tab == 0 ? 1 : 0)
                        .allowsHitTesting(tab == 0)
                    FavoritesView()
                        .opacity(tab == 1 ? 1 : 0)
                        .allowsHitTesting(tab == 1)
                    MineView()
                        .opacity(tab == 2 ? 1 : 0)
                        .allowsHitTesting(tab == 2)
                }
                LiquidGlassTabBar(tab: $tab)
                    .padding(.bottom, 6)
            }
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
}

/// 液态玻璃放大镜底栏（照老板视频：iOS 26 系统底栏同款效果，旧 SDK 自绘）：
/// - 悬浮玻璃胶囊：ultraThinMaterial + 白色罩层 + 边缘高光描边 + 投影；
/// - 选中透镜比单格大一圈，按住拖动透镜跟手、放大、横向拉伸，
///   松手弹簧吸附到最近一键，拖过中线即切页 + 触感；
/// - 真放大镜：底层灰色图标/文字，上层蓝色图标/文字整体放大 1.22 倍，
///   用透镜胶囊做 mask 裁切——透镜滑到哪，哪的图标文字就被放大变蓝，
///   和视频里镜头下放大折射同一原理；
/// - 透镜边缘：白色高光描边 + 青/品红双色散细边 + 顶部镜面反光。
/// 流畅度：拖动只改 offset/scale 变换，材质静止不重算，底栏独立小视图，
/// 拖动状态不触发页面重绘，60fps 跟手。
struct LiquidGlassTabBar: View {
    @Binding var tab: Int
    @State private var dragCenter: CGFloat? = nil
    @State private var pressing = false
    @State private var stretch: CGFloat = 1

    private let items: [(String, String)] = [
        ("发现", "play.rectangle.fill"),
        ("追剧", "heart.fill"),
        ("设置", "gearshape"),
    ]
    private let cellW: CGFloat = 94
    private let barH: CGFloat = 68
    private let pad: CGFloat = 6
    private var barW: CGFloat { cellW * 3 + pad * 2 }
    private let lensW: CGFloat = 106
    private let lensH: CGFloat = 60

    private func center(_ i: Int) -> CGFloat { pad + cellW * CGFloat(i) + cellW / 2 }
    private var lensCenter: CGFloat { dragCenter ?? center(tab) }
    private func nearest(_ x: CGFloat) -> Int {
        min(2, max(0, Int(((x - pad - cellW / 2) / cellW).rounded())))
    }
    private var lensScaleX: CGFloat { stretch * (pressing ? 1.07 : 1) }
    private var lensScaleY: CGFloat { pressing ? 1.10 : 1 }

    var body: some View {
        ZStack {
            // 玻璃栏体
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color.white.opacity(0.30)))
                .overlay(
                    Capsule().stroke(
                        LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25),
                                                .black.opacity(0.08)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
            // 底层：未选中灰色图标/文字
            itemRow(color: .black.opacity(0.72), scale: 1)
            // 放大层：蓝色、放大 1.22 倍，只在透镜内可见（放大镜本体）
            itemRow(color: .miraBlue, scale: 1.22)
                .mask {
                    Capsule()
                        .frame(width: lensW, height: lensH)
                        .scaleEffect(x: lensScaleX, y: lensScaleY)
                        .offset(x: lensCenter - barW / 2)
                }
            // 透镜玻璃面：镜面反光 + 高光边 + 色散边
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06),
                                              .white.opacity(0.16)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().stroke(Color.cyan.opacity(0.35), lineWidth: 1)
                    .offset(x: -1))
                .overlay(Capsule().stroke(Color.magenta.opacity(0.28), lineWidth: 1)
                    .offset(x: 1))
                .overlay(Capsule().stroke(Color.white.opacity(0.9), lineWidth: 1.2))
                .frame(width: lensW, height: lensH)
                .scaleEffect(x: lensScaleX, y: lensScaleY)
                .offset(x: lensCenter - barW / 2)
                .shadow(color: .black.opacity(pressing ? 0.22 : 0.12),
                        radius: pressing ? 14 : 8, y: 4)
        }
        .frame(width: barW, height: barH)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !pressing {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                            pressing = true
                        }
                    }
                    // 移动超过 4pt 才跟手，轻点不跳位、直接滑过去
                    guard abs(v.translation.width) > 4 else { return }
                    let x = min(center(2), max(center(0), v.location.x))
                    dragCenter = x
                    let d = abs(x - center(nearest(x))) / cellW
                    stretch = 1 + min(d, 0.5) * 0.22
                    let n = nearest(x)
                    if n != tab {
                        tab = n
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }
                .onEnded { v in
                    let target = nearest(v.location.x)
                    if target != tab {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) {
                        tab = target
                        dragCenter = nil
                        pressing = false
                        stretch = 1
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("底栏，当前\(items[tab].0)，拖动切换发现、追剧、设置")
    }

    private func itemRow(color: Color, scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(spacing: 3) {
                    Image(systemName: item.1)
                        .font(.system(size: 26, weight: .medium))
                    Text(item.0)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(color)
                .scaleEffect(scale)
                .frame(width: cellW, height: barH)
            }
        }
        .frame(width: barW, height: barH)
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
