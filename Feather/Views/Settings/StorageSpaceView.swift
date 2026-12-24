//
//  StorageSpaceView.swift
//  SSign
//
//  儲存空間（對照 LCSign）：專案／已簽名／封存檔／證書占用＋清理。
//

import SwiftUI
import NimbleViews

struct StorageSpaceView: View {
	@State private var _sizes: [(String, String, Int64, Int)] = []
	@State private var _confirmCleanArchives = false
	@State private var _confirmCleanTemp = false
	@State private var _message: String?

	var body: some View {
		NBNavigationView("儲存空間", displayMode: .inline) {
			Form {
				NBSection("占用空間", systemName: "internaldrive") {
					ForEach(_sizes, id: \.0) { item in
						LabeledContent {
							Text(_format(item.2))
								.foregroundStyle(.secondary)
						} label: {
							Label(item.0, systemImage: item.1)
						}
						.badge(item.3 > 0 ? "\(item.3) 項" : nil)
					}
					LabeledContent {
						Text(_format(_sizes.reduce(0) { $0 + $1.2 }))
							.fontWeight(.semibold)
					} label: {
						Label("總計", systemImage: "sum")
					}
				}

				NBSection("清理", systemName: "trash") {
					Button(role: .destructive) {
						_confirmCleanArchives = true
					} label: {
						Label("清理封存檔", systemImage: "archivebox")
					}
					Button(role: .destructive) {
						_confirmCleanTemp = true
					} label: {
						Label("清理暫存檔", systemImage: "doc.badge.gearshape")
					}
				} footer: {
					Text("專案與已簽名 App 請在專案頁逐一刪除；證書在憑證庫管理，這裡不刪。")
				}

				if let message = _message {
					NBSection("結果") {
						Label(message, systemImage: "checkmark.circle")
							.foregroundStyle(.green)
					}
				}
			}
			.onAppear { _reload() }
			.confirmationDialog(
				"清理全部封存檔？", isPresented: $_confirmCleanArchives,
				titleVisibility: .visible
			) {
				Button("清理", role: .destructive) { _clean(FileManager.default.archives, "封存檔") }
				Button("取消", role: .cancel) {}
			} message: {
				Text("已匯出的 IPA 封存檔會全部刪除，無法復原。")
			}
			.confirmationDialog(
				"清理暫存檔？", isPresented: $_confirmCleanTemp,
				titleVisibility: .visible
			) {
				Button("清理", role: .destructive) {
					_clean(FileManager.default.temporaryDirectory, "暫存檔")
				}
				Button("取消", role: .cancel) {}
			} message: {
				Text("打包與下載的暫存檔會刪除，不影響專案與證書。")
			}
		}
	}

	private func _format(_ bytes: Int64) -> String {
		ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
	}

	private func _reload() {
		let fm = FileManager.default
		_sizes = [
			("未簽名專案", "shippingbox", _size(of: fm.unsigned), _count(of: fm.unsigned)),
			("已簽名", "checkmark.seal", _size(of: fm.signed), _count(of: fm.signed)),
			("封存檔", "archivebox", _size(of: fm.archives), _count(of: fm.archives)),
			("證書", "key", _size(of: fm.certificates), _count(of: fm.certificates)),
			("備份", "externaldrive.badge.timemachine",
			 _size(of: SSignBackup.backupsDirectory), _count(of: SSignBackup.backupsDirectory)),
			("暫存檔", "doc.badge.gearshape",
			 _size(of: fm.temporaryDirectory), _count(of: fm.temporaryDirectory)),
		]
	}

	private func _size(of directory: URL) -> Int64 {
		let fm = FileManager.default
		guard let e = fm.enumerator(
			at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
		) else { return 0 }
		var total: Int64 = 0
		for case let url as URL in e {
			let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
			if values?.isRegularFile == true {
				total += Int64(values?.fileSize ?? 0)
			}
		}
		return total
	}

	private func _count(of directory: URL) -> Int {
		((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).count
	}

	private func _clean(_ directory: URL, _ label: String) {
		let fm = FileManager.default
		let items = (try? fm.contentsOfDirectory(
			at: directory, includingPropertiesForKeys: nil
		)) ?? []
		var removed = 0
		for item in items where (try? fm.removeItem(at: item)) != nil {
			removed += 1
		}
		_message = "已清理\(label) \(removed) 項"
		AppLog.write(_message ?? "", category: "儲存")
		_reload()
	}
}
