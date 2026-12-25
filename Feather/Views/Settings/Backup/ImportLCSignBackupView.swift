//
//  ImportLCSignBackupView.swift
//  SSign
//
//  SSign v1.4.7：匯入 LCSign 備份（轉移功能）。
//  LCSign 備份格式未公開，先做通用解析：選 zip/plist/json/p12/
//  mobileprovision，zip 內掃 p12＋mobileprovision 配對成證書、
//  plist/json 掃設定值（密碼、備註、外觀、強調色、壓縮、
//  自動安裝等已知欄位對應到 SSign 設定），不認識的欄位
//  全部列出不丟棄，原始備份檔也另存一份。
//  匯入前先顯示找到什麼，確認後才匯入，最後給結果報告。
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers
import Zip

// MARK: - 掃描結果模型
private struct _BackupScan {
	var sourceName: String = ""
	var certPairs: [(p12: URL, provision: URL)] = []
	var orphanP12: [URL] = []
	var orphanProvisions: [URL] = []
	/// 已知設定：顯示文字 -> 套用動作說明
	var knownSettings: [(label: String, value: String)] = []
	/// 不認識的欄位（鍵路徑：值摘要），列出不丟棄
	var unknownFields: [String] = []
	var otherFiles: [String] = []
	var foundPassword: String? = nil
	var foundNickname: String? = nil
	/// 待套用的設定值（key 為 SSign UserDefaults key）
	var settingsToApply: [String: Any] = [:]
	var workDir: URL? = nil
}

// MARK: - View
struct ImportLCSignBackupView: View {
	@State private var _isPicking = false
	@State private var _scan: _BackupScan? = nil
	@State private var _passwordInput: String = ""
	@State private var _isBusy = false
	@State private var _report: String? = nil
	@State private var _error: String? = nil

	var body: some View {
		NBNavigationView("匯入 LCSign 備份", displayMode: .inline) {
			Form {
				NBSection("備份檔") {
					Button {
						_isPicking = true
					} label: {
						Label(
							_scan == nil ? "選擇 LCSign 備份檔" : "重新選擇備份檔",
							systemImage: "square.and.arrow.down.on.square"
						)
						.foregroundStyle(SSignTheme.accent)
					}
					if let scan = _scan {
						Text(scan.sourceName)
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				} footer: {
					Text("支援 zip、plist、json、p12、mobileprovision。在 LCSign 備份匯出後，選那個檔案即可。")
				}

				if let scan = _scan {
					_previewSections(scan)
				}

				if let report = _report {
					NBSection("匯入結果") {
						Text(report)
							.font(.footnote)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}

				if let error = _error {
					NBSection("錯誤") {
						Text(error)
							.font(.footnote)
							.foregroundStyle(.red)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
			}
			.fileImporter(
				isPresented: $_isPicking,
				allowedContentTypes: [.zip, .propertyList, .json, .p12, .mobileProvision, .data]
			) { result in
				guard let url = try? result.get() else { return }
				Task { await _scanFile(url) }
			}
		}
	}

	@ViewBuilder
	private func _previewSections(_ scan: _BackupScan) -> some View {
		NBSection("找到的證書", secondary: "\(scan.certPairs.count) 組", systemName: "checkmark.seal") {
			if scan.certPairs.isEmpty {
				Text("沒有找到成對的 p12＋描述檔")
					.foregroundStyle(.secondary)
			}
			ForEach(Array(scan.certPairs.enumerated()), id: \.offset) { _, pair in
				VStack(alignment: .leading, spacing: 2) {
					Text(pair.p12.lastPathComponent).font(.subheadline)
					Text(pair.provision.lastPathComponent)
						.font(.footnote).foregroundStyle(.secondary)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			ForEach(scan.orphanP12, id: \.path) { url in
				Text("只有 p12、缺描述檔：\(url.lastPathComponent)")
					.font(.footnote).foregroundStyle(.orange)
			}
			ForEach(scan.orphanProvisions, id: \.path) { url in
				Text("只有描述檔、缺 p12：\(url.lastPathComponent)")
					.font(.footnote).foregroundStyle(.orange)
			}
			if !scan.certPairs.isEmpty {
				SecureField(
					scan.foundPassword != nil ? "證書密碼（備份內已找到，可留空）" : "證書密碼（備份內沒找到，請輸入）",
					text: $_passwordInput
				)
			}
		}

		if !scan.knownSettings.isEmpty {
			NBSection("找到的設定", secondary: "\(scan.knownSettings.count) 項", systemName: "slider.horizontal.3") {
				ForEach(Array(scan.knownSettings.enumerated()), id: \.offset) { _, item in
					HStack {
						Text(item.label)
						Spacer()
						Text(item.value).foregroundStyle(.secondary)
					}
				}
			}
		}

		if !scan.unknownFields.isEmpty || !scan.otherFiles.isEmpty {
			NBSection(
				"未對應的內容",
				secondary: "\(scan.unknownFields.count + scan.otherFiles.count) 項",
				systemName: "questionmark.folder"
			) {
				ForEach(scan.unknownFields, id: \.self) { field in
					Text(field).font(.footnote)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				ForEach(scan.otherFiles, id: \.self) { name in
					Text("檔案：\(name)").font(.footnote)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
			} footer: {
				Text("這些欄位 SSign 還不認識，不會丟棄：原始備份檔會另存一份，之後格式確認了可再補對應。")
			}
		}

		NBSection("匯入") {
			Button {
				Task { await _import(scan) }
			} label: {
				HStack {
					Spacer()
					if _isBusy {
						ProgressView()
					} else {
						Text("匯入證書與設定").fontWeight(.semibold)
					}
					Spacer()
				}
			}
			.disabled(_isBusy || (scan.certPairs.isEmpty && scan.settingsToApply.isEmpty))
		}
	}

	// MARK: 掃描
	private func _scanFile(_ picked: URL) async {
		_isBusy = true
		_error = nil
		_report = nil
		defer { _isBusy = false }

		let fm = FileManager.default
		let workDir = fm.temporaryDirectory
			.appendingPathComponent("SSignLCSignImport_\(UUID().uuidString)", isDirectory: true)
		do {
			try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
			let scoped = picked.startAccessingSecurityScopedResource()
			defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
			let local = workDir.appendingPathComponent(picked.lastPathComponent)
			try fm.copyItem(at: picked, to: local)

			var scan = _BackupScan(sourceName: picked.lastPathComponent, workDir: workDir)
			var files: [URL] = []
			if local.pathExtension.lowercased() == "zip" {
				let dest = workDir.appendingPathComponent("unzipped", isDirectory: true)
				try fm.createDirectory(at: dest, withIntermediateDirectories: true)
				try Zip.unzipFile(local, destination: dest, overwrite: true, password: nil, progress: nil)
				files = _walk(dest)
			} else {
				files = [local]
			}
			_classify(files, into: &scan)
			_scan = scan
			AppLog.write(
				"LCSign 備份掃描：\(scan.sourceName)，證書 \(scan.certPairs.count) 組、設定 \(scan.knownSettings.count) 項、未對應 \(scan.unknownFields.count + scan.otherFiles.count) 項",
				category: "匯入"
			)
		} catch {
			_error = "讀取備份失敗：\(error.localizedDescription)"
			AppLog.write("LCSign 備份讀取失敗：\(error.localizedDescription)", category: "匯入")
		}
	}

	private func _walk(_ dir: URL) -> [URL] {
		let fm = FileManager.default
		guard let enumerator = fm.enumerator(
			at: dir,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: [.skipsHiddenFiles]
		) else { return [] }
		var result: [URL] = []
		for case let url as URL in enumerator {
			if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
				result.append(url)
			}
		}
		return result.sorted { $0.path < $1.path }
	}

	private func _classify(_ files: [URL], into scan: inout _BackupScan) {
		var p12s: [URL] = []
		var provisions: [URL] = []
		for file in files {
			switch file.pathExtension.lowercased() {
			case "p12":
				p12s.append(file)
			case "mobileprovision":
				provisions.append(file)
			case "plist":
				if let data = try? Data(contentsOf: file),
				   let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) {
					_scanSettings(obj, path: file.lastPathComponent, into: &scan)
				} else {
					scan.otherFiles.append(file.lastPathComponent + "（plist 解析失敗）")
				}
			case "json":
				if let data = try? Data(contentsOf: file),
				   let obj = try? JSONSerialization.jsonObject(with: data) {
					_scanSettings(obj, path: file.lastPathComponent, into: &scan)
				} else {
					scan.otherFiles.append(file.lastPathComponent + "（json 解析失敗）")
				}
			default:
				scan.otherFiles.append(file.lastPathComponent)
			}
		}
		// 配對：同目錄優先，其餘依序配
		var remainingProvisions = provisions
		for p12 in p12s {
			if let idx = remainingProvisions.firstIndex(where: {
				$0.deletingLastPathComponent() == p12.deletingLastPathComponent()
			}) ?? (remainingProvisions.isEmpty ? nil : 0) {
				scan.certPairs.append((p12, remainingProvisions.remove(at: idx)))
			} else {
				scan.orphanP12.append(p12)
			}
		}
		scan.orphanProvisions = remainingProvisions
	}

	/// 遞迴掃 plist/json：已知欄位對應設定，其餘列入未對應
	private func _scanSettings(_ obj: Any, path: String, into scan: inout _BackupScan) {
		if let dict = obj as? [String: Any] {
			for (key, value) in dict.sorted(by: { $0.key < $1.key }) {
				let childPath = "\(path) › \(key)"
				if value is [String: Any] || value is [Any] {
					_scanSettings(value, path: childPath, into: &scan)
				} else if !_matchKnown(key: key, value: value, into: &scan) {
					scan.unknownFields.append("\(childPath)：\(_summary(value))")
				}
			}
		} else if let array = obj as? [Any] {
			for (index, value) in array.enumerated() {
				_scanSettings(value, path: "\(path)[\(index)]", into: &scan)
			}
		}
	}

	private func _summary(_ value: Any) -> String {
		let text = "\(value)"
		return text.count > 60 ? String(text.prefix(60)) + "…" : text
	}

	/// 已知欄位對應；回傳是否已處理
	private func _matchKnown(key: String, value: Any, into scan: inout _BackupScan) -> Bool {
		let lower = key.lowercased()
		// 證書密碼
		if lower.contains("password") || lower.contains("passwd") || lower == "pwd" {
			if let text = value as? String, !text.isEmpty {
				scan.foundPassword = text
				scan.knownSettings.append(("證書密碼", "已找到（不顯示）"))
			}
			return true
		}
		// 證書備註名稱
		if lower.contains("nickname") || lower.contains("certname") || lower.contains("remark") {
			if let text = value as? String, !text.isEmpty {
				scan.foundNickname = text
				scan.knownSettings.append(("證書備註", text))
			}
			return true
		}
		// 外觀模式
		if lower.contains("appearance") || lower.contains("darkmode") || lower.contains("interfacestyle") {
			let style: Int?
			if let number = value as? NSNumber {
				style = number.intValue
			} else if let text = value as? String {
				style = text.lowercased().contains("dark") ? 2
					: text.lowercased().contains("light") ? 1 : 0
			} else if let flag = value as? Bool {
				style = flag ? 2 : 1
			} else {
				style = nil
			}
			if let style, (0...2).contains(style) {
				scan.settingsToApply["Feather.userInterfaceStyle"] = style
				scan.knownSettings.append(("外觀模式", ["跟隨系統", "淺色", "深色"][style]))
				return true
			}
			return false
		}
		// 強調色
		if lower.contains("accent") || lower.contains("tint") || lower.contains("themecolor") {
			if let text = value as? String, text.hasPrefix("#"), text.count == 7 {
				scan.settingsToApply["Feather.userTintColor"] = text
				scan.knownSettings.append(("強調色", text))
				return true
			}
			return false
		}
		// 壓縮等級
		if lower.contains("compression") {
			if let number = value as? NSNumber {
				scan.settingsToApply["Feather.compressionLevel"] = number.intValue
				scan.knownSettings.append(("壓縮等級", "\(number.intValue)"))
				return true
			}
			return false
		}
		// 簽名完成後自動安裝
		if lower.contains("autoinstall") || lower.contains("auto_install") {
			if let flag = value as? Bool {
				scan.settingsToApply[InstallNodeSettings.autoInstallKey] = flag
				scan.knownSettings.append(("簽名完成後自動安裝", flag ? "開" : "關"))
				return true
			}
			return false
		}
		return false
	}

	// MARK: 匯入
	private func _import(_ scan: _BackupScan) async {
		_isBusy = true
		defer { _isBusy = false }
		var lines: [String] = []
		let password = _passwordInput.isEmpty ? (scan.foundPassword ?? "") : _passwordInput

		for pair in scan.certPairs {
			let handler = CertificateFileHandler(
				key: pair.p12,
				provision: pair.provision,
				password: password,
				nickname: scan.foundNickname
			)
			do {
				try await handler.copy()
				try await handler.addToDatabase()
				lines.append("✓ 證書已匯入：\(pair.p12.lastPathComponent)")
			} catch {
				lines.append("✗ 證書匯入失敗：\(pair.p12.lastPathComponent)（描述檔無效或檔案損壞）")
			}
		}
		if !scan.orphanP12.isEmpty || !scan.orphanProvisions.isEmpty {
			lines.append("⚠ 缺件未匯入：p12 \(scan.orphanP12.count) 個、描述檔 \(scan.orphanProvisions.count) 個")
		}

		for (key, value) in scan.settingsToApply {
			UserDefaults.standard.set(value, forKey: key)
		}
		if !scan.settingsToApply.isEmpty {
			lines.append("✓ 設定已套用 \(scan.settingsToApply.count) 項")
		}
		if !scan.unknownFields.isEmpty || !scan.otherFiles.isEmpty {
			lines.append("未對應 \(scan.unknownFields.count + scan.otherFiles.count) 項已列在上方，原始備份另存於文件資料夾 SSignImportedBackups")
		}

		// 原始備份另存，不丟棄
		if let workDir = scan.workDir {
			let fm = FileManager.default
			let stamp = ISO8601DateFormatter().string(from: Date())
				.replacingOccurrences(of: ":", with: "-")
			let dest = URL.documentsDirectory
				.appendingPathComponent("SSignImportedBackups/\(stamp)", isDirectory: true)
			try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
			if let contents = try? fm.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil) {
				for item in contents where item.lastPathComponent != "unzipped" {
					try? fm.copyItem(at: item, to: dest.appendingPathComponent(item.lastPathComponent))
				}
			}
		}

		_report = lines.joined(separator: "\n")
		AppLog.write("LCSign 備份匯入完成：\n" + lines.joined(separator: "\n"), category: "匯入")
	}
}
