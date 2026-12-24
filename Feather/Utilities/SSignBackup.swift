//
//  SSignBackup.swift
//  SSign
//
//  SSign 自己的備份（LCSign 備份加密讀不了，改做自己的）：
//  設定值＋軟體源清單打包成 .ssignbackup（JSON zip）。
//  不含證書、密碼、安裝節點 Token——那些不進備份檔。
//

import Foundation
import UIKit
import Zip

enum SSignBackup {
	static let autoBackupKey = "SSign.autoBackup"
	static let lastBackupKey = "SSign.lastBackupAt"

	/// 備份的設定鍵白名單（不含 Token／密碼／證書相關）
	private static let _settingKeys: [String] = [
		"Feather.compressionLevel",
		"Feather.ipFix",
		"Feather.serverMethod",
		"Feather.shouldChangeIconsBasedOffStyle",
		"Feather.shouldTintIcons",
		"Feather.sortAscending",
		"Feather.sortOptionRawValue",
		"Feather.storeCellAppearance",
		"Feather.useShareSheetForArchiving",
		"Feather.userInterfaceStyle",
		"Feather.userTintColor",
		"SSign.autoInstallAfterSigning",
		"SSign.filesShowHidden",
		"SSign.filesStartFolder",
		"SSign.installNodeAutoSelect",
		"SSign.installNodeSelected",
		"SSign.installNodeURL",
		"SSign.sourcesShowAnnouncements",
	]

	struct SourceEntry: Codable {
		var name: String
		var identifier: String
		var url: String
		var iconURL: String?
	}

	struct Preview {
		var createdAt: Date?
		var appVersion: String
		var settingCount: Int
		var sources: [SourceEntry]
		var settings: [String: Any]
		var signingOptionsBase64: String?
	}

	static var backupsDirectory: URL {
		URL.documentsDirectory.appendingPathComponent("SSignBackups", isDirectory: true)
	}

	static var lastBackupDate: Date? {
		let t = UserDefaults.standard.double(forKey: lastBackupKey)
		return t > 0 ? Date(timeIntervalSince1970: t) : nil
	}

	// MARK: - 匯出

	/// 匯出備份檔，回傳檔案 URL（Documents/SSignBackups/）
	static func exportBackup() async throws -> URL {
		let fm = FileManager.default
		let work = fm.temporaryDirectory
			.appendingPathComponent("SSignBackup-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: work, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: work) }

		let now = Date()
		let iso = ISO8601DateFormatter()
		let manifest: [String: Any] = [
			"format": "SSignBackup",
			"version": 1,
			"appVersion": UpdateChecker.currentVersion,
			"createdAt": iso.string(from: now),
			"device": UIDevice.current.name,
		]
		try _writeJSON(manifest, to: work.appendingPathComponent("manifest.json"))

		var settings: [String: Any] = [:]
		for key in _settingKeys {
			if let value = UserDefaults.standard.object(forKey: key) {
				settings[key] = value
			}
		}
		if let data = UserDefaults.standard.data(forKey: "signing_options") {
			settings["signing_options"] = data.base64EncodedString()
		}
		try _writeJSON(settings, to: work.appendingPathComponent("settings.json"))

		let sources = Storage.shared.getSources().map {
			SourceEntry(
				name: $0.name ?? "Unknown",
				identifier: $0.identifier ?? $0.sourceURL?.absoluteString ?? "",
				url: $0.sourceURL?.absoluteString ?? "",
				iconURL: $0.iconURL?.absoluteString
			)
		}.filter { !$0.url.isEmpty }
		let sourcesData = try JSONEncoder().encode(sources)
		try sourcesData.write(to: work.appendingPathComponent("sources.json"))

		try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
		let stamp = DateFormatter()
		stamp.dateFormat = "yyyyMMdd-HHmm"
		let dest = backupsDirectory
			.appendingPathComponent("SSign-\(stamp.string(from: now)).ssignbackup")
		try? fm.removeItem(at: dest)
		try await Zip.zipFiles(
			paths: [
				work.appendingPathComponent("manifest.json"),
				work.appendingPathComponent("settings.json"),
				work.appendingPathComponent("sources.json"),
			],
			zipFilePath: dest,
			password: nil,
			compression: .DefaultCompression,
			progress: nil
		)
		UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastBackupKey)
		AppLog.write(
			"匯出備份：\(dest.lastPathComponent)（設定 \(settings.count) 項、軟體源 \(sources.count) 個）",
			category: "備份"
		)
		return dest
	}

	// MARK: - 匯入

	/// 解析備份檔供預覽，不套用
	static func preview(from file: URL) throws -> Preview {
		let fm = FileManager.default
		let work = fm.temporaryDirectory
			.appendingPathComponent("SSignRestore-\(UUID().uuidString)", isDirectory: true)
		try fm.createDirectory(at: work, withIntermediateDirectories: true)
		defer { try? fm.removeItem(at: work) }
		try Zip.unzipFile(file, destination: work, overwrite: true, password: nil, progress: nil)

		func find(_ name: String) -> URL? {
			guard let e = fm.enumerator(at: work, includingPropertiesForKeys: nil) else { return nil }
			for case let url as URL in e where url.lastPathComponent == name { return url }
			return nil
		}
		guard let manifestURL = find("manifest.json"),
		      let manifestData = try? Data(contentsOf: manifestURL),
		      let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
		      (manifest["format"] as? String) == "SSignBackup"
		else {
			throw NSError(
				domain: "SSignBackup", code: 1,
				userInfo: [NSLocalizedDescriptionKey: "這不是 SSign 備份檔（.ssignbackup）"]
			)
		}

		var settings: [String: Any] = [:]
		if let url = find("settings.json"),
		   let data = try? Data(contentsOf: url),
		   let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
			settings = dict
		}
		var sources: [SourceEntry] = []
		if let url = find("sources.json"),
		   let data = try? Data(contentsOf: url),
		   let decoded = try? JSONDecoder().decode([SourceEntry].self, from: data) {
			sources = decoded
		}
		let created = (manifest["createdAt"] as? String)
			.flatMap { ISO8601DateFormatter().date(from: $0) }
		return Preview(
			createdAt: created,
			appVersion: manifest["appVersion"] as? String ?? "?",
			settingCount: settings.count,
			sources: sources,
			settings: settings,
			signingOptionsBase64: settings["signing_options"] as? String
		)
	}

	/// 套用還原：設定寫回、軟體源補上缺的（已存在跳過）
	static func apply(_ preview: Preview) -> String {
		var applied = 0
		for key in _settingKeys {
			if let value = preview.settings[key] {
				UserDefaults.standard.set(value, forKey: key)
				applied += 1
			}
		}
		if let b64 = preview.signingOptionsBase64,
		   let data = Data(base64Encoded: b64) {
			UserDefaults.standard.set(data, forKey: "signing_options")
			applied += 1
		}
		var addedSources = 0
		for source in preview.sources {
			guard let url = URL(string: source.url) else { continue }
			if !Storage.shared.sourceExists(source.identifier) {
				Storage.shared.addSource(
					url,
					name: source.name,
					identifier: source.identifier,
					iconURL: source.iconURL.flatMap(URL.init(string:))
				) { _ in }
				addedSources += 1
			}
		}
		let summary = "已還原設定 \(applied) 項、新增軟體源 \(addedSources) 個（共 \(preview.sources.count) 個）"
		AppLog.write(summary, category: "備份")
		return summary
	}

	// MARK: - 自動備份

	/// 啟動時呼叫：開關開且距上次超過 24 小時就自動備份，保留最近 5 份
	static func autoBackupIfNeeded() {
		guard UserDefaults.standard.bool(forKey: autoBackupKey) else { return }
		if let last = lastBackupDate, Date().timeIntervalSince(last) < 86_400 { return }
		Task.detached(priority: .utility) {
			guard (try? await exportBackup()) != nil else { return }
			let fm = FileManager.default
			let files = ((try? fm.contentsOfDirectory(
				at: backupsDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
			)) ?? [])
				.filter { $0.pathExtension == "ssignbackup" }
				.sorted {
					let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
						.contentModificationDate ?? .distantPast
					let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
						.contentModificationDate ?? .distantPast
					return a > b
				}
			for old in files.dropFirst(5) { try? fm.removeItem(at: old) }
		}
	}

	private static func _writeJSON(_ object: [String: Any], to url: URL) throws {
		let data = try JSONSerialization.data(
			withJSONObject: object, options: [.prettyPrinted, .sortedKeys]
		)
		try data.write(to: url)
	}
}
