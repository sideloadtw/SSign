//
//  FileManagerView.swift
//  SSign — 檔案管理器（v1.2）
//
//  瀏覽 App 文件目錄（Documents），可進子目錄；
//  顯示大小 / 修改日期；匯入 IPA（fileImporter 先複製進目前目錄，
//  再走 FR.handlePackageFile 進程式庫）；刪除（滑動 / 長按，皆先確認）；
//  分享（ShareLink / 分享 sheet）；點 .ipa / .tipa 匯入後直接開簽名頁。
//
//  LCSign 檔案管理（勾選項）：排序（名稱／大小／時間）、遞迴搜尋、多選、
//  複製／剪下／貼上（衝突覆蓋或保留兩者）、重新命名、新增資料夾、
//  ZIP 壓縮／解壓（IPA 亦可解壓、加密 ZIP 輸入密碼）、顯示隱藏檔、
//  書籤、起始資料夾、剪貼簿檢視、儲存空間分析、匯入自動分發
//  （IPA 進程式庫，其餘檔案複製進目前目錄）。
//  未有後端者不做假入口：HTTP／WebDAV 傳輸、遠端 WebDAV、第三方雲端、
//  文件提供者整合（在「檔案」App 瀏覽工作區）。
//
//  安全邊界：Signed / Unsigned / Certificates / Archives 是 App 內部目錄，
//  頂層這四個資料夾不可刪除（刪了專案庫 / 證書會整批失效）；
//  其中的檔案仍可瀏覽、分享、刪除，但刪除確認會特別警告。
//  在內部目錄裡匯入 IPA 時，複製目的地改放 Documents 根目錄，
//  避免把 IPA 塞進某個 App 的 bundle 裡。
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers
import Zip

// MARK: - 檔案項目
private struct FileItem: Identifiable {
	let url: URL
	let isDirectory: Bool
	let size: Int64?
	let modified: Date?
	let childCount: Int?

	var id: String { url.path }
	var name: String { url.lastPathComponent }
	var pathExtension: String { url.pathExtension.lowercased() }
	var isPackage: Bool { !isDirectory && (pathExtension == "ipa" || pathExtension == "tipa") }
}

/// 跨目錄複製／剪下暫存（進子目錄貼上仍有效）
private enum FileClipboard {
	static var urls: [URL] = []
	static var isCut = false
}

private struct ShareItem: Identifiable {
	let id = UUID()
	let urls: [URL]

	init(url: URL) {
		self.urls = [url]
	}

	init(urls: [URL]) {
		self.urls = urls
	}
}

// MARK: - View
struct FileManagerView: View {
	/// 目前瀏覽的目錄；預設 Documents 根目錄，子目錄 push 新的 FileManagerView。
	var directory: URL = .documentsDirectory

	@State private var _items: [FileItem] = []
	@State private var _searchText = ""
	/// SSign v1.4 LCSign 式檔案排序：資料夾優先，再依所選方式
	@State private var _sortOrder: SortOrder = .name

	private enum SortOrder: String, CaseIterable {
		case name = "名稱"
		case size = "大小"
		case modified = "修改時間"
	}
	@State private var _isImportingPresenting = false
	@State private var _isBusy = false
	@State private var _busyText = ""
	@State private var _pendingDelete: FileItem?
	@State private var _shareItem: ShareItem?
	@State private var _signingApp: AnyApp?
	@State private var _alertMessage: String?
	@State private var _searchResults: [FileItem] = []
	@State private var _isSelecting = false
	@State private var _selectedPaths: Set<String> = []
	@State private var _pendingBatchDelete = false
	@State private var _clipboardVersion = 0
	@State private var _pendingRename: FileItem?
	@State private var _renameText = ""
	@State private var _isNewFolderPresenting = false
	@State private var _newFolderName = ""
	@State private var _isPasteConflictPresenting = false
	@State private var _pendingUnzip: FileItem?
	@State private var _unzipPassword = ""
	@State private var _isUnzipPasswordPresenting = false
	@State private var _isStoragePresenting = false
	@State private var _isClipboardPresenting = false

	/// 顯示隱藏檔（勾選項）
	@AppStorage("SSign.filesShowHidden") private var _showHidden = false
	/// 書籤路徑（一行一個）
	@AppStorage("SSign.filesBookmarks") private var _bookmarksText = ""
	/// 起始資料夾路徑
	@AppStorage("SSign.filesStartFolder") private var _startFolderPath = ""

	private static let _internalDirectoryNames: Set<String> = [
		"Signed", "Unsigned", "Certificates", "Archives"
	]

	/// SSign v1.4：內部資料夾顯示繁中名（實際目錄名不變，避免破壞既有資料）
	private static let _internalDirectoryDisplayNames: [String: String] = [
		"Signed": "已簽名",
		"Unsigned": "未簽名",
		"Certificates": "證書",
		"Archives": "封存檔"
	]

	private func _displayName(for item: FileItem) -> String {
		if _isProtected(item),
		   let displayName = Self._internalDirectoryDisplayNames[item.name] {
			return displayName
		}
		return item.name
	}

	private var _navigationTitle: String {
		if _isRoot { return "檔案" }
		let isTopLevel = directory.deletingLastPathComponent().standardizedFileURL
			== URL.documentsDirectory.standardizedFileURL
		if isTopLevel,
		   let displayName = Self._internalDirectoryDisplayNames[directory.lastPathComponent] {
			return displayName
		}
		return directory.lastPathComponent
	}

	private var _isRoot: Bool {
		directory.standardizedFileURL == URL.documentsDirectory.standardizedFileURL
	}

	/// 目前目錄是否位於 App 內部目錄（Signed/Unsigned/Certificates）之內。
	private var _isInsideInternalDirectory: Bool {
		let root = URL.documentsDirectory.standardizedFileURL.path
		let path = directory.standardizedFileURL.path
		guard path.hasPrefix(root + "/") else { return false }
		let firstComponent = path.dropFirst(root.count + 1).split(separator: "/").first
		guard let firstComponent else { return false }
		return ["Signed", "Unsigned", "Certificates"].contains(String(firstComponent))
	}

	private func _isProtected(_ item: FileItem) -> Bool {
		_isRoot && item.isDirectory && Self._internalDirectoryNames.contains(item.name)
	}

	private var _filteredItems: [FileItem] {
		let sorted = _items.sorted { lhs, rhs in
			if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
			switch _sortOrder {
			case .name:
				return _displayName(for: lhs)
					.localizedStandardCompare(_displayName(for: rhs)) == .orderedAscending
			case .size:
				return (lhs.size ?? 0) > (rhs.size ?? 0)
			case .modified:
				return (lhs.modified ?? .distantPast) > (rhs.modified ?? .distantPast)
			}
		}
		guard !_searchText.isEmpty else { return sorted }
		// 遞迴搜尋結果（onChange 時計算，含子目錄）
		return _searchResults
	}

	private var _bookmarks: [URL] {
		_bookmarksText
			.components(separatedBy: .newlines)
			.filter { !$0.isEmpty }
			.map { URL(fileURLWithPath: $0) }
			.filter { FileManager.default.fileExists(atPath: $0.path) }
	}

	private func _isBookmarked(_ item: FileItem) -> Bool {
		_bookmarksText.components(separatedBy: .newlines).contains(item.url.path)
	}

	private func _toggleBookmark(_ item: FileItem) {
		var paths = _bookmarksText.components(separatedBy: .newlines).filter { !$0.isEmpty }
		if paths.contains(item.url.path) {
			paths.removeAll { $0 == item.url.path }
		} else {
			paths.append(item.url.path)
		}
		_bookmarksText = paths.joined(separator: "\n")
	}

	// MARK: Body（拆子 View 避免 type-checker 超時）
	var body: some View { _dialogsView }

	private var _listContent: some View {
		List {
			if _isRoot, _searchText.isEmpty, !_isSelecting {
				if !_startFolderPath.isEmpty,
				   _startFolderPath != URL.documentsDirectory.path,
				   FileManager.default.fileExists(atPath: _startFolderPath) {
					Section("起始資料夾") {
						NavigationLink {
							FileManagerView(directory: URL(fileURLWithPath: _startFolderPath))
						} label: {
							Label(URL(fileURLWithPath: _startFolderPath).lastPathComponent, systemImage: "house.fill")
								.font(.system(size: 16, weight: .semibold))
						}
					}
				}
				if !_bookmarks.isEmpty {
					Section("書籤") {
						ForEach(_bookmarks, id: \.path) { url in
							_bookmarkRow(url)
						}
					}
				}
			}

			Section(_searchText.isEmpty ? "共 \(_filteredItems.count) 個項目" : "搜尋結果（含子目錄）") {
				if _filteredItems.isEmpty {
					_emptyRow()
				} else {
					ForEach(_filteredItems) { item in
						_row(item)
					}
				}
			}

			if _isRoot {
				HStack(alignment: .top, spacing: 12) {
					Image(systemName: "info.circle")
						.foregroundStyle(.secondary)
						.frame(width: 32, alignment: .center)
					Text("「已簽名／未簽名／證書／封存檔」為 App 內部資料夾，不可刪除；刪除其中的檔案會讓專案庫或證書的對應項目失效。點 .ipa 檔會匯入程式庫並開啟簽名頁。")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				}
				.padding(.vertical, 4)
				.listRowBackground(Color.clear)
			}
		}
	}

	private var _baseView: some View {
		_listContent
		.navigationTitle(_navigationTitle)
		.navigationBarTitleDisplayMode(_isRoot ? .automatic : .inline)
		.searchable(text: $_searchText, prompt: "搜尋檔案（含子目錄）")
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Picker("排序方式", selection: $_sortOrder) {
						ForEach(SortOrder.allCases, id: \.self) { order in
							Text(order.rawValue).tag(order)
						}
					}
				} label: {
					Label("排序", systemImage: "arrow.up.arrow.down")
				}
				.accessibilityLabel("排序方式")
			}
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					Button {
						_newFolderName = ""
						_isNewFolderPresenting = true
					} label: {
						Label("新增資料夾", systemImage: "folder.badge.plus")
					}
					if !FileClipboard.urls.isEmpty {
						Button {
							_requestPaste()
						} label: {
							Label(
								FileClipboard.isCut ? "貼上（移動 \(FileClipboard.urls.count) 個項目）" : "貼上（複製 \(FileClipboard.urls.count) 個項目）",
								systemImage: "doc.on.clipboard"
							)
						}
						.id(_clipboardVersion)
					}
					Button {
						_isSelecting = true
						_selectedPaths = []
					} label: {
						Label("多選", systemImage: "checkmark.circle")
					}
					Divider()
					Toggle(isOn: $_showHidden) {
						Label("顯示隱藏檔", systemImage: "eye")
					}
					Button {
						_startFolderPath = directory.path
						_alertMessage = "已將「\(_navigationTitle)」設為起始資料夾"
					} label: {
						Label("設為起始資料夾", systemImage: "house")
					}
					if !_startFolderPath.isEmpty {
						Button(role: .destructive) {
							_startFolderPath = ""
						} label: {
							Label("清除起始資料夾", systemImage: "house.slash")
						}
					}
					Divider()
					Button {
						_isClipboardPresenting = true
					} label: {
						Label("檢視剪貼簿", systemImage: "clipboard")
					}
					Button {
						_isStoragePresenting = true
					} label: {
						Label("儲存空間分析", systemImage: "internaldrive")
					}
				} label: {
					Image(systemName: "ellipsis.circle")
				}
				.accessibilityLabel("更多操作")
			}
			ToolbarItem(placement: .topBarTrailing) {
				Button {
					_isImportingPresenting = true
				} label: {
					Label("匯入檔案", systemImage: "square.and.arrow.down")
				}
				.disabled(_isBusy)
				.accessibilityLabel("匯入檔案")
			}
		}
		.refreshable { _reload() }
		.onAppear { _reload() }
		.onChange(of: _searchText) { _ in _updateSearchResults() }
		.onChange(of: _showHidden) { _ in
			_reload()
			_updateSearchResults()
		}
		.listStyle(.insetGrouped)
	}

	private var _overlayView: some View {
		_baseView
		.overlay(alignment: .bottom) {
			if _isSelecting {
				HStack(spacing: 20) {
					Text("已選 \(_selectedPaths.count) 個")
						.font(.system(size: 14, weight: .semibold))
					Spacer(minLength: 0)
					Button {
						_shareSelected()
					} label: {
						Label("分享", systemImage: "square.and.arrow.up")
					}
					.disabled(_selectedPaths.isEmpty)
					Button {
						_zipSelected()
					} label: {
						Label("壓縮", systemImage: "archivebox")
					}
					.disabled(_selectedPaths.isEmpty || _isBusy)
					Button(role: .destructive) {
						_pendingBatchDelete = true
					} label: {
						Label("刪除", systemImage: "trash")
					}
					.disabled(_selectedPaths.isEmpty)
					Button("完成") {
						_isSelecting = false
						_selectedPaths = []
					}
					.fontWeight(.semibold)
				}
				.font(.system(size: 14))
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
				.shadow(radius: 8, y: 2)
				.padding(.horizontal, 16)
				.padding(.bottom, 16)
			} else if _isBusy {
				HStack(spacing: 12) {
					ProgressView()
					Text(_busyText)
						.font(.subheadline)
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
				.background(.regularMaterial, in: Capsule())
				.shadow(radius: 8, y: 2)
				.padding(.bottom, 16)
			}
		}
	}

	private var _importView: some View {
		_overlayView
		.fileImporter(
			isPresented: $_isImportingPresenting,
			allowedContentTypes: [.item],
			allowsMultipleSelection: true
		) { result in
			switch result {
			case .success(let urls):
				guard !urls.isEmpty else { return }
				_copyInAndImport(urls)
			case .failure(let error):
				// 使用者取消不算錯誤，不跳警告
				if (error as NSError).code != NSUserCancelledError {
					_alertMessage = "匯入失敗：\(error.localizedDescription)"
				}
			}
		}
		.fullScreenCover(item: $_signingApp) { app in
			SigningView(app: app.base)
		}
		.sheet(item: $_shareItem) { item in
			ActivityShareView(items: item.urls)
				.ignoresSafeArea()
		}
	}

	private var _dialogsView: some View {
		_importView
		.confirmationDialog(
			"刪除檔案？",
			isPresented: Binding(
				get: { _pendingDelete != nil },
				set: { if !$0 { _pendingDelete = nil } }
			),
			titleVisibility: .visible,
			presenting: _pendingDelete
		) { item in
			Button("刪除「\(_displayName(for: item))」", role: .destructive) {
				_delete(item)
			}
			Button("取消", role: .cancel) {}
		} message: { item in
			Text(_deleteWarning(for: item))
		}
		.alert(
			"檔案",
			isPresented: Binding(
				get: { _alertMessage != nil },
				set: { if !$0 { _alertMessage = nil } }
			)
		) {
			Button("好", role: .cancel) {}
		} message: {
			Text(_alertMessage ?? "")
		}
		.confirmationDialog(
			"刪除所選項目？",
			isPresented: $_pendingBatchDelete,
			titleVisibility: .visible
		) {
			Button("刪除 \(_selectedPaths.count) 個項目", role: .destructive) {
				_deleteSelected()
			}
			Button("取消", role: .cancel) {}
		} message: {
			Text("所選檔案將被永久刪除，無法復原。App 內部資料夾本身不會被刪除。")
		}
		.confirmationDialog(
			"目的地已有同名項目",
			isPresented: $_isPasteConflictPresenting,
			titleVisibility: .visible
		) {
			Button("覆蓋同名項目", role: .destructive) {
				_paste(overwrite: true)
			}
			Button("保留兩者（自動改名）") {
				_paste(overwrite: false)
			}
			Button("取消", role: .cancel) {}
		} message: {
			Text("貼上的項目與目前資料夾內的檔案同名，要如何處理？")
		}
		.alert(
			"重新命名",
			isPresented: Binding(
				get: { _pendingRename != nil },
				set: { if !$0 { _pendingRename = nil } }
			)
		) {
			TextField("新名稱", text: $_renameText)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			Button("取消", role: .cancel) {}
			Button("重新命名") {
				if let item = _pendingRename {
					_rename(item, to: _renameText)
				}
			}
		} message: {
			Text("輸入「\(_pendingRename.map { _displayName(for: $0) } ?? "")」的新名稱")
		}
		.alert("新增資料夾", isPresented: $_isNewFolderPresenting) {
			TextField("資料夾名稱", text: $_newFolderName)
				.autocorrectionDisabled()
			Button("取消", role: .cancel) {}
			Button("建立") {
				_createFolder(named: _newFolderName)
			}
		} message: {
			Text("在「\(_navigationTitle)」中建立新資料夾")
		}
		.alert("加密壓縮檔", isPresented: $_isUnzipPasswordPresenting) {
			SecureField("解壓密碼", text: $_unzipPassword)
			Button("取消", role: .cancel) {}
			Button("解壓") {
				if let item = _pendingUnzip {
					_unzip(item, password: _unzipPassword.isEmpty ? nil : _unzipPassword)
				}
			}
		} message: {
			Text("「\(_pendingUnzip?.name ?? "")」可能受密碼保護，請輸入密碼後再試。")
		}
		.sheet(isPresented: $_isStoragePresenting) {
			StorageAnalysisView()
		}
		.sheet(isPresented: $_isClipboardPresenting) {
			ClipboardView()
		}
	}

	// MARK: 列
	@ViewBuilder
	private func _row(_ item: FileItem) -> some View {
		Group {
			if _isSelecting {
				Button {
					if _selectedPaths.contains(item.url.path) {
						_selectedPaths.remove(item.url.path)
					} else {
						_selectedPaths.insert(item.url.path)
					}
				} label: {
					HStack(spacing: 12) {
						Image(systemName: _selectedPaths.contains(item.url.path) ? "checkmark.circle.fill" : "circle")
							.font(.system(size: 22))
							.foregroundStyle(_selectedPaths.contains(item.url.path) ? SSignTheme.accent : .secondary)
						_rowLabel(item)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
			} else if item.isDirectory {
				NavigationLink {
					FileManagerView(directory: item.url)
				} label: {
					_rowLabel(item)
				}
			} else if item.isPackage {
				Button {
					_importToLibrary([item.url], openSigningAfter: true)
				} label: {
					_rowLabel(item)
				}
				.buttonStyle(.plain)
				.disabled(_isBusy)
			} else {
				_rowLabel(item)
			}
		}
		.swipeActions(edge: .leading, allowsFullSwipe: false) {
			Button {
				_shareItem = ShareItem(url: item.url)
			} label: {
				Label("分享", systemImage: "square.and.arrow.up")
			}
			.tint(SSignTheme.accent)
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: false) {
			if !_isProtected(item) {
				Button(role: .destructive) {
					_pendingDelete = item
				} label: {
					Label("刪除", systemImage: "trash")
				}
			}
		}
		.contextMenu {
			if item.isPackage {
				Button {
					_importToLibrary([item.url], openSigningAfter: true)
				} label: {
					Label("匯入並簽名", systemImage: "signature")
				}
				.disabled(_isBusy)
			}
			ShareLink(item: item.url) {
				Label("分享", systemImage: "square.and.arrow.up")
			}
			Button {
				UIPasteboard.general.string = item.name
			} label: {
				Label("複製檔名", systemImage: "doc.on.doc")
			}
			Divider()
			Button {
				FileClipboard.urls = [item.url]
				FileClipboard.isCut = false
				_clipboardVersion += 1
			} label: {
				Label("複製", systemImage: "doc.on.doc.fill")
			}
			if !_isProtected(item) {
				Button {
					FileClipboard.urls = [item.url]
					FileClipboard.isCut = true
					_clipboardVersion += 1
				} label: {
					Label("剪下（移動）", systemImage: "scissors")
				}
				Button {
					_renameText = item.name
					_pendingRename = item
				} label: {
					Label("重新命名", systemImage: "pencil")
				}
			}
			Button {
				_zip([item])
			} label: {
				Label("壓縮成 ZIP", systemImage: "archivebox")
			}
			.disabled(_isBusy)
			if !item.isDirectory, ["zip", "ipa", "tipa"].contains(item.pathExtension) {
				Button {
					_pendingUnzip = item
					_unzip(item, password: nil)
				} label: {
					Label(item.isPackage ? "解壓 IPA 到資料夾" : "解壓縮", systemImage: "archivebox.fill")
				}
				.disabled(_isBusy)
			}
			Button {
				_toggleBookmark(item)
			} label: {
				Label(_isBookmarked(item) ? "移除書籤" : "加入書籤", systemImage: _isBookmarked(item) ? "bookmark.slash" : "bookmark")
			}
			if !_isProtected(item) {
				Divider()
				Button(role: .destructive) {
					_pendingDelete = item
				} label: {
					Label("刪除", systemImage: "trash")
				}
			}
		}
	}

	@ViewBuilder
	private func _rowLabel(_ item: FileItem) -> some View {
		HStack(spacing: 12) {
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(_iconColor(for: item).opacity(0.15))
				Image(systemName: _iconName(for: item))
					.font(.system(size: 18))
					.foregroundStyle(_iconColor(for: item))
			}
			.frame(width: 40, height: 40)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(_displayName(for: item))
						.font(.system(size: 16, weight: .semibold))
						.lineLimit(2)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
					if _isProtected(item) {
						Text("內部")
							.font(.caption2.weight(.semibold))
							.foregroundStyle(.secondary)
							.padding(.horizontal, 6)
							.padding(.vertical, 2)
							.background(Color.secondary.opacity(0.15), in: Capsule())
					}
				}
				Text(_subtitle(for: item))
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer(minLength: 0)
			if item.isPackage, !_isSelecting {
				Text("簽名")
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(SSignTheme.accent)
					.padding(.horizontal, 10)
					.frame(minHeight: 26)
					.background(SSignTheme.accent.opacity(0.18), in: Capsule())
					.accessibilityLabel("點按匯入並簽名")
			}
		}
		.padding(.vertical, 4)
		.frame(minHeight: 44)
		.contentShape(Rectangle())
	}

	@ViewBuilder
	private func _emptyRow() -> some View {
		VStack(spacing: 12) {
			Image(systemName: _searchText.isEmpty ? "folder" : "magnifyingglass")
				.font(.system(size: 40))
				.foregroundStyle(.secondary)
			Text(_searchText.isEmpty ? "這個資料夾是空的" : "找不到符合「\(_searchText)」的檔案")
				.font(.system(size: 15))
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
			if _searchText.isEmpty {
				Button {
					_isImportingPresenting = true
				} label: {
					Label("匯入檔案", systemImage: "square.and.arrow.down")
				}
				.buttonStyle(.borderedProminent)
				.frame(minHeight: 44)
				.disabled(_isBusy)
			}
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 32)
		.listRowBackground(Color.clear)
	}

	// MARK: 顯示輔助
	private func _subtitle(for item: FileItem) -> String {
		var parts: [String] = []
		if !_searchText.isEmpty {
			let parent = item.url.deletingLastPathComponent().path
			let base = directory.path
			if parent.hasPrefix(base), parent != base {
				parts.append(String(parent.dropFirst(base.count + 1)))
			}
		}
		if item.isDirectory {
			if let count = item.childCount {
				parts.append("\(count) 個項目")
			} else {
				parts.append("資料夾")
			}
		} else if let size = item.size {
			parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
		}
		if let modified = item.modified {
			parts.append(modified.formatted(date: .abbreviated, time: .shortened))
		}
		return parts.joined(separator: " · ")
	}

	private func _iconName(for item: FileItem) -> String {
		if item.isDirectory {
			return item.pathExtension == "app" ? "app.fill" : "folder.fill"
		}
		switch item.pathExtension {
		case "ipa", "tipa": return "shippingbox.fill"
		case "plist", "entitlements": return "list.bullet.rectangle"
		case "p12", "mobileprovision": return "person.text.rectangle"
		case "deb", "dylib": return "puzzlepiece.extension.fill"
		case "zip": return "archivebox.fill"
		case "png", "jpg", "jpeg", "heic", "gif": return "photo"
		case "pem", "crt", "cer": return "lock.doc"
		default: return "doc"
		}
	}

	private func _iconColor(for item: FileItem) -> Color {
		if item.isPackage { return SSignTheme.accent }
		if item.isDirectory { return SSignTheme.accentBlue }
		return .secondary
	}

	private func _deleteWarning(for item: FileItem) -> String {
		let root = URL.documentsDirectory.standardizedFileURL.path
		let path = item.url.standardizedFileURL.path
		let firstComponent = path.hasPrefix(root + "/")
			? path.dropFirst(root.count + 1).split(separator: "/").first.map(String.init)
			: nil
		if let firstComponent, Self._internalDirectoryNames.contains(firstComponent) {
			let folderName = Self._internalDirectoryDisplayNames[firstComponent] ?? firstComponent
			return "「\(_displayName(for: item))」位於 App 內部資料夾「\(folderName)」中，刪除可能讓專案庫或證書的對應項目失效，且無法復原。"
		}
		return "「\(_displayName(for: item))」將被永久刪除，無法復原。"
	}

	// MARK: 書籤列
	@ViewBuilder
	private func _bookmarkRow(_ url: URL) -> some View {
		let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
		Group {
			if isDirectory {
				NavigationLink {
					FileManagerView(directory: url)
				} label: {
					_bookmarkLabel(url, isDirectory: true)
				}
			} else {
				_bookmarkLabel(url, isDirectory: false)
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: false) {
			Button(role: .destructive) {
				_bookmarksText = _bookmarksText
					.components(separatedBy: .newlines)
					.filter { !$0.isEmpty && $0 != url.path }
					.joined(separator: "\n")
			} label: {
				Label("移除書籤", systemImage: "bookmark.slash")
			}
		}
	}

	@ViewBuilder
	private func _bookmarkLabel(_ url: URL, isDirectory: Bool) -> some View {
		HStack(spacing: 12) {
			Image(systemName: isDirectory ? "folder.fill" : "doc.fill")
				.foregroundStyle(SSignTheme.accent)
				.frame(width: 40, height: 40)
				.background(SSignTheme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
			VStack(alignment: .leading, spacing: 2) {
				Text(url.lastPathComponent)
					.font(.system(size: 16, weight: .semibold))
					.lineLimit(1)
				Text(url.deletingLastPathComponent().lastPathComponent)
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.vertical, 2)
		.contentShape(Rectangle())
	}

	// MARK: 遞迴搜尋
	private func _updateSearchResults() {
		let query = _searchText.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else {
			_searchResults = []
			return
		}
		let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
		var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
		if !_showHidden {
			options.insert(.skipsHiddenFiles)
		}
		guard let enumerator = FileManager.default.enumerator(
			at: directory,
			includingPropertiesForKeys: keys,
			options: options
		) else {
			_searchResults = []
			return
		}
		var results: [FileItem] = []
		for case let url as URL in enumerator {
			if results.count >= 300 { break }
			let name = url.lastPathComponent
			let displayName = Self._internalDirectoryDisplayNames[name] ?? name
			guard name.localizedCaseInsensitiveContains(query)
				|| displayName.localizedCaseInsensitiveContains(query)
			else { continue }
			let values = try? url.resourceValues(forKeys: Set(keys))
			let isDirectory = values?.isDirectory ?? false
			results.append(FileItem(
				url: url,
				isDirectory: isDirectory,
				size: values?.fileSize.map(Int64.init),
				modified: values?.contentModificationDate,
				childCount: isDirectory
					? (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.count
					: nil
			))
		}
		_searchResults = results.sorted { lhs, rhs in
			if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
			return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
		}
	}

	// MARK: 複製／剪下／貼上（衝突處理）
	private func _requestPaste() {
		guard !FileClipboard.urls.isEmpty, !_isBusy else { return }
		let hasConflict = FileClipboard.urls.contains { url in
			let destination = directory.appendingPathComponent(url.lastPathComponent)
			return destination.standardizedFileURL != url.standardizedFileURL
				&& FileManager.default.fileExists(atPath: destination.path)
		}
		if hasConflict {
			_isPasteConflictPresenting = true
		} else {
			_paste(overwrite: false)
		}
	}

	private func _paste(overwrite: Bool) {
		let urls = FileClipboard.urls
		let isCut = FileClipboard.isCut
		guard !urls.isEmpty else { return }
		_isBusy = true
		_busyText = isCut ? "移動檔案中…" : "複製檔案中…"
		let destinationDirectory = directory
		Task.detached(priority: .userInitiated) {
			var firstError: String?
			for url in urls {
				var destination = destinationDirectory.appendingPathComponent(url.lastPathComponent)
				if destination.standardizedFileURL == url.standardizedFileURL {
					continue
				}
				// 不可把資料夾貼進自己裡面
				if destination.path.hasPrefix(url.path + "/") {
					if firstError == nil { firstError = "無法將資料夾移動到它自己裡面" }
					continue
				}
				do {
					if FileManager.default.fileExists(atPath: destination.path) {
						if overwrite {
							try FileManager.default.removeItem(at: destination)
						} else {
							destination = Self._uniqueDestination(for: url.lastPathComponent, in: destinationDirectory)
						}
					}
					if isCut {
						try FileManager.default.moveItem(at: url, to: destination)
					} else {
						try FileManager.default.copyItem(at: url, to: destination)
					}
				} catch {
					if firstError == nil { firstError = error.localizedDescription }
				}
			}
			let pasteError = firstError
			await MainActor.run {
				_isBusy = false
				if isCut, pasteError == nil {
					FileClipboard.urls = []
					FileClipboard.isCut = false
					_clipboardVersion += 1
				}
				_reload()
				if let pasteError {
					_alertMessage = "貼上失敗：\(pasteError)"
				}
			}
		}
	}

	// MARK: 重新命名／新增資料夾
	private func _rename(_ item: FileItem, to newName: String) {
		let trimmed = newName.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty, !trimmed.contains("/") else {
			_alertMessage = "名稱不可為空或包含「/」"
			return
		}
		guard trimmed != item.name else { return }
		let destination = item.url.deletingLastPathComponent().appendingPathComponent(trimmed)
		guard !FileManager.default.fileExists(atPath: destination.path) else {
			_alertMessage = "已有同名項目「\(trimmed)」"
			return
		}
		do {
			try FileManager.default.moveItem(at: item.url, to: destination)
			_reload()
		} catch {
			_alertMessage = "重新命名失敗：\(error.localizedDescription)"
		}
	}

	private func _createFolder(named name: String) {
		let trimmed = name.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty, !trimmed.contains("/") else {
			_alertMessage = "資料夾名稱不可為空或包含「/」"
			return
		}
		let destination = directory.appendingPathComponent(trimmed, isDirectory: true)
		guard !FileManager.default.fileExists(atPath: destination.path) else {
			_alertMessage = "已有同名項目「\(trimmed)」"
			return
		}
		do {
			try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
			_reload()
		} catch {
			_alertMessage = "建立資料夾失敗：\(error.localizedDescription)"
		}
	}

	// MARK: 壓縮／解壓
	private func _zipSelected() {
		let items = _filteredItems.filter { _selectedPaths.contains($0.url.path) }
		_zip(items)
	}

	private func _zip(_ items: [FileItem]) {
		guard !items.isEmpty, !_isBusy else { return }
		_isBusy = true
		_busyText = "壓縮中…"
		let paths = items.map(\.url)
		let baseName = items.count == 1
			? (items[0].name as NSString).deletingPathExtension
			: "封存檔"
		let destination = Self._uniqueDestination(for: "\(baseName).zip", in: directory)
		Task.detached(priority: .userInitiated) {
			var zipError: String?
			do {
				try await Zip.zipFiles(
					paths: paths,
					zipFilePath: destination,
					password: nil,
					compression: .DefaultCompression,
					progress: nil
				)
			} catch {
				zipError = error.localizedDescription
			}
			let finalError = zipError
			await MainActor.run {
				_isBusy = false
				_isSelecting = false
				_selectedPaths = []
				_reload()
				if let finalError {
					_alertMessage = "壓縮失敗：\(finalError)"
				}
			}
		}
	}

	private func _unzip(_ item: FileItem, password: String?) {
		guard !_isBusy else { return }
		_isBusy = true
		_busyText = "解壓縮中…"
		let source = item.url
		let folderName = (item.name as NSString).deletingPathExtension
		let destination = Self._uniqueDestination(for: folderName, in: directory)
		Task.detached(priority: .userInitiated) {
			var unzipError: String?
			do {
				try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
				Zip.addCustomFileExtension("ipa")
				Zip.addCustomFileExtension("tipa")
				try Zip.unzipFile(
					source,
					destination: destination,
					overwrite: true,
					password: password,
					progress: nil
				)
			} catch {
				unzipError = error.localizedDescription
				try? FileManager.default.removeItem(at: destination)
			}
			let finalError = unzipError
			await MainActor.run {
				_isBusy = false
				_reload()
				if let finalError {
					if password == nil {
						// 可能是加密 ZIP，請使用者輸入密碼
						_unzipPassword = ""
						_isUnzipPasswordPresenting = true
					} else {
						_alertMessage = "解壓縮失敗：\(finalError)"
					}
				}
			}
		}
	}

	// MARK: 多選分享／刪除
	private func _shareSelected() {
		let urls = _filteredItems
			.filter { _selectedPaths.contains($0.url.path) }
			.map(\.url)
		guard !urls.isEmpty else { return }
		_shareItem = ShareItem(urls: urls)
	}

	private func _deleteSelected() {
		let items = _filteredItems.filter {
			_selectedPaths.contains($0.url.path) && !_isProtected($0)
		}
		var firstError: String?
		for item in items {
			do {
				try FileManager.default.removeItem(at: item.url)
			} catch {
				if firstError == nil { firstError = error.localizedDescription }
			}
		}
		_isSelecting = false
		_selectedPaths = []
		_reload()
		if let firstError {
			_alertMessage = "部分項目刪除失敗：\(firstError)"
		}
	}

	// MARK: 目錄讀取
	private func _reload() {
		let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
		guard let urls = try? FileManager.default.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: keys,
			options: _showHidden ? [] : [.skipsHiddenFiles]
		) else {
			_items = []
			return
		}

		_items = urls.map { url in
			let values = try? url.resourceValues(forKeys: Set(keys))
			let isDirectory = values?.isDirectory ?? false
			return FileItem(
				url: url,
				isDirectory: isDirectory,
				size: values?.fileSize.map(Int64.init),
				modified: values?.contentModificationDate,
				childCount: isDirectory
					? (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.count
					: nil
			)
		}
		.sorted { lhs, rhs in
			if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
			return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
		}
	}

	// MARK: 刪除
	private func _delete(_ item: FileItem) {
		guard !_isProtected(item) else { return }
		do {
			try FileManager.default.removeItem(at: item.url)
			_reload()
		} catch {
			_alertMessage = "刪除失敗：\(error.localizedDescription)"
		}
	}

	// MARK: 匯入
	/// fileImporter 選到的檔案先複製進目前目錄（內部目錄時改放根目錄），
	/// 複製在背景做（大 IPA 不卡 UI），完成後再進程式庫。
	private func _copyInAndImport(_ urls: [URL]) {
		guard !_isBusy else { return }
		_isBusy = true
		_busyText = "複製檔案中…"

		let destinationDirectory = _isInsideInternalDirectory
			? URL.documentsDirectory
			: directory

		Task.detached(priority: .userInitiated) {
			var copied: [URL] = []
			var firstError: String?
			for url in urls {
				let accessing = url.startAccessingSecurityScopedResource()
				defer { if accessing { url.stopAccessingSecurityScopedResource() } }
				do {
					let destination = Self._uniqueDestination(
						for: url.lastPathComponent,
						in: destinationDirectory
					)
					try FileManager.default.copyItem(at: url, to: destination)
					copied.append(destination)
				} catch {
					if firstError == nil { firstError = error.localizedDescription }
				}
			}
			let copiedURLs = copied
			let copyError = firstError
			await MainActor.run {
				_isBusy = false
				_reload()
				if copiedURLs.isEmpty {
					_alertMessage = "匯入失敗：\(copyError ?? "無法複製所選檔案")"
				} else {
					// 自動分發：IPA/TIPA 進程式庫，其餘檔案留在目前目錄
					let packages = copiedURLs.filter {
						["ipa", "tipa"].contains($0.pathExtension.lowercased())
					}
					let others = copiedURLs.filter {
						!["ipa", "tipa"].contains($0.pathExtension.lowercased())
					}
					if packages.isEmpty {
						_alertMessage = "已匯入 \(others.count) 個檔案到目前資料夾。"
					} else {
						_importToLibrary(packages, openSigningAfter: packages.count == 1 && others.isEmpty)
					}
				}
			}
		}
	}

	private static func _uniqueDestination(for fileName: String, in directory: URL) -> URL {
		let fileManager = FileManager.default
		var destination = directory.appendingPathComponent(fileName)
		guard fileManager.fileExists(atPath: destination.path) else { return destination }

		let base = (fileName as NSString).deletingPathExtension
		let ext = (fileName as NSString).pathExtension
		var counter = 2
		repeat {
			let candidateName = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
			destination = directory.appendingPathComponent(candidateName)
			counter += 1
		} while fileManager.fileExists(atPath: destination.path)
		return destination
	}

	/// 走 FR.handlePackageFile 把 IPA 進程式庫（與 LibraryView / 開檔匯入同一條路）。
	/// 多個檔案依序處理，避免同時解壓多個大 IPA。
	/// openSigningAfter 為 true 時，全部成功後找出新匯入的 App 開簽名頁。
	private func _importToLibrary(_ urls: [URL], openSigningAfter: Bool) {
		guard !_isBusy, !urls.isEmpty else { return }
		_isBusy = true
		_busyText = urls.count > 1 ? "匯入程式庫中（共 \(urls.count) 個）…" : "匯入程式庫中…"

		let knownUUIDs = Set(_fetchImportedApps().compactMap { $0.uuid })
		_importNext(
			urls: urls,
			index: 0,
			knownUUIDs: knownUUIDs,
			successCount: 0,
			firstError: nil,
			openSigningAfter: openSigningAfter
		)
	}

	private func _importNext(
		urls: [URL],
		index: Int,
		knownUUIDs: Set<String>,
		successCount: Int,
		firstError: String?,
		openSigningAfter: Bool
	) {
		guard index < urls.count else {
			_isBusy = false
			_reload()
			if successCount == 0 {
				_alertMessage = "匯入失敗：\(firstError ?? "無法處理此 IPA")"
			} else if openSigningAfter {
				if let newApp = _fetchImportedApps().first(where: { app in
					guard let uuid = app.uuid else { return false }
					return !knownUUIDs.contains(uuid)
				}) {
					_signingApp = AnyApp(base: newApp)
				} else {
					_alertMessage = "已匯入程式庫，請到「專案」頁開啟簽名。"
				}
			} else if let firstError {
				_alertMessage = "已匯入 \(successCount) 個 IPA，部分失敗：\(firstError)"
			} else {
				_alertMessage = "已匯入 \(successCount) 個 IPA 到程式庫，可到「專案」頁簽名。"
			}
			return
		}

		FR.handlePackageFile(urls[index]) { error in
			// FR 的 completion 在 MainActor 回呼
			_importNext(
				urls: urls,
				index: index + 1,
				knownUUIDs: knownUUIDs,
				successCount: successCount + (error == nil ? 1 : 0),
				firstError: firstError ?? error?.localizedDescription,
				openSigningAfter: openSigningAfter
			)
		}
	}

	private func _fetchImportedApps() -> [Imported] {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		return (try? Storage.shared.context.fetch(request)) ?? []
	}
}

// MARK: - 儲存空間分析
private struct StorageAnalysisView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var _rows: [(name: String, size: Int64)] = []
	@State private var _total: Int64 = 0
	@State private var _isLoading = true

	var body: some View {
		NavigationStack {
			List {
				if _isLoading {
					HStack(spacing: 12) {
						ProgressView()
						Text("計算中…")
							.foregroundStyle(.secondary)
					}
				} else {
					Section("SSign 佔用空間") {
						HStack {
							Text("文件目錄總計")
								.font(.system(size: 16, weight: .semibold))
							Spacer()
							Text(ByteCountFormatter.string(fromByteCount: _total, countStyle: .file))
								.foregroundStyle(.secondary)
						}
						ForEach(_rows, id: \.name) { row in
							HStack {
								Text(row.name)
									.font(.system(size: 15))
								Spacer()
								Text(ByteCountFormatter.string(fromByteCount: row.size, countStyle: .file))
									.font(.system(size: 14))
									.foregroundStyle(.secondary)
							}
						}
					}
					Section {
						Text("「已簽名／未簽名／證書／封存檔」為 App 內部資料夾，刪除其中的檔案會讓專案庫或證書的對應項目失效。")
							.font(.system(size: 13))
							.foregroundStyle(.secondary)
							.multilineTextAlignment(.leading)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
			}
			.listStyle(.insetGrouped)
			.navigationTitle("儲存空間分析")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button("完成") { dismiss() }
				}
			}
			.task {
				await _load()
			}
		}
	}

	private func _load() async {
		let result = await Task.detached(priority: .utility) { () -> ([(String, Int64)], Int64) in
			let displayNames = [
				"Signed": "已簽名",
				"Unsigned": "未簽名",
				"Certificates": "證書",
				"Archives": "封存檔"
			]
			var rows: [(String, Int64)] = []
			var total: Int64 = 0
			let root = URL.documentsDirectory
			let children = (try? FileManager.default.contentsOfDirectory(
				at: root,
				includingPropertiesForKeys: [.isDirectoryKey],
				options: []
			)) ?? []
			for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
				let size = Self._size(of: child)
				total += size
				rows.append((displayNames[child.lastPathComponent] ?? child.lastPathComponent, size))
			}
			let tmpSize = Self._size(of: FileManager.default.temporaryDirectory)
			rows.append(("暫存檔案", tmpSize))
			return (rows, total)
		}.value
		_rows = result.0.map { (name: $0.0, size: $0.1) }
		_total = result.1
		_isLoading = false
	}

	private static func _size(of url: URL) -> Int64 {
		let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
		if let values = try? url.resourceValues(forKeys: Set(keys)),
		   values.isDirectory != true {
			return Int64(values.fileSize ?? 0)
		}
		guard let enumerator = FileManager.default.enumerator(
			at: url,
			includingPropertiesForKeys: keys,
			options: []
		) else { return 0 }
		var total: Int64 = 0
		for case let child as URL in enumerator {
			if let values = try? child.resourceValues(forKeys: Set(keys)),
			   values.isDirectory != true {
				total += Int64(values.fileSize ?? 0)
			}
		}
		return total
	}
}

// MARK: - 剪貼簿檢視
private struct ClipboardView: View {
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					if let text = UIPasteboard.general.string, !text.isEmpty {
						Text("文字內容")
							.font(.system(size: 17, weight: .bold))
						Text(text)
							.font(.system(size: 15))
							.multilineTextAlignment(.leading)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(16)
							.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
							.overlay {
								RoundedRectangle(cornerRadius: 12, style: .continuous)
									.strokeBorder(SSignTheme.border, lineWidth: 1)
							}
					} else if let image = UIPasteboard.general.image {
						Text("圖片內容")
							.font(.system(size: 17, weight: .bold))
						Image(uiImage: image)
							.resizable()
							.aspectRatio(contentMode: .fit)
							.frame(maxWidth: .infinity)
							.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
					} else {
						SSignEmptyStateView(
							title: "剪貼簿是空的",
							systemImage: "clipboard",
							message: "目前剪貼簿沒有文字或圖片內容。"
						)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(16)
			}
			.navigationTitle("剪貼簿")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button("完成") { dismiss() }
				}
			}
		}
	}
}

// MARK: - 分享 sheet
private struct ActivityShareView: UIViewControllerRepresentable {
	let items: [Any]

	func makeUIViewController(context: Context) -> UIActivityViewController {
		UIActivityViewController(activityItems: items, applicationActivities: nil)
	}

	func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
