import SwiftUI
import UniformTypeIdentifiers

struct NovelFontPickerView: View {
    @Bindable var store: NovelReaderStore
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.dismiss) private var dismiss

    @State private var showFileImporter = false
    @State private var alertMessage: String?

    private let fontManager = NovelFontManager.shared

    private var allowedFontTypes: [UTType] {
        var types: [UTType] = [.font]
        for ext in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    var body: some View {
        let _ = fontManager.registrationRevision

        Form {
            previewSection
            systemFontsSection
            openSourceFontsSection
            importedFontsSection
        }
        #if os(macOS)
        .formStyle(.grouped)
        .frame(minWidth: 400, minHeight: 500)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
        #else
        .navigationTitle("阅读字体")
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: allowedFontTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .alert("字体操作失败", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {
                alertMessage = nil
            }
        } message: {
            Text(alertMessage ?? "")
        }
        .onChange(of: fontManager.lastErrorMessage) { _, newValue in
            if let message = newValue {
                alertMessage = message
                fontManager.lastErrorMessage = nil
            }
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        Section("预览") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(fontManager.displayName(for: store.settings))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(store.settings.fontSize))pt")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                }

                Text(ChineseScriptConverter.convert("月色真美，风也温柔。文字在屏幕上舒展开来，适合安静地读完一个长篇故事。", mode: store.settings.chineseConversion))
                    .font(fontManager.font(for: store.settings, size: store.settings.fontSize))
                    .lineSpacing(store.settings.fontSize * max(0.2, store.settings.lineHeight - 1))
                Text(ChineseScriptConverter.convert("「今日もいい一日になりますように。」 0123456789 ABC abc", mode: store.settings.chineseConversion))
                    .font(fontManager.font(for: store.settings, size: max(8, store.settings.fontSize - 1)))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - System Fonts

    private var systemFontsSection: some View {
        Section {
            ForEach(ReaderFontFamily.systemFamilies, id: \.self) { family in
                downloadableFontRow(family: family)
            }
        } header: {
            Text("系统字体")
        } footer: {
            Text("宋体、楷体、圆体通过 Apple 系统机制按需下载，不占用安装包体积。")
        }
    }

    // MARK: - Open Source Fonts

    private var openSourceFontsSection: some View {
        Section {
            ForEach(ReaderFontFamily.openSourceFamilies, id: \.self) { family in
                downloadableFontRow(family: family)
            }
        } header: {
            Text("推荐开源阅读字体")
        } footer: {
            Text("所有推荐字体均为按需下载，可随时左滑或点击菜单删除以释放空间。")
        }
    }

    @ViewBuilder
    private func downloadableFontRow(family: ReaderFontFamily) -> some View {
        let available = fontManager.isAvailable(family)
        let isSelected = store.settings.fontFamily == family
        let state = fontManager.downloadStates[family] ?? .idle

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(family.displayName)
                    .font(available ? fontManager.font(for: family, size: 16) : .body)
                    .foregroundColor(.primary)

                if case .downloading(let progress, let receivedBytes, let totalBytes) = state {
                    downloadingSubtitle(progress: progress, receivedBytes: receivedBytes, totalBytes: totalBytes)
                } else if case .failed(let message) = state {
                    Text(message)
                        .font(.caption2)
                        .foregroundColor(.red)
                        .lineLimit(2)
                } else if available,
                          family.isDownloadableOpenSourceFont,
                          let bytes = fontManager.installedFileSize(for: family) {
                    Text("已下载 · \(NovelFontManager.formatByteCount(bytes))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text(family.subtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 8)

            rowTrailingControl(family: family, available: available, isSelected: isSelected, state: state)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if available {
                selectPresetFont(family)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if available && family.isDownloadableOpenSourceFont {
                Button(role: .destructive) {
                    fontManager.deleteOpenSourceFont(family)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            if available && family.isDownloadableOpenSourceFont {
                Button(role: .destructive) {
                    fontManager.deleteOpenSourceFont(family)
                } label: {
                    Label("删除字体文件", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func downloadingSubtitle(progress: Double?, receivedBytes: Int64, totalBytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            if totalBytes > 0 {
                Text("下载中 \(NovelFontManager.formatByteCount(receivedBytes)) / \(NovelFontManager.formatByteCount(totalBytes))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else if let progress {
                Text("下载中 \(Int((progress * 100).rounded()))%")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                Text("正在下载…")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private func rowTrailingControl(
        family: ReaderFontFamily,
        available: Bool,
        isSelected: Bool,
        state: FontDownloadState
    ) -> some View {
        switch state {
        case .downloading:
            Button("取消") {
                fontManager.cancelDownload(family)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundColor(.secondary)
        case .failed:
            Button("重试") {
                startDownloadAndSelect(family)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .idle:
            if available {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundColor(themeManager.currentColor)
                }
            } else {
                Button("下载") {
                    startDownloadAndSelect(family)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Imported Fonts

    private var importedFontsSection: some View {
        Section {
            ForEach(fontManager.importedFonts) { imported in
                let isSelected = store.settings.fontFamily == .custom && store.settings.customFontId == imported.id
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(imported.displayName)
                            .font(fontManager.font(forImportedFont: imported, size: 16))
                            .foregroundColor(.primary)
                        Text("\(imported.postScriptName) · \(NovelFontManager.formatByteCount(imported.fileSizeBytes))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundColor(themeManager.currentColor)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    store.settings.fontFamily = .custom
                    store.settings.customFontId = imported.id
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        fontManager.deleteImportedFont(id: imported.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button(role: .destructive) {
                        fontManager.deleteImportedFont(id: imported.id)
                    } label: {
                        Label("删除字体", systemImage: "trash")
                    }
                }
            }

            Button {
                showFileImporter = true
            } label: {
                Label("导入本地字体 (.ttf / .otf / .ttc)", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("本地导入字体")
        } footer: {
            Text("可从「文件」导入自己喜欢的开源或个人字体文件，仅保存在本机应用目录中。")
        }
    }

    // MARK: - Actions

    private func selectPresetFont(_ family: ReaderFontFamily) {
        store.settings.fontFamily = family
        store.settings.customFontId = nil
    }

    private func startDownloadAndSelect(_ family: ReaderFontFamily) {
        fontManager.startDownload(for: family) {
            store.settings.fontFamily = family
            store.settings.customFontId = nil
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try fontManager.importLocalFont(from: url)
                store.settings.fontFamily = .custom
                store.settings.customFontId = imported.id
            } catch {
                alertMessage = error.localizedDescription
                AppLog.novel.error("[NovelFont] 导入本地字体失败 error=\(error.localizedDescription)")
            }
        case .failure(let error):
            alertMessage = error.localizedDescription
            AppLog.novel.error("[NovelFont] 打开文件选择器失败 error=\(error.localizedDescription)")
        }
    }
}

#Preview {
    NavigationStack {
        NovelFontPickerView(store: NovelReaderStore(novelId: 12345))
            .environment(ThemeManager.shared)
    }
}
