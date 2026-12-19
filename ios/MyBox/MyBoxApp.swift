import SwiftUI

@main
struct MyBoxApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(.white)
        }
    }
}

/// Apple TV 式悬浮毛玻璃底栏：胶囊悬浮于内容之上，选中项白色胶囊高亮。
struct RootView: View {
    @State private var tab = 0
    private let tabs: [(title: String, icon: String)] = [
        ("首页", "house.fill"),
        ("直播", "tv.fill"),
        ("搜索", "magnifyingglass"),
        ("我的", "person.fill"),
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                HomeView().opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                LiveView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                SearchView().opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
                MineView().opacity(tab == 3 ? 1 : 0).allowsHitTesting(tab == 3)
            }
            floatingBar
        }
        .background(Color.black)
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
                    .foregroundColor(tab == i ? .black : .white.opacity(0.85))
                    .background(tab == i ? Color.white : Color.clear)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }
}
