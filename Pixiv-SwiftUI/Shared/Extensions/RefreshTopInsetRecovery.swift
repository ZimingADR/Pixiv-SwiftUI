import SwiftUI

extension View {
    /// 修复 iOS 18+/26+/27 上 ScrollView 下拉刷新结束后 UIRefreshControl 回弹动画卡在负偏移（relOffset < 0, phase == .animating）导致大标题下沉留白的问题。
    @ViewBuilder
    func recoverRefreshTopInsetIfNeeded(
        refreshCompletedToken: Int,
        source: String
    ) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            modifier(
                RefreshTopInsetRecoveryModifier(
                    refreshCompletedToken: refreshCompletedToken,
                    source: source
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
    let source: String

    @State private var scrollPosition = ScrollPosition()
    @State private var metrics = TopMetrics(offsetY: 0, topInset: 0, visibleMinY: 0)
    @State private var baselineTopInset: CGFloat = 0
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var pendingRecovery = false
    @State private var recoveryTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .scrollPosition($scrollPosition)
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
                    scheduleEvaluation(delayMilliseconds: 120)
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
            await evaluateRecovery()
        }
    }

    private func evaluateRecovery() async {
        guard pendingRecovery else { return }
        AppLog.ui.debug("[RecommendRefresh] \(source, privacy: .public) post-refresh geometry phase=\(String(describing: scrollPhase)) offsetY=\(Int(metrics.offsetY)) topInset=\(Int(metrics.topInset)) baselineTopInset=\(Int(baselineTopInset)) relOffset=\(Int(metrics.relativeOffset)) visibleMinY=\(Int(metrics.visibleMinY))")

        // 用户正在触摸/拖拽/惯性滚动时不干预；允许在 .idle 或卡死的 .animating 下恢复。
        guard scrollPhase == .idle || scrollPhase == .animating else { return }

        let stuckOverscroll = metrics.relativeOffset < -2
        let stuckElevatedInset = baselineTopInset > 0 && metrics.topInset > baselineTopInset + 10
        pendingRecovery = false

        if stuckOverscroll || stuckElevatedInset {
            AppLog.ui.debug("[RecommendRefresh] \(source, privacy: .public) triggering scrollPosition.scrollTo(edge: .top) stuckOverscroll=\(stuckOverscroll) stuckElevatedInset=\(stuckElevatedInset)")
            withAnimation(.easeOut(duration: 0.22)) {
                scrollPosition.scrollTo(edge: .top)
            }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            AppLog.ui.debug("[RecommendRefresh] \(source, privacy: .public) after top recovery phase=\(String(describing: scrollPhase)) offsetY=\(Int(metrics.offsetY)) topInset=\(Int(metrics.topInset)) relOffset=\(Int(metrics.relativeOffset))")
        }
    }
}
#endif
