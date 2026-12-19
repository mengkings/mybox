import SwiftUI

@main
struct MyBoxApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            TabView {
                HomeView()
                    .tabItem { Label("首页", systemImage: "house.fill") }
                LiveView()
                    .tabItem { Label("直播", systemImage: "tv.fill") }
                SearchView()
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                MineView()
                    .tabItem { Label("我的", systemImage: "person.fill") }
            }
            .environmentObject(store)
            .preferredColorScheme(.dark)
            .tint(.red)
        }
    }
}
