import SwiftUI

/// 主导航视图
@available(iOS 16.0, *)
struct MainTabView: View {
    let accountStore: AccountStore

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            MainTabViewNew(accountStore: accountStore)
        } else {
            MainTabViewLegacy(accountStore: accountStore)
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct MainTabViewNew: View {
    @State private var selectedTab: NavigationItem = .recommend
    @Bindable var accountStore: AccountStore
    @Environment(UserSettingStore.self) var userSettingStore
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #if os(iOS)
    private var imeDebugState = SearchIMEDebugState.shared
    #endif

    init(accountStore: AccountStore) {
        self.accountStore = accountStore
    }

    private var usesRegularWidthLayout: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    private var mainItems: [NavigationItem] {
        usesRegularWidthLayout ? NavigationItem.mainItems : NavigationItem.mainItemsForPhone
    }

    var body: some View {
        #if os(iOS)
        Group {
            switch imeDebugState.mode {
            case .minimalPure:
                TabView(selection: $selectedTab) {
                    Tab("推荐", systemImage: "house", value: NavigationItem.recommend) {
                        Text(verbatim: "T0 占位首页，请点击底部右侧搜索按钮")
                            .foregroundStyle(.secondary)
                    }
                    Tab(value: NavigationItem.search, role: .search) {
                        MinimalSearchDebugView(title: "T0 极简搜索")
                    }
                }
            case .realSearchMinimalTabView:
                TabView(selection: $selectedTab) {
                    Tab("推荐", systemImage: "house", value: NavigationItem.recommend) {
                        NavigationItem.recommend.destination
                    }
                    Tab(value: NavigationItem.search, role: .search) {
                        SearchView()
                    }
                }
            case .noLazyViewNoForEach:
                noLazyViewNoForEachTabView
            case .noGeometryReaderIsolatedSearch,
                 .minimalWithFullTabView,
                 .m2Control:
                tabViewContent
            }
        }
        .id(imeDebugState.mode.tabStructureID)
        #else
        tabViewContent
        #endif
    }

    #if os(iOS)
    private var noLazyViewNoForEachTabView: some View {
        TabView(selection: $selectedTab) {
            ForEach(mainItems.filter { $0 != .search }) { item in
                Tab(item.title, systemImage: item.icon, value: item) {
                    item.destination
                        .tint(nil)
                }
            }

            Tab(value: NavigationItem.search, role: .search) {
                SearchView()
                    .tint(nil)
            }

            if usesRegularWidthLayout {
                TabSection {
                    ForEach(NavigationItem.secondaryItems) { item in
                        Tab(item.title, systemImage: item.icon, value: item) {
                            item.destination
                                .tint(nil)
                        }
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                } header: {
                    Label("库", systemImage: "folder")
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(themeManager.currentColor)
        .tabBarMinimizeBehavior(.onScrollDown)
        .onAppear {
            restoreSelectedTab()
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            restoreSelectedTab()
        }
    }
    #endif

    private var tabViewContent: some View {
        TabView(selection: $selectedTab) {
            ForEach(mainItems) { item in
                if item == .search {
                    #if os(iOS)
                    if imeDebugState.mode == .minimalWithFullTabView {
                        Tab(value: item, role: .search) {
                            LazyView(MinimalSearchDebugView(title: "T4 原版Tab+极简搜索"))
                                .tint(nil)
                        }
                    } else {
                        Tab(value: item, role: .search) {
                            item.destination
                                .tint(nil)
                        }
                    }
                    #else
                    Tab(value: item, role: .search) {
                        item.destination
                            .tint(nil)
                    }
                    #endif
                } else {
                    Tab(item.title, systemImage: item.icon, value: item) {
                        item.destination
                            .tint(nil)
                    }
                }
            }

            if usesRegularWidthLayout {
                TabSection {
                    ForEach(NavigationItem.secondaryItems) { item in
                        Tab(item.title, systemImage: item.icon, value: item) {
                            item.destination
                                .tint(nil)
                        }
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                } header: {
                    Label("库", systemImage: "folder")
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(themeManager.currentColor)
        #if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .onAppear {
            restoreSelectedTab()
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            restoreSelectedTab()
        }
    }

    private func restoreSelectedTab() {
        let validTabs = Set(mainItems)
        let savedTab = NavigationItem(rawValue: userSettingStore.userSetting.defaultTab) ?? .recommend
        selectedTab = validTabs.contains(savedTab) ? savedTab : .recommend
    }
}

@available(iOS 16.0, *)
private struct MainTabViewLegacy: View {
    @State private var selectedTab: NavigationItem = .recommend
    @Bindable var accountStore: AccountStore
    @Environment(UserSettingStore.self) var userSettingStore
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var usesRegularWidthLayout: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    private var mainItems: [NavigationItem] {
        usesRegularWidthLayout ? NavigationItem.mainItemsForLegacy : NavigationItem.mainItemsForLegacyPhone
    }

    init(accountStore: AccountStore) {
        self.accountStore = accountStore
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(mainItems) { item in
                item.destination
                    .tint(nil)
                    .tabItem {
                        Label(item.title, systemImage: item.icon)
                    }
                    .tag(item)
            }
        }
        .tint(themeManager.currentColor)
        .onAppear {
            restoreSelectedTab()
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            restoreSelectedTab()
        }
    }

    private func restoreSelectedTab() {
        let validTabs = Set(mainItems)
        let savedTab = NavigationItem(rawValue: userSettingStore.userSetting.defaultTab) ?? .recommend
        selectedTab = validTabs.contains(savedTab) ? savedTab : .recommend
    }
}

#Preview {
    MainTabView(accountStore: .shared)
}
