#if os(iOS)
import SwiftUI
import UIKit
import os.log

enum SearchIMEDebugMode: Int, CaseIterable, Identifiable {
    case baseline = 0
    case noSearchSuggestionsZStack = 1
    case searchableInsideStackNoPresented = 2
    case nativeSuggestionsOnly = 3
    case noSearchTabRole = 4
    case searchableOnTabView = 5

    var id: Int { rawValue }

    var shortTitle: String {
        switch self {
        case .baseline:
            return "M0: 原版对照（外部 searchable + searchSuggestions + if/else）"
        case .noSearchSuggestionsZStack:
            return "M1: 移除 .searchSuggestions + 常驻 ZStack"
        case .searchableInsideStackNoPresented:
            return "M2: searchable 移入 Stack + 去 isPresented/placement + ZStack"
        case .nativeSuggestionsOnly:
            return "M3: searchable 移入 Stack + 仅用系统 .searchSuggestions"
        case .noSearchTabRole:
            return "M4: 关闭 Tab(role: .search) + M2"
        case .searchableOnTabView:
            return "M5: searchable 挂 TabView + Tab(role: .search) + ZStack"
        }
    }

    var detail: String {
        switch self {
        case .baseline:
            return "与当前 master 一致，用于复现基线并采集事件时序"
        case .noSearchSuggestionsZStack:
            return "保留外层 searchable 与 isPresented，去掉 .searchSuggestions，内层用常驻 ZStack"
        case .searchableInsideStackNoPresented:
            return "将 searchable 移入 NavigationStack 内，移除 isPresented 与 placement，使用常驻 ZStack"
        case .nativeSuggestionsOnly:
            return "将 searchable 移入 NavigationStack 内，仅使用系统 .searchSuggestions 展示建议"
        case .noSearchTabRole:
            return "在 M2 基础上把搜索 Tab 改为普通 Tab（去掉 role: .search）"
        case .searchableOnTabView:
            return "按苹果推荐把 .searchable 挂在 TabView 外层，保留 Tab(role: .search) 与常驻 ZStack"
        }
    }

    var tabStructureID: String {
        switch self {
        case .noSearchTabRole:
            return "noRole"
        case .searchableOnTabView:
            return "onTabView"
        case .baseline, .noSearchSuggestionsZStack, .searchableInsideStackNoPresented, .nativeSuggestionsOnly:
            return "default"
        }
    }
}

@MainActor
@Observable
final class SearchIMEDebugState {
    static let shared = SearchIMEDebugState()

    private static let modeDefaultsKey = "SearchIMEDebugMode"
    private static let maxLogCount = 300

    var mode: SearchIMEDebugMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
            log("mode -> \(mode.shortTitle)")
        }
    }

    var logs: [String] = []

    @ObservationIgnored private var lastEventDate: Date?
    @ObservationIgnored private let timeFormatter: DateFormatter
    @ObservationIgnored private var notificationBridge: NotificationBridge?

    private init() {
        let savedRaw = UserDefaults.standard.object(forKey: Self.modeDefaultsKey) as? Int
        self.mode = savedRaw.flatMap(SearchIMEDebugMode.init(rawValue:)) ?? .baseline

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        self.timeFormatter = formatter

        installObservers()
    }

    func log(_ message: String) {
        let now = Date()
        let deltaMs = lastEventDate.map { Int(now.timeIntervalSince($0) * 1000) } ?? 0
        lastEventDate = now

        let timestamp = timeFormatter.string(from: now)
        let line = "\(timestamp) (+\(deltaMs)ms) [M\(mode.rawValue)] \(message)"
        logs.append(line)
        if logs.count > Self.maxLogCount {
            logs.removeFirst(logs.count - Self.maxLogCount)
        }
        AppLog.search.info("\(line, privacy: .public)")
    }

    func clearLogs() {
        logs.removeAll()
        lastEventDate = nil
    }

    var exportedText: String {
        let systemVersion = UIDevice.current.systemVersion
        let deviceModel = UIDevice.current.model
        let header = [
            "Pixiv-SwiftUI Search IME Debug Log",
            "Mode: \(mode.shortTitle)",
            "System: iOS \(systemVersion) (\(deviceModel))",
            "Entries: \(logs.count)",
            "---"
        ]
        return (header + logs).joined(separator: "\n")
    }

    private func installObservers() {
        let bridge = NotificationBridge(state: self)
        notificationBridge = bridge

        let center = NotificationCenter.default
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleKeyboardWillShow(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleKeyboardDidShow(_:)),
            name: UIResponder.keyboardDidShowNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleKeyboardDidHide(_:)),
            name: UIResponder.keyboardDidHideNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleTextDidBeginEditing(_:)),
            name: UITextField.textDidBeginEditingNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleTextDidEndEditing(_:)),
            name: UITextField.textDidEndEditingNotification,
            object: nil
        )
        center.addObserver(
            bridge,
            selector: #selector(NotificationBridge.handleTextDidChange(_:)),
            name: UITextField.textDidChangeNotification,
            object: nil
        )
    }

    fileprivate static func markedText(in textField: UITextField) -> String {
        textField.markedTextRange.flatMap { textField.text(in: $0) } ?? "nil"
    }
}

@MainActor
private final class NotificationBridge: NSObject {
    weak var state: SearchIMEDebugState?

    init(state: SearchIMEDebugState) {
        self.state = state
    }

    @objc func handleKeyboardWillShow(_ notification: Notification) {
        logKeyboard("kbWillShow", notification: notification)
    }

    @objc func handleKeyboardDidShow(_ notification: Notification) {
        logKeyboard("kbDidShow", notification: notification)
    }

    @objc func handleKeyboardWillHide(_ notification: Notification) {
        logKeyboard("kbWillHide", notification: notification)
    }

    @objc func handleKeyboardDidHide(_ notification: Notification) {
        logKeyboard("kbDidHide", notification: notification)
    }

    @objc func handleTextDidBeginEditing(_ notification: Notification) {
        logTextField("tfBeginEdit", includeFirstResponder: false, notification: notification)
    }

    @objc func handleTextDidEndEditing(_ notification: Notification) {
        logTextField("tfEndEdit", includeFirstResponder: false, notification: notification)
    }

    @objc func handleTextDidChange(_ notification: Notification) {
        logTextField("tfDidChange", includeFirstResponder: true, notification: notification)
    }

    private func logKeyboard(_ eventName: String, notification: Notification) {
        let rect = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
        state?.log("\(eventName) h=\(Int(rect.height))")
    }

    private func logTextField(_ eventName: String, includeFirstResponder: Bool, notification: Notification) {
        guard let textField = notification.object as? UITextField else { return }
        let text = textField.text ?? ""
        let marked = SearchIMEDebugState.markedText(in: textField)
        if includeFirstResponder {
            state?.log("\(eventName) text='\(text)' marked='\(marked)' firstResp=\(textField.isFirstResponder)")
        } else {
            state?.log("\(eventName) text='\(text)' marked='\(marked)'")
        }
    }
}

struct SearchEnvironmentObserver: View {
    @Environment(\.isSearching) private var isSearching

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                SearchIMEDebugState.shared.log("env.isSearching appear=\(isSearching)")
            }
            .onChange(of: isSearching) { _, newValue in
                SearchIMEDebugState.shared.log("env.isSearching -> \(newValue)")
            }
    }
}

struct SearchIMEDebugSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var state = SearchIMEDebugState.shared
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(SearchIMEDebugMode.allCases) { mode in
                        Button {
                            state.mode = mode
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: state.mode == mode ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(state.mode == mode ? Color.accentColor : Color.secondary)
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: mode.shortTitle)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                        .foregroundStyle(.primary)
                                    Text(verbatim: mode.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(verbatim: "测试模式（切换后返回搜索页直接测）")
                }

                Section {
                    Button {
                        UIPasteboard.general.string = state.exportedText
                        copied = true
                    } label: {
                        Label(
                            copied ? "已复制全部日志" : "复制全部日志",
                            systemImage: copied ? "checkmark" : "doc.on.doc"
                        )
                    }

                    Button(role: .destructive) {
                        state.clearLogs()
                        copied = false
                    } label: {
                        Label("清空日志", systemImage: "trash")
                    }
                } header: {
                    Text(verbatim: "操作")
                }

                Section {
                    if state.logs.isEmpty {
                        Text(verbatim: "暂无日志，请切回搜索页操作后查看")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(state.logs.reversed().enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    Text(verbatim: "实时事件日志（\(state.logs.count)）")
                }
            }
            .navigationTitle(Text(verbatim: "IME 调试面板"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(verbatim: "完成")
                    }
                }
            }
        }
    }
}

#Preview {
    SearchIMEDebugSheet()
}
#endif
