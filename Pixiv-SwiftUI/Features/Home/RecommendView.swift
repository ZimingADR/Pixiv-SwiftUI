import SwiftUI

/// 推荐页面
struct RecommendView: View {
    @State private var vm = RecommendViewModel()
    @State private var isInitialLoadInProgress = false

    @State private var navigationRouter = PixivNavigationRouter()
    @State private var showProfilePanel = false

    @Environment(UserSettingStore.self) var settingStore
    @Environment(AccountStore.self) var accountStore
    @Environment(ThemeManager.self) var themeManager
    @Environment(\.scenePhase) private var scenePhase

    /// 预取进度追踪器（引用类型，避免 @State 触发不必要的视图重绘）
    @State private var prefetchTracker = PrefetchTracker()
    @State private var containerWidth: CGFloat = 0

    private var skeletonItemCount: Int {
        #if os(macOS)
        32
        #else
        12
        #endif
    }

    var body: some View {
        @Bindable var navigationRouter = navigationRouter

        return NavigationStack(path: $navigationRouter.path) {
            RecommendMainList(
                vm: vm,
                accountStore: accountStore,
                settingStore: settingStore,
                themeManager: themeManager,
                prefetchTracker: prefetchTracker,
                containerWidth: containerWidth,
                skeletonItemCount: skeletonItemCount
            )
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if newWidth > 0, abs(containerWidth - newWidth) > 0.5 {
                    containerWidth = newWidth
                }
            }
            #if os(macOS)
            .background(Color(nsColor: .windowBackgroundColor))
            #endif
            .navigationTitle(String(localized: "推荐"))
            .toolbar {
                ToolbarItem {
                    TypeFilterButton(
                        selectedType: $vm.contentType,
                        restrict: nil,
                        selectedRestrict: .constant(nil as TypeFilterButton.RestrictType?),
                        showAll: false,
                        cacheFilter: .constant(nil)
                    )
                    .menuIndicator(.hidden)
                }
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed)
                }
                ToolbarItem {
                    ProfileButton(accountStore: accountStore, isPresented: $showProfilePanel)
                }
                .hideSharedBackgroundIfAvailable()
                #endif
                #if os(macOS)
                ToolbarItem {
                    RefreshButton(refreshAction: { await vm.refreshAll() })
                }
                #endif
            }
            .pixivNavigationDestinations(using: navigationRouter)
            .onAppear {
                vm.loadCachedData()

                if vm.illusts.isEmpty {
                    guard !isInitialLoadInProgress else { return }
                    isInitialLoadInProgress = true
                    Task {
                        defer { isInitialLoadInProgress = false }

                        if vm.isLoggedIn {
                            async let usersTask = vm.recommendedUsersStore.fetchUsers()
                            async let illustsTask = vm.refreshIllusts(forceRefresh: false)
                            async let tagsTask: Void = accountStore.isWebLoggedIn ? vm.searchStore.fetchRecommendedTags() : ()
                            _ = await (usersTask, illustsTask, tagsTask)
                        } else {
                            await vm.refreshIllusts(forceRefresh: false)
                        }
                    }
                } else {
                    if vm.isLoggedIn {
                        Task {
                            await vm.recommendedUsersStore.fetchUsers()
                        }
                        if accountStore.isWebLoggedIn, vm.searchStore.recommendByTagGroups.isEmpty {
                            Task {
                                await vm.searchStore.fetchRecommendedTags()
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showProfilePanel.preservingSheetPresentation(while: scenePhase)) {
                #if os(iOS)
                ProfilePanelView(
                    accountStore: accountStore,
                    isPresented: $showProfilePanel,
                    parentNavigationRouter: navigationRouter
                )
                #endif
            }
            .onChange(of: accountStore.navigationRequest, initial: true) { _, newValue in
                if let request = newValue {
                    switch request {
                    case .userDetail(let userId):
                        navigationRouter.push(.user(id: userId))
                    case .illustDetail(let illust):
                        navigationRouter.push(
                            IllustDetailNavigationSessionStore.shared.makeRoute(
                                illust: illust,
                                context: vm.filteredIllusts,
                                contextProvider: { vm.filteredIllusts },
                                hasMore: { vm.hasMoreData },
                                loadMore: { await vm.loadMoreData() }
                            )
                        )
                    }
                    accountStore.navigationRequest = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .refreshCurrentPage)) { _ in
                Task {
                    await vm.refreshAll()
                }
            }
            .onChange(of: accountStore.accountGeneration) { _, _ in
                navigationRouter.popToRoot()
                Task {
                    vm.resetForAccountChange()
                    if vm.isLoggedIn {
                        async let illustsTask = vm.refreshIllusts()
                        async let usersTask = vm.recommendedUsersStore.refreshUsers()
                        async let tagsTask: Void = accountStore.isWebLoggedIn ? vm.searchStore.fetchRecommendedTags(forceRefresh: true) : ()
                        _ = await (illustsTask, usersTask, tagsTask)
                    } else {
                        await vm.refreshIllusts()
                    }
                }
            }
            .onChange(of: vm.contentType) { _, _ in
                Task {
                    vm.resetIllusts()
                    await vm.refreshIllusts(forceRefresh: false)
                }
            }
            .environment(\.pixivNavigationRouter, navigationRouter)
        }
    }
}

private struct RecommendMainList: View {
    let vm: RecommendViewModel
    let accountStore: AccountStore
    let settingStore: UserSettingStore
    let themeManager: ThemeManager
    let prefetchTracker: PrefetchTracker
    let containerWidth: CGFloat
    let skeletonItemCount: Int

    @State private var refreshCompletedToken = 0
    private let topAnchorID = "recommend-scroll-top"

    var body: some View {
        let dynamicColumnCount = ResponsiveGrid.columnCount(
            for: containerWidth,
            userSetting: settingStore.userSetting
        )
        let availableWidth = containerWidth - 24
        let waterfallWidth = availableWidth > 0 ? availableWidth : nil

        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id(topAnchorID)

                    if !vm.isLoggedIn {
                        LoginBannerView {
                            NotificationCenter.default.post(name: .showLoginSheet, object: nil)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    }

                    if vm.isLoggedIn {
                        RecommendPeopleAndTags(
                            vm: vm,
                            accountStore: accountStore
                        )
                    }

                    HStack {
                        Text(vm.contentType == .manga
                             ? String(localized: "漫画")
                             : (vm.isLoggedIn ? String(localized: "插画") : String(localized: "热门")))
                            .font(.headline)
                            .foregroundColor(.primary)
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                    RecommendIllustSection(
                        vm: vm,
                        settingStore: settingStore,
                        themeManager: themeManager,
                        prefetchTracker: prefetchTracker,
                        dynamicColumnCount: dynamicColumnCount,
                        waterfallWidth: waterfallWidth,
                        skeletonItemCount: skeletonItemCount,
                        retryLoading: {
                            Task {
                                await vm.loadMoreData()
                            }
                        }
                    )
                }
            }
            .refreshable {
                let startTime = Date()
                let outerCancelled = Task.isCancelled
                AppLog.ui.debug("[RecommendRefresh] RecommendView refreshable start outerCancelled=\(outerCancelled)")
                await Task {
                    await vm.refreshAll()
                }.value
                refreshCompletedToken &+= 1
                let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)
                AppLog.ui.debug("[RecommendRefresh] RecommendView refreshable end outerCancelled=\(Task.isCancelled) elapsedMs=\(elapsedMs)")
            }
            .recoverRefreshTopInsetIfNeeded(refreshCompletedToken: refreshCompletedToken) {
                withAnimation(.easeOut(duration: 0.22)) {
                    scrollProxy.scrollTo(topAnchorID, anchor: .top)
                }
            }
        }
        .illustDetailNavigationSourceScope()
    }
}

private extension View {
    @ViewBuilder
    func recoverRefreshTopInsetIfNeeded(
        refreshCompletedToken: Int,
        onRecoverTop: @escaping () -> Void
    ) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            modifier(
                RefreshTopInsetRecoveryModifier(
                    refreshCompletedToken: refreshCompletedToken,
                    onRecoverTop: onRecoverTop
                )
            )
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
@available(iOS 18.0, *)
private struct RefreshTopInsetRecoveryModifier: ViewModifier {
    private struct TopMetrics: Equatable {
        let offsetY: CGFloat
        let topInset: CGFloat
        let visibleMinY: CGFloat

        var relativeOffset: CGFloat {
            offsetY + topInset
        }
    }

    let refreshCompletedToken: Int
    let onRecoverTop: () -> Void

    @State private var metrics = TopMetrics(offsetY: 0, topInset: 0, visibleMinY: 0)
    @State private var baselineTopInset: CGFloat = 0
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var pendingRecovery = false
    @State private var recoveryTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: TopMetrics.self) { geometry in
                TopMetrics(
                    offsetY: geometry.contentOffset.y,
                    topInset: geometry.contentInsets.top,
                    visibleMinY: geometry.visibleRect.minY
                )
            } action: { _, newMetrics in
                metrics = newMetrics
                if !pendingRecovery, scrollPhase == .idle, abs(newMetrics.relativeOffset) <= 2, newMetrics.topInset > 0 {
                    baselineTopInset = newMetrics.topInset
                }
                if pendingRecovery, newMetrics.relativeOffset > 2 {
                    pendingRecovery = false
                    recoveryTask?.cancel()
                    recoveryTask = nil
                }
            }
            .onScrollPhaseChange { _, newPhase in
                scrollPhase = newPhase
                if pendingRecovery, newPhase == .idle {
                    scheduleEvaluation(delayMilliseconds: 150)
                }
            }
            .onChange(of: refreshCompletedToken) { _, _ in
                pendingRecovery = true
                scheduleEvaluation(delayMilliseconds: 350)
            }
            .onDisappear {
                recoveryTask?.cancel()
                recoveryTask = nil
            }
    }

    private func scheduleEvaluation(delayMilliseconds: Int) {
        recoveryTask?.cancel()
        recoveryTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard !Task.isCancelled else { return }
            evaluateRecovery()
        }
    }

    private func evaluateRecovery() {
        guard pendingRecovery else { return }
        AppLog.ui.debug("[RecommendRefresh] post-refresh geometry phase=\(String(describing: scrollPhase)) offsetY=\(Int(metrics.offsetY)) topInset=\(Int(metrics.topInset)) baselineTopInset=\(Int(baselineTopInset)) relOffset=\(Int(metrics.relativeOffset)) visibleMinY=\(Int(metrics.visibleMinY))")
        guard scrollPhase == .idle else { return }

        let stuckOverscroll = metrics.relativeOffset < -2
        let stuckElevatedInset = baselineTopInset > 0 && metrics.topInset > baselineTopInset + 10
        pendingRecovery = false

        if stuckOverscroll || stuckElevatedInset {
            AppLog.ui.debug("[RecommendRefresh] triggering top recovery stuckOverscroll=\(stuckOverscroll) stuckElevatedInset=\(stuckElevatedInset)")
            onRecoverTop()
        }
    }
}
#endif

private struct RecommendPeopleAndTags: View {
    let vm: RecommendViewModel
    let accountStore: AccountStore

    var body: some View {
        VStack(spacing: 0) {
            RecommendedArtistsList(
                recommendedUsers: Binding(
                    get: { vm.recommendedUsersStore.users },
                    set: { vm.recommendedUsersStore.users = $0 }
                ),
                isLoadingRecommended: Binding(
                    get: { vm.recommendedUsersStore.isLoading },
                    set: { vm.recommendedUsersStore.isLoading = $0 }
                ),
                onRefresh: { await vm.recommendedUsersStore.fetchUsers(forceRefresh: true) }
            )
            Spacer().frame(height: 16)

            if accountStore.isWebLoggedIn {
                RecommendTagGroupList(
                    tagGroups: vm.searchStore.recommendByTagGroups,
                    isLoading: vm.searchStore.isLoadingRecommendedTags
                )
            }
            Spacer().frame(height: 8)
        }
    }
}

private struct RecommendIllustSection: View {
    let vm: RecommendViewModel
    let settingStore: UserSettingStore
    let themeManager: ThemeManager
    let prefetchTracker: PrefetchTracker
    let dynamicColumnCount: Int
    let waterfallWidth: CGFloat?
    let skeletonItemCount: Int
    let retryLoading: () -> Void

    var body: some View {
        Group {
            if vm.filteredIllusts.isEmpty {
                RecommendEmptyState(
                    error: vm.error,
                    isLoading: vm.isLoading,
                    dynamicColumnCount: dynamicColumnCount,
                    waterfallWidth: waterfallWidth,
                    skeletonItemCount: skeletonItemCount,
                    retryLoading: retryLoading
                )
            } else {
                WaterfallGrid(
                    data: vm.filteredIllusts,
                    columnCount: dynamicColumnCount,
                    width: waterfallWidth,
                    aspectRatio: { $0.safeAspectRatio }
                ) { illust, columnWidth in
                    IllustDetailNavigationLink(
                        illust: illust,
                        context: vm.filteredIllusts,
                        contextProvider: { vm.filteredIllusts },
                        hasMore: { vm.hasMoreData },
                        loadMore: { await vm.loadMoreData() }
                    ) {
                        IllustCard(
                            illust: illust,
                            columnCount: dynamicColumnCount,
                            columnWidth: columnWidth,
                            expiration: DefaultCacheExpiration.recommend,
                            feedPreviewQuality: settingStore.userSetting.feedPreviewQuality,
                            shouldBlur: vm.shouldBlur(for: illust),
                            accentColor: themeManager.currentColor
                        )
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        prefetchIllustsIfNeeded(
                            from: illust,
                            in: vm.filteredIllusts,
                            quality: settingStore.userSetting.feedPreviewQuality,
                            multiPagePrefetchCount: settingStore.userSetting.listMultiPagePrefetchCount,
                            tracker: prefetchTracker
                        )
                    }
                }
                .padding(.horizontal, 12)
                .transition(.opacity.animation(.easeInOut(duration: 0.25)))

                RecommendPaginationFooter(
                    vm: vm,
                    retryLoading: retryLoading
                )
            }
        }
        .onFilterSettingsChange(from: settingStore, perform: vm.recalculateFilteredIllusts)
    }
}

private struct RecommendEmptyState: View {
    let error: String?
    let isLoading: Bool
    let dynamicColumnCount: Int
    let waterfallWidth: CGFloat?
    let skeletonItemCount: Int
    let retryLoading: () -> Void

    var body: some View {
        if let error {
            ErrorStateView(message: error, retryAction: retryLoading)
                .frame(maxWidth: .infinity, minHeight: 360)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .transition(.opacity.animation(.easeInOut(duration: 0.25)))
        } else if isLoading {
            SkeletonIllustWaterfallGrid(
                columnCount: dynamicColumnCount,
                itemCount: skeletonItemCount,
                width: waterfallWidth
            )
            .padding(.horizontal, 12)
            .frame(minHeight: 400)
            .transition(.opacity.animation(.easeInOut(duration: 0.25)))
        } else {
            VStack(spacing: 16) {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.system(size: 48))
                    .foregroundColor(.secondary)
                Text(String(localized: "没有找到相关内容"))
                    .font(.headline)
                    .foregroundColor(.secondary)
            }
            .padding(.top, 120)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct RecommendPaginationFooter: View {
    let vm: RecommendViewModel
    let retryLoading: () -> Void

    var body: some View {
        if let error = vm.error {
            ErrorStateView(message: error, retryAction: retryLoading)
                .frame(maxWidth: .infinity, minHeight: 240)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
        } else if vm.hasMoreData && !vm.isLoading {
            LazyVStack {
                ProgressView()
                    #if os(macOS)
                    .controlSize(.small)
                    #endif
                    .padding()
                    .id(vm.nextUrl)
                    .onAppear {
                        Task { await vm.loadMoreData() }
                    }
            }
        } else if !vm.filteredIllusts.isEmpty {
            Text(String(localized: "已经到底了"))
                .font(.caption)
                .foregroundColor(.secondary)
                .padding()
        }
    }
}

/// 登录引导横幅（嵌入在推荐页顶部）
struct LoginBannerView: View {
    let onLogin: () -> Void
    @Environment(ThemeManager.self) var themeManager

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.badge.clock")
                .font(.title2)
                .foregroundStyle(themeManager.currentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "游客模式"))
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text(String(localized: "登录以保存收藏、关注画师"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(String(localized: "登录")) {
                onLogin()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 10))
    }
}

#Preview {
    RecommendView()
}

#Preview("推荐空态") {
    RecommendEmptyState(
        error: nil,
        isLoading: false,
        dynamicColumnCount: 2,
        waterfallWidth: 320,
        skeletonItemCount: 4,
        retryLoading: {}
    )
}

#Preview("推荐分页") {
    let vm = RecommendViewModel()
    vm.isLoading = false
    vm.hasMoreData = false
    return RecommendPaginationFooter(
        vm: vm,
        retryLoading: {}
    )
}

#Preview("Recommendation list") {
    let settings = UserSettingStore()
    let theme = ThemeManager(userSettingStore: settings)
    return RecommendMainList(
        vm: RecommendViewModel(settingStore: settings),
        accountStore: AccountStore.shared,
        settingStore: settings,
        themeManager: theme,
        prefetchTracker: PrefetchTracker(),
        containerWidth: 360,
        skeletonItemCount: 4
    )
    .environment(theme)
}

#Preview("Recommended people and tags") {
    RecommendPeopleAndTags(vm: RecommendViewModel(), accountStore: AccountStore.shared)
}

#Preview("Recommendation grid") {
    let settings = UserSettingStore()
    return RecommendIllustSection(
        vm: RecommendViewModel(settingStore: settings),
        settingStore: settings,
        themeManager: ThemeManager(userSettingStore: settings),
        prefetchTracker: PrefetchTracker(),
        dynamicColumnCount: 2,
        waterfallWidth: 320,
        skeletonItemCount: 4,
        retryLoading: {}
    )
}
