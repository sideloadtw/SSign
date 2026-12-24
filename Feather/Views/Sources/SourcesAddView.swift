//
//  SourcesAddView.swift
//  SSign — 新增軟體源（LCSign 軟體源訂閱：批次多連結／加密源匯入／精選）
//
//  後端不變：FR.handleSource 逐條加入、ASDeobfuscator 解碼加密源、
//  Storage.addSource／addSources。GitHub Releases 源與權杖後端尚無，不做假入口。
//

import SwiftUI
import NimbleViews
import AltSourceKit
import NimbleJSON
import OSLog
import UIKit.UIImpactFeedbackGenerator

// MARK: - View
struct SourcesAddView: View {
	typealias RepositoryDataHandler = Result<ASRepository, Error>
	@Environment(\.dismiss) var dismiss

	private let _dataService = NBFetchService()

	@State private var _filteredRecommendedSourcesData: [(url: URL, data: ASRepository)] = []
	private func _refreshFilteredRecommendedSourcesData() {
		let filtered = recommendedSourcesData
			.filter { (url, data) in
				let id = data.id ?? url.absoluteString
				return !Storage.shared.sourceExists(id)
			}
			.sorted { lhs, rhs in
				let lhsName = lhs.data.name ?? ""
				let rhsName = rhs.data.name ?? ""
				return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
			}
		_filteredRecommendedSourcesData = filtered
	}

	@State var recommendedSourcesData: [(url: URL, data: ASRepository)] = []
	let recommendedSources: [URL] = [
		"https://raw.githubusercontent.com/claration/Feather/refs/heads/main/app-repo.json",
		"https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json",
		"https://github.com/chachillie/Flycast-iOS/raw/main/flycast-ios.json",
		"https://xitrix.github.io/iTorrent/AltStore.json",
		"https://altstore.oatmealdome.me/",
		"https://raw.githubusercontent.com/LiveContainer/LiveContainer/refs/heads/main/apps.json",
		"https://pokemmo.com/altstore",
		"https://provenance-emu.com/apps.json",
		"https://community-apps.sidestore.io/sidecommunity.json",
		"https://alt.getutm.app",
		"https://raw.githubusercontent.com/paigely/Navic/refs/heads/master/app-repo.json",
		"https://stikdebug.xyz/index.json",
		"https://apps.manicemu.site/altstore",
		"https://alt.crystall1ne.dev",
		"https://mikevillarroel.github.io/mikebuilds-source/originals.json"
	].map { URL(string: $0)! }

	@State private var _isImporting = false
	@State private var _sourceURLsText = ""

	/// 輸入框解析出的連結（一行一個，批次訂閱）
	private var _parsedURLs: [String] {
		_sourceURLsText
			.components(separatedBy: .newlines)
			.map { $0.trimmingCharacters(in: .whitespaces) }
			.filter { !$0.isEmpty }
	}

	// MARK: Body
	var body: some View {
		NBNavigationView("新增軟體源", displayMode: .inline) {
			Form {
				Section {
					TextEditor(text: $_sourceURLsText)
						.font(.system(size: 15))
						.frame(minHeight: 72)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.overlay(alignment: .topLeading) {
							if _sourceURLsText.isEmpty {
								Text("貼上軟體源連結，一行一個可一次加入多個")
									.font(.system(size: 15))
									.foregroundStyle(.tertiary)
									.padding(.top, 8)
									.padding(.leading, 4)
									.allowsHitTesting(false)
							}
						}

					Button {
						if let paste = UIPasteboard.general.string {
							_sourceURLsText = _sourceURLsText.isEmpty
								? paste
								: _sourceURLsText + "\n" + paste
						}
					} label: {
						Label("從剪貼簿貼上", systemImage: "doc.on.clipboard")
							.font(.system(size: 15))
					}

					Button {
						_addSources()
					} label: {
						Text(_parsedURLs.count > 1 ? "加入 \(_parsedURLs.count) 個軟體源" : "加入訂閱")
							.font(.system(size: 16, weight: .semibold))
							.foregroundStyle(.white)
							.frame(maxWidth: .infinity, minHeight: 48)
							.background(
								_parsedURLs.isEmpty ? Color.secondary.opacity(0.4) : SSignTheme.accent,
								in: RoundedRectangle(cornerRadius: 12, style: .continuous)
							)
					}
					.buttonStyle(.plain)
					.disabled(_parsedURLs.isEmpty || _isImporting)
					.listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
				} header: {
					Text("軟體源連結")
				} footer: {
					Text("支援 AltStore 格式軟體源。加密源（ESign／KravaSign／MapleSign）請用下方「從剪貼簿匯入加密源」。")
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				}

				Section {
					Button {
						_isImporting = true
						_fetchImportedRepositories(UIPasteboard.general.string) {
							_isImporting = false
							dismiss()
						}
					} label: {
						Label("從剪貼簿匯入加密源", systemImage: "lock.open")
							.font(.system(size: 15))
					}
					.disabled(_isImporting)

					Button {
						let sources = Storage.shared.getSources()
						guard !sources.isEmpty else {
							UIAlertController.showAlertWithOk(
								title: "錯誤",
								message: "目前沒有可匯出的軟體源"
							)
							return
						}
						UIPasteboard.general.string = sources.compactMap {
							$0.sourceURL?.absoluteString
						}.joined(separator: "\n")
						UIAlertController.showAlertWithOk(
							title: "成功",
							message: "軟體源連結已複製到剪貼簿"
						) {
							dismiss()
						}
					} label: {
						Label("匯出全部訂閱到剪貼簿", systemImage: "doc.on.doc")
							.font(.system(size: 15))
					}
				} header: {
					Text("匯入／匯出")
				} footer: {
					Text("加密源匯入支援 ESign、KravaSign、MapleSign 的分享碼；匯出為一行一個連結，可在其他裝置批次貼上。")
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				}

				if !_filteredRecommendedSourcesData.isEmpty {
					Section("精選軟體源") {
						ForEach(_filteredRecommendedSourcesData, id: \.url) { (url, source) in
							HStack(spacing: 8) {
								FRIconCellView(
									title: source.name ?? "未知軟體源",
									subtitle: "\(source.apps.count) 個 App · \(url.absoluteString)",
									iconUrl: source.currentIconURL
								)
								Button {
									Storage.shared.addSource(url, repository: source) { _ in
										_refreshFilteredRecommendedSourcesData()
									}
								} label: {
									Text("訂閱")
										.font(.system(size: 13, weight: .semibold))
										.foregroundStyle(SSignTheme.accent)
										.padding(.horizontal, 16)
										.frame(minHeight: 28)
										.background(SSignTheme.accent.opacity(0.18), in: Capsule())
								}
								.buttonStyle(.borderless)
							}
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)

				if _isImporting {
					ToolbarItem(placement: .confirmationAction) {
						ProgressView()
					}
				}
			}
			.animation(.default, value: _filteredRecommendedSourcesData.map { $0.data.id ?? "" })
			.task {
				await _fetchRecommendedRepositories()
			}
		}
	}

	/// 批次訂閱：逐條走既有 FR.handleSource；單條成功後關閉，多條全部送出後關閉。
	private func _addSources() {
		let urls = _parsedURLs
		guard !urls.isEmpty else { return }
		if urls.count == 1 {
			FR.handleSource(urls[0]) {
				dismiss()
			}
		} else {
			for url in urls {
				FR.handleSource(url) { }
			}
			dismiss()
		}
	}

	private func _fetchRecommendedRepositories() async {
		let fetched = await _concurrentFetchRepositories(from: recommendedSources)
		await MainActor.run {
			recommendedSourcesData = fetched
			_refreshFilteredRecommendedSourcesData()
		}
	}

	private func _fetchImportedRepositories(
		_ code: String?,
		competion: @escaping () -> Void
	) {
		guard let code, !code.isEmpty else {
			_isImporting = false
			UIAlertController.showAlertWithOk(title: "錯誤", message: "剪貼簿裡沒有可匯入的內容")
			return
		}

		let handler = ASDeobfuscator(with: code)
		let repoUrls = handler.decode().compactMap { URL(string: $0) }
		guard !repoUrls.isEmpty else {
			_isImporting = false
			UIAlertController.showAlertWithOk(title: "錯誤", message: "無法辨識剪貼簿內容，請確認是加密源分享碼")
			return
		}

		Task {
			let fetched = await _concurrentFetchRepositories(from: repoUrls)

			let dict = Dictionary(fetched, uniquingKeysWith: { first, _ in first })

			await MainActor.run {
				Storage.shared.addSources(repos: dict) { _ in
					competion()
				}
			}
		}
	}

	private func _concurrentFetchRepositories(
		from urls: [URL]
	) async -> [(url: URL, data: ASRepository)] {
		var results: [(url: URL, data: ASRepository)] = []

		let dataService = _dataService

		await withTaskGroup(of: Void.self) { group in
			for url in urls {
				group.addTask {
					await withCheckedContinuation { continuation in
						dataService.fetch<ASRepository>(from: url) { (result: RepositoryDataHandler) in
							switch result {
							case .success(let repo):
								Task { @MainActor in
									results.append((url: url, data: repo))
								}
							case .failure(let error):
								Logger.misc.error("Failed to fetch \(url): \(error.localizedDescription)")
							}
							continuation.resume()
						}
					}
				}
			}
			await group.waitForAll()
		}

		return results
	}
}
