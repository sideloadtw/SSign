//
//  AppLog.swift
//  SSign — 基本操作日誌：append 到檔案、時間戳、保留上限
//
//  用法：AppLog.write("開始簽名：XXX", category: "簽名")
//  查看／匯出／清除介面見 Views/Settings/AppLogView.swift（型別名 AppLogView）。
//  注意：不要把證書密碼、憑證內容等敏感資料寫進日誌；只記操作事件與狀態。
//  新字串直接用繁中字面值，不動 Localizable.xcstrings。
//

import Foundation

enum AppLog {
	/// 保留上限：最多行數與檔案大小，超過時丟棄最舊的紀錄。
	static let maxLines = 2000
	static let maxBytes = 512 * 1024

	/// 日誌檔位置：Documents/Logs/app.log
	static var fileURL: URL {
		URL.documentsDirectory
			.appendingPathComponent("Logs", isDirectory: true)
			.appendingPathComponent("app.log")
	}

	private static let _queue = DispatchQueue(label: "SSign.AppLog", qos: .utility)

	private static let _timestampFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
		return formatter
	}()

	// MARK: - 寫入

	/// 記錄一筆操作事件（非同步 append，不擋主流程）。
	/// - Parameters:
	///   - message: 事件內容；換行會被壓成一行，避免破壞逐行保留邏輯。
	///   - category: 分類標籤，例如「簽名」「安裝」「證書」。
	static func write(_ message: String, category: String = "一般") {
		let timestamp = _timestampFormatter.string(from: Date())
		let singleLine = message
			.replacingOccurrences(of: "\r\n", with: " ⏎ ")
			.replacingOccurrences(of: "\n", with: " ⏎ ")
			.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !singleLine.isEmpty else { return }
		let line = "[\(timestamp)] [\(category)] \(singleLine)"

		_queue.async {
			_append(line)
		}
	}

	// MARK: - 讀取／清除／匯出

	/// 讀取全部日誌（會等先前排隊的寫入完成）。無日誌時回傳空字串。
	static func readAll() -> String {
		_queue.sync {
			(try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
		}
	}

	/// 清除全部日誌（刪除檔案；之後匯出前會由 ensureFileExists 重建空檔）。
	static func clear() {
		_queue.sync {
			try? FileManager.default.removeItem(at: fileURL)
		}
	}

	/// 確保日誌檔存在（分享匯出前呼叫，避免分享到不存在的檔案），回傳檔案 URL。
	@discardableResult
	static func ensureFileExists() -> URL {
		_queue.sync {
			_createDirectoryIfNeeded()
			if !FileManager.default.fileExists(atPath: fileURL.path) {
				try? "".write(to: fileURL, atomically: true, encoding: .utf8)
			}
			return fileURL
		}
	}

	// MARK: - 私有（皆在 _queue 上執行）

	private static func _createDirectoryIfNeeded() {
		try? FileManager.default.createDirectory(
			at: fileURL.deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
	}

	private static func _append(_ line: String) {
		_createDirectoryIfNeeded()

		// 檔案上限 512KB，整檔讀寫成本可忽略；好處是 append 與修剪一次完成、寫入原子化。
		var lines = ((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "")
			.components(separatedBy: "\n")
			.filter { !$0.isEmpty }
		lines.append(line)

		if lines.count > maxLines {
			lines.removeFirst(lines.count - maxLines)
		}
		var totalBytes = lines.reduce(0) { $0 + $1.utf8.count + 1 }
		while lines.count > 1 && totalBytes > maxBytes {
			totalBytes -= lines[0].utf8.count + 1
			lines.removeFirst()
		}

		let content = lines.joined(separator: "\n") + "\n"
		try? content.write(to: fileURL, atomically: true, encoding: .utf8)
	}
}
