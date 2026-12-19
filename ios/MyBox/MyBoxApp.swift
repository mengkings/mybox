import SwiftUI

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
                .preferredColorScheme(.light)
                .tint(.miraBlue)
        }
    }
}

/// MiraPlay 风悬浮毛玻璃底栏：发现 / 直播 / 追剧 / 设置，
/// 选中蓝字 + 浅灰胶囊底。搜索不占底栏，从首页顶部以 sheet 打开。
struct RootView: View {
    @State private var tab = 0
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
            floatingBar
        }
        .background(Color.miraBackground)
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
