#if os(iOS)
import SwiftUI
import UIKit
import os.log

enum SearchIMEDebugMode: Int, CaseIterable, Identifiable {
    case minimalPure = 0
    case realSearchMinimalTabView = 1
    case noLazyViewNoForEach = 2
    case noGeometryReaderIsolatedSearch = 3
    case minimalWithFullTabView = 4
    case m2Control = 5

    var id: Int { rawValue }

    var shortTitle: String {
        switch self {
        case .minimalPure:
            return "T0: 黄金对照（极简 TabView + 极简搜索页）"
        case .realSearchMinimalTabView:
            return "T1: 极简 TabView + 真实 SearchView"
        case .noLazyViewNoForEach:
            return "T2: 仅去 LazyView/ForEach + 真实 SearchView"
        case .noGeometryReaderIsolatedSearch:
            return "T3: 真实 SearchView 去 GeometryReader + 局部 State 隔离"
        case .minimalWithFullTabView:
            return "T4: 原版 TabView（全修饰符）+ 极简搜索页"
        case .m2Control:
            return "T5: 上一轮 M2 对照（附 UITextField 地址日志）"
        }
    }

    var detail: String {
        switch self {
        case .minimalPure:
            return "无业务代码与修饰符的极简 Tab(role: .search) + List.searchable，验证系统框架本身"
        case .realSearchMinimalTabView:
            return "极简 Tab(role: .search) 直接包裹真实 SearchView（无 LazyView/ForEach/sidebarAdaptable）"
        case .noLazyViewNoForEach:
            return "保留原版 TabView 全部修饰符，仅把 Tab(role: .search) 移出 ForEach 并去掉 LazyView"
        case .noGeometryReaderIsolatedSearch:
            return "保留原版 TabView，SearchView 去掉 GeometryReader 并用局部 @State 隔离输入重绘"
        case .minimalWithFullTabView:
            return "保留原版 TabView（ForEach/LazyView/sidebarAdaptable/onScrollDown），内嵌极简搜索页"
        case .m2Control:
            return "与上一轮 M2 一致（保留 Tab(role: .search) + 原版外层），新增 UITextField 指针地址日志"
        }
    }

    var tabStructureID: String {
        "T\(rawValue)"
    }
}

@MainActor
@Observable
final class SearchIMEDebugState {
    static let shared = SearchIMEDebugState()

    private static let modeDefaultsKey = "SearchIMEDebugModeV2"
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
        self.mode = savedRaw.flatMap(SearchIMEDebugMode.init(rawValue:)) ?? .minimalPure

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
        let line = "\(timestamp) (+\(deltaMs)ms) [T\(mode.rawValue)] \(message)"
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
            "Pixiv-SwiftUI Search IME Debug Log (Round 2)",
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
        let ptr = Unmanaged.passUnretained(textField).toOpaque()
        let cls = String(describing: type(of: textField))
        let inWin = textField.window != nil
        let text = textField.text ?? ""
        let marked = SearchIMEDebugState.markedText(in: textField)
        if includeFirstResponder {
            state?.log(
                "\(eventName) ptr=\(ptr) cls=\(cls) inWin=\(inWin) text='\(text)' marked='\(marked)' firstResp=\(textField.isFirstResponder)"
            )
        } else {
            state?.log(
                "\(eventName) ptr=\(ptr) cls=\(cls) inWin=\(inWin) text='\(text)' marked='\(marked)'"
            )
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

struct MinimalSearchDebugView: View {
    let title: String

    @State private var query = ""
    @State private var showDebugSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: "当前输入：\(query.isEmpty ? "(空)" : query)")
                        .font(.body)
                    Text(verbatim: "请用中文拼音输入法输入第一个字母（例如 m），观察键盘是否收起、拼音候选是否保留。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(verbatim: "极简对照视图")
                }
            }
            .background {
                SearchEnvironmentObserver()
            }
            .navigationTitle(Text(verbatim: title))
            .searchable(text: $query, prompt: Text(verbatim: "输入拼音测试"))
            .toolbar {
                ToolbarItem {
                    Button {
                        showDebugSheet = true
                    } label: {
                        Image(systemName: "ladybug")
                    }
                    .accessibilityLabel(Text(verbatim: "IME 调试"))
                }
            }
            .sheet(isPresented: $showDebugSheet) {
                SearchIMEDebugSheet()
            }
            .onChange(of: query) { oldValue, newValue in
                SearchIMEDebugState.shared.log("minimal.query '\(oldValue)' -> '\(newValue)'")
            }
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
                    Text(verbatim: "第二轮测试模式（T0–T5，全部保留 Tab(role: .search)）")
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
            .navigationTitle(Text(verbatim: "IME 调试面板 (Round 2)"))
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

#Preview("Minimal") {
    MinimalSearchDebugView(title: "T0 极简搜索")
}
#endif
