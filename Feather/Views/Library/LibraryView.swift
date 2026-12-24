//
//  LibraryView.swift
//  Feather
//
//  SSign v1.4 組D：專案頁（照 LCSign 工作區清單重做）。
//  匯入 IPA 是頁面最上方的大入口；專案分「未簽名／已簽名」兩區，
//  點卡片進簽名工作區。搜尋、編輯多選刪除、更新檢查與
//  Feather.installApp／shareApp 通知交接維持原綁定。
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
struct LibraryView: View {
	@StateObject var downloadManager = DownloadManager.shared
	@StateObject var updateManager = UpdateManager.shared

	@State private var _selectedInfoAppPresenting: AnyApp?
	@State private var _selectedSigningAppPresenting: AnyApp?
	@State private var _selectedInstallAppPresenting: AnyApp?
	@State private var _isImportingPresenting = false
	@State private var _isDownloadingPresenting = false
	@State private var _alertDownloadString: String = "" // for _isDownloadingPresenting
	@State private var _updateCheckRotation = 0.0
	@State private var _isUpdateCheckCompleteVisible = false

	// MARK: Selection State
	@State private var _selectedAppUUIDs: Set<String> = []
	@State private var _editMode: EditMode = .inactive

	@State private var _searchText = ""
	@State private var _selectedScope: Scope = .all

	@Namespace private var _namespace

	private func filteredAndSortedApps<T>(from apps: FetchedResults<T>) -> [T] where T: NSManagedObject {
		apps.filter {
			_searchText.isEmpty ||
				(($0.value(forKey: "name") as? String)?.localizedCaseInsensitiveContains(_searchText) ?? false) ||
				(($0.value(forKey: "identifier") as? String)?.localizedCaseInsensitiveContains(_searchText) ?? false)
		}
	}

	private var _filteredSignedApps: [Signed] {
		filteredAndSortedApps(from: _signedApps)
	}

	private var _filteredImportedApps: [Imported] {
		filteredAndSortedApps(from: _importedApps)
	}

	private var _hasAnyApp: Bool {
		!_signedApps.isEmpty || !_importedApps.isEmpty
	}

	private var _hasFilteredApp: Bool {
		!_filteredSignedApps.isEmpty || !_filteredImportedApps.isEmpty
	}

	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _importedApps: FetchedResults<Imported>

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	// MARK: Body
	var body: some View {
		NBNavigationView("專案") {
			NBListAdaptable {
				if _hasAnyApp, !_editMode.isEditing {
					_importSection
				}

				if
					!_filteredImportedApps.isEmpty,
					_selectedScope == .all || _selectedScope == .imported
				{
					NBSection(
						"未簽名專案",
						secondary: "\(_filteredImportedApps.count) 個",
						systemName: "app.dashed"
					) {
						ForEach(_filteredImportedApps, id: \.uuid) { app in
							_projectCell(app)
						}
					}
				}

				if
					!_filteredSignedApps.isEmpty,
					_selectedScope == .all || _selectedScope == .signed
				{
					NBSection(
						"已簽名專案",
						secondary: "\(_filteredSignedApps.count) 個",
						systemName: "checkmark.seal"
					) {
						ForEach(_filteredSignedApps, id: \.uuid) { app in
							_projectCell(app)
						}
					}
				}
			}
			.searchable(text: $_searchText, placement: .platform(), prompt: "搜尋專案名稱或 Bundle ID")
			.compatSearchScopes($_selectedScope) {
				ForEach(Scope.allCases, id: \.displayName) { scope in
					Text(scope.displayName).tag(scope)
				}
			}
			.scrollDismissesKeyboard(.interactively)
			.overlay {
				if !_hasAnyApp {
					_emptyState
				} else if !_hasFilteredApp {
					_noSearchResultState
				}
			}
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					EditButton()
						.disabled(!_hasAnyApp)
				}

				if _editMode.isEditing {
					NBToolbarButton(
						_selectedAppUUIDs.isEmpty ? "刪除" : "刪除（\(_selectedAppUUIDs.count)）",
						systemImage: "trash",
						isDisabled: _selectedAppUUIDs.isEmpty
					) {
						_bulkDeleteSelectedApps()
					}
				} else {
					ToolbarItem(placement: .topBarTrailing) {
						Button {
							Task {
								await _checkForUpdates()
							}
						} label: {
							Image(systemName: _isUpdateCheckCompleteVisible ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
								.rotationEffect(.degrees(_updateCheckRotation))
								.animation(
									updateManager.isChecking
										? .linear(duration: 0.8).repeatForever(autoreverses: false)
										: .default,
									value: _updateCheckRotation
								)
						}
						.disabled(updateManager.isChecking)
						.accessibilityLabel("檢查專案更新")
					}
				}
			}
			.environment(\.editMode, $_editMode)
			.sheet(item: $_selectedInfoAppPresenting) { app in
				LibraryInfoView(app: app.base)
			}
			.sheet(item: $_selectedInstallAppPresenting) { app in
				InstallPreviewView(app: app.base, isSharing: app.archive)
					.presentationDetents([.height(320)])
					.presentationDragIndicator(.visible)
			}
			.fullScreenCover(item: $_selectedSigningAppPresenting) { app in
				SigningView(app: app.base)
					.compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
			}
			#if targetEnvironment(macCatalyst)
			.fileImporter(
				isPresented: $_isImportingPresenting,
				allowedContentTypes: [.ipa, .tipa],
				allowsMultipleSelection: true
			) { result in
				guard let urls = try? result.get() else { return }
				for url in urls {
					let id = "FeatherManualDownload_\(UUID().uuidString)"
					let dl = downloadManager.startArchive(from: url, id: id)
					try? downloadManager.handlePachageFile(url: url, dl: dl)
				}
			}
			#else
			.sheet(isPresented: $_isImportingPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.ipa, .tipa],
					allowsMultipleSelection: true,
					onDocumentsPicked: { urls in
						guard !urls.isEmpty else { return }

						for url in urls {
							let id = "FeatherManualDownload_\(UUID().uuidString)"
							let dl = downloadManager.startArchive(from: url, id: id)
							try? downloadManager.handlePachageFile(url: url, dl: dl)
						}
					}
				)
				.ignoresSafeArea()
			}
			#endif
			.alert("從 URL 匯入 IPA", isPresented: $_isDownloadingPresenting) {
				TextField("https://…/app.ipa", text: $_alertDownloadString)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.keyboardType(.URL)
				Button(.localized("Cancel"), role: .cancel) {
					_alertDownloadString = ""
				}
				Button("匯入") {
					if let url = URL(string: _alertDownloadString) {
						_ = downloadManager.startDownload(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
					}
					_alertDownloadString = ""
				}
			} message: {
				Text("貼上 IPA 下載連結，下載完成後會出現在未簽名專案。")
			}
			.onReceive(NotificationCenter.default.publisher(for: Notification.Name("Feather.installApp"))) { _ in
				if let latest = _signedApps.first {
					_selectedInstallAppPresenting = AnyApp(base: latest)
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: Notification.Name("Feather.shareApp"))) { _ in
				if let latest = _signedApps.first {
					_selectedInstallAppPresenting = AnyApp(base: latest, archive: true)
				}
			}
			.onChange(of: _editMode) { mode in
				if mode == .inactive {
					_selectedAppUUIDs.removeAll()
				}
			}
			.onChange(of: updateManager.isChecking) { isChecking in
				_handleUpdateCheckStateChange(isChecking)
			}
		}
	}
}

// MARK: - Extension: View
extension LibraryView {
	/// 匯入入口：頁面最上方的大按鈕，不藏在「＋」選單裡
	@ViewBuilder
	private var _importSection: some View {
		NBSection("匯入", systemName: "square.and.arrow.down.on.square") {
			Button {
				_isImportingPresenting = true
			} label: {
				Label("匯入 IPA 建立專案", systemImage: "plus.circle.fill")
					.font(.headline)
					.frame(maxWidth: .infinity, alignment: .center)
					.frame(minHeight: 32)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)

			HStack(spacing: 12) {
				Button {
					_isDownloadingPresenting = true
				} label: {
					Label("從 URL 匯入", systemImage: "globe")
						.frame(maxWidth: .infinity, alignment: .center)
				}
				.buttonStyle(.bordered)
				.controlSize(.large)
			}
		} footer: {
			Text("匯入後點專案卡片進工作區：注入插件、修改名稱／識別碼／圖示，再簽名安裝。")
		}
	}

	@ViewBuilder
	private func _projectCell(_ app: AppInfoPresentable) -> some View {
		LibraryCellView(
			app: app,
			selectedInfoAppPresenting: $_selectedInfoAppPresenting,
			selectedSigningAppPresenting: $_selectedSigningAppPresenting,
			selectedInstallAppPresenting: $_selectedInstallAppPresenting,
			selectedAppUUIDs: $_selectedAppUUIDs
		)
		.compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
		.listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
		.listRowSeparator(.hidden)
		.listRowBackground(Color.clear)
	}

	@ViewBuilder
	private var _emptyState: some View {
		VStack(spacing: 16) {
			Image(systemName: "app.dashed")
				.font(.system(size: 52))
				.foregroundStyle(.secondary)

			VStack(spacing: 6) {
				Text("還沒有專案")
					.font(.title3.bold())
				Text("匯入 IPA 建立第一個專案，\n之後注入插件、修改與簽名都在工作區完成。")
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.fixedSize(horizontal: false, vertical: true)
			}

			Button {
				_isImportingPresenting = true
			} label: {
				Label("匯入 IPA 建立專案", systemImage: "plus.circle.fill")
					.font(.headline)
					.frame(maxWidth: .infinity, alignment: .center)
					.frame(minHeight: 32)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)

			HStack(spacing: 12) {
				Button {
					_isDownloadingPresenting = true
				} label: {
					Label("從 URL 匯入", systemImage: "globe")
						.frame(maxWidth: .infinity, alignment: .center)
				}
				.buttonStyle(.bordered)
				.controlSize(.large)
			}
		}
		.padding(.horizontal, 32)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	@ViewBuilder
	private var _noSearchResultState: some View {
		VStack(spacing: 8) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 36))
				.foregroundStyle(.secondary)
			Text("找不到符合的專案")
				.font(.headline)
			Text("換個關鍵字，或清除搜尋再看全部專案。")
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		.padding(.horizontal, 32)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

// MARK: - Extension: Bulk Delete
extension LibraryView {
	private func _bulkDeleteSelectedApps() {
		let selectedApps = _getAllApps().filter { app in
			guard let uuid = app.uuid else { return false }
			return _selectedAppUUIDs.contains(uuid)
		}

		for app in selectedApps {
			Storage.shared.deleteApp(for: app)
		}

		_selectedAppUUIDs.removeAll()
	}

	private func _getAllApps() -> [AppInfoPresentable] {
		var allApps: [AppInfoPresentable] = []

		if _selectedScope == .all || _selectedScope == .imported {
			allApps.append(contentsOf: _filteredImportedApps)
		}

		if _selectedScope == .all || _selectedScope == .signed {
			allApps.append(contentsOf: _filteredSignedApps)
		}

		return allApps
	}

	private func _checkForUpdates() async {
		let localApps = _signedApps.map { $0 as AppInfoPresentable } + _importedApps.map { $0 as AppInfoPresentable }
		await updateManager.checkForUpdates(
			sources: Array(_sources),
			localApps: localApps
		)
	}

	private func _handleUpdateCheckStateChange(_ isChecking: Bool) {
		if isChecking {
			_isUpdateCheckCompleteVisible = false
			_updateCheckRotation = 0
			withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) {
				_updateCheckRotation = 360
			}
		} else {
			withAnimation(.none) {
				_updateCheckRotation = 0
			}

			_isUpdateCheckCompleteVisible = true
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 900_000_000)
				if !updateManager.isChecking {
					_isUpdateCheckCompleteVisible = false
				}
			}
		}
	}
}

// MARK: - Extension: View (Sort)
extension LibraryView {
	enum Scope: CaseIterable {
		case all
		case imported
		case signed

		var displayName: String {
			switch self {
			case .all: return "全部"
			case .imported: return "未簽名"
			case .signed: return "已簽名"
			}
		}
	}
}
