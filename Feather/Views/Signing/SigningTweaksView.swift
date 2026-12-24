//
//  SigningTweaksView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews
import Zip

// MARK: - View
/// SSign: 注入頁。自動判定，不需設定：預設注入主程式、deb filter 自動配對；
/// 進階勾選清單（注入哪些擴充功能、依賴框架注入等）收在預設收起的「進階」
/// 摺疊區裡，點開才看得到，不設定就是正確行為。
struct SigningTweaksView: View {
	var app: AppInfoPresentable
	@Binding var options: Options

	@State private var _isAddingPresenting = false
	@State private var _isImportingPackage = false
	// 進階摺疊區與其內的勾選清單一律預設收起，不一開始列出全部清單。
	@State private var _advancedExpanded = false
	@State private var _extensionTargetsExpanded = false
	@State private var _frameworkTargetsExpanded = false
	@State private var _notice: String? = nil
	@State private var _isExporting = false

	// App 內容清單（onAppear 時讀取）
	@State private var _extensionNames: [String] = []
	@State private var _frameworkNames: [String] = []
	@State private var _extractables: [URL] = []

	@State private var _didAutoAttachDeb = false

	/// 支援的注入檔案副檔名
	private static let _supportedExtensions: Set<String> = [
		"dylib", "deb", "framework", "bundle", "appex", "zip"
	]

	// MARK: Body
	var body: some View {
		NBList("注入插件") {
			_introSection
			_fileListSection
			_advancedSection
			_toolsSection
		}
		.toolbar {
			NBToolbarButton(
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_isAddingPresenting = true
			}
		}
		.sheet(isPresented: $_isAddingPresenting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.dylib, .deb, .framework, .bundle, .appex, .zip],
				allowsMultipleSelection: true,
				onDocumentsPicked: { urls in
					_addFiles(urls)
				}
			)
			.ignoresSafeArea()
		}
		.sheet(isPresented: $_isImportingPackage) {
			FileImporterRepresentableView(
				allowedContentTypes: [.lcplugin],
				allowsMultipleSelection: false,
				onDocumentsPicked: { urls in
					guard let url = urls.first else { return }
					_importPackage(url)
				}
			)
			.ignoresSafeArea()
		}
		.onAppear {
			_loadAppContents()
			_autoAttachDebIfNeeded()
		}
		.animation(.smooth, value: options.injectionFiles)
	}
}

// MARK: - Extension: Sections
extension SigningTweaksView {
	/// 頂部說明卡：預設行為一句話 + 大按鈕
	@ViewBuilder
	private var _introSection: some View {
		NBSection("新增插件", systemName: "syringe") {
			Text("自動判定，不需設定：插件預設注入主程式，.deb 依 filter 自動配對擴充功能。")
				.font(.subheadline)
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)

			Button {
				_isAddingPresenting = true
			} label: {
				Label("新增注入檔案", systemImage: "plus.circle.fill")
					.labelStyle(.titleAndIcon)
					.frame(maxWidth: .infinity, alignment: .center)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)

			if let _notice {
				HStack(alignment: .top, spacing: 12) {
					Image(systemName: "info.circle.fill")
						.foregroundStyle(.tint)
						.frame(width: 28, alignment: .center)
					Text(_notice)
						.font(.footnote)
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
					Button {
						self._notice = nil
					} label: {
						Image(systemName: "xmark.circle.fill")
							.foregroundStyle(.secondary)
					}
					.buttonStyle(.plain)
				}
			}
		} footer: {
			Text("支援 .dylib、.deb、.framework、.bundle、.appex、.zip。選 .deb 只萃取 tweak dylib 與 .bundle 注入，deb 內其他檔案不會放入 App；dylib 直接注入主程式（放 Frameworks 資料夾並加入主執行檔 load command）。Instagram／RyukGram 需要 zxPluginsInject 時，請把該檔案一併選入；一般插件不要選 zx 檔案。注入後會自動設定權限 755 並做完整性檢查，每步結果顯示在簽名日誌。")
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	/// 注入檔案清單：序號 = 載入順序
	@ViewBuilder
	private var _fileListSection: some View {
		NBSection(
			"已選插件",
			secondary: options.injectionFiles.isEmpty ? "未選" : "\(options.injectionFiles.count) 個",
			systemName: "list.number"
		) {
			if options.injectionFiles.isEmpty {
				Button {
					_isAddingPresenting = true
				} label: {
					Label("尚未選擇插件，點此新增注入檔案", systemImage: "plus.circle")
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(minHeight: 44)
			} else {
				ForEach(Array(options.injectionFiles.enumerated()), id: \.element.absoluteString) { pair in
					_fileRow(index: pair.offset, tweak: pair.element)
				}
			}
		} footer: {
			Text("清單順序就是插件的載入順序（1 最先載入），用上移／下移調整；點垃圾桶或左滑移除注入。加入同名檔案會覆蓋舊的（插件更新），位置不變。")
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	@ViewBuilder
	private func _fileRow(index: Int, tweak: URL) -> some View {
		HStack(alignment: .center, spacing: 12) {
			Text("\(index + 1)")
				.font(.footnote.bold())
				.frame(width: 28, height: 28)
				.background(Color.secondary.opacity(0.15))
				.clipShape(Circle())

			VStack(alignment: .leading, spacing: 3) {
				Text(tweak.lastPathComponent)
					.lineLimit(2)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
				HStack(spacing: 6) {
					_typeTag(for: tweak)
					if let size = _fileSizeText(tweak) {
						Text(size)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			VStack(spacing: 2) {
				Button {
					_move(from: index, to: index - 1)
				} label: {
					Image(systemName: "chevron.up")
				}
				.disabled(index == 0)

				Button {
					_move(from: index, to: index + 1)
				} label: {
					Image(systemName: "chevron.down")
				}
				.disabled(index == options.injectionFiles.count - 1)
			}
			.buttonStyle(.borderless)
			.font(.footnote)

			Button(role: .destructive) {
				_remove(tweak)
			} label: {
				Image(systemName: "trash")
					.frame(width: 28, height: 36, alignment: .center)
					.contentShape(Rectangle())
			}
			.buttonStyle(.borderless)
			.accessibilityLabel("移除注入 \(tweak.lastPathComponent)")
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			_fileActions(tweak: tweak)
		}
		.contextMenu {
			_fileActions(tweak: tweak)
		}
	}

	private func _fileSizeText(_ url: URL) -> String? {
		guard
			let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
			size.int64Value > 0
		else { return nil }
		return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
	}

	@ViewBuilder
	private func _typeTag(for url: URL) -> some View {
		let ext = url.pathExtension.lowercased()
		Text(ext.isEmpty ? "檔案" : ext)
			.font(.caption2.bold())
			.padding(.horizontal, 6)
			.padding(.vertical, 2)
			.background(Color.accentColor.opacity(0.15))
			.foregroundStyle(.tint)
			.clipShape(Capsule())
	}

	@ViewBuilder
	private func _fileActions(tweak: URL) -> some View {
		Button(role: .destructive) {
			_remove(tweak)
		} label: {
			Label("移除注入", systemImage: "trash")
		}
	}

	/// 進階區
	@ViewBuilder
	private var _advancedSection: some View {
		NBSection("進階", systemName: "slider.horizontal.3") {
			DisclosureGroup(isExpanded: $_advancedExpanded) {
				_optionToggle(
					"同時注入擴充功能",
					systemImage: "syringe",
					description: "預設關閉＝自動判定：插件注入主程式，.deb filter 配對到的擴充功能會自動注入，不用開這個。開啟是把插件 dylib 額外注入全部擴充功能（PlugIns／Extensions），一般插件不需要，可能增加閃退風險。",
					isOn: $options.injectIntoExtensions
				)

				_multiSelect(
					title: "注入哪些擴充功能",
					description: "勾選要注入的擴充功能；一個都不勾＝自動判定（開啟上方「同時注入擴充功能」時全部注入，.deb filter 配對到的擴充也會自動注入）。勾了就只注入勾選的，filter 配對到名單外的擴充會被略過。",
					autoSummary: "自動判定，不需設定（未勾選）",
					names: _extensionNames,
					emptyText: "此 App 沒有擴充功能（PlugIns／Extensions 內無 .appex）。",
					selection: $options.extensionTargets,
					isExpanded: $_extensionTargetsExpanded
				)

				_multiSelect(
					title: "依賴框架注入",
					description: "依賴會自動判斷：插件依賴的 framework／dylib 需要寫入時自動寫，不需要不寫。不勾選就是全自動；勾選是手動指定額外注入目標。",
					autoSummary: "自動判定，不需設定（依賴需要才自動寫入）",
					names: _frameworkNames,
					emptyText: "此 App 的 Frameworks 資料夾內沒有 .framework。",
					selection: $options.dependencyFrameworkTargets,
					isExpanded: $_frameworkTargetsExpanded
				)

				_optionToggle(
					"注入 deb 內的 framework",
					systemImage: "shippingbox",
					description: "預設自動判斷：deb 內的 .framework 被插件依賴才自動注入，沒被依賴不注入。開啟＝不管需不需要全部注入。",
					isOn: $options.injectDebFrameworks
				)

				_optionToggle(
					"CydiaSubstrate 全域重寫",
					systemImage: "arrow.triangle.2.circlepath",
					description: "預設自動判斷：插件硬連結舊 Substrate／/Library/Frameworks 路徑、App 內有對應檔案時自動改 @rpath。開啟＝連 App 既有檔案一起全域重寫。",
					isOn: $options.substrateRewriteAll
				)

				_optionToggle(
					"清理根目錄重複 dylib",
					systemImage: "trash.slash",
					description: "移除 App 根目錄與 Frameworks 內重複的 dylib，避免同一個插件被載入兩次。",
					isOn: $options.cleanupRootDylibs
				)

				_optionToggle(
					"確保 @rpath",
					systemImage: "link",
					description: "確保主執行檔有 @executable_path/Frameworks 的 rpath，讓注入的 dylib 找得到依賴。",
					isOn: $options.ensureRpath
				)

			} label: {
				VStack(alignment: .leading, spacing: 2) {
					Label("進階注入選項", systemImage: "slider.horizontal.3")
					Text("自動判定，不需設定——點開才看得到進階勾選清單")
						.font(.caption)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.leading, 40)
				}
			}
		} footer: {
			Text("自動判定，不需設定：不展開、不勾選就是正確行為（主程式注入＋.deb filter 自動配對）。只有插件在擴充功能裡不生效等特殊情況才需要進來改；不確定就不要改，改錯可能讓 App 閃退。")
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	@ViewBuilder
	private func _optionToggle(
		_ title: String,
		systemImage: String,
		description: String,
		isOn: Binding<Bool>
	) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Toggle(isOn: isOn) {
				Label(title, systemImage: systemImage)
			}
			Text(description)
				.font(.caption)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.leading, 40)
		}
		.padding(.vertical, 2)
	}

	/// 進階勾選清單：本身也是預設收起的摺疊區，展開「進階」不會直接
	/// 列出全部擴充功能／framework，點開清單才看得到勾選項。
	@ViewBuilder
	private func _multiSelect(
		title: String,
		description: String,
		autoSummary: String,
		names: [String],
		emptyText: String,
		selection: Binding<[String]>,
		isExpanded: Binding<Bool>
	) -> some View {
		DisclosureGroup(isExpanded: isExpanded) {
			VStack(alignment: .leading, spacing: 6) {
				Text(description)
					.font(.caption)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
					.frame(maxWidth: .infinity, alignment: .leading)
					.fixedSize(horizontal: false, vertical: true)

				if names.isEmpty {
					Text(emptyText)
						.font(.footnote)
						.foregroundColor(.disabled())
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				} else {
					ForEach(names, id: \.self) { name in
						_checkRow(name, isOn: _containsBinding(name, in: selection))
					}
				}
			}
			.padding(.vertical, 2)
		} label: {
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.subheadline.bold())
				Text(selection.wrappedValue.isEmpty ? autoSummary : "已勾選 \(selection.wrappedValue.count) 個（手動指定）")
					.font(.caption)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
	}

	@ViewBuilder
	private func _checkRow(_ name: String, isOn: Binding<Bool>) -> some View {
		Button {
			isOn.wrappedValue.toggle()
		} label: {
			HStack(alignment: .center, spacing: 12) {
				Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
					.foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
					.frame(width: 28, alignment: .center)
				Text(name)
					.foregroundStyle(.primary)
					.lineLimit(1)
				Spacer()
			}
		}
		.buttonStyle(.plain)
	}

	private func _containsBinding(_ name: String, in list: Binding<[String]>) -> Binding<Bool> {
		Binding(
			get: { list.wrappedValue.contains(name) },
			set: { isOn in
				if isOn {
					if !list.wrappedValue.contains(name) {
						list.wrappedValue.append(name)
					}
				} else {
					list.wrappedValue.removeAll { $0 == name }
				}
			}
		)
	}

	/// 插件工具區：提取／匯出交換包／匯入交換包
	@ViewBuilder
	private var _toolsSection: some View {
		NBSection("插件工具", systemName: "shippingbox") {
			DisclosureGroup {
				if _extractables.isEmpty {
					Text("此 App 內沒有可提取的插件（Frameworks 內無 dylib、根目錄無 .bundle）。")
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
						.font(.footnote)
						.foregroundColor(.disabled())
				} else {
					ForEach(_extractables, id: \.absoluteString) { url in
						ShareLink(item: url) {
							HStack(alignment: .center, spacing: 12) {
								Image(systemName: "square.and.arrow.up")
									.frame(width: 28, alignment: .center)
								Text(url.lastPathComponent)
									.lineLimit(1)
								Spacer()
								_typeTag(for: url)
							}
						}
					}
				}
			} label: {
				Label("提取 App 內的插件", systemImage: "tray.and.arrow.up")
			}

			Button {
				_exportPackage()
			} label: {
				Label(
					_isExporting ? "打包中…" : "匯出插件交換包（.lcplugin）",
					systemImage: "shippingbox.and.arrow.backward"
				)
			}
			.disabled(options.injectionFiles.isEmpty || _isExporting)

			Button {
				_isImportingPackage = true
			} label: {
				Label("匯入插件交換包（.lcplugin）", systemImage: "shippingbox.and.arrow.forward")
			}
		} footer: {
			Text("「提取」把 App 內已有的 dylib／.bundle 分享匯出，可留作備份或注入其他 App。交換包把目前清單的注入檔案打包成一個 .lcplugin，分享給別人或換裝置時匯入即可還原同一組插件。")
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}

// MARK: - Extension: Actions
extension SigningTweaksView {
	/// 加入檔案：先存入暫存（moveAndStore），同名覆蓋舊的並提示。
	/// 注意 moveAndStore 的 completion 是同步呼叫（見 NimbleExtensions），
	/// 因此多選加入時清單順序與選取順序一致。
	private func _addFiles(_ urls: [URL]) {
		guard !urls.isEmpty else { return }

		var added: [String] = []
		var replaced: [String] = []

		for url in urls {
			FileManager.default.moveAndStore(url, with: "FeatherTweak") { stored in
				if _insert(stored) {
					replaced.append(stored.lastPathComponent)
				} else {
					added.append(stored.lastPathComponent)
				}
			}
		}

		var messages: [String] = []
		if !added.isEmpty {
			messages.append("已加入 \(added.count) 個注入檔案：\(added.joined(separator: "、"))")
		}
		if !replaced.isEmpty {
			messages.append("已覆蓋更新同名插件：\(replaced.joined(separator: "、"))")
		}
		if !messages.isEmpty {
			_notice = messages.joined(separator: "\n")
		}
	}

	/// 插入清單；同名覆蓋舊檔（保留原位置）。回傳是否為覆蓋。
	@discardableResult
	private func _insert(_ stored: URL) -> Bool {
		let name = stored.lastPathComponent
		var didReplace = false

		if let index = options.injectionFiles.firstIndex(where: { $0.lastPathComponent == name }) {
			let old = options.injectionFiles[index]
			options.injectionFiles[index] = stored
			didReplace = true
			// 舊檔若是 deb 自動附加的快取副本，交給 _rememberDeb 覆寫，不要先刪。
			if old != stored && !_isDebCacheFile(old) {
				FileManager.default.deleteStored(old) { _ in }
			}
		} else if options.newPluginFirst {
			options.injectionFiles.insert(stored, at: 0)
		} else {
			options.injectionFiles.append(stored)
		}

		if stored.pathExtension.lowercased() == "deb" {
			_rememberDeb(stored)
		}
		return didReplace
	}

	private func _remove(_ tweak: URL) {
		// deb 自動附加的快取副本只移出清單、不刪檔，下次開同 App 仍會自動帶入。
		if _isDebCacheFile(tweak) {
			options.injectionFiles.removeAll { $0 == tweak }
			_notice = "已移除注入：\(tweak.lastPathComponent)（下次開啟此 App 簽名頁仍會自動帶入；加入新版 deb 可覆蓋）"
			return
		}
		FileManager.default.deleteStored(tweak) { url in
			options.injectionFiles.removeAll { $0 == url }
		}
	}

	private func _move(from: Int, to: Int) {
		guard
			options.injectionFiles.indices.contains(from),
			options.injectionFiles.indices.contains(to)
		else { return }
		options.injectionFiles.swapAt(from, to)
	}

	// MARK: App 內容清單

	private func _loadAppContents() {
		guard let appDirectory = Storage.shared.getAppDirectory(for: app) else { return }
		let fileManager = FileManager.default

		let frameworksDirectory = appDirectory.appendingPathComponent("Frameworks")
		let frameworkContents = (try? fileManager.contentsOfDirectory(
			at: frameworksDirectory,
			includingPropertiesForKeys: nil
		)) ?? []

		_frameworkNames = frameworkContents
			.filter { $0.pathExtension.lowercased() == "framework" }
			.map { $0.lastPathComponent }
			.sorted()

		var extensions: [String] = []
		for folder in ["PlugIns", "Extensions"] {
			let directory = appDirectory.appendingPathComponent(folder)
			let contents = (try? fileManager.contentsOfDirectory(
				at: directory,
				includingPropertiesForKeys: nil
			)) ?? []
			extensions.append(contentsOf: contents
				.filter { $0.pathExtension.lowercased() == "appex" }
				.map { $0.lastPathComponent })
		}
		_extensionNames = Array(Set(extensions)).sorted()

		let rootContents = (try? fileManager.contentsOfDirectory(
			at: appDirectory,
			includingPropertiesForKeys: nil
		)) ?? []
		let rootBundles = rootContents.filter { $0.pathExtension.lowercased() == "bundle" }
		let frameworkDylibs = frameworkContents.filter { $0.pathExtension.lowercased() == "dylib" }
		_extractables = (frameworkDylibs + rootBundles)
			.sorted { $0.lastPathComponent < $1.lastPathComponent }
	}

	// MARK: DEB 自動附加

	private static let _debAutoAttachKey = "SSign.debAutoAttach"

	/// deb 快取根目錄（Application Support，非暫存，避免被系統清掉）
	private var _debCacheBase: URL? {
		guard let support = FileManager.default.urls(
			for: .applicationSupportDirectory,
			in: .userDomainMask
		).first else { return nil }
		return support.appendingPathComponent("SSignDebAutoAttach", isDirectory: true)
	}

	private func _isDebCacheFile(_ url: URL) -> Bool {
		guard let base = _debCacheBase else { return false }
		return url.path.hasPrefix(base.path + "/")
	}

	/// 記住 app.identifier -> deb 檔案路徑；檔案另存一份到 Application Support 快取，
	/// 因為注入清單裡的是暫存副本，系統可能清掉。
	private func _rememberDeb(_ stored: URL) {
		guard
			let identifier = app.identifier,
			let base = _debCacheBase
		else { return }

		let safeIdentifier = identifier.map { character -> Character in
			character.isLetter || character.isNumber || character == "." || character == "-" || character == "_"
				? character
				: "_"
		}
		let directory = base.appendingPathComponent(String(safeIdentifier), isDirectory: true)
		let destination = directory.appendingPathComponent(stored.lastPathComponent)

		do {
			try FileManager.default.createDirectoryIfNeeded(at: directory)
			if stored.path != destination.path {
				try FileManager.default.removeFileIfNeeded(at: destination)
				try FileManager.default.copyItem(at: stored, to: destination)
			}
		} catch {
			return
		}

		var map = UserDefaults.standard.dictionary(forKey: Self._debAutoAttachKey) as? [String: String] ?? [:]
		map[identifier] = destination.path
		UserDefaults.standard.set(map, forKey: Self._debAutoAttachKey)
	}

	/// 開同 App 簽名頁時自動帶入上次的 deb（檔案還在、且未在清單內才帶）。
	private func _autoAttachDebIfNeeded() {
		guard !_didAutoAttachDeb else { return }
		_didAutoAttachDeb = true

		guard
			let identifier = app.identifier,
			let map = UserDefaults.standard.dictionary(forKey: Self._debAutoAttachKey) as? [String: String],
			let path = map[identifier],
			FileManager.default.fileExists(atPath: path)
		else { return }

		let url = URL(fileURLWithPath: path)
		guard !options.injectionFiles.contains(where: { $0.lastPathComponent == url.lastPathComponent }) else { return }

		if options.newPluginFirst {
			options.injectionFiles.insert(url, at: 0)
		} else {
			options.injectionFiles.append(url)
		}
		_notice = "已自動附加上次為此 App 選的 deb：\(url.lastPathComponent)（不需要可左滑移除）"
	}

	// MARK: 插件交換包 .lcplugin

	/// 把目前注入檔案 zip 成 .lcplugin 後分享。
	/// 先壓成 .zip 再改名，避免 Zip 套件對輸出副檔名的檢查。
	private func _exportPackage() {
		guard !options.injectionFiles.isEmpty, !_isExporting else { return }
		_isExporting = true

		let files = options.injectionFiles
		let baseName = (app.name ?? "Plugins")
			.replacingOccurrences(of: "/", with: "_")
		let workDirectory = FileManager.default.temporaryDirectory
			.appendingPathComponent("SSignLcplugin_\(UUID().uuidString)", isDirectory: true)
		let zipURL = workDirectory.appendingPathComponent("package.zip")
		let packageURL = workDirectory.appendingPathComponent("\(baseName).lcplugin")

		Task {
			do {
				try FileManager.default.createDirectoryIfNeeded(at: workDirectory)
				try await Zip.zipFiles(
					paths: files,
					zipFilePath: zipURL,
					password: nil,
					compression: ZipCompression.allCases[ArchiveHandler.getCompressionLevel()],
					progress: nil
				)
				try FileManager.default.moveItem(at: zipURL, to: packageURL)
				await MainActor.run {
					_isExporting = false
					UIActivityViewController.show(activityItems: [packageURL])
				}
			} catch {
				await MainActor.run {
					_isExporting = false
					_notice = "匯出交換包失敗：\(error.localizedDescription)"
				}
			}
		}
	}

	/// 匯入 .lcplugin：解壓後把支援的注入檔案加入清單（同名覆蓋）。
	/// 只取交換包最上層的檔案；若包內多包了一層資料夾會找不到檔案並提示。
	private func _importPackage(_ url: URL) {
		Zip.addCustomFileExtension("lcplugin")

		let workDirectory = FileManager.default.temporaryDirectory
			.appendingPathComponent("SSignLcpluginImport_\(UUID().uuidString)", isDirectory: true)

		DispatchQueue.global(qos: .utility).async {
			var picked: [URL] = []
			var failure: String? = nil
			do {
				try FileManager.default.createDirectoryIfNeeded(at: workDirectory)
				try Zip.unzipFile(
					url,
					destination: workDirectory,
					overwrite: true,
					password: nil,
					progress: nil
				)
				let contents = try FileManager.default.contentsOfDirectory(
					at: workDirectory,
					includingPropertiesForKeys: nil
				)
				picked = contents
					.filter { Self._supportedExtensions.contains($0.pathExtension.lowercased()) }
					.sorted { $0.lastPathComponent < $1.lastPathComponent }
			} catch {
				failure = error.localizedDescription
			}

			DispatchQueue.main.async {
				if let failure {
					_notice = "匯入交換包失敗：\(failure)"
				} else if picked.isEmpty {
					_notice = "交換包內沒有可注入的檔案（支援 dylib、deb、framework、bundle、appex、zip，且檔案需在包的最上層）。"
				} else {
					_addFiles(picked)
				}
			}
		}
	}
}
