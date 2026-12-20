import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct UpdateAvailableSheet: View {
    let updateInfo: AppUpdateInfo
    @Binding var isPresented: Bool
    let onSkip: () -> Void

    @State private var toastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?

    var body: some View {
        #if os(macOS)
        sheetBody
            .frame(width: 480, height: 540)
            .overlay(alignment: .bottom) {
                toastOverlay
            }
            .onDisappear {
                toastDismissTask?.cancel()
            }
        #else
        NavigationStack {
            sheetBody
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            isPresented = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                        }
                        .accessibilityLabel("关闭")
                    }
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .overlay(alignment: .bottom) {
            toastOverlay
        }
        .onDisappear {
            toastDismissTask?.cancel()
        }
        #endif
    }

    private var sheetBody: some View {
        VStack(spacing: 16) {
            #if os(macOS)
            HStack {
                Spacer()
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.bottom, -8)
            #endif

            headerSection

            ScrollView {
                MarkdownBlockView(markdown: updateInfo.releaseNotes)
                    .padding(16)
            }
            .background(notesBackgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            actionSection
        }
        .padding(.horizontal, 20)
        .padding(.top, topPadding)
        .padding(.bottom, 20)
    }

    private var headerSection: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("发现新版本")
                .font(.title2)
                .fontWeight(.semibold)

            Text("v\(updateInfo.version)")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.12))
                .clipShape(Capsule())
        }
        .padding(.top, 4)
    }

    private var actionSection: some View {
        VStack(spacing: 10) {
            Button {
                openReleasePage()
            } label: {
                Text("查看更新")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 12) {
                copyLinkControl

                Button {
                    onSkip()
                    isPresented = false
                } label: {
                    Text("跳过此版本")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder
    private var copyLinkControl: some View {
        if let downloadUrl = updateInfo.downloadUrl, !downloadUrl.isEmpty {
            Menu {
                Button {
                    copyToClipboard(downloadUrl, message: "已复制安装包直链")
                } label: {
                    Label(downloadLinkMenuTitle(for: downloadUrl), systemImage: "arrow.down.doc")
                }

                Button {
                    copyToClipboard(updateInfo.releaseUrl, message: "已复制 Release 链接")
                } label: {
                    Label("复制 Release 页面链接", systemImage: "link")
                }
            } label: {
                Label("复制链接", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .controlSize(.large)
        } else {
            Button {
                copyToClipboard(updateInfo.releaseUrl, message: "已复制 Release 链接")
            } label: {
                Label("复制链接", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let message = toastMessage {
            ToastView(message: message)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(100)
                .allowsHitTesting(false)
        }
    }

    private var notesBackgroundColor: Color {
        #if canImport(UIKit)
        Color(.secondarySystemGroupedBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.secondary.opacity(0.08)
        #endif
    }

    private var topPadding: CGFloat {
        #if os(macOS)
        16
        #else
        4
        #endif
    }

    private func downloadLinkMenuTitle(for urlString: String) -> String {
        let lowercased = urlString.lowercased()
        if lowercased.hasSuffix(".ipa") {
            return "复制安装包直链 (.ipa)"
        }
        if lowercased.hasSuffix(".dmg") {
            return "复制安装包直链 (.dmg)"
        }
        return "复制安装包直链"
    }

    private func openReleasePage() {
        if let url = URL(string: updateInfo.releaseUrl) {
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        }
        isPresented = false
    }

    private func copyToClipboard(_ text: String, message: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
        showToast(message)
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = message
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }
}

#Preview {
    UpdateAvailableSheet(
        updateInfo: AppUpdateInfo(
            version: "0.17.0",
            releaseName: "v0.17.0",
            releaseNotes: """
            > 已修正安装包中的版本号。此前安装 v0.17.0 的用户请重新下载安装，以消除重复更新提醒。

            ## 新功能
            - **诊断日志** 保存与导出功能
            - 新增图片目标画质不可用时的备选画质设置
            - `API` 请求性能与并发调度优化

            ## 问题修复
            - 修复了 iOS 搜索框失焦的问题
            - 优化了图片加载与动图循环播放体验

            ### 技术细节
            1. 升级了 Kingfisher 到 8.x
            2. 重构了缓存层

            ```swift
            let version = "0.17.0"
            print(version)
            ```

            **Full Changelog**: https://github.com/Eslzzyl/Pixiv-SwiftUI/compare/v0.16.3...v0.17.0
            """,
            releaseUrl: "https://github.com/Eslzzyl/Pixiv-SwiftUI/releases/tag/v0.17.0",
            downloadUrl: "https://github.com/Eslzzyl/Pixiv-SwiftUI/releases/download/v0.17.0/Pixiv-SwiftUI.ipa"
        ),
        isPresented: .constant(true),
        onSkip: {}
    )
}
