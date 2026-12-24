//
//  iCloudBackup.swift
//  Feather
//
//  SSign v1.2：iCloud 備份/還原。
//
//  兩條路徑，依權限自動降級（不 crash）：
//    1. 設定：NSUbiquitousKeyValueStore（KVS）備份 UserDefaults 關鍵鍵。
//       需要 entitlements 有 com.apple.developer.ubiquity-kvstore-identifier；
//       目前 Feather.entitlements 只有 get-task-allow，沒有 iCloud 權限，
//       此時 synchronize() 會回傳 false，本類別會明確回報「未同步」而非假裝成功。
//       之後在簽名憑證的 entitlements 補上 ubiquity-kvstore-identifier
//       （值通常為 $(TeamIdentifierPrefix)com.apple.developer.ubiquity-kvstore-identifier
//       或 App 的 bundle id）即可啟用，程式不用改。
//    2. 證書檔案：ubiquity container 的 Documents/SSignBackup/Certificates/<uuid>/
//       需要 com.apple.developer.icloud-container-identifiers 與
//       com.apple.developer.icloud-services (CloudDocuments) 權限；
//       container 不可用時 url(forUbiquityContainerIdentifier:) 回 nil，明確提示跳過。
//       連同證書中繼資料（暱稱、密碼、到期日等）一起備份，還原時才能重建紀錄；
//       注意密碼會以明文存在使用者自己的 iCloud container 內。
//

import Foundation
import Combine

@MainActor
final class iCloudBackup: ObservableObject {
	static let shared = iCloudBackup()

	@Published private(set) var lastBackupDate: Date?
	@Published private(set) var isWorking = false

	/// 備份的 UserDefaults 關鍵鍵（白名單，避免把裝置專屬或暫存值同步過去）
	static let backedUpKeys: [String] = [
		"feather.selectedCert",
		"signing_options",
		"Feather.installationMethod",
		"Feather.serverMethod",
		"Feather.ipFix",
		"Feather.compressionLevel",
		"Feather.useShareSheetForArchiving",
		"Feather.userInterfaceStyle",
		"Feather.userTintColor",
		"Feather.shouldTintIcons",
		"Feather.shouldChangeIconsBasedOffStyle",
		"Feather.storeCellAppearance",
		"Feather.sortOptionRawValue",
		"Feather.sortAscending",
		"Feather.shouldStar",
		InstallNodeSettings.modeKey,
		InstallNodeSettings.urlKey
	]

	private static let _kvsPrefix = "ssign.backup."
	private static let _kvsDateKey = "ssign.backup.date"
	private static let _localDateKey = "SSign.iCloudLastBackup"

	private var _observer: NSObjectProtocol?

	private init() {
		let local = UserDefaults.standard.double(forKey: Self._localDateKey)
		if local > 0 {
			lastBackupDate = Date(timeIntervalSince1970: local)
		}
	}

	// MARK: - 啟動觀察（FeatherApp 呼叫）

	func startObserving() {
		guard _observer == nil else { return }
		NSUbiquitousKeyValueStore.default.synchronize()
		_refreshLastBackupDateFromKVS()
		_observer = NotificationCenter.default.addObserver(
			forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
			object: NSUbiquitousKeyValueStore.default,
			queue: .main
		) { [weak self] _ in
			// 只更新「上次備份時間」顯示，不自動套用設定，
			// 避免其他裝置的備份默默覆蓋本機設定；還原由使用者手動觸發。
			Task { @MainActor in
				self?._refreshLastBackupDateFromKVS()
			}
		}
	}

	private func _refreshLastBackupDateFromKVS() {
		let remote = NSUbiquitousKeyValueStore.default.double(forKey: Self._kvsDateKey)
		guard remote > 0 else { return }
		let remoteDate = Date(timeIntervalSince1970: remote)
		if lastBackupDate == nil || remoteDate > lastBackupDate! {
			lastBackupDate = remoteDate
		}
	}

	// MARK: - 備份

	/// 執行備份，回傳給使用者看的結果訊息（繁中）。
	func backup() async -> String {
		guard !isWorking else { return "備份進行中，請稍候" }
		isWorking = true
		defer { isWorking = false }

		var lines: [String] = []

		// 1. 設定 → KVS
		let kvs = NSUbiquitousKeyValueStore.default
		var copied = 0
		for key in Self.backedUpKeys {
			if let value = UserDefaults.standard.object(forKey: key) {
				kvs.set(value, forKey: Self._kvsPrefix + key)
				copied += 1
			}
		}
		let now = Date()
		kvs.set(now.timeIntervalSince1970, forKey: Self._kvsDateKey)
		if kvs.synchronize() {
			lines.append("設定已同步到 iCloud（\(copied) 項）")
			lastBackupDate = now
			UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self._localDateKey)
		} else {
			lines.append("設定未同步：目前簽名權限沒有 iCloud（ubiquity-kvstore）entitlement，KVS 無法同步")
		}

		// 2. 證書檔案 → ubiquity container
		let certs = Storage.shared.getAllCertificates()
		let metadata = certs.compactMap { cert -> CertificateMetadata? in
			guard let uuid = cert.uuid else { return nil }
			return CertificateMetadata(
				uuid: uuid,
				nickname: cert.nickname,
				password: cert.password,
				expiration: cert.expiration,
				ppQCheck: cert.ppQCheck,
				isDefault: cert.isDefault
			)
		}
		let certResult = await Task.detached(priority: .utility) {
			Self._backupCertificates(metadata: metadata)
		}.value
		lines.append(certResult)

		return lines.joined(separator: "\n")
	}

	// MARK: - 還原

	/// 執行還原，回傳給使用者看的結果訊息（繁中）。
	func restore() async -> String {
		guard !isWorking else { return "還原進行中，請稍候" }
		isWorking = true
		defer { isWorking = false }

		var lines: [String] = []

		// 1. 設定 ← KVS
		let kvs = NSUbiquitousKeyValueStore.default
		kvs.synchronize()
		var restored = 0
		for key in Self.backedUpKeys {
			if let value = kvs.object(forKey: Self._kvsPrefix + key) {
				UserDefaults.standard.set(value, forKey: key)
				restored += 1
			}
		}
		if restored > 0 {
			// 簽名選項有還原時，同步進 OptionsManager（否則要重啟 App 才生效）
			if let data = UserDefaults.standard.data(forKey: "signing_options"),
			   let options = try? JSONDecoder().decode(Options.self, from: data) {
				OptionsManager.shared.options = options
			}
			lines.append("已還原 \(restored) 項設定（部分外觀設定需重新開啟 App 才完全生效）")
		} else {
			lines.append("iCloud 上找不到設定備份（尚未備份，或目前簽名權限沒有 iCloud entitlement）")
		}

		// 2. 證書檔案 ← ubiquity container
		let (certMessage, metadata) = await Task.detached(priority: .utility) {
			Self._restoreCertificateFiles()
		}.value
		lines.append(certMessage)

		// 重建缺少的證書紀錄（檔案已在上一步複製回本機）
		if !metadata.isEmpty {
			let existing = Set(Storage.shared.getAllCertificates().compactMap { $0.uuid })
			var created = 0
			for item in metadata where !existing.contains(item.uuid) {
				Storage.shared.addCertificate(
					uuid: item.uuid,
					password: item.password,
					nickname: item.nickname,
					ppq: item.ppQCheck,
					expiration: item.expiration ?? Date(),
					isDefault: item.isDefault
				) { _ in }
				created += 1
			}
			if created > 0 {
				lines.append("已重建 \(created) 筆證書紀錄，請到「證書」確認預設證書選擇")
			}
		}

		return lines.joined(separator: "\n")
	}

	// MARK: - 證書檔案（背景執行）

	struct CertificateMetadata: Codable {
		let uuid: String
		let nickname: String?
		let password: String?
		let expiration: Date?
		let ppQCheck: Bool
		let isDefault: Bool
	}

	/// ubiquity container 內的備份目錄；container 不可用（無權限/未登入 iCloud）回 nil。
	/// 注意：url(forUbiquityContainerIdentifier:) 可能阻塞，必須在背景呼叫。
	nonisolated private static func _containerBackupDirectory() -> URL? {
		guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
			return nil
		}
		return container
			.appendingPathComponent("Documents", isDirectory: true)
			.appendingPathComponent("SSignBackup", isDirectory: true)
	}

	nonisolated private static func _backupCertificates(metadata: [CertificateMetadata]) -> String {
		guard let backupDir = _containerBackupDirectory() else {
			return "證書未備份：iCloud container 不可用（目前簽名權限沒有 iCloud container entitlement，或未登入 iCloud）"
		}
		let fm = FileManager.default
		let certsDir = backupDir.appendingPathComponent("Certificates", isDirectory: true)
		do {
			try fm.createDirectory(at: certsDir, withIntermediateDirectories: true)
			var count = 0
			for item in metadata {
				let source = fm.certificates(item.uuid)
				guard fm.fileExists(atPath: source.path) else { continue }
				let destination = certsDir.appendingPathComponent(item.uuid, isDirectory: true)
				if fm.fileExists(atPath: destination.path) {
					try fm.removeItem(at: destination)
				}
				try fm.copyItem(at: source, to: destination)
				count += 1
			}
			let metadataData = try JSONEncoder().encode(metadata)
			try metadataData.write(
				to: backupDir.appendingPathComponent("certificates.json"),
				options: .atomic
			)
			return "證書檔案已備份到 iCloud（\(count) 組）"
		} catch {
			return "證書備份失敗：\(error.localizedDescription)"
		}
	}

	nonisolated private static func _restoreCertificateFiles() -> (String, [CertificateMetadata]) {
		guard let backupDir = _containerBackupDirectory() else {
			return ("證書未還原：iCloud container 不可用（目前簽名權限沒有 iCloud container entitlement，或未登入 iCloud）", [])
		}
		let fm = FileManager.default
		let certsDir = backupDir.appendingPathComponent("Certificates", isDirectory: true)
		guard fm.fileExists(atPath: certsDir.path) else {
			return ("iCloud 上找不到證書備份", [])
		}
		do {
			try fm.createDirectory(at: fm.certificates, withIntermediateDirectories: true)
			let entries = try fm.contentsOfDirectory(
				at: certsDir,
				includingPropertiesForKeys: nil,
				options: .skipsHiddenFiles
			)
			var count = 0
			for entry in entries {
				let destination = fm.certificates(entry.lastPathComponent)
				if fm.fileExists(atPath: destination.path) {
					try fm.removeItem(at: destination)
				}
				try fm.copyItem(at: entry, to: destination)
				count += 1
			}
			var metadata: [CertificateMetadata] = []
			if let data = try? Data(contentsOf: backupDir.appendingPathComponent("certificates.json")),
			   let decoded = try? JSONDecoder().decode([CertificateMetadata].self, from: data) {
				metadata = decoded
			}
			return ("證書檔案已還原（\(count) 組）", metadata)
		} catch {
			return ("證書還原失敗：\(error.localizedDescription)", [])
		}
	}
}
