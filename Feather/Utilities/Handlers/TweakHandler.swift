//
//  TweakHandler.swift
//  feather
//
//  Created by samara on 8/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//
//  SSign v1.2 注入行為（LCSign 注入功能＋自家注入工具結合；
//  LoadControl 與注入方式選擇已明確移除，不加回）：
//  預設行為（固定）：
//  1. 使用者選 .deb 時預設只萃取 tweak .dylib 與 .bundle 注入，deb 內其他檔案
//     不塞進 App；deb 內 .framework 只有進階選項 injectDebFrameworks 開啟才注入。
//     選 .dylib／.framework 直接注入主程式：放 Frameworks/ 並在主執行檔加
//     load command（@executable_path/Frameworks/<name>）；.bundle 放 App 根目錄；
//     .appex 複製到 PlugIns/；.zip 解壓後遞迴辨識上述類型依序處理。
//     唯一例外是內建 ellekit.deb（Substrate 替代層），它本來就以
//     CydiaSubstrate.framework 形式提供，不屬於使用者選的 deb。
//  2. zxPluginsInject 只用於 Instagram／RyukGram 情境，或使用者自己選了
//     zxPluginsInject 檔案時；一般注入不走 zx，也不會自動加入。
//     非上述情境的 deb 內若夾帶 zxPluginsInject.dylib，會略過不注入。
//  3. 注入後不做 LIEF 類 Mach-O 重寫後處理；只用 zsign 原地加 load command，
//     tweak 本體不重寫（僅在它硬連結舊 Substrate 路徑時原地改該路徑字串）。
//  4. 注入的 dylib、framework／appex／.bundle 內執行檔一律設權限 755。
//  5. 注入後做 Mach-O 完整性檢查（唯讀解析）：主執行檔 header 可解析、
//     load command 指向的注入檔案存在且權限 755；失敗丟 TweakHandlerError，
//     由 SigningErrorMessages 轉繁中原因。每步都寫簽名日誌（onProgress＋AppLog）。
//  依賴自動判斷（LCSign 式全自動，不跳設定）：加入插件後掃描每個插件的
//  Mach-O 依賴（@rpath／框架／Substrate／絕對路徑），需要寫依賴就自動寫
//  （deb 內被依賴的 framework 自動注入、依賴 load command 自動寫入主執行檔、
//  舊 Substrate／/Library/Frameworks 路徑自動改 @rpath），不需要就不寫，
//  每項判斷都寫簽名日誌。進階 Options 只是手動覆寫，不開也是正確行為。
//  結合功能（Options 控制）：deb filter plist 配對擴充功能、依賴框架注入、
//  擴充功能名單、依賴路徑編輯／新增、全域 Substrate 路徑重寫、
//  根目錄重複 dylib 清理、rpath 檢查、新插件排最前、同名插件覆蓋更新。
//

import Foundation
import Zsign
import Zip
import OSLog

class TweakHandler {
	/// SSign: 簽名即時日誌回呼（主執行緒），由 SigningHandler 接上
	var onProgress: ((String) -> Void)?

	private let _fileManager = FileManager.default
	private var _extractedItems: [_ExtractedItem] = []
	private var _debDirectories: [_DebDirectory] = []
	private var _injectedLoads: [_InjectedLoad] = []
	private var _injectedBundles: [URL] = []
	private var _injectedFrameworks: [URL] = []
	private var _injectedAppex: [URL] = []
	/// 只注入擴充功能（filter 配對）、沒進主執行檔的 dylib，完整性檢查驗存在＋755
	private var _injectedStandaloneFiles: [_InjectedLoad] = []
	/// 依賴框架注入紀錄（完整性檢查驗 load command 已加進目標 framework）
	private var _dependencyLoads: [_DependencyLoad] = []
	/// 注入主程式的 dylib 名稱（injectIntoExtensions 用）
	private var _injectedDylibNames: [String] = []
	/// 本次注入的全部 dylib 名稱（含只進擴充功能的；依賴框架注入用）
	private var _allInjectedDylibNames: [String] = []
	private var _zxDylibNames: [String] = []
	private var _extensionInjectedKeys: Set<String> = []
	/// deb filter plist 配對：dylib 檔名（小寫）-> Filter.Bundles 的 bundle ID 清單
	private var _filterBundleIDs: [String: [String]] = [:]
	/// filter 配對到擴充功能的待注入清單（等全部檔案處理完、appex 都就位再注入）
	private var _filterExtensionInjections: [(dylibName: String, bundleIDs: [String])] = []
	private var _elleKitURL: URL?
	/// deb 內 .framework 候選：先不注入，等掃完插件依賴、確定被需要才自動注入
	private var _debFrameworkCandidates: [(url: URL, sourceName: String)] = []

	private let _app: URL
	private var _options: Options
	private var _urls: [URL]

	// zx 閘門判定（init 時依目標 App 與使用者選的檔案決定）
	private let _isInstagramContext: Bool
	private let _userSuppliedZX: Bool
	private let _userSuppliedRyukGram: Bool
	private var _isZXAllowed: Bool {
		_isInstagramContext || _userSuppliedZX || _userSuppliedRyukGram
	}

	private struct _ExtractedItem {
		let url: URL
		let sourceName: String
		let isInternalElleKit: Bool
	}

	private struct _DebDirectory {
		let url: URL
		let sourceName: String
		let isInternalElleKit: Bool
	}

	private struct _InjectedLoad {
		let loadPath: String
		let fileURL: URL
		let displayName: String
	}

	private struct _DependencyLoad {
		let targetExecutableURL: URL
		let loadPath: String
		let displayName: String
	}

	init(
		app: URL,
		options: Options = OptionsManager.shared.options
	) {
		self._app = app
		self._options = options
		self._urls = options.injectionFiles

		let bundle = Bundle(url: app)
		let bundleID = (bundle?.bundleIdentifier ?? "").lowercased()
		let appName = (
			(bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
				?? (bundle?.infoDictionary?["CFBundleName"] as? String)
				?? app.lastPathComponent
		).lowercased()
		self._isInstagramContext =
			bundleID == "com.burbn.instagram"
			|| bundleID.contains("instagram")
			|| appName.contains("instagram")
			|| appName.contains("ryukgram")
		self._userSuppliedZX = options.injectionFiles.contains {
			Self._isZXFileName($0.lastPathComponent)
		}
		self._userSuppliedRyukGram = options.injectionFiles.contains {
			$0.lastPathComponent.lowercased().contains("ryukgram")
		}
	}

	private static func _isZXFileName(_ name: String) -> Bool {
		name.lowercased().contains("zxpluginsinject")
	}

	private func _log(_ message: String) {
		Logger.misc.info("\(message)")
		AppLog.write(message, category: "簽名")
		DispatchQueue.main.async { self.onProgress?(message) }
	}

	private func _checkElleKit() async throws {
		let frameworksPath = _app.appendingPathComponent("Frameworks").appendingPathComponent("CydiaSubstrate.framework")

		func addElleKit() async throws {
			if let elleKitURL = Bundle.main.url(forResource: "ellekit", withExtension: "deb") {
				_elleKitURL = elleKitURL
				_urls.insert(elleKitURL, at: 0)
				_log("注入準備：加入內建 ElleKit（Substrate 替代層，非使用者選的 deb）")
			} else {
				_log("提醒：App 內找不到內建 ellekit.deb，需要 Substrate 的 tweak 可能無法載入")
			}

			try _fileManager.createDirectoryIfNeeded(at: _app.appendingPathComponent("Frameworks"))
		}
		// we should check if CydiaSubstrate.framework exists, if it doesn't
		// just add ellekit
		// experiment_replaceSubstrateWithEllekit:
		// 	for this version, we need to replace CydiaSubstrate.framework with
		//	our own version containing ElleKit
		// other:
		// 	just return if it exists, should work fine
		if _fileManager.fileExists(atPath: frameworksPath.path) {
			if _options.experiment_replaceSubstrateWithEllekit {
				_log("注入準備：以 ElleKit 取代 App 內既有的 CydiaSubstrate")
				try _fileManager.removeFileIfNeeded(at: frameworksPath)
				try await addElleKit()
			} else {
				_log("注入準備：App 內已有 CydiaSubstrate，沿用既有的")
				return
			}
		} else {
			guard !_urls.isEmpty else { return }
			try await addElleKit()
		}
	}

	public func getInputFiles() async throws {
		if !_options.experiment_replaceSubstrateWithEllekit {
			guard !_urls.isEmpty else { return }
		}

		_log("注入開始：預設行為（dylib／framework 直接注入主程式、.deb 預設只取 dylib＋.bundle、不做 Mach-O 重寫後處理）")
		if _options.injectDebFrameworks {
			_log("進階：已開啟 injectDebFrameworks，.deb 內 .framework 也會注入")
		}
		if _userSuppliedZX {
			_log("zxPluginsInject：使用者自備檔案，將注入主程式與擴充功能")
		} else if _isInstagramContext || _userSuppliedRyukGram {
			_log("zxPluginsInject：偵測到 Instagram／RyukGram 情境；未自備 zx 檔案時不自動加入（IPA 內若已內建，完整性檢查會驗證其存在）")
		} else {
			_log("zxPluginsInject：一般注入不使用")
		}

		try await _checkElleKit()

		let baseTmpDir = _fileManager.temporaryDirectory.appendingPathComponent("FeatherTweak_\(UUID().uuidString)")
		try _fileManager.createDirectoryIfNeeded(at: baseTmpDir)
		defer { try? _fileManager.removeItem(at: baseTmpDir) }

		// 新插件排最前：反序處理使用者檔案，最後加入的插件 load command 排最前面；
		// 內建 ElleKit 是 Substrate 替代層，永遠最先注入不參與反序
		var orderedURLs = _urls
		if _options.newPluginFirst {
			let elleKitURLs = orderedURLs.filter { $0 == _elleKitURL }
			let userURLs = orderedURLs.filter { $0 != _elleKitURL }
			orderedURLs = elleKitURLs + userURLs.reversed()
			_log("新插件排最前：注入檔案反序處理（最後加入的插件先注入，load command 排最前面）")
		}

		for url in orderedURLs {
			try await _handleInjectionFile(
				at: url,
				sourceName: url.lastPathComponent,
				isInternalElleKit: url == _elleKitURL,
				baseTmpDir: baseTmpDir,
				depth: 0
			)
		}

		// check contents of data.tar's extracted from debs
		if !_debDirectories.isEmpty {
			try await _handleDirectories(at: _debDirectories)
			for item in _extractedItems {
				switch item.url.pathExtension.lowercased() {
				case "dylib":
					try await _handleDylib(at: item.url, sourceName: item.sourceName)
				case "framework":
					// 內建 ElleKit 的 framework，或 injectDebFrameworks 開啟時使用者 deb 的 framework
					try await _handleFramework(at: item.url, sourceName: item.sourceName)
				case "bundle":
					try await _handleBundle(at: item.url, sourceName: item.sourceName)
				default:
					_log("提醒：略過不支援的萃取檔案 \(item.url.lastPathComponent)")
				}
			}
		}

		// 依賴自動判斷（一）：deb 內 framework 被插件依賴才注入
		try await _autoInjectNeededDebFrameworks()

		// deb filter plist 配對到的擴充功能（等 appex 都就位後再注入）
		_injectFilterMatchedExtensions()

		// zx 依經驗要同時進擴充功能；一般 dylib 只有開啟選項時才進擴充功能
		// （extensionTargets 非空時只注入名單內的擴充功能）
		if !_zxDylibNames.isEmpty {
			_injectIntoAllExtensions(dylibNames: _zxDylibNames, reason: "zxPluginsInject")
		}
		if _options.injectIntoExtensions && !_injectedDylibNames.isEmpty {
			_injectIntoAllExtensions(dylibNames: _injectedDylibNames, reason: "已開啟「注入擴充功能」")
		}

		// 結合功能：依賴框架注入、依賴路徑編輯／新增、全域 Substrate 重寫、
		// 根目錄重複 dylib 清理、rpath 檢查，最後才做完整性檢查
		try _injectIntoDependencyFrameworks()
		try _applyDependencyEdits()
		// 依賴自動判斷（二）：掃描插件 Mach-O 依賴，需要寫就自動寫
		try _autoResolveDependencies()
		_cleanupRootDylibs()
		_checkRpath()

		try verifyInjectionIntegrity(stage: "注入後")
	}

	// MARK: - 注入單一檔案

	// 統一分派：使用者選的檔案與 .zip 內遞迴辨識到的檔案都走這裡
	private func _handleInjectionFile(
		at url: URL,
		sourceName: String,
		isInternalElleKit: Bool,
		baseTmpDir: URL,
		depth: Int
	) async throws {
		switch url.pathExtension.lowercased() {
		case "dylib":
			try await _handleDylib(at: url, sourceName: sourceName)
		case "deb":
			try await _handleDeb(at: url, baseTmpDir: baseTmpDir, isInternalElleKit: isInternalElleKit)
		case "framework":
			try await _handleFramework(at: url, sourceName: sourceName)
		case "bundle":
			try await _handleBundle(at: url, sourceName: sourceName)
		case "appex":
			try await _handleAppex(at: url, sourceName: sourceName)
		case "zip":
			try await _handleZip(at: url, sourceName: sourceName, baseTmpDir: baseTmpDir, depth: depth)
		default:
			throw TweakHandlerError.unsupportedFileExtension(url.lastPathComponent)
		}
	}

	// .zip：解壓後遞迴辨識 dylib／deb／framework／bundle／appex 並依序處理；
	// framework／bundle／appex 是目錄單位，不再往內遞迴
	private func _handleZip(at url: URL, sourceName: String, baseTmpDir: URL, depth: Int) async throws {
		guard depth < 3 else {
			throw TweakHandlerError.decompressionFailed("\(sourceName)（zip 巢狀層數過深）")
		}

		let uniqueSubDir = baseTmpDir.appendingPathComponent(UUID().uuidString)
		try _fileManager.createDirectoryIfNeeded(at: uniqueSubDir)

		_log("解壓：\(sourceName)…")
		do {
			try Zip.unzipFile(
				url,
				destination: uniqueSubDir,
				overwrite: true,
				password: nil,
				progress: { _ in }
			)
		} catch {
			throw TweakHandlerError.decompressionFailed(sourceName)
		}

		var found: [URL] = []
		func collect(in directory: URL) throws {
			let contents = try _fileManager.contentsOfDirectory(
				at: directory,
				includingPropertiesForKeys: nil,
				options: [.skipsHiddenFiles]
			)
			for fileURL in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
				if fileURL.lastPathComponent == "__MACOSX" { continue }
				switch fileURL.pathExtension.lowercased() {
				case "dylib", "deb", "zip":
					if !fileURL.hasDirectoryPath { found.append(fileURL) }
				case "framework", "bundle", "appex":
					if fileURL.hasDirectoryPath { found.append(fileURL) }
				default:
					if fileURL.hasDirectoryPath {
						try collect(in: fileURL)
					}
				}
			}
		}
		try collect(in: uniqueSubDir)

		guard !found.isEmpty else {
			throw TweakHandlerError.noInjectableContent(sourceName)
		}
		_log("解壓結果（\(sourceName)）：辨識到 \(found.count) 個可注入項目（\(found.map { $0.lastPathComponent }.joined(separator: "、"))）")

		for fileURL in found {
			try await _handleInjectionFile(
				at: fileURL,
				sourceName: "\(sourceName)／\(fileURL.lastPathComponent)",
				isInternalElleKit: false,
				baseTmpDir: baseTmpDir,
				depth: depth + 1
			)
		}
	}

	// .appex 複製到 PlugIns/，執行檔設 755；不需 load command，系統會載入擴充功能
	private func _handleAppex(at url: URL, sourceName: String) async throws {
		let plugInsURL = _app.appendingPathComponent("PlugIns")
		try _fileManager.createDirectoryIfNeeded(at: plugInsURL)
		let destinationURL = plugInsURL.appendingPathComponent(url.lastPathComponent)

		try _copyReplacing(from: url, to: destinationURL)
		_log("複製：\(url.lastPathComponent) → PlugIns/（來源：\(sourceName)）")

		guard
			let appexExecutable = Bundle(url: destinationURL)?.executableURL
		else {
			throw TweakHandlerError.missingFile("\(url.lastPathComponent) 的執行檔")
		}

		try _setExecutablePermissions(at: appexExecutable)
		_log("權限：\(url.lastPathComponent)/\(appexExecutable.lastPathComponent) 已設 755")

		let info = try _parseMachO(at: appexExecutable)
		_log("檢查：\(url.lastPathComponent) 執行檔 Mach-O header 可解析（\(info.sliceCount) 個切片）")
		try _fixSubstratePathIfNeeded(at: appexExecutable, loadPaths: info.loadPaths, displayName: url.lastPathComponent)

		_injectedAppex.removeAll { $0.lastPathComponent == destinationURL.lastPathComponent }
		_injectedAppex.append(destinationURL)
	}

	// dylib 直接注入主程式：放 Frameworks/，主執行檔加 load command（固定行為）
	private func _handleDylib(at url: URL, sourceName: String) async throws {
		let name = url.lastPathComponent

		if Self._isZXFileName(name) && !_isZXAllowed {
			_log("略過：\(name) 是 zxPluginsInject，非 Instagram／RyukGram 情境且非使用者自備，依預設不注入")
			return
		}

		// 插件覆蓋更新：同名 dylib 本次簽名重複出現，後者覆蓋前者（檔案覆寫、紀錄去重）
		let isOverwriteUpdate = _allInjectedDylibNames.contains(name)
		if isOverwriteUpdate {
			_log("插件覆蓋更新：\(name) 本次簽名已注入過，以後加入的版本覆蓋先前的")
		}

		let frameworksURL = _app.appendingPathComponent("Frameworks")
		try _fileManager.createDirectoryIfNeeded(at: frameworksURL)
		let destinationURL = frameworksURL.appendingPathComponent(name)

		try _copyReplacing(from: url, to: destinationURL)
		_log("複製：\(name) → Frameworks/（來源：\(sourceName)）")

		try _setExecutablePermissions(at: destinationURL)
		_log("權限：\(name) 已設 755")

		// 先確認 dylib 本身是可解析的 Mach-O，壞檔在這裡就擋下並給繁中原因
		let dylibInfo = try _parseMachO(at: destinationURL)
		_log("檢查：\(name) Mach-O header 可解析（\(dylibInfo.sliceCount) 個切片）")

		try _fixSubstratePathIfNeeded(at: destinationURL, loadPaths: dylibInfo.loadPaths, displayName: name)

		if !_allInjectedDylibNames.contains(name) {
			_allInjectedDylibNames.append(name)
		}
		if Self._isZXFileName(name) && !_zxDylibNames.contains(name) {
			_zxDylibNames.append(name)
		}

		// deb filter plist 配對：Filter.Bundles 配到擴充功能 bundle ID 且沒配到
		// 主 App 時，只注入該擴充功能（MobileSubstrate 語意）；配到主 App、
		// 無 filter、或完全沒配到任何目標時走主程式（沒配到會記錄提醒）
		let loadPath = "@executable_path/Frameworks/\(name)"
		if let filterBundleIDs = _filterBundleIDs[name.lowercased()], !filterBundleIDs.isEmpty {
			let mainBundleID = Bundle(url: _app)?.bundleIdentifier ?? ""
			let matchedExtensions = _discoverAppExtensions().filter { extensionURL in
				guard let extensionBundleID = Bundle(url: extensionURL)?.bundleIdentifier else { return false }
				return filterBundleIDs.contains(extensionBundleID)
			}
			let matchesMain = filterBundleIDs.contains(mainBundleID)

			if !matchedExtensions.isEmpty {
				_log("filter 配對：\(name) 的 Filter.Bundles 配到擴充功能 \(matchedExtensions.map { $0.lastPathComponent }.joined(separator: "、"))，將注入該擴充功能")
				_filterExtensionInjections.removeAll { $0.dylibName == name }
				_filterExtensionInjections.append((dylibName: name, bundleIDs: filterBundleIDs))
			}
			if matchesMain {
				_log("filter 配對：\(name) 的 Filter.Bundles 配到主 App（\(mainBundleID)），注入主程式")
			} else if matchedExtensions.isEmpty {
				_log("filter 配對：\(name) 的 Filter.Bundles（\(filterBundleIDs.joined(separator: "、"))）沒配到主 App 也沒配到任何擴充功能，仍注入主程式")
			}

			if !matchedExtensions.isEmpty && !matchesMain {
				_injectedStandaloneFiles.removeAll { $0.displayName == name }
				_injectedStandaloneFiles.append(_InjectedLoad(loadPath: loadPath, fileURL: destinationURL, displayName: name))
				_log("注入：\(name) 依 filter 只注入擴充功能，不加主執行檔 load command")
				return
			}
		}

		try _injectLoadCommand(loadPath, intoMainExecutableFor: name)
		_injectedLoads.removeAll { $0.loadPath == loadPath }
		_injectedLoads.append(_InjectedLoad(loadPath: loadPath, fileURL: destinationURL, displayName: name))
		_injectedStandaloneFiles.removeAll { $0.displayName == name }
		if !_injectedDylibNames.contains(name) {
			_injectedDylibNames.append(name)
		}
	}

	// framework 直接注入主程式：使用者選的、injectDebFrameworks 開啟時 deb 內的，
	// 以及內建 ElleKit（CydiaSubstrate.framework）都走這裡
	private func _handleFramework(at url: URL, sourceName: String) async throws {
		let frameworksURL = _app.appendingPathComponent("Frameworks")
		try _fileManager.createDirectoryIfNeeded(at: frameworksURL)
		let destinationURL = frameworksURL.appendingPathComponent(url.lastPathComponent)

		try _copyReplacing(from: url, to: destinationURL)
		_log("複製：\(url.lastPathComponent) → Frameworks/（來源：\(sourceName)）")

		guard
			let frameworkExecutable = Bundle(url: destinationURL)?.executableURL
		else {
			throw TweakHandlerError.missingFile("\(url.lastPathComponent) 的執行檔")
		}

		try _setExecutablePermissions(at: frameworkExecutable)
		_log("權限：\(frameworkExecutable.lastPathComponent) 已設 755")

		let info = try _parseMachO(at: frameworkExecutable)
		try _fixSubstratePathIfNeeded(at: frameworkExecutable, loadPaths: info.loadPaths, displayName: url.lastPathComponent)

		let loadPath = "@executable_path/Frameworks/\(url.lastPathComponent)/\(frameworkExecutable.lastPathComponent)"
		try _injectLoadCommand(loadPath, intoMainExecutableFor: url.lastPathComponent)
		_injectedLoads.removeAll { $0.loadPath == loadPath }
		_injectedLoads.append(_InjectedLoad(loadPath: loadPath, fileURL: frameworkExecutable, displayName: url.lastPathComponent))
		_injectedFrameworks.removeAll { $0.lastPathComponent == destinationURL.lastPathComponent }
		_injectedFrameworks.append(destinationURL)
	}

	// .bundle 放 App 根目錄，不需 load command；內部執行檔設 755
	private func _handleBundle(at url: URL, sourceName: String) async throws {
		let destinationURL = _app.appendingPathComponent(url.lastPathComponent)

		try _copyReplacing(from: url, to: destinationURL)
		_log("複製：\(url.lastPathComponent) → App 根目錄（來源：\(sourceName)，.bundle 不需 load command）")

		let executables = _bundleExecutableFiles(in: destinationURL)
		if executables.isEmpty {
			_log("權限：\(url.lastPathComponent) 內沒有執行檔，僅放資源")
		}
		for executable in executables {
			try _setExecutablePermissions(at: executable)
			_log("權限：\(url.lastPathComponent)/\(executable.lastPathComponent) 已設 755")
		}

		_injectedBundles.removeAll { $0.lastPathComponent == destinationURL.lastPathComponent }
		_injectedBundles.append(destinationURL)
	}

	// 在主執行檔加 load command（zsign 原地寫入 header，不重寫整個 Mach-O）
	private func _injectLoadCommand(_ loadPath: String, intoMainExecutableFor displayName: String) throws {
		guard let appExecutable = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile("App 主執行檔")
		}

		let existing = try _parseMachO(at: appExecutable)
		if existing.loadPaths.contains(loadPath) {
			_log("注入：主執行檔已有 load command \(loadPath)，跳過重複注入")
			return
		}

		guard Zsign.injectDyLib(appExecutable: appExecutable.path, with: loadPath) else {
			throw TweakHandlerError.injectionFailed(displayName)
		}
		_log("注入：\(displayName) 已加入主執行檔 load command（\(loadPath)）")
	}

	// tweak 硬連結舊 Substrate 絕對路徑時，原地把該路徑字串改成 @rpath；
	// 沒有硬連結就不碰 tweak 本體（保持 byte identical，不做重寫後處理）
	/// 舊 Substrate 絕對路徑（rootful 與 rootless 兩種）與重寫目標
	private static let _oldSubstratePaths = [
		"/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
		"/var/jb/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"
	]
	private static let _newSubstratePath = "@rpath/CydiaSubstrate.framework/CydiaSubstrate"

	private func _fixSubstratePathIfNeeded(at url: URL, loadPaths: [String], displayName: String) throws {
		for oldPath in Self._oldSubstratePaths where loadPaths.contains(oldPath) {
			_ = Zsign.changeDylibPath(
				appExecutable: url.path,
				for: oldPath,
				with: Self._newSubstratePath
			)
			_log("相依路徑：\(displayName) 硬連結舊 Substrate 路徑（\(oldPath)），已原地改為 @rpath（非 Mach-O 重寫）")
		}
	}

	private func _copyReplacing(from sourceURL: URL, to destinationURL: URL) throws {
		if _fileManager.fileExists(atPath: destinationURL.path) {
			_log("覆蓋更新：App 內已有 \(destinationURL.lastPathComponent)，以本次檔案取代（同名插件覆蓋更新）")
			try _fileManager.removeItem(at: destinationURL)
		}
		// 用複製不用移動：使用者選的注入檔案要留著，下次簽名還能再用
		try _fileManager.copyItem(at: sourceURL, to: destinationURL)
	}

	private func _setExecutablePermissions(at url: URL) throws {
		do {
			try _fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
		} catch {
			throw TweakHandlerError.permissionFailed(url.lastPathComponent)
		}
	}

	// .bundle 內執行檔：Mach-O 檔案＋Info.plist 宣告的 CFBundleExecutable
	private func _bundleExecutableFiles(in bundleURL: URL) -> [URL] {
		var results: [URL] = []
		var seen: Set<String> = []

		if let executable = Bundle(url: bundleURL)?.executableURL,
		   _fileManager.fileExists(atPath: executable.path) {
			results.append(executable)
			seen.insert(executable.path)
		}

		guard let enumerator = _fileManager.enumerator(
			at: bundleURL,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: [.skipsHiddenFiles]
		) else {
			return results
		}

		for case let fileURL as URL in enumerator {
			guard !seen.contains(fileURL.path) else { continue }
			let isRegularFile = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
			guard isRegularFile, _isMachOFile(at: fileURL) else { continue }
			results.append(fileURL)
			seen.insert(fileURL.path)
		}

		return results
	}

	private func _isMachOFile(at url: URL) -> Bool {
		guard
			let handle = try? FileHandle(forReadingFrom: url),
			let magic = try? handle.read(upToCount: 4),
			magic.count == 4
		else {
			return false
		}
		try? handle.close()
		return Self._machOMagics.contains([UInt8](magic))
	}

	// MARK: - deb 萃取（預設只取 dylib＋.bundle；injectDebFrameworks 開啟才含 framework）

	private func _handleDeb(at url: URL, baseTmpDir: URL, isInternalElleKit: Bool) async throws {
		let uniqueSubDir = baseTmpDir.appendingPathComponent(UUID().uuidString)
		try _fileManager.createDirectoryIfNeeded(at: uniqueSubDir)

		_log("萃取：解開 \(url.lastPathComponent)…")

		let handler = AR(with: url)
		let arFiles = try await handler.extract()

		var foundDataTar = false
		for arFile in arFiles {
			let outputPath = uniqueSubDir.appendingPathComponent(arFile.name)
			try arFile.content.write(to: outputPath)

			if ["data.tar.lzma", "data.tar.gz", "data.tar.xz", "data.tar.bz2"].contains(arFile.name) {
				var fileToProcess = outputPath
				try extractFile(at: &fileToProcess)
				try extractFile(at: &fileToProcess)
				_debDirectories.append(_DebDirectory(
					url: fileToProcess,
					sourceName: url.lastPathComponent,
					isInternalElleKit: isInternalElleKit
				))
				foundDataTar = true
			}
		}

		guard foundDataTar else {
			throw TweakHandlerError.decompressionFailed(url.lastPathComponent)
		}
	}

	// 從解開的 deb 目錄挑 tweak .dylib 與 .bundle（framework 依進階選項），其餘不進 App；
	// DynamicLibraries 的 filter .plist 不進 App，但解析 Filter.Bundles 做配對記錄
	private func _handleDirectories(at debDirectories: [_DebDirectory]) async throws {
		let dynamicLibrariesPaths = [
			"Library/MobileSubstrate/DynamicLibraries/",
			"var/jb/Library/MobileSubstrate/DynamicLibraries/"
		]
		let applicationSupportPaths = [
			"Library/Application Support/",
			"var/jb/Library/Application Support/"
		]
		let frameworksPaths = [
			"Library/Frameworks/",
			"var/jb/Library/Frameworks/"
		]

		for deb in debDirectories {
			var items: [_ExtractedItem] = []
			var seenNames: Set<String> = []
			var skippedFrameworks: [String] = []
			var skippedOtherCount = 0

			func addItem(_ itemURL: URL) {
				let key = itemURL.lastPathComponent.lowercased()
				guard !seenNames.contains(key) else {
					_log("萃取：\(deb.sourceName) 內有重複的 \(itemURL.lastPathComponent)，只取一份")
					return
				}
				seenNames.insert(key)
				items.append(_ExtractedItem(
					url: itemURL,
					sourceName: deb.sourceName,
					isInternalElleKit: deb.isInternalElleKit
				))
			}

			for path in dynamicLibrariesPaths {
				let directoryURL = deb.url.appendingPathComponent(path)
				guard _fileManager.fileExists(atPath: directoryURL.path) else { continue }

				let contents = try _fileManager.contentsOfDirectory(
					at: directoryURL,
					includingPropertiesForKeys: nil,
					options: [.skipsHiddenFiles]
				)
				for fileURL in contents {
					if _isSymlink(fileURL) { continue }
					switch fileURL.pathExtension.lowercased() {
					case "dylib":
						addItem(fileURL)
					case "bundle" where fileURL.hasDirectoryPath:
						addItem(fileURL)
					case "plist":
						// filter plist 不進 App；解析 Filter.Bundles 與同名 dylib 配對，
						// 簽名時依配對決定注入主程式或擴充功能
						_recordFilterPlist(at: fileURL, sourceName: deb.sourceName)
					default:
						skippedOtherCount += 1
					}
				}
			}

			for path in applicationSupportPaths {
				let directoryURL = deb.url.appendingPathComponent(path)
				guard _fileManager.fileExists(atPath: directoryURL.path) else { continue }

				for bundleURL in try _searchForBundles(in: directoryURL) {
					addItem(bundleURL)
				}
			}

			for path in frameworksPaths {
				let directoryURL = deb.url.appendingPathComponent(path)
				guard _fileManager.fileExists(atPath: directoryURL.path) else { continue }

				for frameworkURL in try _locateFrameworkDirectories(in: directoryURL) {
					if deb.isInternalElleKit || _options.injectDebFrameworks {
						addItem(frameworkURL)
					} else {
						// 不直接略過：先放候選，插件依賴掃描確定需要才自動注入
						skippedFrameworks.append(frameworkURL.lastPathComponent)
						if !_debFrameworkCandidates.contains(where: { $0.url.lastPathComponent == frameworkURL.lastPathComponent }) {
							_debFrameworkCandidates.append((url: frameworkURL, sourceName: deb.sourceName))
						}
					}
				}
			}

			let dylibNames = items.filter { $0.url.pathExtension.lowercased() == "dylib" }.map { $0.url.lastPathComponent }
			let bundleNames = items.filter { $0.url.pathExtension.lowercased() == "bundle" }.map { $0.url.lastPathComponent }
			let frameworkNames = items.filter { $0.url.pathExtension.lowercased() == "framework" }.map { $0.url.lastPathComponent }
			_log("萃取結果（\(deb.sourceName)）：dylib \(dylibNames.count) 個\(dylibNames.isEmpty ? "" : "（\(dylibNames.joined(separator: "、"))）")、.bundle \(bundleNames.count) 個\(bundleNames.isEmpty ? "" : "（\(bundleNames.joined(separator: "、"))）")\(frameworkNames.isEmpty ? "" : "、framework \(frameworkNames.joined(separator: "、"))")")
			if !skippedFrameworks.isEmpty {
				_log("萃取：deb 內 .framework 先列為依賴候選（\(skippedFrameworks.joined(separator: "、"))），掃描插件依賴後需要才自動注入、不需要不注入")
			}
			if skippedOtherCount > 0 {
				_log("萃取：略過 deb 內其他檔案 \(skippedOtherCount) 個（不放入 App）")
			}

			if items.isEmpty && !deb.isInternalElleKit {
				throw TweakHandlerError.noInjectableContent(deb.sourceName)
			}

			_extractedItems.append(contentsOf: items)
		}
	}

	// 解析 MobileSubstrate filter plist：{ Filter: { Bundles: [bundleID, ...] } }，
	// 與同名 dylib（<name>.plist <-> <name>.dylib）配對記錄
	private func _recordFilterPlist(at url: URL, sourceName: String) {
		let dylibName = url.deletingPathExtension().lastPathComponent + ".dylib"

		guard
			let data = try? Data(contentsOf: url),
			let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
			let root = plist as? [String: Any],
			let filter = root["Filter"] as? [String: Any]
		else {
			_log("filter 配對：\(url.lastPathComponent) 不是可解析的 filter plist，略過（\(dylibName) 走主程式）")
			return
		}

		let bundles = (filter["Bundles"] as? [String]) ?? []
		if bundles.isEmpty {
			_log("filter 配對：\(dylibName) 的 filter 沒有 Filter.Bundles（可能用 Classes／Executables 配對，簽名注入不支援），走主程式")
			return
		}

		_filterBundleIDs[dylibName.lowercased()] = bundles
		_log("filter 配對：\(dylibName) -> \(bundles.joined(separator: "、"))（來源：\(sourceName)）")
	}

	private func _isSymlink(_ url: URL) -> Bool {
		let attributes = try? _fileManager.attributesOfItem(atPath: url.path)
		return attributes?[.type] as? FileAttributeType == .typeSymbolicLink
	}

	// MARK: - 擴充功能注入

	private func _discoverAppExtensions() -> [URL] {
		var extensions: [URL] = []

		let plugInsPath = _app.appendingPathComponent("PlugIns")
		let extensionsPath = _app.appendingPathComponent("Extensions")

		for directory in [plugInsPath, extensionsPath] {
			guard _fileManager.fileExists(atPath: directory.path) else { continue }

			do {
				let contents = try _fileManager.contentsOfDirectory(
					at: directory,
					includingPropertiesForKeys: nil,
					options: [.skipsHiddenFiles]
				)

				let appexBundles = contents.filter { url in
					url.pathExtension.lowercased() == "appex" && url.hasDirectoryPath
				}

				extensions.append(contentsOf: appexBundles)
			} catch {
				_log("提醒：無法列出擴充功能目錄 \(directory.lastPathComponent)：\(error.localizedDescription)")
			}
		}

		return extensions
	}

	// extensionTargets 非空時只保留名單內的擴充功能（比對 appex 名稱、
	// 去掉 .appex 的名稱或 bundle ID，不分大小寫）
	private func _filteredExtensions(_ extensions: [URL], reason: String) -> [URL] {
		let targets = _options.extensionTargets
			.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
			.filter { !$0.isEmpty }
		guard !targets.isEmpty else { return extensions }

		let kept = extensions.filter { extensionURL in
			let candidates = [
				extensionURL.lastPathComponent.lowercased(),
				extensionURL.deletingPathExtension().lastPathComponent.lowercased(),
				(Bundle(url: extensionURL)?.bundleIdentifier ?? "").lowercased()
			]
			return candidates.contains { targets.contains($0) }
		}
		let excluded = extensions.filter { !kept.contains($0) }
		if !excluded.isEmpty {
			_log("擴充功能注入（\(reason)）：extensionTargets 名單外略過 \(excluded.map { $0.lastPathComponent }.joined(separator: "、"))")
		}
		return kept
	}

	private func _injectIntoAllExtensions(dylibNames: [String], reason: String) {
		let extensions = _filteredExtensions(_discoverAppExtensions(), reason: reason)

		guard !extensions.isEmpty else {
			_log("擴充功能注入（\(reason)）：沒有符合的擴充功能，略過")
			return
		}

		_log("擴充功能注入（\(reason)）：注入 \(extensions.count) 個擴充功能（\(extensions.map { $0.lastPathComponent }.joined(separator: "、"))）")
		for extensionURL in extensions {
			for dylibName in dylibNames {
				_injectIntoExtension(extensionURL: extensionURL, dylibName: dylibName)
			}
		}
	}

	// deb filter plist 配對：把 dylib 注入 bundle ID 配到的擴充功能
	// （仍尊重 extensionTargets 名單）
	private func _injectFilterMatchedExtensions() {
		guard !_filterExtensionInjections.isEmpty else { return }

		let extensions = _filteredExtensions(_discoverAppExtensions(), reason: "filter 配對")
		for injection in _filterExtensionInjections {
			let matched = extensions.filter { extensionURL in
				guard let bundleID = Bundle(url: extensionURL)?.bundleIdentifier else { return false }
				return injection.bundleIDs.contains(bundleID)
			}
			if matched.isEmpty {
				_log("filter 配對：\(injection.dylibName) 配到的擴充功能不在注入名單或 App 內找不到，未注入擴充功能")
				continue
			}
			for extensionURL in matched {
				_log("filter 配對：\(injection.dylibName) 注入擴充功能 \(extensionURL.lastPathComponent)")
				_injectIntoExtension(extensionURL: extensionURL, dylibName: injection.dylibName)
			}
		}
	}

	private func _injectIntoExtension(extensionURL: URL, dylibName: String) {
		let key = "\(extensionURL.lastPathComponent)/\(dylibName)"
		guard !_extensionInjectedKeys.contains(key) else { return }
		_extensionInjectedKeys.insert(key)

		guard
			let extensionExecutable = Bundle(url: extensionURL)?.executableURL
		else {
			_log("提醒：略過擴充功能 \(extensionURL.lastPathComponent)，讀不到它的執行檔")
			return
		}

		// 固定路徑：dylib 在主 App 的 Frameworks/，擴充功能在 PlugIns/ 或 Extensions/ 下一層
		let injectPath = "@executable_path/../../Frameworks/\(dylibName)"

		do {
			let existing = try _parseMachO(at: extensionExecutable)
			if existing.loadPaths.contains(injectPath) {
				_log("擴充功能注入：\(extensionURL.lastPathComponent) 已有 \(dylibName) 的 load command，跳過")
				return
			}
		} catch {
			_log("提醒：略過擴充功能 \(extensionURL.lastPathComponent)，它的執行檔 Mach-O 無法解析")
			return
		}

		if Zsign.injectDyLib(appExecutable: extensionExecutable.path, with: injectPath) {
			_log("擴充功能注入：\(dylibName) 已加入 \(extensionURL.lastPathComponent) 的 load command")
		} else {
			_log("提醒：\(dylibName) 注入擴充功能 \(extensionURL.lastPathComponent) 失敗（主程式注入不受影響）")
		}
	}

	// MARK: - 結合功能（依賴框架／依賴編輯／清理／rpath）

	// 依賴框架注入：把本次注入 dylib 的 load command 加到指定 framework 執行檔。
	// 路徑選擇：framework 執行檔在 Frameworks/<Name>.framework/<Name>，dylib 在
	// Frameworks/<dylib>，兩者相對位置固定，用 @loader_path/../<dylib> 最正確
	// （@loader_path 是載入者所在目錄，不受主程式／擴充功能 process 影響；
	// @executable_path 在擴充功能 process 會指向 appex 目錄而失效）。
	// 目標是 Frameworks/ 下的單一 dylib 檔時用 @loader_path/<dylib>。
	private func _injectIntoDependencyFrameworks() throws {
		let targets = _options.dependencyFrameworkTargets
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
		guard !targets.isEmpty else { return }
		guard !_allInjectedDylibNames.isEmpty else {
			_log("依賴框架注入：本次沒有注入 dylib，略過（目標：\(targets.joined(separator: "、"))）")
			return
		}

		let frameworksURL = _app.appendingPathComponent("Frameworks")
		for target in targets {
			let frameworkURL = frameworksURL.appendingPathComponent(
				target.lowercased().hasSuffix(".framework") ? target : "\(target).framework"
			)
			let plainFileURL = frameworksURL.appendingPathComponent(target)

			let targetExecutableURL: URL
			let loadPathPrefix: String
			if _fileManager.fileExists(atPath: frameworkURL.path),
			   let executable = Bundle(url: frameworkURL)?.executableURL {
				targetExecutableURL = executable
				loadPathPrefix = "@loader_path/../"
			} else if _fileManager.fileExists(atPath: plainFileURL.path), !plainFileURL.hasDirectoryPath {
				targetExecutableURL = plainFileURL
				loadPathPrefix = "@loader_path/"
			} else {
				_log("提醒：依賴框架注入找不到目標 \(target)（Frameworks/ 內沒有 \(frameworkURL.lastPathComponent) 或同名檔案），略過")
				continue
			}

			for dylibName in _allInjectedDylibNames {
				if dylibName == targetExecutableURL.lastPathComponent {
					_log("依賴框架注入：略過 \(dylibName) 注入自己（目標 \(target)）")
					continue
				}
				let loadPath = "\(loadPathPrefix)\(dylibName)"
				let existing = try _parseMachO(at: targetExecutableURL)
				if existing.loadPaths.contains(loadPath) {
					_log("依賴框架注入：\(target) 已有 \(dylibName) 的 load command，跳過")
					continue
				}
				guard Zsign.injectDyLib(appExecutable: targetExecutableURL.path, with: loadPath) else {
					throw TweakHandlerError.injectionFailed("\(dylibName) -> 依賴框架 \(target)")
				}
				_log("依賴框架注入：\(dylibName) 已加入 \(target) 執行檔 load command（\(loadPath)）")
				_dependencyLoads.removeAll {
					$0.targetExecutableURL == targetExecutableURL && $0.loadPath == loadPath
				}
				_dependencyLoads.append(_DependencyLoad(
					targetExecutableURL: targetExecutableURL,
					loadPath: loadPath,
					displayName: "\(target) <- \(dylibName)"
				))
			}
		}
	}

	// 依賴編輯：主執行檔路徑改寫（dependencyPathEdits）、新增 load path
	// （dependencyAdditions）、全域舊 Substrate 路徑重寫（substrateRewriteAll）
	private func _applyDependencyEdits() throws {
		guard let appExecutable = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile("App 主執行檔")
		}

		for (oldPath, newPath) in _options.dependencyPathEdits.sorted(by: { $0.key < $1.key }) {
			let current = try _parseMachO(at: appExecutable)
			guard current.loadPaths.contains(oldPath) else {
				_log("提醒：依賴路徑編輯找不到主執行檔 load path \(oldPath)，略過（未改成 \(newPath)）")
				continue
			}
			guard Zsign.changeDylibPath(appExecutable: appExecutable.path, for: oldPath, with: newPath) else {
				throw TweakHandlerError.injectionFailed("依賴路徑編輯 \(oldPath) -> \(newPath)（新路徑可能比舊路徑長，原地改寫放不下）")
			}
			_log("依賴路徑編輯：主執行檔 \(oldPath) -> \(newPath)")
		}

		for loadPath in _options.dependencyAdditions {
			let trimmed = loadPath.trimmingCharacters(in: .whitespaces)
			guard !trimmed.isEmpty else { continue }
			let current = try _parseMachO(at: appExecutable)
			if current.loadPaths.contains(trimmed) {
				_log("依賴新增：主執行檔已有 load path \(trimmed)，跳過")
				continue
			}
			guard Zsign.injectDyLib(appExecutable: appExecutable.path, with: trimmed) else {
				throw TweakHandlerError.injectionFailed("依賴新增 \(trimmed)")
			}
			_log("依賴新增：主執行檔已加入 load path \(trimmed)")
		}

		if _options.substrateRewriteAll {
			_rewriteSubstratePathsEverywhere(mainExecutable: appExecutable)
		}
	}

	// 全域重寫舊 Substrate 路徑：主執行檔＋本次注入檔＋App Frameworks/ 內
	// 所有 framework 執行檔與 dylib；解析失敗的既有檔案只提醒不擋簽名
	private func _rewriteSubstratePathsEverywhere(mainExecutable: URL) {
		var candidates: [(url: URL, displayName: String)] = [
			(mainExecutable, "主執行檔")
		]
		for load in _injectedLoads + _injectedStandaloneFiles {
			candidates.append((load.fileURL, load.displayName))
		}
		for appexURL in _injectedAppex {
			if let executable = Bundle(url: appexURL)?.executableURL {
				candidates.append((executable, appexURL.lastPathComponent))
			}
		}

		let frameworksURL = _app.appendingPathComponent("Frameworks")
		if let contents = try? _fileManager.contentsOfDirectory(
			at: frameworksURL,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		) {
			for fileURL in contents {
				if fileURL.pathExtension.lowercased() == "framework", fileURL.hasDirectoryPath,
				   let executable = Bundle(url: fileURL)?.executableURL {
					candidates.append((executable, fileURL.lastPathComponent))
				} else if fileURL.pathExtension.lowercased() == "dylib", !fileURL.hasDirectoryPath {
					candidates.append((fileURL, fileURL.lastPathComponent))
				}
			}
		}

		var seenPaths: Set<String> = []
		var rewrittenCount = 0
		for candidate in candidates where !seenPaths.contains(candidate.url.path) {
			seenPaths.insert(candidate.url.path)
			guard let info = try? _parseMachO(at: candidate.url) else {
				_log("提醒：全域 Substrate 重寫略過 \(candidate.displayName)，Mach-O 無法解析")
				continue
			}
			for oldPath in Self._oldSubstratePaths where info.loadPaths.contains(oldPath) {
				if Zsign.changeDylibPath(
					appExecutable: candidate.url.path,
					for: oldPath,
					with: Self._newSubstratePath
				) {
					rewrittenCount += 1
					_log("全域 Substrate 重寫：\(candidate.displayName) 的 \(oldPath) -> \(Self._newSubstratePath)")
				} else {
					_log("提醒：全域 Substrate 重寫 \(candidate.displayName) 失敗（\(oldPath)）")
				}
			}
		}
		_log("全域 Substrate 重寫：完成，共重寫 \(rewrittenCount) 處")
	}

	// MARK: - 依賴自動判斷（LCSign 式全自動）

	/// 本次注入的全部 Mach-O 執行檔（dylib／framework／只進擴充的／appex）
	private func _injectedExecutables() -> [(url: URL, displayName: String)] {
		var result: [(url: URL, displayName: String)] = []
		var seen: Set<String> = []
		for load in _injectedLoads + _injectedStandaloneFiles where !seen.contains(load.fileURL.path) {
			seen.insert(load.fileURL.path)
			result.append((load.fileURL, load.displayName))
		}
		for appexURL in _injectedAppex {
			if let executable = Bundle(url: appexURL)?.executableURL, !seen.contains(executable.path) {
				seen.insert(executable.path)
				result.append((executable, appexURL.lastPathComponent))
			}
		}
		return result
	}

	/// deb 內 framework：掃描已注入插件的依賴，被依賴（@rpath／絕對路徑指向它）
	/// 才自動注入；沒被依賴就不注入（維持只取 dylib＋.bundle 的預設）。
	private func _autoInjectNeededDebFrameworks() async throws {
		guard !_debFrameworkCandidates.isEmpty else { return }

		var dependencyPaths: [String] = []
		for executable in _injectedExecutables() {
			if let info = try? _parseMachO(at: executable.url) {
				dependencyPaths.append(contentsOf: info.loadPaths)
			}
		}

		for candidate in _debFrameworkCandidates {
			let frameworkName = candidate.url.lastPathComponent
			let needed = dependencyPaths.contains { $0.contains("/\(frameworkName)/") || $0.hasSuffix("/\(frameworkName)") }
			if needed {
				_log("依賴自動判斷：插件依賴 deb 內的 \(frameworkName)，自動注入（來源：\(candidate.sourceName)）")
				try await _handleFramework(at: candidate.url, sourceName: candidate.sourceName)
			} else {
				_log("依賴自動判斷：沒有插件依賴 deb 內的 \(frameworkName)，不注入")
			}
		}
		_debFrameworkCandidates.removeAll()
	}

	/// 掃描每個插件的 Mach-O 依賴並自動處理：
	/// - 系統依賴（/usr/lib、/System）：不需要寫，略過
	/// - 舊 Substrate／/Library/Frameworks 絕對路徑：App 內有對應 framework 就改 @rpath
	/// - @rpath／@executable_path 依賴：檔案在 App 內、主執行檔還沒載入它
	///   → 自動把依賴 load command 寫入主執行檔；已載入就不重複寫
	/// - App 內找不到的依賴：日誌警告，不假裝處理
	private func _autoResolveDependencies() throws {
		let executables = _injectedExecutables()
		guard !executables.isEmpty else { return }
		guard let appExecutable = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile("App 主執行檔")
		}

		_log("依賴自動判斷：掃描 \(executables.count) 個插件的 Mach-O 依賴…")
		var writtenCount = 0
		var skippedCount = 0
		var missingCount = 0

		for executable in executables {
			guard let info = try? _parseMachO(at: executable.url) else {
				_log("依賴自動判斷：\(executable.displayName) Mach-O 無法解析，略過依賴掃描")
				continue
			}

			for dependency in info.loadPaths {
				// 系統依賴不需要寫
				if dependency.hasPrefix("/usr/lib/") || dependency.hasPrefix("/System/") {
					skippedCount += 1
					continue
				}
				// 插件自己的 install name 不是依賴
				if dependency.hasSuffix("/\(executable.url.lastPathComponent)")
					&& (dependency.hasPrefix("@rpath/") || dependency.hasPrefix("@executable_path/")) {
					continue
				}

				// 舊絕對路徑（Substrate 已在注入時處理；這裡處理其他 /Library/Frameworks）
				if dependency.hasPrefix("/Library/Frameworks/") || dependency.hasPrefix("/var/jb/Library/Frameworks/") {
					let relative = dependency
						.replacingOccurrences(of: "/var/jb/Library/Frameworks/", with: "")
						.replacingOccurrences(of: "/Library/Frameworks/", with: "")
					let inApp = _app.appendingPathComponent("Frameworks").appendingPathComponent(relative)
					if _fileManager.fileExists(atPath: inApp.path) {
						let newPath = "@rpath/\(relative)"
						if Zsign.changeDylibPath(appExecutable: executable.url.path, for: dependency, with: newPath) {
							writtenCount += 1
							_log("依賴自動判斷：\(executable.displayName) 依賴 \(dependency)，App 內有對應檔案，已改為 \(newPath)")
						} else {
							missingCount += 1
							_log("警告：\(executable.displayName) 依賴路徑 \(dependency) 改寫失敗，開啟時可能閃退")
						}
					} else {
						missingCount += 1
						_log("警告：\(executable.displayName) 依賴 \(dependency)，App 內找不到對應檔案，開啟時可能閃退")
					}
					continue
				}

				// @rpath／@executable_path／@loader_path：解析 App 內實際檔案
				let resolved = _resolveDependencyInApp(dependency, loaderURL: executable.url)
				guard let resolved else {
					if dependency.hasPrefix("@") {
						missingCount += 1
						_log("警告：\(executable.displayName) 依賴 \(dependency)，App 內找不到，開啟時可能閃退")
					}
					continue
				}

				// 依賴檔案在 App 內：主執行檔已載入就不重複寫，沒載入就自動寫入
				let mainInfo = try _parseMachO(at: appExecutable)
				let dependencyName = resolved.lastPathComponent
				let alreadyLoaded = mainInfo.loadPaths.contains {
					$0.hasSuffix("/\(dependencyName)") || $0 == dependency
				}
				if alreadyLoaded {
					skippedCount += 1
					_log("依賴自動判斷：\(executable.displayName) 依賴 \(dependencyName)，主執行檔已載入，不需要重複寫")
					continue
				}

				let relativeToApp = resolved.path.replacingOccurrences(of: _app.path + "/", with: "")
				let loadPath = "@executable_path/\(relativeToApp)"
				guard Zsign.injectDyLib(appExecutable: appExecutable.path, with: loadPath) else {
					throw TweakHandlerError.injectionFailed("依賴 \(dependencyName)（\(executable.displayName) 需要）")
				}
				writtenCount += 1
				_log("依賴自動判斷：\(executable.displayName) 依賴 \(dependencyName)，已自動寫入主執行檔 load command（\(loadPath)）")
			}
		}

		_log("依賴自動判斷完成：自動寫入 \(writtenCount) 處、不需要寫 \(skippedCount) 處\(missingCount > 0 ? "、找不到依賴 \(missingCount) 處（見上方警告）" : "")")
	}

	/// 把 @rpath／@executable_path／@loader_path 依賴解析成 App 內實際檔案；
	/// @rpath 依序找 Frameworks/ 與 App 根目錄。找不到回 nil。
	private func _resolveDependencyInApp(_ dependency: String, loaderURL: URL) -> URL? {
		let candidates: [URL]
		if dependency.hasPrefix("@rpath/") {
			let relative = String(dependency.dropFirst("@rpath/".count))
			candidates = [
				_app.appendingPathComponent("Frameworks").appendingPathComponent(relative),
				_app.appendingPathComponent(relative)
			]
		} else if dependency.hasPrefix("@executable_path/") {
			let relative = String(dependency.dropFirst("@executable_path/".count))
			candidates = [_app.appendingPathComponent(relative)]
		} else if dependency.hasPrefix("@loader_path/") {
			let relative = String(dependency.dropFirst("@loader_path/".count))
			candidates = [loaderURL.deletingLastPathComponent().appendingPathComponent(relative)]
		} else {
			return nil
		}
		return candidates.first { _fileManager.fileExists(atPath: $0.path) }
	}

	// 清理根目錄與 Frameworks/ 同名重複的 dylib 殘留；
	// 主執行檔仍以 @executable_path/<name> 引用根目錄那份時保留並提醒
	private func _cleanupRootDylibs() {
		guard _options.cleanupRootDylibs else { return }

		let frameworksURL = _app.appendingPathComponent("Frameworks")
		guard let rootContents = try? _fileManager.contentsOfDirectory(
			at: _app,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		) else {
			return
		}

		let mainLoadPaths = (Bundle(url: _app)?.executableURL)
			.flatMap { try? _parseMachO(at: $0) }?.loadPaths ?? []

		for fileURL in rootContents
		where fileURL.pathExtension.lowercased() == "dylib" && !fileURL.hasDirectoryPath {
			let name = fileURL.lastPathComponent
			let frameworksCopy = frameworksURL.appendingPathComponent(name)
			guard _fileManager.fileExists(atPath: frameworksCopy.path) else { continue }

			if mainLoadPaths.contains("@executable_path/\(name)") {
				_log("提醒：根目錄 \(name) 與 Frameworks/ 重複，但主執行檔 load command 仍指向根目錄那份，保留不刪")
				continue
			}
			do {
				try _fileManager.removeItem(at: fileURL)
				_log("清理：刪除 App 根目錄與 Frameworks/ 重複的 \(name) 殘留")
			} catch {
				_log("提醒：清理根目錄 \(name) 失敗：\(error.localizedDescription)")
			}
		}
	}

	// rpath 檢查：列出主執行檔 LC_RPATH；缺 @executable_path/Frameworks 時警告。
	// zsign 沒有新增 rpath 的 API，無法自動補上，不假裝已處理——
	// 本次注入的 load command 用 @executable_path，不受影響；
	// 受影響的是 tweak 以 @rpath 相依其他檔案的情況。
	private func _checkRpath() {
		guard _options.ensureRpath else { return }
		guard let appExecutable = Bundle(url: _app)?.executableURL,
			  let info = try? _parseMachO(at: appExecutable) else {
			_log("提醒：rpath 檢查無法解析主執行檔，略過")
			return
		}

		if info.rpaths.isEmpty {
			_log("rpath 檢查：主執行檔沒有任何 LC_RPATH")
		} else {
			_log("rpath 檢查：主執行檔 LC_RPATH 共 \(info.rpaths.count) 個（\(info.rpaths.joined(separator: "、"))）")
		}

		if info.rpaths.contains("@executable_path/Frameworks") {
			_log("rpath 檢查：已有 @executable_path/Frameworks，正常")
		} else {
			_log("警告：主執行檔 rpath 缺 @executable_path/Frameworks；zsign 無新增 rpath 的 API，無法自動補上（本次注入用 @executable_path 不受影響，tweak 以 @rpath 相依其他檔案時可能找不到）")
		}
	}

	// MARK: - 完整性檢查（唯讀，不改任何檔案）

	/// 驗證主執行檔 header 可解析、注入的 load command 與檔案都存在、權限 755。
	/// SigningHandler 會在注入後與移除舊連結（disinject）後各呼叫一次。
	func verifyInjectionIntegrity(stage: String) throws {
		_log("完整性檢查（\(stage)）：開始驗證主執行檔 Mach-O 與注入連結…")

		guard let appExecutable = Bundle(url: _app)?.executableURL else {
			throw TweakHandlerError.missingFile("App 主執行檔")
		}

		let mainInfo = try _parseMachO(at: appExecutable)
		_log("完整性檢查（\(stage)）：主執行檔 header 可解析（\(mainInfo.sliceCount) 個切片、\(mainInfo.loadCommandCount) 個 load command）")
		_log("完整性檢查（\(stage)）：主執行檔 LC_RPATH \(mainInfo.rpaths.isEmpty ? "無" : mainInfo.rpaths.joined(separator: "、"))")

		for load in _injectedLoads {
			guard _fileManager.fileExists(atPath: load.fileURL.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(load.displayName) 不存在於 App 內（load command 指向 \(load.loadPath)）")
			}
			guard mainInfo.loadPaths.contains(load.loadPath) else {
				throw TweakHandlerError.integrityCheckFailed("主執行檔 load command 找不到 \(load.loadPath)，\(load.displayName) 不會被載入")
			}
			_ = try _parseMachO(at: load.fileURL)

			let permissions = (try? _fileManager.attributesOfItem(atPath: load.fileURL.path))?[.posixPermissions] as? NSNumber
			guard let permissions, permissions.intValue & 0o777 == 0o755 else {
				throw TweakHandlerError.integrityCheckFailed("\(load.displayName) 權限不是 755")
			}
			_log("完整性檢查（\(stage)）：✓ \(load.displayName) 存在、load command 已連結、權限 755")
		}

		for bundleURL in _injectedBundles {
			guard _fileManager.fileExists(atPath: bundleURL.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(bundleURL.lastPathComponent) 不存在於 App 內")
			}
			_log("完整性檢查（\(stage)）：✓ \(bundleURL.lastPathComponent) 存在")
		}

		// framework 注入檔案存在＋執行檔 755
		for frameworkURL in _injectedFrameworks {
			guard _fileManager.fileExists(atPath: frameworkURL.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(frameworkURL.lastPathComponent) 不存在於 Frameworks/ 內")
			}
			guard let executable = Bundle(url: frameworkURL)?.executableURL,
				  _fileManager.fileExists(atPath: executable.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(frameworkURL.lastPathComponent) 的執行檔不存在")
			}
			_ = try _parseMachO(at: executable)
			let permissions = (try? _fileManager.attributesOfItem(atPath: executable.path))?[.posixPermissions] as? NSNumber
			guard let permissions, permissions.intValue & 0o777 == 0o755 else {
				throw TweakHandlerError.integrityCheckFailed("\(frameworkURL.lastPathComponent) 執行檔權限不是 755")
			}
			_log("完整性檢查（\(stage)）：✓ \(frameworkURL.lastPathComponent) 存在、執行檔權限 755")
		}

		// appex 注入檔案存在（PlugIns/）＋執行檔 755
		for appexURL in _injectedAppex {
			guard _fileManager.fileExists(atPath: appexURL.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(appexURL.lastPathComponent) 不存在於 PlugIns/ 內")
			}
			guard let executable = Bundle(url: appexURL)?.executableURL,
				  _fileManager.fileExists(atPath: executable.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(appexURL.lastPathComponent) 的執行檔不存在")
			}
			_ = try _parseMachO(at: executable)
			let permissions = (try? _fileManager.attributesOfItem(atPath: executable.path))?[.posixPermissions] as? NSNumber
			guard let permissions, permissions.intValue & 0o777 == 0o755 else {
				throw TweakHandlerError.integrityCheckFailed("\(appexURL.lastPathComponent) 執行檔權限不是 755")
			}
			_log("完整性檢查（\(stage)）：✓ \(appexURL.lastPathComponent) 存在於 PlugIns/、執行檔權限 755")
		}

		// 只注入擴充功能的 dylib（filter 配對）：驗存在＋755，不要求主執行檔 load command
		for load in _injectedStandaloneFiles {
			guard _fileManager.fileExists(atPath: load.fileURL.path) else {
				throw TweakHandlerError.integrityCheckFailed("\(load.displayName) 不存在於 App 內")
			}
			_ = try _parseMachO(at: load.fileURL)
			let permissions = (try? _fileManager.attributesOfItem(atPath: load.fileURL.path))?[.posixPermissions] as? NSNumber
			guard let permissions, permissions.intValue & 0o777 == 0o755 else {
				throw TweakHandlerError.integrityCheckFailed("\(load.displayName) 權限不是 755")
			}
			_log("完整性檢查（\(stage)）：✓ \(load.displayName) 存在、權限 755（只注入擴充功能）")
		}

		// 依賴框架注入：load command 確實加進目標 framework 執行檔
		for dependency in _dependencyLoads {
			let targetInfo = try _parseMachO(at: dependency.targetExecutableURL)
			guard targetInfo.loadPaths.contains(dependency.loadPath) else {
				throw TweakHandlerError.integrityCheckFailed("依賴框架注入 \(dependency.displayName) 的 load command 不存在（\(dependency.loadPath)）")
			}
			_log("完整性檢查（\(stage)）：✓ 依賴框架注入 \(dependency.displayName) load command 已連結")
		}

		// 主執行檔既有的 @executable_path 連結指向不存在的檔案：不是本次注入造成，
		// 只提醒不擋簽名（zxPluginsInject 缺檔特別標出來，RyukGram 會載入失敗）
		let injectedPaths = Set(_injectedLoads.map { $0.loadPath })
		for loadPath in mainInfo.loadPaths where loadPath.hasPrefix("@executable_path/") && !injectedPaths.contains(loadPath) {
			let relativePath = String(loadPath.dropFirst("@executable_path/".count))
			let resolvedURL = _app.appendingPathComponent(relativePath)
			if !_fileManager.fileExists(atPath: resolvedURL.path) {
				if Self._isZXFileName(loadPath) {
					_log("提醒：主執行檔 load command 指向 zxPluginsInject 但 App 內找不到該檔案，RyukGram 可能無法載入；請自備 zxPluginsInject 檔案一併注入")
				} else {
					_log("提醒：主執行檔既有 load command 指向不存在的檔案 \(loadPath)（非本次注入造成，未阻擋簽名）")
				}
			}
		}

		// 注入 dylib 的相依連結在 App 內找不到：deb 其他檔案依預設沒放進來，
		// 可能是缺依賴，只提醒（@rpath 實際解析還受 rpath 設定影響，不擋簽名）
		for load in _injectedLoads {
			guard let info = try? _parseMachO(at: load.fileURL) else { continue }
			for dependency in info.loadPaths {
				if dependency.hasPrefix("@rpath/") {
					let relativePath = String(dependency.dropFirst("@rpath/".count))
					let inFrameworks = _app.appendingPathComponent("Frameworks").appendingPathComponent(relativePath)
					let inRoot = _app.appendingPathComponent(relativePath)
					if !_fileManager.fileExists(atPath: inFrameworks.path) && !_fileManager.fileExists(atPath: inRoot.path) {
						_log("提醒：\(load.displayName) 相依的 \(dependency) 在 App 內找不到，開啟時可能閃退")
					}
				} else if dependency.hasPrefix("@executable_path/") {
					let relativePath = String(dependency.dropFirst("@executable_path/".count))
					if !_fileManager.fileExists(atPath: _app.appendingPathComponent(relativePath).path) {
						_log("提醒：\(load.displayName) 相依的 \(dependency) 在 App 內找不到，開啟時可能閃退")
					}
				} else if dependency.hasPrefix("/Library/Frameworks/CydiaSubstrate") {
					_log("提醒：\(load.displayName) 仍硬連結舊 Substrate 路徑 \(dependency)，可能無法載入")
				}
			}
		}

		_log("完整性檢查（\(stage)）：全部通過")
	}
}

// MARK: - deb 內檔案定位
extension TweakHandler {
	private func _searchForBundles(in directory: URL) throws -> [URL] {
		var results: [URL] = []
		let contents = try _fileManager.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		)

		for fileURL in contents where !_isSymlink(fileURL) && fileURL.hasDirectoryPath {
			if fileURL.pathExtension.lowercased() == "bundle" {
				results.append(fileURL)
			} else {
				results.append(contentsOf: try _searchForBundles(in: fileURL))
			}
		}

		return results
	}

	private func _locateFrameworkDirectories(in directory: URL) throws -> [URL] {
		let contents = try _fileManager.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		)

		return contents.filter { url in
			!_isSymlink(url)
				&& url.pathExtension.lowercased() == "framework"
				&& url.hasDirectoryPath
		}
	}
}

// MARK: - Mach-O 唯讀解析（header＋load commands，不載入整個檔案）
extension TweakHandler {
	private struct _MachOInfo {
		var sliceCount: Int
		var loadCommandCount: Int
		var loadPaths: [String]
		var rpaths: [String]
	}

	// thin（32/64、大小端）＋fat（32/64、大小端）的 magic bytes
	// （extension 不能放 stored property，用 computed）
	private static var _machOMagics: Set<[UInt8]> { [
		[0xFE, 0xED, 0xFA, 0xCE], [0xCE, 0xFA, 0xED, 0xFE],
		[0xFE, 0xED, 0xFA, 0xCF], [0xCF, 0xFA, 0xED, 0xFE],
		[0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA],
		[0xCA, 0xFE, 0xBA, 0xBF], [0xBF, 0xBA, 0xFE, 0xCA]
	] }

	private func _parseMachO(at url: URL) throws -> _MachOInfo {
		let displayName = url.lastPathComponent

		guard let handle = try? FileHandle(forReadingFrom: url) else {
			throw TweakHandlerError.machOUnreadable("\(displayName)：無法開啟檔案")
		}
		defer { try? handle.close() }

		let fileSize: UInt64
		do {
			fileSize = try handle.seekToEnd()
		} catch {
			throw TweakHandlerError.machOUnreadable("\(displayName)：無法讀取檔案大小")
		}

		func readBytes(at offset: UInt64, count: Int) throws -> [UInt8] {
			guard offset + UInt64(count) <= fileSize else {
				throw TweakHandlerError.machOUnreadable("\(displayName)：檔案不完整（讀取超出檔案範圍）")
			}
			do {
				try handle.seek(toOffset: offset)
				guard let data = try handle.read(upToCount: count), data.count == count else {
					throw TweakHandlerError.machOUnreadable("\(displayName)：讀取失敗")
				}
				return [UInt8](data)
			} catch let error as TweakHandlerError {
				throw error
			} catch {
				throw TweakHandlerError.machOUnreadable("\(displayName)：讀取失敗（\(error.localizedDescription)）")
			}
		}

		func u32(_ bytes: [UInt8], at offset: Int, bigEndian: Bool) -> UInt32 {
			let value = UInt32(bytes[offset]) << 24
				| UInt32(bytes[offset + 1]) << 16
				| UInt32(bytes[offset + 2]) << 8
				| UInt32(bytes[offset + 3])
			return bigEndian ? value : value.byteSwapped
		}

		func u64(_ bytes: [UInt8], at offset: Int, bigEndian: Bool) -> UInt64 {
			var value: UInt64 = 0
			for index in 0..<8 {
				value = (value << 8) | UInt64(bytes[offset + index])
			}
			return bigEndian ? value : value.byteSwapped
		}

		guard fileSize >= 4 else {
			throw TweakHandlerError.machOUnreadable("\(displayName)：檔案太小，不是 Mach-O")
		}
		let magic = try readBytes(at: 0, count: 4)

		// 找出所有 slice 的起始 offset（thin 只有一個）
		var sliceOffsets: [UInt64] = []
		if magic == [0xCA, 0xFE, 0xBA, 0xBE] || magic == [0xBE, 0xBA, 0xFE, 0xCA]
			|| magic == [0xCA, 0xFE, 0xBA, 0xBF] || magic == [0xBF, 0xBA, 0xFE, 0xCA] {
			let isFat64 = magic[3] == 0xBF || magic[0] == 0xBF
			let bigEndian = magic[0] == 0xCA
			let header = try readBytes(at: 0, count: 8)
			let archCount = u32(header, at: 4, bigEndian: bigEndian)
			guard archCount >= 1 && archCount <= 16 else {
				throw TweakHandlerError.machOUnreadable("\(displayName)：fat header 切片數異常（\(archCount)）")
			}
			let entrySize = isFat64 ? 32 : 20
			let entries = try readBytes(at: 8, count: entrySize * Int(archCount))
			for index in 0..<Int(archCount) {
				let base = index * entrySize
				let offset = isFat64
					? u64(entries, at: base + 8, bigEndian: bigEndian)
					: UInt64(u32(entries, at: base + 8, bigEndian: bigEndian))
				sliceOffsets.append(offset)
			}
		} else if Self._machOMagics.contains(magic) {
			sliceOffsets = [0]
		} else {
			throw TweakHandlerError.machOUnreadable("\(displayName)：不是 Mach-O 檔案（magic 不符）")
		}

		// 會帶 dylib 路徑的 load command 類型
		let dylibCommands: Set<UInt32> = [
			0xC,        // LC_LOAD_DYLIB
			0x8000_0018, // LC_LOAD_WEAK_DYLIB
			0x1F,       // LC_REEXPORT_DYLIB
			0x20,       // LC_LAZY_LOAD_DYLIB
			0x23        // LC_LOAD_UPWARD_DYLIB
		]

		var info = _MachOInfo(sliceCount: 0, loadCommandCount: 0, loadPaths: [], rpaths: [])

		for sliceOffset in sliceOffsets {
			let sliceMagic = try readBytes(at: sliceOffset, count: 4)
			let is64Bit: Bool
			let bigEndian: Bool
			switch sliceMagic {
			case [0xCF, 0xFA, 0xED, 0xFE]: is64Bit = true; bigEndian = false
			case [0xFE, 0xED, 0xFA, 0xCF]: is64Bit = true; bigEndian = true
			case [0xCE, 0xFA, 0xED, 0xFE]: is64Bit = false; bigEndian = false
			case [0xFE, 0xED, 0xFA, 0xCE]: is64Bit = false; bigEndian = true
			default:
				throw TweakHandlerError.machOUnreadable("\(displayName)：切片 header 不是 Mach-O")
			}

			let headerSize = is64Bit ? 32 : 28
			let header = try readBytes(at: sliceOffset, count: headerSize)
			let commandCount = u32(header, at: 16, bigEndian: bigEndian)
			let commandsSize = u32(header, at: 20, bigEndian: bigEndian)
			guard commandCount <= 512, commandsSize <= 1_048_576 else {
				throw TweakHandlerError.machOUnreadable("\(displayName)：load command 數量或大小異常")
			}

			let commands = try readBytes(
				at: sliceOffset + UInt64(headerSize),
				count: Int(commandsSize)
			)

			var cursor = 0
			for _ in 0..<commandCount {
				guard cursor + 8 <= commands.count else {
					throw TweakHandlerError.machOUnreadable("\(displayName)：load command 超出 header 範圍")
				}
				let command = u32(commands, at: cursor, bigEndian: bigEndian)
				let commandSize = Int(u32(commands, at: cursor + 4, bigEndian: bigEndian))
				guard commandSize >= 8, cursor + commandSize <= commands.count else {
					throw TweakHandlerError.machOUnreadable("\(displayName)：load command 大小異常")
				}

				if dylibCommands.contains(command) {
					guard commandSize >= 24 else {
						throw TweakHandlerError.machOUnreadable("\(displayName)：dylib load command 太短")
					}
					let nameOffset = Int(u32(commands, at: cursor + 8, bigEndian: bigEndian))
					guard nameOffset >= 0, nameOffset < commandSize else {
						throw TweakHandlerError.machOUnreadable("\(displayName)：dylib 路徑偏移異常")
					}
					let nameBytes = commands[(cursor + nameOffset)..<(cursor + commandSize)]
						.prefix { $0 != 0 }
					if let path = String(bytes: Array(nameBytes), encoding: .utf8), !path.isEmpty {
						if !info.loadPaths.contains(path) {
							info.loadPaths.append(path)
						}
					}
				} else if command == 0x8000_001C {
					// LC_RPATH：rpath_command { cmd, cmdsize, path offset }，共 12 bytes header
					guard commandSize >= 12 else {
						throw TweakHandlerError.machOUnreadable("\(displayName)：LC_RPATH 太短")
					}
					let pathOffset = Int(u32(commands, at: cursor + 8, bigEndian: bigEndian))
					guard pathOffset >= 0, pathOffset < commandSize else {
						throw TweakHandlerError.machOUnreadable("\(displayName)：LC_RPATH 路徑偏移異常")
					}
					let pathBytes = commands[(cursor + pathOffset)..<(cursor + commandSize)]
						.prefix { $0 != 0 }
					if let path = String(bytes: Array(pathBytes), encoding: .utf8), !path.isEmpty {
						if !info.rpaths.contains(path) {
							info.rpaths.append(path)
						}
					}
				}

				cursor += commandSize
			}
			guard cursor == commands.count else {
				throw TweakHandlerError.machOUnreadable("\(displayName)：load commands 與 header 宣告大小不符")
			}

			info.sliceCount += 1
			info.loadCommandCount += Int(commandCount)
		}

		guard info.sliceCount > 0 else {
			throw TweakHandlerError.machOUnreadable("\(displayName)：找不到可解析的 Mach-O 切片")
		}
		return info
	}
}

enum TweakHandlerError: Error, LocalizedError {
	case unsupportedFileExtension(String)
	case decompressionFailed(String)
	case missingFile(String)
	case noAccess
	/// deb／zip 內找不到可注入的 dylib／.bundle／.framework／.appex
	case noInjectableContent(String)
	/// zsign 加 load command 失敗
	case injectionFailed(String)
	/// 注入後完整性檢查失敗（附原因）
	case integrityCheckFailed(String)
	/// Mach-O header 無法解析（附原因）
	case machOUnreadable(String)
	/// 設定權限 755 失敗
	case permissionFailed(String)
}

extension TweakHandlerError {
	var errorDescription: String? {
		switch self {
		case .unsupportedFileExtension(let name):
			return "注入檔案格式不支援：\(name)"
		case .decompressionFailed(let name):
			return "注入檔案解壓失敗：\(name)"
		case .missingFile(let name):
			return "找不到注入需要的檔案：\(name)"
		case .noAccess:
			return "無法存取注入檔案"
		case .noInjectableContent(let name):
			return "\(name) 內沒有可注入的 dylib、.bundle、.framework 或 .appex"
		case .injectionFailed(let name):
			return "無法把 \(name) 加入主執行檔 load command"
		case .integrityCheckFailed(let reason):
			return "注入完整性檢查失敗：\(reason)"
		case .machOUnreadable(let reason):
			return "Mach-O 無法解析：\(reason)"
		case .permissionFailed(let name):
			return "無法設定 \(name) 權限 755"
		}
	}
}
