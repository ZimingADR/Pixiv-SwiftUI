import CoreText
import Foundation
import Observation
import os
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 已导入的本地字体元数据
struct ImportedReaderFont: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let postScriptName: String
    let fileName: String
    let fileSizeBytes: Int64
    let importedAt: Date
}

/// 预设开源阅读字体下载规格
struct OpenSourceFontSpec: Sendable {
    let family: ReaderFontFamily
    let fileName: String
    let expectedSizeText: String
    let downloadURLs: [URL]
}

/// 苹果系统按需下载字体规格
struct SystemAssetFontSpec: Sendable {
    let family: ReaderFontFamily
    let matchName: String
    let candidatePostScriptNames: [String]
    let boldPostScriptNames: [String]
}

/// 字体下载状态
enum FontDownloadState: Equatable, Sendable {
    case idle
    case downloading(progress: Double?, receivedBytes: Int64, totalBytes: Int64)
    case failed(String)

    var isDownloading: Bool {
        if case .downloading = self {
            return true
        }
        return false
    }
}

/// 单次字体解析的运行时诊断信息
struct FontResolutionDiagnostic: Sendable {
    let family: ReaderFontFamily
    let customFontId: String?
    let requestedName: String
    let actualFontName: String
    let actualFamilyName: String
    let didFallbackToSystem: Bool
    let size: CGFloat
    let weightDescription: String
}

/// 单条字体清单状态（供诊断页面展示）
struct FontInventoryItem: Identifiable, Sendable {
    let id: String
    let displayName: String
    let category: String
    let isAvailable: Bool
    let registeredPostScriptName: String?
    let runtimeFontName: String?
    let runtimeFamilyName: String?
    let fileSizeBytes: Int64?
}

/// 小说阅读器字体管理器：负责系统按需下载、开源字体下载、本地导入、CoreText 注册与运行时解析诊断
@MainActor
@Observable
final class NovelFontManager {
    static let shared = NovelFontManager()

    private struct Manifest: Codable, Sendable {
        var presetPostScriptNames: [String: String] = [:]
        var presetFileSizes: [String: Int64] = [:]
        var importedFonts: [ImportedReaderFont] = []
    }

    private struct RegistryCache: Sendable {
        var presetPostScriptNames: [ReaderFontFamily: String] = [:]
        var importedPostScriptNames: [String: String] = [:]
    }

    private struct ParsedFontDescriptor: Sendable {
        let postScriptName: String
        let displayName: String
    }

    private nonisolated static let registryCache = OSAllocatedUnfairLock(initialState: RegistryCache())

    static let openSourceSpecs: [ReaderFontFamily: OpenSourceFontSpec] = {
        let entries: [OpenSourceFontSpec] = [
            OpenSourceFontSpec(
                family: .lxgwWenKaiScreen,
                fileName: "LXGWWenKaiScreen.ttf",
                expectedSizeText: "24.9 MB",
                downloadURLs: [
                    "https://github.com/lxgw/LxgwWenKai-Screen/releases/download/v1.530/LXGWWenKaiScreen.ttf"
                ].compactMap { URL(string: $0) }
            ),
            OpenSourceFontSpec(
                family: .lxgwWenKaiLite,
                fileName: "LXGWWenKaiLite-Regular.ttf",
                expectedSizeText: "13.3 MB",
                downloadURLs: [
                    "https://github.com/lxgw/LxgwWenKai-Lite/releases/download/v1.530/LXGWWenKaiLite-Regular.ttf"
                ].compactMap { URL(string: $0) }
            ),
            OpenSourceFontSpec(
                family: .sourceHanSerifCN,
                fileName: "SourceHanSerifCN-Regular.otf",
                expectedSizeText: "11.1 MB",
                downloadURLs: [
                    "https://raw.githubusercontent.com/adobe-fonts/source-han-serif/release/SubsetOTF/CN/SourceHanSerifCN-Regular.otf",
                    "https://cdn.jsdelivr.net/gh/adobe-fonts/source-han-serif@release/SubsetOTF/CN/SourceHanSerifCN-Regular.otf"
                ].compactMap { URL(string: $0) }
            )
        ]
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.family, $0) })
    }()

    nonisolated static let systemAssetSpecs: [ReaderFontFamily: SystemAssetFontSpec] = {
        let entries: [SystemAssetFontSpec] = [
            SystemAssetFontSpec(
                family: .serif,
                matchName: "STSongti-SC-Regular",
                candidatePostScriptNames: ["STSongti-SC-Regular", "Songti SC"],
                boldPostScriptNames: ["STSongti-SC-Bold"]
            ),
            SystemAssetFontSpec(
                family: .kaiti,
                matchName: "STKaitiSC-Regular",
                candidatePostScriptNames: ["STKaitiSC-Regular", "STKaiti-SC-Regular", "Kaiti SC"],
                boldPostScriptNames: ["STKaitiSC-Bold", "STKaiti-SC-Bold"]
            ),
            SystemAssetFontSpec(
                family: .yuanti,
                matchName: "STYuanti-SC-Regular",
                candidatePostScriptNames: ["STYuanti-SC-Regular", "Yuanti SC"],
                boldPostScriptNames: ["STYuanti-SC-Bold"]
            )
        ]
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.family, $0) })
    }()

    private static let supportedExtensions: Set<String> = ["ttf", "otf", "ttc"]
    private static let minimumFontFileBytes: Int64 = 100_000

    /// 每次注册/下载/导入/删除字体后自增，驱动所有正在渲染的阅读视图自动刷新
    var registrationRevision: Int = 0
    var downloadStates: [ReaderFontFamily: FontDownloadState] = [:]
    var importedFonts: [ImportedReaderFont] = []
    var presetPostScriptNames: [ReaderFontFamily: String] = [:]
    var presetFileSizes: [ReaderFontFamily: Int64] = [:]
    var lastErrorMessage: String?

    @ObservationIgnored
    private let fileManager = FileManager.default

    @ObservationIgnored
    private let rootDirectory: URL

    @ObservationIgnored
    private let presetsDirectory: URL

    @ObservationIgnored
    private let importedDirectory: URL

    @ObservationIgnored
    private let manifestURL: URL

    @ObservationIgnored
    private var downloadTasks: [ReaderFontFamily: Task<Void, Never>] = [:]

    @ObservationIgnored
    private var activeDownloaders: [ReaderFontFamily: FontFileDownloader] = [:]

    @ObservationIgnored
    private var activeSystemCancelFlags: [ReaderFontFamily: OSAllocatedUnfairLock<Bool>] = [:]

    private init() {
        let supportDir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        rootDirectory = supportDir.appendingPathComponent("ReaderFonts", isDirectory: true)
        presetsDirectory = rootDirectory.appendingPathComponent("Presets", isDirectory: true)
        importedDirectory = rootDirectory.appendingPathComponent("Imported", isDirectory: true)
        manifestURL = rootDirectory.appendingPathComponent("manifest.json")

        ensureDirectoriesExist()
        loadManifestAndRegisterInstalledFonts()
    }

    // MARK: - 字体目录与名称查询

    /// 获取当前设置对应的可读字体显示名称
    func displayName(for settings: NovelReaderSettings) -> String {
        _ = registrationRevision
        if settings.fontFamily == .custom {
            if let customId = settings.customFontId,
               let imported = importedFonts.first(where: { $0.id == customId }) {
                return imported.displayName
            }
            return ReaderFontFamily.custom.displayName
        }
        return settings.fontFamily.displayName
    }

    /// 检查指定预设字体或系统字体当前是否已可直接使用
    func isAvailable(_ family: ReaderFontFamily) -> Bool {
        _ = registrationRevision
        switch family {
        case .default:
            return true
        case .serif, .kaiti, .yuanti:
            return Self.matchedSystemAssetPostScriptName(for: family, preferBold: false, size: 16) != nil
        case .lxgwWenKaiScreen, .lxgwWenKaiLite, .sourceHanSerifCN:
            guard let spec = Self.openSourceSpecs[family] else { return false }
            let fileURL = presetsDirectory.appendingPathComponent(spec.fileName)
            guard fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)),
                  let postScriptName = presetPostScriptNames[family],
                  !postScriptName.isEmpty else {
                return false
            }
            return Self.platformFontInfo(named: postScriptName, size: 16) != nil
        case .custom:
            return !importedFonts.isEmpty
        }
    }

    /// 返回开源字体在本地的实际字节数
    func installedFileSize(for family: ReaderFontFamily) -> Int64? {
        if let cached = presetFileSizes[family] {
            return cached
        }
        guard let spec = Self.openSourceSpecs[family] else { return nil }
        let fileURL = presetsDirectory.appendingPathComponent(spec.fileName)
        return fileSize(at: fileURL)
    }

    /// 绑定 `@Observable` 依赖并返回当前设置对应的 SwiftUI `Font`
    func font(for settings: NovelReaderSettings, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        _ = registrationRevision
        return Self.resolveSwiftUIFont(
            family: settings.fontFamily,
            customFontId: settings.customFontId,
            size: size,
            weight: weight
        )
    }

    /// 绑定 `@Observable` 依赖并返回指定字体的 SwiftUI `Font`
    func font(
        for family: ReaderFontFamily,
        customFontId: String? = nil,
        size: CGFloat,
        weight: Font.Weight = .regular
    ) -> Font {
        _ = registrationRevision
        return Self.resolveSwiftUIFont(
            family: family,
            customFontId: customFontId,
            size: size,
            weight: weight
        )
    }

    /// 用于列表预览单个已导入字体
    func font(forImportedFont imported: ImportedReaderFont, size: CGFloat) -> Font {
        _ = registrationRevision
        if Self.platformFontInfo(named: imported.postScriptName, size: size) != nil {
            return .custom(imported.postScriptName, fixedSize: size)
        }
        return .system(size: size)
    }

    /// 无锁线程安全的静态字体解析方法，供模型层与非隔离上下文调用
    nonisolated static func resolveSwiftUIFont(
        family: ReaderFontFamily,
        customFontId: String?,
        size: CGFloat,
        weight: Font.Weight = .regular
    ) -> Font {
        let clampedSize = max(6, size)
        switch family {
        case .default:
            return .system(size: clampedSize, weight: weight, design: .default)
        case .serif, .kaiti, .yuanti:
            let preferBold = isBoldWeight(weight)
            if let matchedName = matchedSystemAssetPostScriptName(
                for: family,
                preferBold: preferBold,
                size: clampedSize
            ) {
                return .custom(matchedName, fixedSize: clampedSize)
            }
            #if os(macOS)
            if family == .serif {
                return .system(size: clampedSize, weight: weight, design: .serif)
            }
            #endif
            return .system(size: clampedSize, weight: weight, design: .default)
        case .lxgwWenKaiScreen, .lxgwWenKaiLite, .sourceHanSerifCN:
            let postScriptName = registryCache.withLock { $0.presetPostScriptNames[family] }
            if let postScriptName,
               !postScriptName.isEmpty,
               platformFontInfo(named: postScriptName, size: clampedSize) != nil {
                // 单字重自定义字体不链式调用 .weight(...)，避免 iOS 静默回退到系统苹方
                return .custom(postScriptName, fixedSize: clampedSize)
            }
            return .system(size: clampedSize, weight: weight, design: .default)
        case .custom:
            let postScriptName = registryCache.withLock { cache -> String? in
                guard let customFontId else { return nil }
                return cache.importedPostScriptNames[customFontId]
            }
            if let postScriptName,
               !postScriptName.isEmpty,
               platformFontInfo(named: postScriptName, size: clampedSize) != nil {
                return .custom(postScriptName, fixedSize: clampedSize)
            }
            return .system(size: clampedSize, weight: weight, design: .default)
        }
    }

    /// 生成当前设置下字体解析的运行时诊断信息
    func diagnostic(for settings: NovelReaderSettings, weight: Font.Weight = .regular) -> FontResolutionDiagnostic {
        _ = registrationRevision
        let size = settings.fontSize
        let systemDefault = Self.systemPlatformFontInfo(size: size)
        let requestedName: String

        switch settings.fontFamily {
        case .default:
            requestedName = systemDefault.fontName
            return FontResolutionDiagnostic(
                family: .default,
                customFontId: nil,
                requestedName: requestedName,
                actualFontName: systemDefault.fontName,
                actualFamilyName: systemDefault.familyName,
                didFallbackToSystem: false,
                size: size,
                weightDescription: Self.describe(weight: weight)
            )
        case .serif, .kaiti, .yuanti:
            let matched = Self.matchedSystemAssetPostScriptName(
                for: settings.fontFamily,
                preferBold: Self.isBoldWeight(weight),
                size: size
            )
            requestedName = matched ?? Self.systemAssetSpecs[settings.fontFamily]?.matchName ?? settings.fontFamily.rawValue
            if let matched, let info = Self.platformFontInfo(named: matched, size: size) {
                return FontResolutionDiagnostic(
                    family: settings.fontFamily,
                    customFontId: nil,
                    requestedName: requestedName,
                    actualFontName: info.fontName,
                    actualFamilyName: info.familyName,
                    didFallbackToSystem: false,
                    size: size,
                    weightDescription: Self.describe(weight: weight)
                )
            }
        case .lxgwWenKaiScreen, .lxgwWenKaiLite, .sourceHanSerifCN:
            let name = presetPostScriptNames[settings.fontFamily]
            requestedName = name ?? Self.openSourceSpecs[settings.fontFamily]?.fileName ?? settings.fontFamily.rawValue
            if let name, let info = Self.platformFontInfo(named: name, size: size) {
                return FontResolutionDiagnostic(
                    family: settings.fontFamily,
                    customFontId: nil,
                    requestedName: requestedName,
                    actualFontName: info.fontName,
                    actualFamilyName: info.familyName,
                    didFallbackToSystem: false,
                    size: size,
                    weightDescription: Self.describe(weight: weight)
                )
            }
        case .custom:
            let imported = importedFonts.first(where: { $0.id == settings.customFontId })
            requestedName = imported?.postScriptName ?? settings.customFontId ?? "custom(nil)"
            if let imported, let info = Self.platformFontInfo(named: imported.postScriptName, size: size) {
                return FontResolutionDiagnostic(
                    family: .custom,
                    customFontId: settings.customFontId,
                    requestedName: requestedName,
                    actualFontName: info.fontName,
                    actualFamilyName: info.familyName,
                    didFallbackToSystem: false,
                    size: size,
                    weightDescription: Self.describe(weight: weight)
                )
            }
        }

        return FontResolutionDiagnostic(
            family: settings.fontFamily,
            customFontId: settings.customFontId,
            requestedName: requestedName,
            actualFontName: systemDefault.fontName,
            actualFamilyName: systemDefault.familyName,
            didFallbackToSystem: true,
            size: size,
            weightDescription: Self.describe(weight: weight)
        )
    }

    /// 输出全部字体清单状态，便于真机诊断页和日志排查
    func inventoryItems() -> [FontInventoryItem] {
        _ = registrationRevision
        var items: [FontInventoryItem] = []

        let defaultInfo = Self.systemPlatformFontInfo(size: 16)
        items.append(
            FontInventoryItem(
                id: "system-default",
                displayName: ReaderFontFamily.default.displayName,
                category: "系统字体",
                isAvailable: true,
                registeredPostScriptName: defaultInfo.fontName,
                runtimeFontName: defaultInfo.fontName,
                runtimeFamilyName: defaultInfo.familyName,
                fileSizeBytes: nil
            )
        )

        for family in [ReaderFontFamily.serif, .kaiti, .yuanti] {
            let matched = Self.matchedSystemAssetPostScriptName(for: family, preferBold: false, size: 16)
            let info = matched.flatMap { Self.platformFontInfo(named: $0, size: 16) }
            items.append(
                FontInventoryItem(
                    id: "sys-\(family.rawValue)",
                    displayName: family.displayName,
                    category: "系统按需字体",
                    isAvailable: info != nil,
                    registeredPostScriptName: matched ?? Self.systemAssetSpecs[family]?.matchName,
                    runtimeFontName: info?.fontName,
                    runtimeFamilyName: info?.familyName,
                    fileSizeBytes: nil
                )
            )
        }

        for family in ReaderFontFamily.openSourceFamilies {
            let postScriptName = presetPostScriptNames[family]
            let info = postScriptName.flatMap { Self.platformFontInfo(named: $0, size: 16) }
            items.append(
                FontInventoryItem(
                    id: "oss-\(family.rawValue)",
                    displayName: family.displayName,
                    category: "开源按需字体",
                    isAvailable: info != nil,
                    registeredPostScriptName: postScriptName,
                    runtimeFontName: info?.fontName,
                    runtimeFamilyName: info?.familyName,
                    fileSizeBytes: installedFileSize(for: family)
                )
            )
        }

        for imported in importedFonts {
            let info = Self.platformFontInfo(named: imported.postScriptName, size: 16)
            items.append(
                FontInventoryItem(
                    id: "custom-\(imported.id)",
                    displayName: imported.displayName,
                    category: "本地导入",
                    isAvailable: info != nil,
                    registeredPostScriptName: imported.postScriptName,
                    runtimeFontName: info?.fontName,
                    runtimeFamilyName: info?.familyName,
                    fileSizeBytes: imported.fileSizeBytes
                )
            )
        }

        return items
    }

    /// 跨平台查询指定字体名在运行时的实际字形信息
    nonisolated static func platformFontInfo(named name: String, size: CGFloat) -> (fontName: String, familyName: String)? {
        #if canImport(UIKit)
        guard let font = UIFont(name: name, size: size) else { return nil }
        return (font.fontName, font.familyName)
        #elseif canImport(AppKit)
        guard let font = NSFont(name: name, size: size) else { return nil }
        return (font.fontName, font.familyName ?? "")
        #else
        return nil
        #endif
    }

    nonisolated static func systemPlatformFontInfo(size: CGFloat) -> (fontName: String, familyName: String) {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: size)
        return (font.fontName, font.familyName)
        #elseif canImport(AppKit)
        let font = NSFont.systemFont(ofSize: size)
        return (font.fontName, font.familyName ?? "")
        #else
        return ("system", "system")
        #endif
    }

    private nonisolated static func isBoldWeight(_ weight: Font.Weight) -> Bool {
        weight == .semibold || weight == .bold || weight == .heavy || weight == .black
    }

    private nonisolated static func describe(weight: Font.Weight) -> String {
        if weight == .ultraLight { return "ultraLight" }
        if weight == .thin { return "thin" }
        if weight == .light { return "light" }
        if weight == .medium { return "medium" }
        if weight == .semibold { return "semibold" }
        if weight == .bold { return "bold" }
        if weight == .heavy { return "heavy" }
        if weight == .black { return "black" }
        return "regular"
    }

    private nonisolated static func matchedSystemAssetPostScriptName(
        for family: ReaderFontFamily,
        preferBold: Bool,
        size: CGFloat
    ) -> String? {
        guard let spec = systemAssetSpecs[family] else { return nil }
        if preferBold {
            for candidate in spec.boldPostScriptNames where platformFontInfo(named: candidate, size: size) != nil {
                return candidate
            }
        }
        for candidate in spec.candidatePostScriptNames where platformFontInfo(named: candidate, size: size) != nil {
            return candidate
        }
        return nil
    }

    // MARK: - 下载与取消

    /// 启动下载任务（自动区分系统按需字体和开源字体）
    func startDownload(for family: ReaderFontFamily, onCompleted: (@MainActor () -> Void)? = nil) {
        guard downloadTasks[family] == nil else { return }
        if family.isSystemAssetFont {
            downloadTasks[family] = Task { [weak self] in
                guard let self else { return }
                await self.downloadSystemAssetFont(family)
                self.downloadTasks[family] = nil
                if self.isAvailable(family) {
                    onCompleted?()
                }
            }
        } else if family.isDownloadableOpenSourceFont {
            downloadTasks[family] = Task { [weak self] in
                guard let self else { return }
                await self.downloadOpenSourceFont(family)
                self.downloadTasks[family] = nil
                if self.isAvailable(family) {
                    onCompleted?()
                }
            }
        }
    }

    /// 取消进行中的字体下载
    func cancelDownload(_ family: ReaderFontFamily) {
        activeDownloaders[family]?.cancel()
        activeDownloaders[family] = nil
        if let cancelFlag = activeSystemCancelFlags.removeValue(forKey: family) {
            cancelFlag.withLock { $0 = true }
        }
        downloadTasks[family]?.cancel()
        downloadTasks[family] = nil
        downloadStates[family] = .idle
        AppLog.novel.info("[NovelFont] 已取消字体下载 family=\(family.rawValue)")
    }

    /// 通过 CoreText 按需下载苹果系统字体（如 Songti SC / Kaiti SC / Yuanti SC）
    func downloadSystemAssetFont(_ family: ReaderFontFamily) async {
        guard let spec = Self.systemAssetSpecs[family] else { return }
        if isAvailable(family) {
            downloadStates[family] = .idle
            return
        }

        let startClock = ContinuousClock.now
        let cancelFlag = OSAllocatedUnfairLock(initialState: false)
        activeSystemCancelFlags[family] = cancelFlag
        defer {
            activeSystemCancelFlags.removeValue(forKey: family)
        }

        downloadStates[family] = .downloading(progress: 0, receivedBytes: 0, totalBytes: 0)
        AppLog.novel.info("[NovelFont] 开始 CoreText 系统字体下载 family=\(family.rawValue) matchName=\(spec.matchName)")
        LogStore.shared.flush()

        let result: Result<Void, Error> = await Self.matchSystemFont(
            matchName: spec.matchName,
            family: family,
            cancelFlag: cancelFlag,
            onProgress: { [weak self] normalized in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.downloadStates[family] = .downloading(progress: normalized, receivedBytes: 0, totalBytes: 0)
                }
            }
        )
        let elapsedMs = Self.elapsedMilliseconds(since: startClock)

        switch result {
        case .success:
            let matched = Self.matchedSystemAssetPostScriptName(for: family, preferBold: false, size: 16)
            let info = matched.flatMap { Self.platformFontInfo(named: $0, size: 16) }
            if let info {
                downloadStates[family] = .idle
                registrationRevision += 1
                AppLog.novel.info("[NovelFont] 系统字体下载完成 family=\(family.rawValue) elapsedMs=\(elapsedMs) resolvedFont=\(info.fontName) resolvedFamily=\(info.familyName)")
            } else {
                let message = "系统字体下载结束，但运行时仍未查询到 \(spec.matchName)"
                downloadStates[family] = .failed(message)
                lastErrorMessage = message
                AppLog.novel.warning("[NovelFont] \(message) elapsedMs=\(elapsedMs)")
            }
        case .failure(let error) where error is CancellationError:
            downloadStates[family] = .idle
            AppLog.novel.info("[NovelFont] 系统字体下载已取消 family=\(family.rawValue) elapsedMs=\(elapsedMs)")
        case .failure(let error):
            let message = "系统字体下载失败：\(error.localizedDescription)"
            downloadStates[family] = .failed(message)
            lastErrorMessage = message
            AppLog.novel.error("[NovelFont] 系统字体下载失败 family=\(family.rawValue) elapsedMs=\(elapsedMs) error=\(error.localizedDescription)")
        }
    }

    private nonisolated static func matchSystemFont(
        matchName: String,
        family: ReaderFontFamily,
        cancelFlag: OSAllocatedUnfairLock<Bool>,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> Result<Void, Error> {
        let attributes: CFDictionary = [kCTFontNameAttribute: matchName] as CFDictionary
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes)
        let descriptors: CFArray = [descriptor] as CFArray

        return await withCheckedContinuation { continuation in
            let finishedLock = OSAllocatedUnfairLock(initialState: false)
            let progressLock = OSAllocatedUnfairLock<Double>(initialState: -1)

            func resumeOnce(_ result: Result<Void, Error>) {
                let shouldResume = finishedLock.withLock { finished -> Bool in
                    guard !finished else { return false }
                    finished = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: result)
                }
            }

            let matched = CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
                if cancelFlag.withLock({ $0 }) {
                    resumeOnce(.failure(CancellationError()))
                    return false
                }

                let dict = progressParameter as NSDictionary
                switch state {
                case .didBegin:
                    AppLog.novel.info("[NovelFont] CoreText didBegin family=\(family.rawValue)")
                    onProgress(0)
                case .willBeginQuerying:
                    AppLog.novel.info("[NovelFont] CoreText willBeginQuerying family=\(family.rawValue)")
                case .willBeginDownloading:
                    AppLog.novel.info("[NovelFont] CoreText willBeginDownloading family=\(family.rawValue)")
                case .stalled:
                    AppLog.novel.info("[NovelFont] CoreText stalled family=\(family.rawValue)")
                case .didMatch:
                    AppLog.novel.info("[NovelFont] CoreText didMatch family=\(family.rawValue)")
                case .downloading:
                    let rawPercentage = (dict[kCTFontDescriptorMatchingPercentage as String] as? NSNumber)?.doubleValue ?? 0
                    let normalized = min(max(rawPercentage / 100.0, 0), 1)
                    let shouldEmit = progressLock.withLock { last -> Bool in
                        if last < 0 || abs(normalized - last) >= 0.02 || normalized >= 1 {
                            last = normalized
                            return true
                        }
                        return false
                    }
                    if shouldEmit {
                        onProgress(normalized)
                    }
                case .didFinishDownloading:
                    AppLog.novel.info("[NovelFont] CoreText didFinishDownloading family=\(family.rawValue)")
                case .didFailWithError:
                    let errorMessage: String
                    if let error = dict[kCTFontDescriptorMatchingError as String] as? NSError {
                        errorMessage = error.localizedDescription
                    } else {
                        errorMessage = "未知 CoreText 下载错误"
                    }
                    AppLog.novel.error("[NovelFont] CoreText didFailWithError family=\(family.rawValue) error=\(errorMessage)")
                    let failure = NSError(
                        domain: "NovelFontManager.CoreText",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: errorMessage]
                    )
                    resumeOnce(.failure(failure))
                    return false
                case .didFinish:
                    AppLog.novel.info("[NovelFont] CoreText didFinish family=\(family.rawValue)")
                    resumeOnce(.success(()))
                    return false
                default:
                    break
                }
                return true
            }

            if !matched {
                let failure = NSError(
                    domain: "NovelFontManager.CoreText",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "无法启动系统字体匹配下载"]
                )
                resumeOnce(.failure(failure))
            }
        }
    }

    /// 在线按需下载预设开源字体，校验后原子落盘并使用 CoreText 注册
    func downloadOpenSourceFont(_ family: ReaderFontFamily) async {
        guard let spec = Self.openSourceSpecs[family] else { return }
        ensureDirectoriesExist()

        let startClock = ContinuousClock.now
        downloadStates[family] = .downloading(progress: 0, receivedBytes: 0, totalBytes: 0)
        AppLog.novel.info("[NovelFont] 开始下载开源字体 family=\(family.rawValue) file=\(spec.fileName) urls=\(spec.downloadURLs.count)")

        var lastError: Error?

        for (index, url) in spec.downloadURLs.enumerated() {
            if Task.isCancelled {
                downloadStates[family] = .idle
                return
            }

            let tempURL = presetsDirectory.appendingPathComponent(".\(spec.fileName).download-\(UUID().uuidString)")
            defer {
                try? fileManager.removeItem(at: tempURL)
                activeDownloaders[family] = nil
            }

            AppLog.novel.info("[NovelFont] 尝试下载源 [\(index + 1)/\(spec.downloadURLs.count)] family=\(family.rawValue) url=\(url.absoluteString)")

            do {
                let downloader = FontFileDownloader(
                    destinationURL: tempURL,
                    onProgress: { [weak self] received, total in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let progress: Double? = total > 0 ? min(max(Double(received) / Double(total), 0), 1) : nil
                            self.downloadStates[family] = .downloading(
                                progress: progress,
                                receivedBytes: received,
                                totalBytes: total
                            )
                        }
                    }
                )
                activeDownloaders[family] = downloader
                try await downloader.download(from: url)

                if Task.isCancelled {
                    downloadStates[family] = .idle
                    return
                }

                let downloadedBytes = fileSize(at: tempURL) ?? 0
                guard downloadedBytes >= Self.minimumFontFileBytes else {
                    throw NSError(
                        domain: "NovelFontManager.Download",
                        code: -3,
                        userInfo: [NSLocalizedDescriptionKey: "下载文件过小（\(downloadedBytes) 字节），可能不完整"]
                    )
                }

                guard let descriptor = Self.extractFontDescriptor(from: tempURL) else {
                    throw NSError(
                        domain: "NovelFontManager.Download",
                        code: -4,
                        userInfo: [NSLocalizedDescriptionKey: "下载的文件不是有效的字体文件"]
                    )
                }

                let finalURL = presetsDirectory.appendingPathComponent(spec.fileName)
                if fileManager.fileExists(atPath: finalURL.path(percentEncoded: false)) {
                    unregisterFont(at: finalURL)
                    try fileManager.removeItem(at: finalURL)
                }
                try fileManager.moveItem(at: tempURL, to: finalURL)

                try registerFont(at: finalURL)

                presetPostScriptNames[family] = descriptor.postScriptName
                presetFileSizes[family] = downloadedBytes
                syncRegistryCache()
                saveManifest()
                downloadStates[family] = .idle
                registrationRevision += 1

                let elapsedMs = Self.elapsedMilliseconds(since: startClock)
                let runtimeInfo = Self.platformFontInfo(named: descriptor.postScriptName, size: 16)
                AppLog.novel.info("[NovelFont] 开源字体下载并注册成功 family=\(family.rawValue) postScript=\(descriptor.postScriptName) bytes=\(downloadedBytes) elapsedMs=\(elapsedMs) runtimeFont=\(runtimeInfo?.fontName ?? "nil") runtimeFamily=\(runtimeInfo?.familyName ?? "nil")")
                return
            } catch is CancellationError {
                downloadStates[family] = .idle
                AppLog.novel.info("[NovelFont] 开源字体下载已取消 family=\(family.rawValue)")
                return
            } catch {
                lastError = error
                AppLog.novel.warning("[NovelFont] 下载源失败 family=\(family.rawValue) url=\(url.absoluteString) error=\(error.localizedDescription)")
            }
        }

        let elapsedMs = Self.elapsedMilliseconds(since: startClock)
        let message = "字体下载失败：\(lastError?.localizedDescription ?? "所有下载源均不可用")"
        downloadStates[family] = .failed(message)
        lastErrorMessage = message
        AppLog.novel.error("[NovelFont] 开源字体所有下载源均失败 family=\(family.rawValue) elapsedMs=\(elapsedMs) error=\(message)")
    }

    /// 删除已下载的开源字体并释放存储空间
    func deleteOpenSourceFont(_ family: ReaderFontFamily) {
        guard let spec = Self.openSourceSpecs[family] else { return }
        cancelDownload(family)

        let fileURL = presetsDirectory.appendingPathComponent(spec.fileName)
        if fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) {
            unregisterFont(at: fileURL)
            try? fileManager.removeItem(at: fileURL)
        }

        presetPostScriptNames.removeValue(forKey: family)
        presetFileSizes.removeValue(forKey: family)
        syncRegistryCache()
        saveManifest()
        registrationRevision += 1

        if NovelReaderSettingsCenter.shared.settings.fontFamily == family {
            NovelReaderSettingsCenter.shared.settings.fontFamily = .default
            NovelReaderSettingsCenter.shared.settings.customFontId = nil
        }

        AppLog.novel.info("[NovelFont] 已删除开源字体 family=\(family.rawValue)")
    }

    // MARK: - 本地字体导入与删除

    /// 从用户选择的文件导入本地字体（.ttf / .otf / .ttc）
    func importLocalFont(from sourceURL: URL) throws -> ImportedReaderFont {
        ensureDirectoriesExist()

        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fileExtension = sourceURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(fileExtension) else {
            throw NSError(
                domain: "NovelFontManager.Import",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "仅支持导入 .ttf、.otf 或 .ttc 字体文件"]
            )
        }

        let fontId = UUID().uuidString.lowercased()
        let fileName = "\(fontId).\(fileExtension)"
        let destinationURL = importedDirectory.appendingPathComponent(fileName)
        let tempURL = importedDirectory.appendingPathComponent(".import-\(fontId).\(fileExtension)")
        defer {
            try? fileManager.removeItem(at: tempURL)
        }

        try fileManager.copyItem(at: sourceURL, to: tempURL)

        guard let descriptor = Self.extractFontDescriptor(from: tempURL) else {
            throw NSError(
                domain: "NovelFontManager.Import",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "无法解析该字体文件，请确认文件未损坏"]
            )
        }

        if let existing = importedFonts.first(where: { $0.postScriptName == descriptor.postScriptName }) {
            AppLog.novel.info("[NovelFont] 导入字体已存在，复用既有条目 postScript=\(existing.postScriptName) id=\(existing.id)")
            return existing
        }

        let bytes = fileSize(at: tempURL) ?? 0
        try fileManager.moveItem(at: tempURL, to: destinationURL)

        do {
            try registerFont(at: destinationURL)
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw error
        }

        let fallbackName = sourceURL.deletingPathExtension().lastPathComponent
        let displayName = descriptor.displayName.isEmpty ? fallbackName : descriptor.displayName
        let imported = ImportedReaderFont(
            id: fontId,
            displayName: displayName,
            postScriptName: descriptor.postScriptName,
            fileName: fileName,
            fileSizeBytes: bytes,
            importedAt: Date()
        )

        importedFonts.append(imported)
        syncRegistryCache()
        saveManifest()
        registrationRevision += 1

        let runtimeInfo = Self.platformFontInfo(named: imported.postScriptName, size: 16)
        AppLog.novel.info("[NovelFont] 本地字体导入成功 id=\(imported.id) displayName=\(imported.displayName) postScript=\(imported.postScriptName) bytes=\(bytes) runtimeFont=\(runtimeInfo?.fontName ?? "nil") runtimeFamily=\(runtimeInfo?.familyName ?? "nil")")
        return imported
    }

    /// 删除已导入的本地字体
    func deleteImportedFont(id: String) {
        guard let index = importedFonts.firstIndex(where: { $0.id == id }) else { return }
        let removed = importedFonts.remove(at: index)
        let fileURL = importedDirectory.appendingPathComponent(removed.fileName)

        if fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) {
            unregisterFont(at: fileURL)
            try? fileManager.removeItem(at: fileURL)
        }

        syncRegistryCache()
        saveManifest()
        registrationRevision += 1

        if NovelReaderSettingsCenter.shared.settings.fontFamily == .custom,
           NovelReaderSettingsCenter.shared.settings.customFontId == id {
            NovelReaderSettingsCenter.shared.settings.fontFamily = .default
            NovelReaderSettingsCenter.shared.settings.customFontId = nil
        }

        AppLog.novel.info("[NovelFont] 已删除本地字体 id=\(id) postScript=\(removed.postScriptName)")
    }

    // MARK: - 持久化与 CoreText 注册

    private func ensureDirectoriesExist() {
        try? fileManager.createDirectory(at: presetsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: importedDirectory, withIntermediateDirectories: true)
    }

    private func loadManifestAndRegisterInstalledFonts() {
        var manifest = Manifest()
        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data) {
            manifest = decoded
        }

        var loadedPresetNames: [ReaderFontFamily: String] = [:]
        var loadedPresetSizes: [ReaderFontFamily: Int64] = [:]
        var manifestDirty = false

        for family in ReaderFontFamily.openSourceFamilies {
            guard let spec = Self.openSourceSpecs[family] else { continue }
            let fileURL = presetsDirectory.appendingPathComponent(spec.fileName)
            guard fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
                if manifest.presetPostScriptNames[family.rawValue] != nil {
                    manifestDirty = true
                }
                continue
            }

            do {
                try registerFont(at: fileURL)
                let recordedName = manifest.presetPostScriptNames[family.rawValue]
                let resolvedName: String?
                if let recordedName, !recordedName.isEmpty {
                    resolvedName = recordedName
                } else {
                    resolvedName = Self.extractFontDescriptor(from: fileURL)?.postScriptName
                    manifestDirty = true
                }
                if let resolvedName {
                    loadedPresetNames[family] = resolvedName
                    loadedPresetSizes[family] = fileSize(at: fileURL) ?? manifest.presetFileSizes[family.rawValue]
                    let runtimeInfo = Self.platformFontInfo(named: resolvedName, size: 16)
                    AppLog.novel.info("[NovelFont] 启动注册开源字体 family=\(family.rawValue) postScript=\(resolvedName) runtimeFont=\(runtimeInfo?.fontName ?? "nil")")
                }
            } catch {
                AppLog.novel.error("[NovelFont] 启动注册开源字体失败 family=\(family.rawValue) error=\(error.localizedDescription)")
            }
        }

        var validImported: [ImportedReaderFont] = []
        for font in manifest.importedFonts {
            let fileURL = importedDirectory.appendingPathComponent(font.fileName)
            guard fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
                manifestDirty = true
                AppLog.novel.warning("[NovelFont] 清理缺失文件的本地字体记录 id=\(font.id) file=\(font.fileName)")
                continue
            }

            do {
                try registerFont(at: fileURL)
                validImported.append(font)
                let runtimeInfo = Self.platformFontInfo(named: font.postScriptName, size: 16)
                AppLog.novel.info("[NovelFont] 启动注册本地字体 id=\(font.id) postScript=\(font.postScriptName) runtimeFont=\(runtimeInfo?.fontName ?? "nil")")
            } catch {
                AppLog.novel.error("[NovelFont] 启动注册本地字体失败 id=\(font.id) error=\(error.localizedDescription)")
            }
        }

        presetPostScriptNames = loadedPresetNames
        presetFileSizes = loadedPresetSizes
        importedFonts = validImported
        syncRegistryCache()

        if manifestDirty {
            saveManifest()
        }

        AppLog.novel.info("[NovelFont] 初始化完成 presets=\(loadedPresetNames.count) imported=\(validImported.count) serifAvailable=\(isAvailable(.serif)) kaitiAvailable=\(isAvailable(.kaiti)) yuantiAvailable=\(isAvailable(.yuanti))")
    }

    private func syncRegistryCache() {
        let presetSnapshot = presetPostScriptNames
        let importedSnapshot = Dictionary(
            uniqueKeysWithValues: importedFonts.map { ($0.id, $0.postScriptName) }
        )
        Self.registryCache.withLock { cache in
            cache.presetPostScriptNames = presetSnapshot
            cache.importedPostScriptNames = importedSnapshot
        }
    }

    private func saveManifest() {
        let manifest = Manifest(
            presetPostScriptNames: Dictionary(
                uniqueKeysWithValues: presetPostScriptNames.map { ($0.key.rawValue, $0.value) }
            ),
            presetFileSizes: Dictionary(
                uniqueKeysWithValues: presetFileSizes.map { ($0.key.rawValue, $0.value) }
            ),
            importedFonts: importedFonts
        )
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private func registerFont(at url: URL) throws {
        var cfError: Unmanaged<CFError>?
        let success = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &cfError)
        if success {
            return
        }
        if let error = cfError?.takeRetainedValue() {
            let domain = CFErrorGetDomain(error)
            let code = CFErrorGetCode(error)
            if domain == kCTFontManagerErrorDomain && code == CTFontManagerError.alreadyRegistered.rawValue {
                return
            }
            throw error as Error
        }
        throw NSError(
            domain: "NovelFontManager.Register",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "CoreText 注册字体失败"]
        )
    }

    private func unregisterFont(at url: URL) {
        var cfError: Unmanaged<CFError>?
        let success = CTFontManagerUnregisterFontsForURL(url as CFURL, .process, &cfError)
        if !success, let error = cfError?.takeRetainedValue() {
            AppLog.novel.warning("[NovelFont] 注销字体警告 file=\(url.lastPathComponent) error=\((error as Error).localizedDescription)")
        }
    }

    private nonisolated static func extractFontDescriptor(from url: URL) -> ParsedFontDescriptor? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first,
              let postScriptName = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String,
              !postScriptName.isEmpty else {
            return nil
        }
        let displayName = (CTFontDescriptorCopyAttribute(first, kCTFontDisplayNameAttribute) as? String)
            ?? (CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String)
            ?? postScriptName
        return ParsedFontDescriptor(postScriptName: postScriptName, displayName: displayName)
    }

    private func fileSize(at url: URL) -> Int64? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path(percentEncoded: false)),
              let sizeNumber = attributes[.size] as? NSNumber else {
            return nil
        }
        return sizeNumber.int64Value
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1000) + Int(components.attoseconds / 1_000_000_000_000_000)
    }

    static func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// 基于 URLSessionDownloadDelegate 的流式字体下载器（支持取消与节流进度回调）
private final class FontFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, Error>?
        var hasResumed = false
        var lastProgressEmit = ContinuousClock.now - .seconds(1)
        var savedFile = false
        var session: URLSession?
        var task: URLSessionDownloadTask?
        var cancelled = false
    }

    private let destinationURL: URL
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        super.init()
    }

    func download(from url: URL) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let config = URLSessionConfiguration.default
                config.timeoutIntervalForRequest = 30
                config.timeoutIntervalForResource = 300
                let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: url)

                let shouldCancelImmediately = stateLock.withLock { state -> Bool in
                    state.continuation = continuation
                    state.session = session
                    state.task = task
                    return state.cancelled
                }

                if shouldCancelImmediately {
                    task.cancel()
                    session.invalidateAndCancel()
                    finish(with: .failure(CancellationError()))
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            cancel()
        }
    }

    func cancel() {
        let active = stateLock.withLock { state -> (URLSessionDownloadTask?, URLSession?) in
            state.cancelled = true
            return (state.task, state.session)
        }
        active.0?.cancel()
        active.1?.invalidateAndCancel()
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let shouldEmit = stateLock.withLock { state -> Bool in
            let now = ContinuousClock.now
            if now - state.lastProgressEmit >= .milliseconds(150) ||
                (totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite) {
                state.lastProgressEmit = now
                return true
            }
            return false
        }
        if shouldEmit {
            onProgress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let httpResponse = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            let failure = NSError(
                domain: "NovelFontManager.HTTP",
                code: httpResponse.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP 状态码 \(httpResponse.statusCode)"]
            )
            finish(with: .failure(failure))
            return
        }

        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
                try manager.removeItem(at: destinationURL)
            }
            try manager.moveItem(at: location, to: destinationURL)
            stateLock.withLock { $0.savedFile = true }
        } catch {
            finish(with: .failure(error))
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        defer {
            session.finishTasksAndInvalidate()
        }

        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(with: .failure(CancellationError()))
            } else {
                finish(with: .failure(error))
            }
            return
        }

        let didSave = stateLock.withLock { $0.savedFile }
        if didSave {
            finish(with: .success(()))
        } else {
            let failure = NSError(
                domain: "NovelFontManager.Download",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "下载结束但未保存到临时文件"]
            )
            finish(with: .failure(failure))
        }
    }

    private func finish(with result: Result<Void, Error>) {
        let continuationToResume = stateLock.withLock { state -> CheckedContinuation<Void, Error>? in
            guard !state.hasResumed else { return nil }
            state.hasResumed = true
            let cont = state.continuation
            state.continuation = nil
            state.task = nil
            state.session = nil
            return cont
        }
        continuationToResume?.resume(with: result)
    }
}
