//
//  ArchiveHandler.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation
import UIKit.UIApplication
import Zip
import Compression
import zlib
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
		return try await Task.detached(priority: .userInitiated) { [self] in
			guard let payloadUrl = await self._payloadUrl else {
				throw SigningFileHandlerError.appNotFound
			}
			
			let zipUrl = self._uniqueWorkDir.appendingPathComponent("Archive.zip")
			let ipaUrl = self._uniqueWorkDir.appendingPathComponent("Archive.ipa")
			
			// SSign v1.4.6：Zip 套件對目錄打包沒真的 deflate
			// （日誌寫壓縮：預設，TikTok 仍 532.7MB），改自己寫 ZIP，
			// 每檔用 Compression framework 真 deflate。
			let stats = try SSignZipWriter.zip(payload: payloadUrl, to: zipUrl) { progress in
				Task { @MainActor in
					self.viewModel.packageProgress = progress
				}
			}
			
			try FileManager.default.moveItem(at: zipUrl, to: ipaUrl)
			let beforeMB = Double(stats.uncompressed) / 1_048_576
			let afterMB = Double(stats.compressed) / 1_048_576
			let ratio = stats.uncompressed > 0
				? Double(stats.compressed) / Double(stats.uncompressed) * 100 : 100
			let summary = String(
				format: "打包完成，壓縮前 %.1f MB → IPA %.1f MB（%.0f%%）",
				beforeMB, afterMB, ratio)
			ArchiveHandler.lastPackageSummary = summary
			AppLog.write(summary, category: "打包")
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
	
	/// 最近一次打包的壓縮前後大小摘要（安裝日誌顯示用）
	static var lastPackageSummary: String?

	/// 目前壓縮等級的顯示名稱（日誌用）
	static var compressionLabel: String {
		ZipCompression.allCases[getCompressionLevel()].label
	}

	/// 回傳 ZipCompression.allCases 的索引。未設定過預設 DefaultCompression（deflate），
	/// 不可用 integer(forKey:) 預設 0，否則會變成 NoCompression 打包膨脹數倍。
	/// SSign v1.4.5：存值若是 NoCompression（舊版預設 0 寫入）一律當 DefaultCompression，
	/// 無壓縮打包 TikTok 533MB、上傳極慢，不再允許；速度／預設／最佳照常。
	static func getCompressionLevel() -> Int {
		let defaultIndex = ZipCompression.allCases.firstIndex(of: .BestSpeed) ?? 1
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
		// SSign v1.5.1: 一律 BestSpeed（LCSign 快速 566MB/11.8s，更小太慢）
		_ = resolved
		return defaultIndex
	}
}

// MARK: - SSign 自寫 ZIP（真 deflate）

/// Zip 套件對目錄打包沒真的壓縮（TikTok 532.7MB），改自己寫：
/// 每檔串流 deflate（Compression framework COMPRESSION_ZLIB＝raw
/// DEFLATE），壓完不比原檔小就改 stored；symlink 原樣保留、
/// 執行權限保留（主執行檔 755）。不支援 ZIP64：單檔／總量
/// 超過 4GB 或超過 65535 檔直接報錯，不寫壞檔。
enum SSignZipWriter {
	struct Stats {
		let uncompressed: Int64
		let compressed: Int64
	}

	private struct Item {
		let url: URL
		let name: String
		let isDirectory: Bool
		let isSymlink: Bool
		let size: Int64
		let permissions: Int
		let modified: Date
	}

	private struct CentralEntry {
		let name: String
		let method: UInt16
		let crc: UInt32
		let compressedSize: UInt32
		let size: UInt32
		let offset: UInt32
		let externalAttrs: UInt32
		let dosTime: UInt16
		let dosDate: UInt16
	}

	static func zip(
		payload: URL,
		to destination: URL,
		progress: @escaping (Double) -> Void
	) throws -> Stats {
		let fm = FileManager.default
		let items = try _collectItems(payload: payload)
		guard items.count < 65_535 else {
			throw _error("檔案數過多（\(items.count)），暫不支援打包")
		}
		let totalBytes = items.reduce(Int64(0)) { $0 + $1.size }
		guard totalBytes < 0xFFFF_FFFF else {
			throw _error("App 過大（超過 4GB），暫不支援打包")
		}

		fm.createFile(atPath: destination.path, contents: nil)
		let out = try FileHandle(forWritingTo: destination)
		defer { try? out.close() }
		let tempURL = destination.deletingLastPathComponent()
			.appendingPathComponent(".ssign-zip-tmp-\(UUID().uuidString)")
		defer { try? fm.removeItem(at: tempURL) }

		// v1.5.3：deflate 檔案多執行緒平行預壓到各自暫存檔，再依序組裝
		struct Prepared { let crc: UInt32; let size: Int64; let compressed: Int64; let temp: URL }
		var prepared: [Int: Prepared] = [:]
		let prepLock = NSLock()
		let storeExts: Set<String> = ["png","jpg","jpeg","gif","mp4","mov","mp3","m4a","car","zip","ipa","webp","heic","woff","woff2"]
		let deflateIdx = items.indices.filter { !items[$0].isDirectory && !items[$0].isSymlink && items[$0].size > 0 && !storeExts.contains(items[$0].url.pathExtension.lowercased()) }
		var prepError: Error?
		DispatchQueue.concurrentPerform(iterations: deflateIdx.count) { n in
			let i = deflateIdx[n]
			let tmp = destination.deletingLastPathComponent().appendingPathComponent(".ssign-zip-\(i)-\(UUID().uuidString)")
			do {
				let r = try _deflateFile(items[i].url, to: tmp, onChunk: { _ in })
				prepLock.lock(); prepared[i] = Prepared(crc: r.crc, size: r.size, compressed: r.compressedSize, temp: tmp); prepLock.unlock()
			} catch { try? fm.removeItem(at: tmp); prepLock.lock(); prepError = error; prepLock.unlock() }
		}
		defer { for v in prepared.values { try? fm.removeItem(at: v.temp) } }
		if let prepError { throw prepError }
		var entries: [CentralEntry] = []
		var offset: UInt64 = 0
		var processed: Int64 = 0
		var lastPercent = -1

		for (itemIndex, item) in items.enumerated() {
			guard offset < 0xFFFF_FFFF else {
				throw _error("打包後超過 4GB，暫不支援")
			}
			let (dosTime, dosDate) = _dosDateTime(item.modified)
			let entryOffset = offset

			if item.isDirectory {
				let name = item.name.hasSuffix("/") ? item.name : item.name + "/"
				offset += try _writeLocalHeader(
					out, name: name, method: 0, crc: 0,
					compressedSize: 0, size: 0, dosTime: dosTime, dosDate: dosDate)
				entries.append(CentralEntry(
					name: name, method: 0, crc: 0, compressedSize: 0, size: 0,
					offset: UInt32(entryOffset),
					externalAttrs: (0o40755 << 16) | 0x10,
					dosTime: dosTime, dosDate: dosDate))
				continue
			}

			if item.isSymlink {
				let target = try fm.destinationOfSymbolicLink(atPath: item.url.path)
				let data = Data(target.utf8)
				let crc = _crc32(data)
				offset += try _writeLocalHeader(
					out, name: item.name, method: 0, crc: crc,
					compressedSize: UInt32(data.count), size: UInt32(data.count),
					dosTime: dosTime, dosDate: dosDate)
				try out.write(contentsOf: data)
				offset += UInt64(data.count)
				entries.append(CentralEntry(
					name: item.name, method: 0, crc: crc,
					compressedSize: UInt32(data.count), size: UInt32(data.count),
					offset: UInt32(entryOffset),
					externalAttrs: 0o120777 << 16,
					dosTime: dosTime, dosDate: dosDate))
				continue
			}

			// v1.5.3：已壓縮格式直接 STORE（只算 CRC），不浪費 deflate
			let ext = item.url.pathExtension.lowercased()
			let storeOnly: Set<String> = ["png","jpg","jpeg","gif","mp4","mov","mp3","m4a","car","zip","ipa","webp","heic","woff","woff2"]
			if storeOnly.contains(ext) || item.size == 0 {
				let (crc, size) = try _crcFile(item.url)
				offset += try _writeLocalHeader(out, name: item.name, method: 0, crc: crc, compressedSize: UInt32(size), size: UInt32(size), dosTime: dosTime, dosDate: dosDate)
				try _copyFile(item.url, to: out)
				offset += UInt64(size); processed += size
				progress(min(1, Double(processed) / Double(max(totalBytes, 1))))
				entries.append(CentralEntry(name: item.name, method: 0, crc: crc, compressedSize: UInt32(size), size: UInt32(size), offset: UInt32(entryOffset), externalAttrs: (UInt32(0o100000 | item.permissions) << 16), dosTime: dosTime, dosDate: dosDate))
				continue
			}
			guard let prep = prepared[itemIndex] else { throw _error("打包預壓失敗") }
			let (crc, size, compressedSize) = (prep.crc, prep.size, prep.compressed)
			progress(min(1, Double(processed + size) / Double(max(totalBytes, 1))))
			let useDeflate = size > 0 && compressedSize < size
			let method: UInt16 = useDeflate ? 8 : 0
			let storedSize = useDeflate ? compressedSize : size
			offset += try _writeLocalHeader(
				out, name: item.name, method: method, crc: crc,
				compressedSize: UInt32(storedSize), size: UInt32(size),
				dosTime: dosTime, dosDate: dosDate)
			try _copyFile(useDeflate ? prep.temp : item.url, to: out)
			offset += UInt64(storedSize)
			processed += size
			let attrs = (UInt32(0o100000 | item.permissions) << 16)
			entries.append(CentralEntry(
				name: item.name, method: method, crc: crc,
				compressedSize: UInt32(storedSize), size: UInt32(size),
				offset: UInt32(entryOffset), externalAttrs: attrs,
				dosTime: dosTime, dosDate: dosDate))
		}

		// Central directory
		let cdOffset = offset
		for entry in entries {
			var data = Data()
			data.appendLE(UInt32(0x0201_4B50))
			data.appendLE(UInt16(0x0314)) // version made by: Unix 2.0
			data.appendLE(UInt16(20)) // version needed
			data.appendLE(UInt16(0x0800)) // UTF-8 檔名
			data.appendLE(entry.method)
			data.appendLE(entry.dosTime)
			data.appendLE(entry.dosDate)
			data.appendLE(entry.crc)
			data.appendLE(entry.compressedSize)
			data.appendLE(entry.size)
			let nameData = Data(entry.name.utf8)
			data.appendLE(UInt16(nameData.count))
			data.appendLE(UInt16(0)) // extra
			data.appendLE(UInt16(0)) // comment
			data.appendLE(UInt16(0)) // disk
			data.appendLE(UInt16(0)) // internal attrs
			data.appendLE(entry.externalAttrs)
			data.appendLE(entry.offset)
			data.append(nameData)
			try out.write(contentsOf: data)
			offset += UInt64(data.count)
		}

		var end = Data()
		end.appendLE(UInt32(0x0605_4B50))
		end.appendLE(UInt16(0))
		end.appendLE(UInt16(0))
		end.appendLE(UInt16(entries.count))
		end.appendLE(UInt16(entries.count))
		end.appendLE(UInt32(offset - cdOffset))
		end.appendLE(UInt32(cdOffset))
		end.appendLE(UInt16(0))
		try out.write(contentsOf: end)
		offset += UInt64(end.count)

		progress(1)
		return Stats(uncompressed: totalBytes, compressed: Int64(offset))
	}

	// MARK: Private

	private static func _collectItems(payload: URL) throws -> [Item] {
		let fm = FileManager.default
		var items: [Item] = [Item(
			url: payload, name: "Payload", isDirectory: true, isSymlink: false,
			size: 0, permissions: 0o755, modified: Date())]
		var symlinkDirs: [String] = []
		guard let enumerator = fm.enumerator(
			at: payload,
			includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
			options: []
		) else {
			throw _error("無法讀取打包目錄")
		}
		let payloadPath = payload.path
		for case let url as URL in enumerator {
			if symlinkDirs.contains(where: { url.path.hasPrefix($0 + "/") }) {
				continue
			}
			let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
			let isSymlink = values.isSymbolicLink ?? false
			let isDirectory = !isSymlink && (values.isDirectory ?? false)
			if isSymlink {
				// symlink 指向目錄時不讓 enumerator 往下鑽（重複打包）
				var targetIsDir: ObjCBool = false
				if fm.fileExists(atPath: url.path, isDirectory: &targetIsDir), targetIsDir.boolValue {
					symlinkDirs.append(url.path)
					enumerator.skipDescendants()
				}
			}
			let relative = String(url.path.dropFirst(payloadPath.count + 1))
			let attrs = try? fm.attributesOfItem(atPath: url.path)
			let size = isDirectory || isSymlink
				? Int64(0)
				: (attrs?[.size] as? NSNumber)?.int64Value ?? 0
			let permissions = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
			let modified = attrs?[.modificationDate] as? Date ?? Date()
			items.append(Item(
				url: url, name: "Payload/" + relative,
				isDirectory: isDirectory, isSymlink: isSymlink,
				size: size, permissions: permissions, modified: modified))
		}
		return items
	}

	/// 串流 deflate 一個檔案到暫存檔，回傳 (CRC32, 原大小, 壓縮後大小)
	private static func _deflateFile(
		_ source: URL,
		to temp: URL,
		onChunk: (Int64) -> Void
	) throws -> (crc: UInt32, size: Int64, compressedSize: Int64) {
		let fm = FileManager.default
		fm.createFile(atPath: temp.path, contents: nil)
		let reader = try FileHandle(forReadingFrom: source)
		defer { try? reader.close() }
		let writer = try FileHandle(forWritingTo: temp)
		defer { try? writer.close() }

		// SSign v1.5.1: zlib deflate level 1（BestSpeed），Compression framework 無等級控制太慢
		var zstream = z_stream()
		guard deflateInit2_(&zstream, 1, Z_DEFLATED, -15, 8, 0, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
			throw _error("壓縮器初始化失敗")
		}
		defer { deflateEnd(&zstream) }
		var crc: UInt32 = 0
		var size: Int64 = 0
		var compressedSize: Int64 = 0
		var dstBuffer = [UInt8](repeating: 0, count: 1_048_576)
		var finished = false
		while !finished {
			let chunk = try reader.read(upToCount: 1_048_576) ?? Data()
			let isLast = chunk.isEmpty
			if !chunk.isEmpty {
				crc = chunk.withUnsafeBytes { UInt32(zlib.crc32(uLong(crc), $0.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(chunk.count))) }
				size += Int64(chunk.count)
				onChunk(size)
			}
			chunk.withUnsafeBytes { raw in
				zstream.next_in = UnsafeMutablePointer(mutating: raw.baseAddress?.assumingMemoryBound(to: Bytef.self))
				zstream.avail_in = uInt(chunk.count)
			}
			repeat {
				let produced: Int = dstBuffer.withUnsafeMutableBufferPointer { dstBuf in
					zstream.next_out = dstBuf.baseAddress
					zstream.avail_out = uInt(dstBuf.count)
					let ret = deflate(&zstream, isLast ? Z_FINISH : Z_NO_FLUSH)
					if ret == Z_STREAM_END { finished = true }
					return dstBuf.count - Int(zstream.avail_out)
				}
				if produced > 0 {
					try writer.write(contentsOf: Data(dstBuffer[0..<produced]))
					compressedSize += Int64(produced)
				}
			} while zstream.avail_in > 0 || (isLast && !finished)
		}
		return (crc, size, compressedSize)
	}

	private static func _crcFile(_ source: URL) throws -> (UInt32, Int64) {
		let reader = try FileHandle(forReadingFrom: source); defer { try? reader.close() }
		var crc: UInt32 = 0; var size: Int64 = 0
		while let chunk = try reader.read(upToCount: 4_194_304), !chunk.isEmpty {
			crc = chunk.withUnsafeBytes { UInt32(zlib.crc32(uLong(crc), $0.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(chunk.count))) }
			size += Int64(chunk.count)
		}
		return (crc, size)
	}

	private static func _copyFile(_ source: URL, to out: FileHandle) throws {
		let reader = try FileHandle(forReadingFrom: source)
		defer { try? reader.close() }
		while let chunk = try reader.read(upToCount: 1_048_576), !chunk.isEmpty {
			try out.write(contentsOf: chunk)
		}
	}

	private static func _writeLocalHeader(
		_ out: FileHandle,
		name: String,
		method: UInt16,
		crc: UInt32,
		compressedSize: UInt32,
		size: UInt32,
		dosTime: UInt16,
		dosDate: UInt16
	) throws -> UInt64 {
		let nameData = Data(name.utf8)
		var data = Data()
		data.appendLE(UInt32(0x0403_4B50))
		data.appendLE(UInt16(20))
		data.appendLE(UInt16(0x0800))
		data.appendLE(method)
		data.appendLE(dosTime)
		data.appendLE(dosDate)
		data.appendLE(crc)
		data.appendLE(compressedSize)
		data.appendLE(size)
		data.appendLE(UInt16(nameData.count))
		data.appendLE(UInt16(0))
		data.append(nameData)
		try out.write(contentsOf: data)
		return UInt64(data.count)
	}

	private static func _dosDateTime(_ date: Date) -> (UInt16, UInt16) {
		let c = Calendar.current.dateComponents(
			[.year, .month, .day, .hour, .minute, .second], from: date)
		let year = min(max(c.year ?? 1980, 1980), 2107)
		let month = c.month ?? 1
		let day = c.day ?? 1
		let hour = c.hour ?? 0
		let minute = c.minute ?? 0
		let second = c.second ?? 0
		let dateValue: Int = ((year - 1980) << 9) | (month << 5) | day
		let timeValue: Int = (hour << 11) | (minute << 5) | (second / 2)
		let dosDate = UInt16(dateValue)
		let dosTime = UInt16(timeValue)
		return (dosTime, dosDate)
	}

	private static let _crcTable: [UInt32] = (0..<256).map { i in
		var c = UInt32(i)
		for _ in 0..<8 {
			c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
		}
		return c
	}

	private static func _crc32Update(_ crc: UInt32, _ data: Data) -> UInt32 {
		var result = crc
		for byte in data {
			result = _crcTable[Int((result ^ UInt32(byte)) & 0xFF)] ^ (result >> 8)
		}
		return result
	}

	private static func _crc32(_ data: Data) -> UInt32 {
		_crc32Update(0xFFFF_FFFF, data) ^ 0xFFFF_FFFF
	}

	private static func _error(_ message: String) -> NSError {
		NSError(domain: "SSignZipWriter", code: 1,
			userInfo: [NSLocalizedDescriptionKey: message])
	}
}

private extension Data {
	mutating func appendLE(_ value: UInt16) {
		append(UInt8(value & 0xFF))
		append(UInt8((value >> 8) & 0xFF))
	}

	mutating func appendLE(_ value: UInt32) {
		append(UInt8(value & 0xFF))
		append(UInt8((value >> 8) & 0xFF))
		append(UInt8((value >> 16) & 0xFF))
		append(UInt8((value >> 24) & 0xFF))
	}
}
