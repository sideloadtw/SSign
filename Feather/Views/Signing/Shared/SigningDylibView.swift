//
//  SigningOptionsDylibSharedView.swift
//  Feather
//
//  Created by samara on 19.04.2025.
//
//  SSign: 依賴掃描＋編輯（對齊 LCSign）——列主執行檔全部依賴，
//  App 內依賴可移除（disInjectionFiles）／改路徑（dependencyPathEdits），
//  另可新增 load path（dependencyAdditions）；系統依賴唯讀摺疊顯示。
//  三者皆在簽名時套用，本頁只改 Options，不直接動 Mach-O。
//

import SwiftUI
import NimbleViews
import Zsign

// MARK: - View
struct SigningDylibView: View {
	/// 單一 alert 切換模式，避免同一個 view 掛兩個 alert 互相吃掉。
	private enum _AlertMode: Equatable {
		case edit(String)
		case add
	}

	@State private var _appDylibs: [String] = []
	@State private var _systemDylibs: [String] = []
	@State private var _isSystemExpanded: Bool = false
	@State private var _alertMode: _AlertMode?
	@State private var _alertText: String = ""

	var app: AppInfoPresentable
	@Binding var options: Options?

	var body: some View {
		NBList("依賴編輯", type: .list) {
			Group {
				NBSection("主程式依賴", secondary: "\(_appDylibs.count) 條", systemName: "link") {
					if _appDylibs.isEmpty {
						Text("主執行檔沒有 @rpath／@executable_path 依賴。")
							.font(.footnote)
							.foregroundColor(.disabled())
					} else {
						ForEach(_appDylibs, id: \.self) { dylib in
							_appDependencyRow(dylib)
						}
					}
				} footer: {
					Text("關閉開關＝簽名時移除這條依賴；點鉛筆可修改 load path。")
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				}

				NBSection("新增依賴", secondary: "\(options?.dependencyAdditions.count ?? 0) 條", systemName: "plus.circle") {
					if let additions = options?.dependencyAdditions, !additions.isEmpty {
						ForEach(additions, id: \.self) { path in
							HStack(spacing: 12) {
								Text(verbatim: path)
									.font(.footnote.monospaced())
									.truncationMode(.middle)
									.frame(maxWidth: .infinity, alignment: .leading)
								Spacer()
								Button(role: .destructive) {
									_removeAddition(path)
								} label: {
									Image(systemName: "trash")
								}
								.buttonStyle(.borderless)
								.accessibilityLabel("刪除新增依賴")
							}
						}
					}

					Button {
						_alertText = "@executable_path/Frameworks/"
						_alertMode = .add
					} label: {
						Label("新增 load path", systemImage: "plus.circle")
					}
				} footer: {
					Text("例如 @executable_path/Frameworks/X.dylib。對應檔案必須已存在於 App 內（或同時注入），否則啟動會閃退。")
						.multilineTextAlignment(.leading)
						.frame(maxWidth: .infinity, alignment: .leading)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			.disabled(options == nil)

			NBSection("系統依賴", secondary: "\(_systemDylibs.count) 條", systemName: "gearshape") {
				if _systemDylibs.isEmpty {
					Text("沒有系統依賴。")
						.font(.footnote)
						.foregroundColor(.disabled())
				} else {
					DisclosureGroup(isExpanded: $_isSystemExpanded) {
						ForEach(_systemDylibs, id: \.self) { path in
							Text(verbatim: path)
								.font(.footnote.monospaced())
								.foregroundColor(.secondary)
								.truncationMode(.middle)
						}
					} label: {
						Text("唯讀顯示，不可編輯或移除")
					}
				}
			} footer: {
				Text("修改、新增與移除都會在簽名時套用到主執行檔。路徑寫錯、檔案不存在或架構不符，App 啟動時會閃退；不確定就不要改。")
					.multilineTextAlignment(.leading)
					.frame(maxWidth: .infinity, alignment: .leading)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.onAppear(perform: _loadDylibs)
		.alert(
			_alertTitle,
			isPresented: Binding(
				get: { _alertMode != nil },
				set: { if !$0 { _alertMode = nil } }
			)
		) {
			// 先捕捉目前模式，避免 alert 關閉時 _alertMode 已被清掉。
			let mode = _alertMode
			TextField(_alertPlaceholder, text: $_alertText)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			Button("取消", role: .cancel) { }
			Button(_alertConfirmTitle) {
				_confirmAlert(mode: mode)
			}
			.disabled(_isAlertConfirmDisabled)
		} message: {
			Text(_alertMessage)
		}
	}
}

// MARK: - Extension: View
extension SigningDylibView {
	@ViewBuilder
	private func _appDependencyRow(_ dylib: String) -> some View {
		let editedPath = options?.dependencyPathEdits[dylib]
		let isRemoved = options?.disInjectionFiles.contains(dylib) ?? false

		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 12) {
				SigningToggleCellView(
					title: dylib,
					systemImage: "link",
					options: $options,
					arrayKeyPath: \.disInjectionFiles
				)

				Button {
					_alertText = editedPath ?? dylib
					_alertMode = .edit(dylib)
				} label: {
					Image(systemName: "pencil")
				}
				.buttonStyle(.borderless)
				.disabled(isRemoved)
				.accessibilityLabel("編輯路徑")
			}

			if let editedPath {
				HStack(spacing: 12) {
					Text(verbatim: "→ \(editedPath)")
						.font(.footnote.monospaced())
						.foregroundColor(.secondary)
						.truncationMode(.middle)
						.frame(maxWidth: .infinity, alignment: .leading)
					Spacer()
					Button("還原") {
						_restoreEdit(for: dylib)
					}
					.buttonStyle(.borderless)
					.font(.footnote)
				}
			}

			if isRemoved {
				Text("簽名時將移除這條依賴")
					.font(.footnote)
					.foregroundColor(.secondary)
			}
		}
	}

	private func _loadDylibs() {
		guard
			let path = Storage.shared.getAppDirectory(for: app),
			let exec = Bundle(url: path)?.exec,
			!exec.isEmpty
		else {
			_appDylibs = []
			_systemDylibs = []
			return
		}

		let execPath = path.appendingPathComponent(exec).relativePath

		// 去重保序，避免 ForEach id 重複。
		var seen: Set<String> = []
		let allDylibs = Zsign.listDylibs(appExecutable: execPath)
			.map { $0 as String }
			.filter { seen.insert($0).inserted }

		_appDylibs = allDylibs.filter { _isAppDependency($0) }
		_systemDylibs = allDylibs.filter { !_isAppDependency($0) }
	}

	private func _isAppDependency(_ path: String) -> Bool {
		path.hasPrefix("@rpath/") || path.hasPrefix("@executable_path/")
	}

	// MARK: Alert

	private var _alertTitle: String {
		switch _alertMode {
		case .edit: return "編輯依賴路徑"
		case .add, .none: return "新增依賴"
		}
	}

	private var _alertPlaceholder: String {
		switch _alertMode {
		case .edit: return "新 load path"
		case .add, .none: return "@executable_path/Frameworks/X.dylib"
		}
	}

	private var _alertConfirmTitle: String {
		switch _alertMode {
		case .edit: return "儲存"
		case .add, .none: return "新增"
		}
	}

	private var _alertMessage: String {
		switch _alertMode {
		case .edit(let old):
			return "原路徑：\(old)\n簽名時將改為輸入的新路徑，檔案實際位置必須與新路徑相符。改回原路徑即取消修改。"
		case .add:
			return "輸入要加入主執行檔的 load path。對應檔案必須已在 App 內，否則啟動會閃退。"
		case .none:
			return ""
		}
	}

	private var _isAlertConfirmDisabled: Bool {
		let trimmed = _alertText.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			return true
		}
		if case .add = _alertMode {
			// 已存在的依賴不重複新增，避免重複 load command。
			return (options?.dependencyAdditions.contains(trimmed) ?? false)
				|| _appDylibs.contains(trimmed)
				|| _systemDylibs.contains(trimmed)
		}
		return false
	}

	private func _confirmAlert(mode: _AlertMode?) {
		let trimmed = _alertText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, var opts = options else { return }

		switch mode {
		case .edit(let old):
			if trimmed == old {
				opts.dependencyPathEdits.removeValue(forKey: old)
			} else {
				opts.dependencyPathEdits[old] = trimmed
			}
		case .add:
			if !opts.dependencyAdditions.contains(trimmed) {
				opts.dependencyAdditions.append(trimmed)
			}
		case .none:
			return
		}
		options = opts
	}

	private func _restoreEdit(for dylib: String) {
		guard var opts = options else { return }
		opts.dependencyPathEdits.removeValue(forKey: dylib)
		options = opts
	}

	private func _removeAddition(_ path: String) {
		guard var opts = options else { return }
		opts.dependencyAdditions.removeAll { $0 == path }
		options = opts
	}
}
