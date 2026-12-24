//
//  TweakHandler.swift
//  feather
//
//  Created by samara on 8/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//
//  SSign v1.2 注入預設行為（固定，不提供注入方式選擇）：
//  1. 使用者選 .deb 時只萃取 tweak .dylib 與 .bundle 注入，deb 內其他檔案
//     （含 .framework）不塞進 App；選 .dylib 直接注入主程式：放 Frameworks/
//     並在主執行檔加 load command（@executable_path/Frameworks/<name>）。
//     唯一例外是內建 ellekit.deb（Substrate 替代層），它本來就以
//     CydiaSubstrate.framework 形式提供，不屬於使用者選的 deb。
//  2. zxPluginsInject 只用於 Instagram／RyukGram 情境，或使用者自己選了
//     zxPluginsInject 檔案時；一般注入不走 zx，也不會自動加入。
//     非上述情境的 deb 內若夾帶 zxPluginsInject.dylib，會略過不注入。
//  3. 注入後不做 LIEF 類 Mach-O 重寫後處理；只用 zsign 原地加 load command，
//     tweak 本體不重寫（僅在它硬連結舊 Substrate 路徑時原地改該路徑字串）。
//  4. 注入的 dylib 與 .bundle 內執行檔一律設權限 755。
//  5. 注入後做 Mach-O 完整性檢查（唯讀解析）：主執行檔 header 可解析、
//     load command 指向的注入 dylib 存在且權限 755；失敗丟 TweakHandlerError，
//     由 SigningErrorMessages 轉繁中原因。每步都寫簽名日誌（onProgress＋AppLog）。
//

import Foundation
import Zsign
import OSLog

class TweakHandler {
	/// SSign: 簽名即時日誌回呼（主執行緒），由 SigningHandler 接上
	var onProgress: ((String) -> Void)?

	private let _fileManager = FileManager.default
	private var _extractedItems: [_ExtractedItem] = []
	private var _debDirectories: [_DebDirectory] = []
	private var _injectedLoads: [_InjectedLoad] = []
	private var _injectedBundles: [URL] = []
	private var _injectedDylibNames: [String] = []
	private var _zxDylibNames: [String] = []
	private var _extensionInjectedKeys: Set<String> = []
	private var _elleKitURL: URL?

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

		_log("注入開始：固定預設行為（dylib 直接注入主程式、.deb 只取 dylib＋.bundle、不做 Mach-O 重寫後處理）")
		if _userSuppliedZX {
			_log("zxPluginsInject：使用者自備檔案，將注入主程式與所有擴充功能")
		} else if _isInstagramContext || _userSuppliedRyukGram {
			_log("zxPluginsInject：偵測到 Instagram／RyukGram 情境；未自備 zx 檔案時不自動加入（IPA 內若已內建，完整性檢查會驗證其存在）")
		} else {
			_log("zxPluginsInject：一般注入不使用")
		}

		try await _checkElleKit()

		let baseTmpDir = _fileManager.temporaryDirectory.appendingPathComponent("FeatherTweak_\(UUID().uuidString)")
		try _fileManager.createDirectoryIfNeeded(at: baseTmpDir)
		defer { try? _fileManager.removeItem(at: baseTmpDir) }

		for url in _urls {
			let isInternalElleKit = (url == _elleKitURL)
			switch url.pathExtension.lowercased() {
			case "dylib":
				try await _handleDylib(at: url, sourceName: url.lastPathComponent)
			case "deb":
				try await _handleDeb(at: url, baseTmpDir: baseTmpDir, isInternalElleKit: isInternalElleKit)
			case "bundle":
				try await _handleBundle(at: url, sourceName: url.lastPathComponent)
			default:
				throw TweakHandlerError.unsupportedFileExtension(url.lastPathComponent)
			}
		}

		// check contents of data.tar's extracted from debs
		if !_debDirectories.isEmpty {
			try await _handleDirectories(at: _debDirectories)
			for item in _extractedItems {
				switch item.url.pathExtension.lowercased() {
				case "dylib":
					try await _handleDylib(at: item.url, sourceName: item.sourceName)
				case "framework":
					// 只有內建 ElleKit 的 framework 會走到這裡（使用者 deb 的已在萃取階段略過）
					try await _handleFramework(at: item.url, sourceName: item.sourceName)
				case "bundle":
					try await _handleBundle(at: item.url, sourceName: item.sourceName)
				default:
					_log("提醒：略過不支援的萃取檔案 \(item.url.lastPathComponent)")
				}
			}
		}

		// zx 依經驗要同時進擴充功能；一般 dylib 只有開啟選項時才進擴充功能
		if !_zxDylibNames.isEmpty {
			_injectIntoAllExtensions(dylibNames: _zxDylibNames, reason: "zxPluginsInject")
		}
		if _options.injectIntoExtensions && !_injectedDylibNames.isEmpty {
			_injectIntoAllExtensions(dylibNames: _injectedDylibNames, reason: "已開啟「注入擴充功能」")
		}

		try verifyInjectionIntegrity(stage: "注入後")
	}

	// MARK: - 注入單一檔案

	// dylib 直接注入主程式：放 Frameworks/，主執行檔加 load command（固定行為）
	private func _handleDylib(at url: URL, sourceName: String) async throws {
		let name = url.lastPathComponent

		if Self._isZXFileName(name) && !_isZXAllowed {
			_log("略過：\(name) 是 zxPluginsInject，非 Instagram／RyukGram 情境且非使用者自備，依預設不注入")
			return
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

		let loadPath = "@executable_path/Frameworks/\(name)"
		try _injectLoadCommand(loadPath, intoMainExecutableFor: name)
		_injectedLoads.append(_InjectedLoad(loadPath: loadPath, fileURL: destinationURL, displayName: name))
		_injectedDylibNames.append(name)
		if Self._isZXFileName(name) {
			_zxDylibNames.append(name)
		}
	}

	// framework 只給內建 ElleKit 用（CydiaSubstrate.framework）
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
		_injectedLoads.append(_InjectedLoad(loadPath: loadPath, fileURL: frameworkExecutable, displayName: url.lastPathComponent))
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
	private func _fixSubstratePathIfNeeded(at url: URL, loadPaths: [String], displayName: String) throws {
		let oldPath = "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"
		guard loadPaths.contains(oldPath) else { return }

		_ = Zsign.changeDylibPath(
			appExecutable: url.path,
			for: oldPath,
			with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
		)
		_log("相依路徑：\(displayName) 硬連結舊 Substrate 路徑，已原地改為 @rpath（非 Mach-O 重寫）")
	}

	private func _copyReplacing(from sourceURL: URL, to destinationURL: URL) throws {
		if _fileManager.fileExists(atPath: destinationURL.path) {
			_log("覆寫：App 內已有 \(destinationURL.lastPathComponent)，以本次檔案取代")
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

	// MARK: - deb 萃取（只取 dylib＋.bundle）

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

	// 從解開的 deb 目錄只挑 tweak .dylib 與 .bundle，其餘不進 App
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
					default:
						// filter .plist 等檔案：直接注入主程式不需要，不進 App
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
					if deb.isInternalElleKit {
						addItem(frameworkURL)
					} else {
						skippedFrameworks.append(frameworkURL.lastPathComponent)
					}
				}
			}

			let dylibNames = items.filter { $0.url.pathExtension.lowercased() == "dylib" }.map { $0.url.lastPathComponent }
			let bundleNames = items.filter { $0.url.pathExtension.lowercased() == "bundle" }.map { $0.url.lastPathComponent }
			let frameworkNames = items.filter { $0.url.pathExtension.lowercased() == "framework" }.map { $0.url.lastPathComponent }
			_log("萃取結果（\(deb.sourceName)）：dylib \(dylibNames.count) 個\(dylibNames.isEmpty ? "" : "（\(dylibNames.joined(separator: "、"))）")、.bundle \(bundleNames.count) 個\(bundleNames.isEmpty ? "" : "（\(bundleNames.joined(separator: "、"))）")\(frameworkNames.isEmpty ? "" : "、內建 framework \(frameworkNames.joined(separator: "、"))")")
			if !skippedFrameworks.isEmpty {
				_log("萃取：依預設略過 deb 內 .framework（只注入 dylib＋.bundle）：\(skippedFrameworks.joined(separator: "、"))")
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

	private func _injectIntoAllExtensions(dylibNames: [String], reason: String) {
		let extensions = _discoverAppExtensions()

		guard !extensions.isEmpty else {
			_log("擴充功能注入（\(reason)）：App 沒有擴充功能，略過")
			return
		}

		_log("擴充功能注入（\(reason)）：找到 \(extensions.count) 個擴充功能")
		for extensionURL in extensions {
			for dylibName in dylibNames {
				_injectIntoExtension(extensionURL: extensionURL, dylibName: dylibName)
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

		var info = _MachOInfo(sliceCount: 0, loadCommandCount: 0, loadPaths: [])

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
	/// deb 內找不到可注入的 dylib／.bundle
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
			return "\(name) 內沒有可注入的 dylib 或 .bundle"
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
