//
//  SigningFrameworksView.swift
//  Feather
//
//  SSign v1.4 組D：框架與擴充功能（照 LCSign 工作區內容檢視）。
//  開關開＝保留、關＝簽名時移除；從 App 資訊進來時唯讀。
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningFrameworksView: View {
	@State private var _frameworks: [String] = []
	@State private var _plugins: [String] = []

	// SSign v1.4：實際目錄名固定英文（顯示名才繁中），
	// 先前用 .localized 當路徑，繁中環境會去找「框架」資料夾而找不到。
	private let _frameworksPath: String = "Frameworks"
	private let _pluginsPath: String = "PlugIns"

	var app: AppInfoPresentable
	@Binding var options: Options?

	// MARK: Body
	var body: some View {
		NBList("框架與擴充功能") {
			Group {
				if !_frameworks.isEmpty || !_plugins.isEmpty {
					Section {
						Text(options == nil
							? "唯讀檢視：這是 App 內目前的框架與擴充功能。要移除請從簽名工作區的「進階」進來。"
							: "開關開＝保留、關＝簽名時移除該項目。移除 Watch App、分享擴充等不需要的元件可縮小體積；不確定就不要關，關錯可能讓 App 閃退。")
							.font(.footnote)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}

				if !_frameworks.isEmpty {
					NBSection(
						"框架（Frameworks）",
						secondary: "\(_frameworks.count) 個",
						systemName: "puzzlepiece"
					) {
						ForEach(_frameworks, id: \.self) { framework in
							SigningToggleCellView(
								title: "\(self._frameworksPath)/\(framework)",
								displayTitle: framework,
								systemImage: "puzzlepiece",
								options: $options,
								arrayKeyPath: \.removeFiles
							)
						}
					}
				}

				if !_plugins.isEmpty {
					NBSection(
						"擴充功能（PlugIns）",
						secondary: "\(_plugins.count) 個",
						systemName: "puzzlepiece.extension"
					) {
						ForEach(_plugins, id: \.self) { plugin in
							SigningToggleCellView(
								title: "\(self._pluginsPath)/\(plugin)",
								displayTitle: plugin,
								systemImage: "puzzlepiece.extension",
								options: $options,
								arrayKeyPath: \.removeFiles
							)
						}
					}
				}

				if _frameworks.isEmpty, _plugins.isEmpty {
					NBSection("框架與擴充功能", systemName: "puzzlepiece.extension") {
						Label("此 App 沒有框架或擴充功能", systemImage: "tray")
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
			}
			.disabled(options == nil)
		}
		.onAppear(perform: _listFrameworksAndPlugins)
	}
}

// MARK: - Extension: View
extension SigningFrameworksView {
	private func _listFrameworksAndPlugins() {
		guard let path = Storage.shared.getAppDirectory(for: app) else { return }

		_frameworks = _listFiles(at: path.appendingPathComponent(_frameworksPath))
		_plugins = _listFiles(at: path.appendingPathComponent(_pluginsPath))
	}

	private func _listFiles(at path: URL) -> [String] {
		((try? FileManager.default.contentsOfDirectory(atPath: path.path)) ?? []).sorted()
	}
}
