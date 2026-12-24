//
//  SourceAppsView.swift
//  SSign — 源內 App 清單（LCSign：公告列＋App 清單，點 App 進詳情下載）
//
//  後端不變：SourcesViewModel.sources 資料、排序／搜尋狀態。
//  單一軟體源顯示其公告（可在應用頁關閉）；全部應用即全源搜尋。
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

// MARK: - Extension: View (Sort)
extension SourceAppsView {
	enum SortOption: String, CaseIterable {
		case `default` = "default"
		case name
		case date

		var displayName: String {
			switch self {
			case .default: "預設排序"
			case .name: "依名稱"
			case .date: "依更新日期"
			}
		}
	}
}

// MARK: - View
struct SourceAppsView: View {
	@AppStorage("Feather.sortOptionRawValue") private var _sortOptionRawValue: String = SortOption.default.rawValue
	@AppStorage("Feather.sortAscending") private var _sortAscending: Bool = true
	@AppStorage("SSign.sourcesShowAnnouncements") private var _showAnnouncements = true

	@State private var _sortOption: SortOption = .default
	@State private var _selectedRoute: SourceAppRoute?

	@State var isLoading = true
	@State var hasLoadedOnce = false
	@State private var _searchText = ""

	private var _navigationTitle: String {
		if object.count == 1 {
			object[0].name ?? "未知軟體源"
		} else {
			"全部應用（\(object.count) 個軟體源）"
		}
	}

	private var _totalAppCount: Int {
		_sourceContexts?.reduce(0) { $0 + $1.repository.apps.count } ?? 0
	}

	var object: [AltSource]
	@ObservedObject var viewModel: SourcesViewModel
	@State private var _sourceContexts: [SourceRepositoryContext]?

	// MARK: Body
	var body: some View {
		ZStack {
			if
				let _sourceContexts,
				!_sourceContexts.isEmpty
			{
				if _totalAppCount == 0 {
					ContentUnavailableView {
						Label("此軟體源沒有 App", systemImage: "tray")
					} description: {
						Text("軟體源已載入，但目前沒有可下載的 App。")
					}
				} else {
					SourceAppsTableRepresentableView(
						sourceContexts: _sourceContexts,
						searchText: $_searchText,
						sortOption: $_sortOption,
						sortAscending: $_sortAscending,
						showAnnouncements: _showAnnouncements,
						onSelect: { self._selectedRoute = $0 }
					)
					.ignoresSafeArea()
				}
			} else if viewModel.isFinished, _sourceContexts != nil {
				ContentUnavailableView {
					Label("無法載入軟體源", systemImage: "wifi.exclamationmark")
				} description: {
					Text("請確認網路連線與軟體源連結是否正確，再回到應用頁下拉重新整理。")
				}
			} else {
				VStack(spacing: 12) {
					ProgressView()
					Text("載入軟體源中…")
						.font(.system(size: 14))
						.foregroundStyle(.secondary)
				}
			}
		}
		.navigationTitle(_navigationTitle)
		.searchable(text: $_searchText, prompt: object.count == 1 ? "搜尋 App" : "搜尋所有軟體源的 App")
		.toolbarTitleMenu {
			if
				let _sourceContexts,
				_sourceContexts.count == 1
			{
				if let url = _sourceContexts[0].repository.website {
					Button("造訪官方網站", systemImage: "globe") {
						UIApplication.open(url)
					}
				}

				if let url = _sourceContexts[0].repository.patreonURL {
					Button("造訪 Patreon", systemImage: "dollarsign.circle") {
						UIApplication.open(url)
					}
				}
				Divider()
			}

			Button("複製軟體源連結", systemImage: "doc.on.doc") {
				guard !object.isEmpty else {
					UIAlertController.showAlertWithOk(
						title: "錯誤",
						message: "沒有可複製的軟體源"
					)
					return
				}
				UIPasteboard.general.string = object.compactMap {
					$0.sourceURL?.absoluteString
				}.joined(separator: "\n")
				UIAlertController.showAlertWithOk(
					title: "成功",
					message: "軟體源連結已複製到剪貼簿"
				)
			}
		}
		.toolbar {
			NBToolbarMenu(
				systemImage: "line.3.horizontal.decrease",
				style: .icon,
				placement: .topBarTrailing
			) {
				_sortActions()
			}
		}
		.onAppear {
			if !hasLoadedOnce, viewModel.isFinished {
				_load()
				hasLoadedOnce = true
			}
			_sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .default
		}
		.onChange(of: viewModel.isFinished) { _ in
			_load()
		}
		.onChange(of: viewModel.sources.count) { _ in
			_load()
		}
		.onChange(of: _sortOption) { newValue in
			_sortOptionRawValue = newValue.rawValue
		}
		.navigationDestinationIfAvailable(item: $_selectedRoute) { route in
			SourceAppsDetailView(
				sourceURL: route.sourceURL,
				source: route.source,
				app: route.app
			)
		}
	}

	private func _load() {
		isLoading = true

		Task {
			let loadedSources = object.compactMap { source -> SourceRepositoryContext? in
				guard let repository = viewModel.sources[source] else { return nil }
				return SourceRepositoryContext(sourceURL: source.sourceURL, repository: repository)
			}
			_sourceContexts = loadedSources
			withAnimation(.easeIn(duration: 0.2)) {
				isLoading = false
			}
		}
	}

	struct SourceRepositoryContext: Equatable {
		let sourceURL: URL?
		let repository: ASRepository

		static func == (lhs: SourceRepositoryContext, rhs: SourceRepositoryContext) -> Bool {
			lhs.sourceURL == rhs.sourceURL &&
			lhs.repository.id == rhs.repository.id &&
			lhs.repository.name == rhs.repository.name &&
			lhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" } ==
			rhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" }
		}
	}

	struct SourceAppRoute: Identifiable, Hashable {
		let sourceURL: URL?
		let source: ASRepository
		let app: ASRepository.App
		let id: String = UUID().uuidString
	}
}

// MARK: - Extension: View (Sort)
extension SourceAppsView {
	@ViewBuilder
	private func _sortActions() -> some View {
		Section("排序方式") {
			ForEach(SortOption.allCases, id: \.displayName) { opt in
				_sortButton(for: opt)
			}
		}
	}

	private func _sortButton(for option: SortOption) -> some View {
		Button {
			if _sortOption == option {
				_sortAscending.toggle()
			} else {
				_sortOption = option
				_sortAscending = true
			}
		} label: {
			HStack {
				Text(option.displayName)
				Spacer()
				if _sortOption == option {
					Image(systemName: _sortAscending ? "chevron.up" : "chevron.down")
				}
			}
		}
	}
}

extension View {
	@ViewBuilder
	func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
		item: Binding<Item?>,
		@ViewBuilder destination: @escaping (Item) -> Destination
	) -> some View {
		if #available(iOS 17, *) {
			self.navigationDestination(item: item, destination: destination)
		} else {
			self
		}
	}
}
