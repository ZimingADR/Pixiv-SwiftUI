import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Temporary Diagnostics (remove before upstream PR)

struct NovelFontDiagnosticsView: View {
    @Bindable var store: NovelReaderStore
    @State private var showAllLogs = false
    @State private var copiedToast = false
    @State private var logLines: [String] = []
    @State private var exportFileURL: URL?

    private let fontManager = NovelFontManager.shared

    var body: some View {
        let currentDiagnostic = fontManager.diagnostic(for: store.settings)
        let inventory = fontManager.inventoryItems()

        Form {
            currentDiagnosticSection(currentDiagnostic)
            previewSection
            inventorySection(inventory)
            logsSection
            exportSection(currentDiagnostic: currentDiagnostic, inventory: inventory)
        }
        #if os(macOS)
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 560)
        #else
        .navigationTitle("字体诊断与日志")
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            refreshLogs()
        }
    }

    private func currentDiagnosticSection(_ diag: FontResolutionDiagnostic) -> some View {
        Section("当前渲染字体快照") {
            diagnosticRow("字号", "\(Int(diag.size)) pt")
            diagnosticRow("字体配置", diag.family.rawValue)
            diagnosticRow("自定义字体 ID", diag.customFontId ?? "无")
            diagnosticRow("请求字体名", diag.requestedName)
            diagnosticRow("实际 fontName", diag.actualFontName)
            diagnosticRow("实际 familyName", diag.actualFamilyName)
            HStack {
                Text("回退状态")
                Spacer()
                Text(diag.didFallbackToSystem ? "已回退到系统字体" : "正常命中")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(diag.didFallbackToSystem ? .orange : .green)
            }
        }
    }

    private var previewSection: some View {
        Section("渲染样本预览") {
            VStack(alignment: .leading, spacing: 8) {
                Text("春眠不觉晓，处处闻啼鸟。夜来风雨声，花落知多少。")
                    .font(fontManager.font(for: store.settings, size: store.settings.fontSize))
                Text("「君の名は。」The quick brown fox jumps over 0123456789.")
                    .font(fontManager.font(for: store.settings, size: store.settings.fontSize))
            }
            .padding(.vertical, 4)
        }
    }

    private func inventorySection(_ inventory: [FontInventoryItem]) -> some View {
        Section("全部字体状态") {
            ForEach(inventory) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.displayName)
                            .font(.body.weight(.medium))
                        Spacer()
                        Text(item.isAvailable ? "可用" : "未下载")
                            .font(.caption)
                            .foregroundColor(item.isAvailable ? .green : .secondary)
                    }
                    Text("\(item.category) · PS: \(item.registeredPostScriptName ?? "nil")")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if let runtimeFont = item.runtimeFontName {
                        Text("运行时: \(runtimeFont) (\(item.runtimeFamilyName ?? ""))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if let bytes = item.fileSizeBytes {
                        Text("磁盘大小: \(NovelFontManager.formatByteCount(bytes))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var logsSection: some View {
        Section {
            Toggle("显示全部最近日志", isOn: $showAllLogs)
                .onChange(of: showAllLogs) { _, _ in
                    refreshLogs()
                }

            Button("刷新日志") {
                refreshLogs()
            }

            if logLines.isEmpty {
                Text("暂无匹配日志")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(logLines.suffix(60).enumerated()), id: \.offset) { _, line in
                            Text(line.trimmingCharacters(in: .newlines))
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        } header: {
            Text(showAllLogs ? "最近日志（最多 60 条）" : "[NovelFont] 日志（最多 60 条）")
        }
    }

    private func exportSection(
        currentDiagnostic: FontResolutionDiagnostic,
        inventory: [FontInventoryItem]
    ) -> some View {
        Section("导出与反馈") {
            Button {
                let report = buildReport(currentDiagnostic: currentDiagnostic, inventory: inventory)
                copyToClipboard(report)
                copiedToast = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    copiedToast = false
                }
            } label: {
                HStack {
                    Image(systemName: copiedToast ? "checkmark.circle.fill" : "doc.on.doc")
                    Text(copiedToast ? "已复制诊断报告与日志" : "一键复制诊断报告与日志")
                }
            }

            if let exportURL = exportFileURL {
                ShareLink(item: exportURL) {
                    Label("分享完整日志文件", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .textSelection(.enabled)
        }
    }

    private func refreshLogs() {
        LogStore.shared.flush()
        let recent = LogStore.shared.recentLines(limit: 500)
        if showAllLogs {
            logLines = recent
        } else {
            logLines = recent.filter { $0.contains("[NovelFont]") }
        }
        exportFileURL = LogStore.shared.logFileURLs().last
    }

    private func buildReport(
        currentDiagnostic: FontResolutionDiagnostic,
        inventory: [FontInventoryItem]
    ) -> String {
        LogStore.shared.flush()
        var lines: [String] = []
        lines.append("=== Novel Font Diagnostics ===")
        lines.append("App: \(DeviceInfo.appVersion)(\(DeviceInfo.buildNumber))")
        lines.append("OS: \(DeviceInfo.osVersion)")
        lines.append("Device: \(DeviceInfo.deviceModel)")
        lines.append("Session: \(LogStore.shared.sessionID)")
        lines.append("FontSize: \(Int(currentDiagnostic.size))pt")
        lines.append("FontFamily: \(currentDiagnostic.family.rawValue)")
        lines.append("CustomFontId: \(currentDiagnostic.customFontId ?? "nil")")
        lines.append("RequestedName: \(currentDiagnostic.requestedName)")
        lines.append("ActualFontName: \(currentDiagnostic.actualFontName)")
        lines.append("ActualFamilyName: \(currentDiagnostic.actualFamilyName)")
        lines.append("DidFallbackToSystem: \(currentDiagnostic.didFallbackToSystem)")
        lines.append("")
        lines.append("=== Font Inventory ===")
        for item in inventory {
            let sizeText = item.fileSizeBytes.map { NovelFontManager.formatByteCount($0) } ?? "-"
            lines.append("- [\(item.category)] \(item.displayName) available=\(item.isAvailable) ps=\(item.registeredPostScriptName ?? "nil") runtime=\(item.runtimeFontName ?? "nil") family=\(item.runtimeFamilyName ?? "nil") size=\(sizeText)")
        }
        lines.append("")
        lines.append("=== [NovelFont] Logs ===")
        let fontLogs = LogStore.shared.recentLines(limit: 500).filter { $0.contains("[NovelFont]") }
        if fontLogs.isEmpty {
            lines.append("(empty)")
        } else {
            lines.append(contentsOf: fontLogs.map { $0.trimmingCharacters(in: .newlines) })
        }
        return lines.joined(separator: "\n")
    }

    private func copyToClipboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #endif
    }
}

#Preview {
    NavigationStack {
        NovelFontDiagnosticsView(store: NovelReaderStore(novelId: 12345))
    }
}
