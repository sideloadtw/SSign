//
//  SourcesView.swift
//  SSign — 應用頁（LCSign 發現／軟體源：清單 → 源內 App → 詳情下載）
//
//  勾選功能入口：軟體源訂閱（新增／刪除）、發現全部應用、全源搜尋、
//  精選（新增頁內）、公告顯示開關、源顯示方式、內建瀏覽器。
//  後端不變：SourcesViewModel.fetchSources、Storage 訂閱資料。
//

import CoreData
import AltSourceKit
import SwiftUI
import NimbleViews

// MARK: - View
struct SourcesView: View {
	@StateObject var viewModel = SourcesViewModel.shared
	@State private var _isAddingPresenting = false
	@State private var _isBrowserPresenting = false
	@State private var _searchText = ""

	/// 源顯示方式：是否在源內 App 清單頂部顯示公告
	@AppStorage("SSign.sourcesShowAnnouncements") private var _showAnnouncements = true
	/// 源顯示方式：App 列是否顯示說明（沿用既有設定鍵）
	@AppStorage("Feather.storeCellAppearance") private var _storeCellAppearance: Int = 0

	private var _filteredSources: [AltSource] {
		_sources.filter {
			_searchText.isEmpty
				|| ($0.name?.localizedCaseInsensitiveContains(_searchText) ?? false)
				|| ($0.sourceURL?.absoluteString.localizedCaseInsensitiveContains(_searchText) ?? false)
		}
	}

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	// MARK: Body
	var body: some View {
		NBNavigationView("應用") {
			List {
				Section {
					// 新增軟體源入口（明顯整列）
					Button {
						_isAddingPresenting = true
					} label: {
						HStack(spacing: 12) {
							Image(systemName: "plus.circle.fill")
								.font(.system(size: 28))
								.foregroundStyle(SSignTheme.accent)
								.frame(width: 52, height: 52)
							VStack(alignment: .leading, spacing: 2) {
								Text("新增軟體源")
									.font(.system(size: 16, weight: .semibold))
									.foregroundStyle(.primary)
								Text("貼上連結訂閱，支援一次加入多個")
									.font(.system(size: 13))
									.foregroundStyle(.secondary)
							}
							.frame(maxWidth: .infinity, alignment: .leading)
							Image(systemName: "chevron.right")
								.font(.system(size: 13, weight: .semibold))
								.foregroundStyle(.tertiary)
						}
						.padding(.vertical, 2)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)

					// 發現／全源搜尋
					if !_sources.isEmpty {
						NavigationLink {
							SourceAppsView(object: Array(_sources), viewModel: viewModel)
						} label: {
							HStack(spacing: 12) {
								Image(systemName: "square.grid.2x2.fill")
									.font(.system(size: 24))
									.foregroundStyle(SSignTheme.accentBlue)
									.frame(width: 52, height: 52)
								VStack(alignment: .leading, spacing: 2) {
									Text("全部應用")
										.font(.system(size: 16, weight: .semibold))
										.foregroundStyle(.primary)
									Text("瀏覽並搜尋所有軟體源的 App")
										.font(.system(size: 13))
										.foregroundStyle(.secondary)
								}
								.frame(maxWidth: .infinity, alignment: .leading)
							}
							.padding(.vertical, 2)
							.contentShape(Rectangle())
						}
					}
				}

				if !_filteredSources.isEmpty {
					Section("我的軟體源（\(_filteredSources.count)）") {
						ForEach(_filteredSources) { source in
							NavigationLink {
								SourceAppsView(object: [source], viewModel: viewModel)
							} label: {
								SourcesCellView(
									source: source,
									appCount: viewModel.sources[source]?.apps.count
								)
							}
						}
					}
				} else if !_sources.isEmpty {
					Section {
						Text("找不到符合「\(_searchText)」的軟體源")
							.font(.system(size: 15))
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
			}
			.listStyle(.insetGrouped)
			.searchable(text: $_searchText, prompt: "搜尋軟體源")
			.overlay {
				if _sources.isEmpty {
					ContentUnavailableView {
						Label("尚無訂閱軟體源", systemImage: "globe.desk.fill")
					} description: {
						Text("新增第一個軟體源，開始瀏覽與下載 App。")
					} actions: {
						Button {
							_isAddingPresenting = true
						} label: {
							Text("新增軟體源")
								.font(.system(size: 15, weight: .semibold))
								.foregroundStyle(.white)
								.padding(.horizontal, 20)
								.frame(minHeight: 44)
								.background(SSignTheme.accentGradient, in: Capsule())
						}
						.buttonStyle(.plain)
					}
				}
			}
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button {
							_isAddingPresenting = true
						} label: {
							Label("新增軟體源", systemImage: "plus")
						}
						Button {
							_isBrowserPresenting = true
						} label: {
							Label("內建瀏覽器", systemImage: "safari")
						}
						Divider()
						Section("顯示方式") {
							Toggle(isOn: $_showAnnouncements) {
								Label("顯示軟體源公告", systemImage: "megaphone")
							}
							Toggle(isOn: Binding(
								get: { _storeCellAppearance != 0 },
								set: { _storeCellAppearance = $0 ? 1 : 0 }
							)) {
								Label("App 列顯示說明", systemImage: "text.alignleft")
							}
						}
					} label: {
						Image(systemName: "ellipsis.circle")
					}
					.accessibilityLabel("更多操作")
				}
			}
			.refreshable {
				await viewModel.fetchSources(_sources, refresh: true)
			}
			.sheet(isPresented: $_isAddingPresenting) {
				SourcesAddView()
			}
			.sheet(isPresented: $_isBrowserPresenting) {
				SourcesBrowserView()
			}
		}
		.task(id: Array(_sources)) {
			await viewModel.fetchSources(_sources)
		}
	}
}
