//
//  EntitlementsReader.swift
//  SSign — Entitlements 唯讀解析（不修改任何檔案）
//
//  三個來源：
//  1. App 執行檔 Mach-O 內嵌的 entitlements（LCGetMachOEntitlements，
//     與 LibraryInfoView / SigningHandler 合併 entitlements 時同一條路）
//  2. App 內的 embedded.mobileprovision 描述檔（擷取 CMS 內的 XML plist，
//     只取 Entitlements 字典；不依賴 Certificate 模型的全欄位解碼，
//     欄位缺漏的描述檔也讀得到）
//  3. 使用者自選的 entitlements / plist 檔案
//

import Foundation

enum EntitlementsReader {

	/// 一個來源的 entitlements 內容（唯讀顯示用）
	struct Source: Identifiable {
		let id: String
		let title: String
		let entitlements: [String: Any]

		var sortedKeys: [String] {
			entitlements.keys.sorted()
		}
	}

	// MARK: - 來源蒐集

	/// App 目前的 entitlements：執行檔 + embedded.mobileprovision。
	/// 讀不到的來源直接略過；兩者都讀不到回傳空陣列。
	/// 注意：會讀檔解析，請在背景執行緒呼叫。
	static func currentSources(appDirectory: URL?, executablePath: String?) -> [Source] {
		var sources: [Source] = []

		if let executablePath, let dict = machOEntitlements(executablePath: executablePath) {
			sources.append(Source(
				id: "macho",
				title: "目前 Entitlements（執行檔）",
				entitlements: dict
			))
		}

		if let appDirectory {
			let provisionURL = appDirectory.appendingPathComponent("embedded.mobileprovision")
			if let dict = provisionEntitlements(at: provisionURL) {
				sources.append(Source(
					id: "provision",
					title: "目前 Entitlements（embedded.mobileprovision）",
					entitlements: dict
				))
			}
		}

		return sources
	}

	/// 使用者自選的 entitlements 檔案內容（plist）。
	static func customSource(at url: URL) -> Source? {
		guard let dict = plistDictionary(at: url) else { return nil }
		return Source(
			id: "custom",
			title: "自訂檔案內容（\(url.lastPathComponent)）",
			entitlements: dict
		)
	}

	// MARK: - 各來源解析

	/// Mach-O 執行檔內嵌 entitlements。
	/// LCGetMachOEntitlements 來自 bridging header（MachOUtils.h）。
	static func machOEntitlements(executablePath: String) -> [String: Any]? {
		guard let data = LCGetMachOEntitlements(executablePath) else { return nil }
		return plistDictionary(from: data)
	}

	/// embedded.mobileprovision 內的 Entitlements 字典。
	/// 描述檔是 CMS 簽章包著 XML plist，擷取 <?xml 之後的部分解析，
	/// 做法與 CertificateReader 相同，但只取 Entitlements、不要求其他欄位齊全。
	static func provisionEntitlements(at url: URL) -> [String: Any]? {
		guard
			let fileData = try? Data(contentsOf: url),
			let xmlRange = fileData.range(of: Data("<?xml".utf8))
		else { return nil }

		let xmlData = fileData.subdata(in: xmlRange.lowerBound..<fileData.endIndex)
		guard
			let profile = plistDictionary(from: xmlData),
			let entitlements = profile["Entitlements"] as? [String: Any],
			!entitlements.isEmpty
		else { return nil }

		return entitlements
	}

	static func plistDictionary(at url: URL) -> [String: Any]? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		return plistDictionary(from: data)
	}

	static func plistDictionary(from data: Data) -> [String: Any]? {
		guard
			let dict = (try? PropertyListSerialization.propertyList(
				from: data,
				options: [],
				format: nil
			)) as? [String: Any],
			!dict.isEmpty
		else { return nil }
		return dict
	}

	// MARK: - 顯示 / 複製

	/// 單一值的可讀字串：陣列逐行、字典縮排展開，長值不截斷。
	static func displayValue(_ value: Any, indent: Int = 0) -> String {
		let prefix = String(repeating: "  ", count: indent)
		switch value {
		case let number as NSNumber:
			// Bool 也會橋接成 NSNumber；plist 的 Bool objCType 是 "c"，
			// 整數是 "q" 等，靠它區分 true/false 與 1/0。
			if String(cString: number.objCType) == "c" {
				return number.boolValue ? "true" : "false"
			}
			return number.stringValue
		case let bool as Bool:
			return bool ? "true" : "false"
		case let string as String:
			return string
		case let array as [Any]:
			if array.isEmpty { return "（空陣列）" }
			return array
				.map { "\(prefix)• \(displayValue($0, indent: indent + 1))" }
				.joined(separator: "\n")
		case let dict as [String: Any]:
			if dict.isEmpty { return "（空字典）" }
			return dict.keys.sorted()
				.map { "\(prefix)\($0) = \(displayValue(dict[$0]!, indent: indent + 1))" }
				.joined(separator: "\n")
		case let date as Date:
			return date.formatted(date: .abbreviated, time: .shortened)
		case let data as Data:
			return "（Data，\(data.count) bytes）"
		default:
			return String(describing: value)
		}
	}

	/// 整份 entitlements 的 XML plist 文字（複製全部用，可直接存成 .entitlements）。
	/// 序列化失敗時退回 key = value 逐行文字。
	static func plainText(_ entitlements: [String: Any]) -> String {
		if
			let data = try? PropertyListSerialization.data(
				fromPropertyList: entitlements,
				format: .xml,
				options: 0
			),
			let text = String(data: data, encoding: .utf8)
		{
			return text
		}
		return entitlements.keys.sorted()
			.map { "\($0) = \(displayValue(entitlements[$0]!))" }
			.joined(separator: "\n")
	}
}
