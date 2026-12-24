//
//  BackupRestoreView.swift
//  SSign
//
//  備份與還原（SSign 自己的 .ssignbackup）：
//  匯出設定＋軟體源、匯入還原（預覽＋確認）、自動備份。
//  不含證書與密碼。
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers

struct BackupRestoreView: View {
	@AppStorage(SSignBackup.autoBackupKey) private var _autoBackup: Bool = false
	@State private var _lastBackup: Date? = SSignBackup.lastBackupDate
	@State private var _isExporting = false
	@State private var _showImporter = false
	@State private var _preview: SSignBackup.Preview?
	@State private var _message: String?
	@State private var _error: String?

	var body: some View {
		NBNavigationView("備份與還原", displayMode: .inline) {
			Form {
				NBSection("備份", systemName: "externaldrive.badge.timemachine") {
					Button {
						_export()
					} label: {
						Label(
							_isExporting ? "備份中…" : "匯出備份",
							systemImage: "square.and.arrow.up"
						)
					}
					.disabled(_isExporting)

					Toggle(isOn: $_autoBackup) {
						Label("自動備份", systemImage: "clock.arrow.circlepath")
					}

					LabeledContent("最近備份") {
						Text(_lastBackupText)
							.foregroundStyle(.secondary)
					}
				} footer: {
					Text("備份含設定值與軟體源清單，不含證書、密碼與安裝節點 Token。自動備份每天一次，存在文件資料夾 SSignBackups，保留最近 5 份。")
				}

				NBSection("還原", systemName: "arrow.counterclockwise") {
					Button {
						_showImporter = true
					} label: {
						Label("匯入備份還原", systemImage: "square.and.arrow.down")
					}

					if let preview = _preview {
						LabeledContent("備份版本", value: "v\(preview.appVersion)")
						if let date = preview.createdAt {
							LabeledContent("備份時間") {
								Text(date.formatted(date: .abbreviated, time: .shortened))
									.foregroundStyle(.secondary)
							}
						}
						LabeledContent("設定", value: "\(preview.settingCount) 項")
						LabeledContent("軟體源", value: "\(preview.sources.count) 個")
						ForEach(preview.sources, id: \.identifier) { source in
							VStack(alignment: .leading, spacing: 2) {
								Text(source.name)
								Text(source.url)
									.font(.caption)
									.foregroundStyle(.secondary)
									.lineLimit(1)
									.truncationMode(.middle)
							}
						}
						Button("確認還原") {
							_message = SSignBackup.apply(preview)
							_preview = nil
						}
						.fontWeight(.semibold)
						Button("取消", role: .cancel) { _preview = nil }
					}
				} footer: {
					Text("還原會覆寫目前設定，軟體源只補上缺少的、不會刪除現有的。")
				}

				if let message = _message {
					NBSection("結果") {
						Label(message, systemImage: "checkmark.circle")
							.foregroundStyle(.green)
					}
				}
				if let error = _error {
					NBSection("錯誤") {
						Label(error, systemImage: "exclamationmark.triangle")
							.foregroundStyle(.red)
					}
				}
			}
			.fileImporter(
				isPresented: $_showImporter,
				allowedContentTypes: [.data],
				allowsMultipleSelection: false
			) { result in
				_import(result)
			}
		}
	}

	private var _lastBackupText: String {
		guard let date = _lastBackup else { return "尚未備份" }
		return date.formatted(date: .abbreviated, time: .shortened)
	}

	private func _export() {
		_isExporting = true
		_error = nil
		Task {
			do {
				let url = try await SSignBackup.exportBackup()
				await MainActor.run {
					_isExporting = false
					_lastBackup = SSignBackup.lastBackupDate
					_message = "備份完成：\(url.lastPathComponent)"
					UIActivityViewController.show(activityItems: [url])
				}
			} catch {
				await MainActor.run {
					_isExporting = false
					_error = "備份失敗：\(error.localizedDescription)"
				}
			}
		}
	}

	private func _import(_ result: Result<[URL], Error>) {
		_error = nil
		_message = nil
		guard case .success(let urls) = result, let picked = urls.first else { return }
		let scoped = picked.startAccessingSecurityScopedResource()
		defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
		let local = FileManager.default.temporaryDirectory
			.appendingPathComponent(picked.lastPathComponent)
		try? FileManager.default.removeItem(at: local)
		do {
			try FileManager.default.copyItem(at: picked, to: local)
			_preview = try SSignBackup.preview(from: local)
		} catch {
			_error = "讀取備份失敗：\(error.localizedDescription)"
		}
	}
}
