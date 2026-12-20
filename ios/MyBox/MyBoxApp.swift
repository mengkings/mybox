import SwiftUI
import UIKit

/// MiraPlay 风主题色：浅色白底、蓝色选中、橙色评分/计数徽章。
extension Color {
    static let miraOrange = Color(red: 1.0, green: 0.48, blue: 0.10)
    static let miraBlue = Color(red: 0.10, green: 0.45, blue: 0.95)
    static let miraBackground = Color(red: 0.965, green: 0.965, blue: 0.975)
}

@main
struct MyBoxApp: App {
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

/// MiraPlay 风悬浮毛玻璃底栏：发现 / 直播 / 追剧 / 设置，
/// 选中蓝字 + 浅灰胶囊底。搜索不占底栏，从首页顶部以 sheet 打开。
struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0
    @State private var showResetSource = false
    /// 启动先亮约 1 秒图标动画，再进首页（源没加载完则继续盖着显示状态）
    @State private var launchSplashDone = false
    private var showSplash: Bool {
        !launchSplashDone || (!store.configURL.isEmpty && store.config == nil)
    }
    private let tabs: [(title: String, icon: String)] = [
        ("发现", "play.rectangle.fill"),
        ("直播", "tv"),
        ("追剧", "heart.fill"),
        ("设置", "gearshape"),
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                HomeView(onLive: { tab = 1 })
                    .opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                LiveView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                FavoritesView().opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
                MineView().opacity(tab == 3 ? 1 : 0).allowsHitTesting(tab == 3)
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
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            launchSplashDone = true
        }
        .sheet(isPresented: $showResetSource) {
            SourceSettingsView()
        }
    }

    private var floatingBar: some View {
        HStack(spacing: 4) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { i, item in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tab = i }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: 19, weight: .semibold))
                        Text(item.title).font(.system(size: 10, weight: .medium))
                    }
                    .frame(width: 66, height: 50)
                    .foregroundColor(tab == i ? .miraBlue : .black.opacity(0.55))
                    .background(tab == i ? Color.black.opacity(0.07) : Color.clear)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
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
                    .frame(width: 148, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: 34))
                    .overlay {
                        // 光泽斜扫过图标
                        LinearGradient(
                            colors: [.white.opacity(0), .white.opacity(0.45), .white.opacity(0)],
                            startPoint: .leading, endPoint: .trailing)
                            .frame(width: 64)
                            .rotationEffect(.degrees(18))
                            .offset(x: glossSweep ? 150 : -150)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 34))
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
