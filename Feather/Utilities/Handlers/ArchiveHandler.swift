//
//  ArchiveHandler.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation
import UIKit.UIApplication
import Zip
import SwiftUI
import IDeviceSwift

final class ArchiveHandler: NSObject {
	@ObservedObject var viewModel: InstallerStatusViewModel
	
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _payloadUrl: URL?
	
	private var _app: AppInfoPresentable
	private let _uniqueWorkDir: URL
	
	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.viewModel = viewModel
		self._app = app
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherInstall_\(_uuid)", isDirectory: true)
		
		super.init()
	}
	
	func move() async throws {
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}
		
		let payloadUrl = _uniqueWorkDir.appendingPathComponent("Payload")
		let movedAppURL = payloadUrl.appendingPathComponent(appUrl.lastPathComponent)

		try _fileManager.createDirectoryIfNeeded(at: payloadUrl)
		
		try _fileManager.copyItem(at: appUrl, to: movedAppURL)
		_payloadUrl = payloadUrl
	}
	
	func archive() async throws -> URL {
		return try await Task.detached(priority: .background) { [self] in
			guard let payloadUrl = await self._payloadUrl else {
				throw SigningFileHandlerError.appNotFound
			}
			
			let zipUrl = self._uniqueWorkDir.appendingPathComponent("Archive.zip")
			let ipaUrl = self._uniqueWorkDir.appendingPathComponent("Archive.ipa")
			
			try await Zip.zipFiles(
				paths: [payloadUrl],
				zipFilePath: zipUrl,
				password: nil,
				compression: ZipCompression.allCases[ArchiveHandler.getCompressionLevel()],
				progress: { progress in
					Task { @MainActor in
						self.viewModel.packageProgress = progress
					}
				})
			
			try FileManager.default.moveItem(at: zipUrl, to: ipaUrl)
			let size = (try? FileManager.default.attributesOfItem(atPath: ipaUrl.path)[.size] as? NSNumber)?.int64Value ?? 0
			let mb = Double(size) / 1_048_576
			AppLog.write("打包完成，IPA 大小 \(String(format: "%.1f", mb)) MB（壓縮：\(ZipCompression.allCases[ArchiveHandler.getCompressionLevel()].label)）", category: "打包")
			return ipaUrl
		}.value
	}
	
	func moveToArchive(_ package: URL, shouldOpen: Bool = false) async throws -> URL? {
		let appendingString = "\(_app.name!)_\(_app.version!)_\(Int(Date().timeIntervalSince1970)).ipa"
		let dest = _fileManager.archives.appendingPathComponent(appendingString)
		
		try? _fileManager.moveItem(
			at: package,
			to: dest
		)
		
		if shouldOpen {
			await MainActor.run {
				UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
			}
		}
		
		return dest
	}
	
	/// 目前壓縮等級的顯示名稱（日誌用）
	static var compressionLabel: String {
		ZipCompression.allCases[getCompressionLevel()].label
	}

	/// 回傳 ZipCompression.allCases 的索引。未設定過預設 DefaultCompression（deflate），
	/// 不可用 integer(forKey:) 預設 0，否則會變成 NoCompression 打包膨脹數倍。
	/// SSign v1.4.5：存值若是 NoCompression（舊版預設 0 寫入）一律當 DefaultCompression，
	/// 無壓縮打包 TikTok 533MB、上傳極慢，不再允許；速度／預設／最佳照常。
	static func getCompressionLevel() -> Int {
		let defaultIndex = ZipCompression.allCases.firstIndex(of: .DefaultCompression) ?? 2
		let defaults = UserDefaults.standard
		guard defaults.object(forKey: "Feather.compressionLevel") != nil else {
			return defaultIndex
		}
		let stored = defaults.integer(forKey: "Feather.compressionLevel")
		let resolved: Int
		// 舊版存的是 rawValue（DefaultCompression = -1、BestCompression = 9），換算回索引
		if let match = ZipCompression.allCases.firstIndex(where: { $0.rawValue == stored }) {
			resolved = match
		} else {
			resolved = min(max(stored, 0), ZipCompression.allCases.count - 1)
		}
		return ZipCompression.allCases[resolved] == .NoCompression ? defaultIndex : resolved
	}
}
