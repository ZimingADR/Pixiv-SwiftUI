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
        @Bindable var searchStore = SearchStore.shared
        return applyIMEDebugTabViewModifiers(
            tabViewContent,
            searchText: $searchStore.searchText
        )
        #else
        return applyIMEDebugTabViewModifiers(
            tabViewContent,
            searchText: nil
        )
        #endif
    }

    private var tabViewContent: some View {
        TabView(selection: $selectedTab) {
            ForEach(mainItems) { item in
                if item == .search {
                    #if os(iOS)
                    if imeDebugState.mode == .noSearchTabRole {
                        Tab(item.title, systemImage: item.icon, value: item) {
                            item.destination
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

    @ViewBuilder
    private func applyIMEDebugTabViewModifiers<Content: View>(
        _ content: Content,
        searchText: Binding<String>?
    ) -> some View {
        #if os(iOS)
        if imeDebugState.mode == .searchableOnTabView, let searchText {
            content
                .searchable(
                    text: searchText,
                    prompt: String(localized: "搜索插画、小说和画师")
                )
                .id(imeDebugState.mode.tabStructureID)
        } else {
            content
                .id(imeDebugState.mode.tabStructureID)
        }
        #else
        content
        #endif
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
