//
//  FileManagerView.swift
//  SSign — 檔案管理器（v1.2）
//
//  瀏覽 App 文件目錄（Documents），可進子目錄；
//  顯示大小 / 修改日期；匯入 IPA（fileImporter 先複製進目前目錄，
//  再走 FR.handlePackageFile 進程式庫）；刪除（滑動 / 長按，皆先確認）；
//  分享（ShareLink / 分享 sheet）；點 .ipa / .tipa 匯入後直接開簽名頁。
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

private struct ShareItem: Identifiable {
	let id = UUID()
	let url: URL
}

// MARK: - View
struct FileManagerView: View {
	/// 目前瀏覽的目錄；預設 Documents 根目錄，子目錄 push 新的 FileManagerView。
	var directory: URL = .documentsDirectory

	@State private var _items: [FileItem] = []
	@State private var _searchText = ""
	@State private var _isImportingPresenting = false
	@State private var _isBusy = false
	@State private var _busyText = ""
	@State private var _pendingDelete: FileItem?
	@State private var _shareItem: ShareItem?
	@State private var _signingApp: AnyApp?
	@State private var _alertMessage: String?

	private static let _internalDirectoryNames: Set<String> = [
		"Signed", "Unsigned", "Certificates", "Archives"
	]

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
		guard !_searchText.isEmpty else { return _items }
		return _items.filter { $0.name.localizedCaseInsensitiveContains(_searchText) }
	}

	// MARK: Body
	var body: some View {
		List {
			if _filteredItems.isEmpty {
				_emptyRow()
			} else {
				ForEach(_filteredItems) { item in
					_row(item)
				}
			}

			if _isRoot {
				HStack(alignment: .top, spacing: 8) {
					Image(systemName: "info.circle")
						.foregroundStyle(.secondary)
					Text("Signed／Unsigned／Certificates／Archives 為 App 內部資料夾，不可刪除；刪除其中的檔案會讓專案庫或證書的對應項目失效。點 .ipa 檔會匯入程式庫並開啟簽名頁。")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				.padding(.vertical, 4)
				.listRowBackground(Color.clear)
			}
		}
		.navigationTitle(_isRoot ? "檔案" : directory.lastPathComponent)
		.navigationBarTitleDisplayMode(_isRoot ? .automatic : .inline)
		.searchable(text: $_searchText, prompt: "搜尋檔案")
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Button {
					_isImportingPresenting = true
				} label: {
					Label("匯入 IPA", systemImage: "square.and.arrow.down")
				}
				.disabled(_isBusy)
				.accessibilityLabel("匯入 IPA")
			}
		}
		.refreshable { _reload() }
		.onAppear { _reload() }
		.overlay(alignment: .bottom) {
			if _isBusy {
				HStack(spacing: 10) {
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
		.fileImporter(
			isPresented: $_isImportingPresenting,
			allowedContentTypes: [.ipa, .tipa],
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
			ActivityShareView(items: [item.url])
				.ignoresSafeArea()
		}
		.confirmationDialog(
			"刪除檔案？",
			isPresented: Binding(
				get: { _pendingDelete != nil },
				set: { if !$0 { _pendingDelete = nil } }
			),
			titleVisibility: .visible,
			presenting: _pendingDelete
		) { item in
			Button("刪除「\(item.name)」", role: .destructive) {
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
	}

	// MARK: 列
	@ViewBuilder
	private func _row(_ item: FileItem) -> some View {
		Group {
			if item.isDirectory {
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
			Image(systemName: _iconName(for: item))
				.font(.title3)
				.foregroundStyle(_iconColor(for: item))
				.frame(width: 32, height: 32)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(item.name)
						.lineLimit(2)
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
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer(minLength: 0)
			if item.isPackage {
				Image(systemName: "signature")
					.font(.footnote)
					.foregroundStyle(SSignTheme.accent)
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
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
			if _searchText.isEmpty {
				Button {
					_isImportingPresenting = true
				} label: {
					Label("匯入 IPA", systemImage: "square.and.arrow.down")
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
			return "「\(item.name)」位於 App 內部資料夾 \(firstComponent) 中，刪除可能讓專案庫或證書的對應項目失效，且無法復原。"
		}
		return "「\(item.name)」將被永久刪除，無法復原。"
	}

	// MARK: 目錄讀取
	private func _reload() {
		let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
		guard let urls = try? FileManager.default.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: keys,
			options: [.skipsHiddenFiles]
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
					_importToLibrary(copiedURLs, openSigningAfter: copiedURLs.count == 1)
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

// MARK: - 分享 sheet
private struct ActivityShareView: UIViewControllerRepresentable {
	let items: [Any]

	func makeUIViewController(context: Context) -> UIActivityViewController {
		UIActivityViewController(activityItems: items, applicationActivities: nil)
	}

	func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
