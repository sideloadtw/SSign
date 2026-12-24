//
//  SigningEntitlementsView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//
//  SSign v1.2：除了自選 entitlements 檔案，補上「目前 entitlements」
//  唯讀檢視（執行檔 Mach-O + embedded.mobileprovision，見 EntitlementsReader），
//  key-value 列表、長按可複製、每區可複製全部（XML plist）。
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningEntitlementsView: View {
	@State private var _isAddingPresenting = false
	@State private var _sources: [EntitlementsReader.Source] = []
	@State private var _isLoaded = false
	@State private var _copiedSourceID: String?

	@Binding var bindingValue: URL?

	/// 要簽名的 App（顯示它目前的 entitlements）；未傳入時只顯示自訂檔案區。
	var app: AppInfoPresentable? = nil

	// MARK: Body
	var body: some View {
		NBList("權限（Entitlements）") {
			_customFileSection()

			if app != nil, !_isLoaded {
				NBSection("目前權限", systemName: "doc.plaintext") {
					HStack(spacing: 12) {
						ProgressView()
							.frame(width: 28, alignment: .center)
						Text("讀取目前權限中…")
							.foregroundStyle(.secondary)
					}
				}
			}

			if app != nil, _isLoaded, _currentSources.isEmpty {
				NBSection("目前權限", systemName: "doc.plaintext") {
					Text("讀不到目前的 entitlements：執行檔沒有內嵌內容，App 內也沒有 embedded.mobileprovision（App Store 版 App 通常如此）。")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			ForEach(_sources) { source in
				_sourceSection(source)
			}
		}
		.sheet(isPresented: $_isAddingPresenting) {
			FileImporterRepresentableView(
				allowedContentTypes:  [.xmlPropertyList, .plist, .entitlements],
				onDocumentsPicked: { urls in
					guard let selectedFileURL = urls.first else { return }

					FileManager.default.moveAndStore(selectedFileURL, with: "FeatherEntitlement") { url in
						bindingValue = url
					}
				}
			)
			.ignoresSafeArea()
		}
		.task(id: bindingValue) {
			await _loadSources()
		}
	}

	private var _currentSources: [EntitlementsReader.Source] {
		_sources.filter { $0.id != "custom" }
	}

	// MARK: 自訂檔案區（原有行為：選檔 / 移除）
	@ViewBuilder
	private func _customFileSection() -> some View {
		NBSection("自訂權限檔案", systemName: "doc.badge.plus") {
			if let ent = bindingValue {
				HStack(spacing: 12) {
					Image(systemName: "doc.plaintext.fill")
						.foregroundStyle(.tint)
						.frame(width: 28, alignment: .center)
					VStack(alignment: .leading, spacing: 2) {
						Text(ent.lastPathComponent)
							.fixedSize(horizontal: false, vertical: true)
						Text("簽名時以此檔案的權限為準")
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					Button(role: .destructive) {
						_removeCustomFile(ent)
					} label: {
						Image(systemName: "trash")
							.frame(width: 28, height: 36, alignment: .center)
							.contentShape(Rectangle())
					}
					.buttonStyle(.borderless)
					.accessibilityLabel("移除自訂權限檔案")
				}
				.swipeActions {
					Button("移除", role: .destructive) {
						_removeCustomFile(ent)
					}
				}
			} else {
				Button {
					_isAddingPresenting = true
				} label: {
					Label("選擇權限檔案（plist）", systemImage: "doc.badge.plus")
						.frame(maxWidth: .infinity, alignment: .center)
				}
				.buttonStyle(.bordered)
				.controlSize(.large)
			}
		} footer: {
			Text("未選擇時，簽名使用描述檔的 entitlements（或依「合併 Entitlements」設定）。選擇自訂檔案後將以該檔案內容為準，下方會顯示其內容供確認。")
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func _removeCustomFile(_ url: URL) {
		FileManager.default.deleteStored(url) { _ in
			bindingValue = nil
		}
	}

	// MARK: 唯讀檢視區
	@ViewBuilder
	private func _sourceSection(_ source: EntitlementsReader.Source) -> some View {
		NBSection(source.title, secondary: "\(source.entitlements.count) 項") {
			ForEach(source.sortedKeys, id: \.self) { key in
				_entitlementRow(key: key, value: source.entitlements[key]!)
			}
			Button {
				UIPasteboard.general.string = EntitlementsReader.plainText(source.entitlements)
				_copiedSourceID = source.id
				Task {
					try? await Task.sleep(nanoseconds: 1_500_000_000)
					if _copiedSourceID == source.id {
						_copiedSourceID = nil
					}
				}
			} label: {
				Label(
					_copiedSourceID == source.id ? "已複製" : "複製全部（XML plist）",
					systemImage: _copiedSourceID == source.id ? "checkmark" : "doc.on.doc"
				)
			}
			.frame(minHeight: 44)
		}
	}

	@ViewBuilder
	private func _entitlementRow(key: String, value: Any) -> some View {
		let valueText = EntitlementsReader.displayValue(value)
		VStack(alignment: .leading, spacing: 2) {
			Text(key)
				.font(.footnote.weight(.semibold))
				.lineLimit(nil)
				.fixedSize(horizontal: false, vertical: true)
			Text(valueText)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.lineLimit(nil)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding(.vertical, 2)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.contextMenu {
			Button {
				UIPasteboard.general.string = "\(key) = \(valueText)"
			} label: {
				Label("複製此項", systemImage: "doc.on.doc")
			}
			Button {
				UIPasteboard.general.string = valueText
			} label: {
				Label("複製值", systemImage: "doc.on.doc")
			}
			Button {
				UIPasteboard.general.string = key
			} label: {
				Label("複製 Key", systemImage: "doc.on.doc")
			}
		}
	}

	// MARK: 載入（背景解析，避免卡 UI）
	private func _loadSources() async {
		// 先在主執行緒取好路徑（App 是 CoreData 物件，不跨執行緒傳）
		let appDirectory = app.flatMap { Storage.shared.getAppDirectory(for: $0) }
		let executablePath = appDirectory
			.flatMap { Bundle(url: $0)?.executableURL?.path }
		let customURL = bindingValue
		let hasApp = app != nil

		let loaded = await Task.detached(priority: .userInitiated) {
			var result: [EntitlementsReader.Source] = []
			if hasApp {
				result += EntitlementsReader.currentSources(
					appDirectory: appDirectory,
					executablePath: executablePath
				)
			}
			if let customURL, let custom = EntitlementsReader.customSource(at: customURL) {
				result.append(custom)
			}
			return result
		}.value

		guard !Task.isCancelled else { return }
		_sources = loaded
		_isLoaded = true
	}
}
