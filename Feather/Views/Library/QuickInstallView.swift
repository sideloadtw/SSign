//
//  QuickInstallView.swift
//  Feather
//
//  SSign v1.2：快捷安裝。選 IPA 檔案或貼下載連結，
//  直接用預設證書＋預設簽名選項簽名，簽完直接進安裝流程，
//  不用先匯入程式庫再手動點簽名。
//
//  流程重用既有管線：FR.handlePackageFile（匯入）→ FR.signPackageFile（簽名）
//  → 安裝。安裝交接有兩種：
//    - installViaNotification = true（從程式庫開啟）：關閉本頁後發
//      Feather.installApp 通知，由 LibraryView 開最新已簽名 App 的安裝頁。
//    - false（從設定頁開啟）：程式庫分頁此時不在畫面階層裡、收不到通知，
//      改由本頁直接呈現 InstallPreviewView。
//

import SwiftUI
import CoreData
import NimbleViews

struct QuickInstallView: View {
	@Environment(\.dismiss) private var dismiss

	/// 簽名完成後是否用 Feather.installApp 通知交給程式庫開安裝頁
	var installViaNotification: Bool = false

	private enum Phase: Equatable {
		case idle
		case downloading
		case importing
		case signing
		case done
		case failed(String)

		var isBusy: Bool {
			switch self {
			case .downloading, .importing, .signing: return true
			case .idle, .done, .failed: return false
			}
		}
	}

	@State private var _phase: Phase = .idle
	@State private var _logLines: [String] = []
	@State private var _urlString = ""
	@State private var _isFilePickerPresenting = false
	@State private var _signedAppPresenting: AnyApp?

	private var _selectedCertificate: CertificatePair? {
		Storage.shared.getCertificate(
			for: UserDefaults.standard.integer(forKey: "feather.selectedCert")
		)
	}

	var body: some View {
		NBNavigationView("快捷安裝") {
			Form {
				Section {
					if let cert = _selectedCertificate {
						CertificatesCellView(cert: cert)
					} else {
						Label("尚未選擇證書，請先到設定新增證書", systemImage: "exclamationmark.triangle")
							.font(.footnote)
							.foregroundStyle(.orange)
					}
				} header: {
					Text("預設證書")
				} footer: {
					Text("快捷安裝會用目前的預設證書與預設簽名選項直接簽名。")
				}

				Section("選擇 IPA") {
					Button("從檔案選擇 IPA", systemImage: "folder") {
						_isFilePickerPresenting = true
					}
					.disabled(_phase.isBusy)

					HStack {
						TextField("貼上 IPA 下載連結", text: $_urlString)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
							.keyboardType(.URL)
						Button("下載並安裝") {
							_startFromURL()
						}
						.disabled(_phase.isBusy || _urlString.trimmingCharacters(in: .whitespaces).isEmpty)
					}
				}

				if _phase != .idle || !_logLines.isEmpty {
					Section("進度") {
						HStack(spacing: 10) {
							if _phase.isBusy {
								ProgressView()
							}
							Text(_phaseTitle)
								.font(.subheadline.weight(.semibold))
						}
						ForEach(Array(_logLines.enumerated()), id: \.offset) { _, line in
							Text(line)
								.font(.footnote.monospaced())
								.foregroundStyle(.secondary)
						}
						if case .failed = _phase {
							Button("重新開始", systemImage: "arrow.counterclockwise") {
								_phase = .idle
								_logLines = []
							}
						}
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .dismiss)
			}
			#if targetEnvironment(macCatalyst)
			.fileImporter(
				isPresented: $_isFilePickerPresenting,
				allowedContentTypes: [.ipa, .tipa],
				allowsMultipleSelection: false
			) { result in
				guard let url = try? result.get().first else { return }
				_startFromFile(url)
			}
			#else
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes: [.ipa, .tipa],
					allowsMultipleSelection: false,
					onDocumentsPicked: { urls in
						guard let url = urls.first else { return }
						_startFromFile(url)
					}
				)
				.ignoresSafeArea()
			}
			#endif
			.sheet(item: $_signedAppPresenting) { app in
				InstallPreviewView(app: app.base)
					.presentationDetents([.height(320)])
					.presentationDragIndicator(.visible)
			}
		}
	}

	private var _phaseTitle: String {
		switch _phase {
		case .idle: return "等待選擇"
		case .downloading: return "下載中…"
		case .importing: return "匯入中…"
		case .signing: return "簽名中…"
		case .done: return "簽名完成，準備安裝"
		case .failed(let message): return "失敗：\(message)"
		}
	}

	// MARK: - 流程

	private func _log(_ message: String) {
		_logLines.append(message)
	}

	private func _fail(_ message: String) {
		_phase = .failed(message)
		_log("錯誤：\(message)")
	}

	private func _startFromURL() {
		let trimmed = _urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https" else {
			_fail("連結格式不正確")
			return
		}
		guard _checkCertificate() else { return }

		_phase = .downloading
		_logLines = ["下載 \(url.absoluteString)"]
		Task {
			do {
				let (tempURL, response) = try await URLSession.shared.download(from: url)
				if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
					throw NSError(
						domain: "QuickInstall",
						code: http.statusCode,
						userInfo: [NSLocalizedDescriptionKey: "下載失敗（HTTP \(http.statusCode)）"]
					)
				}
				// 下載的暫存檔沒有副檔名，搬到帶 .ipa 的路徑再交給匯入管線
				var fileName = response.suggestedFilename ?? url.lastPathComponent
				if !(fileName.hasSuffix(".ipa") || fileName.hasSuffix(".tipa")) {
					fileName += ".ipa"
				}
				let destination = FileManager.default.temporaryDirectory
					.appendingPathComponent("SSignQuickInstall-\(UUID().uuidString)", isDirectory: true)
					.appendingPathComponent(fileName)
				try FileManager.default.createDirectory(
					at: destination.deletingLastPathComponent(),
					withIntermediateDirectories: true
				)
				try FileManager.default.moveItem(at: tempURL, to: destination)
				await MainActor.run { _importAndSign(fileURL: destination) }
			} catch {
				await MainActor.run { _fail(error.localizedDescription) }
			}
		}
	}

	private func _startFromFile(_ url: URL) {
		guard _checkCertificate() else { return }
		_logLines = ["檔案 \(url.lastPathComponent)"]
		_importAndSign(fileURL: url)
	}

	private func _checkCertificate() -> Bool {
		guard _selectedCertificate != nil || OptionsManager.shared.options.signingOption != .default else {
			_fail("尚未選擇證書，請先到設定新增並選擇證書")
			return false
		}
		return true
	}

	private func _importAndSign(fileURL: URL) {
		_phase = .importing
		_log("匯入 IPA…")
		// handlePackageFile 不回傳匯入的 App，先記下現有清單，
		// 完成後用差集找出這次匯入的那一個。
		let beforeUUIDs = _importedUUIDs()
		FR.handlePackageFile(fileURL) { error in
			if let error {
				_fail("匯入失敗：\(error.localizedDescription)")
				return
			}
			guard let imported = _latestImported(excluding: beforeUUIDs) else {
				_fail("匯入完成但找不到 App，可能檔案損壞或已存在")
				return
			}
			_sign(imported)
		}
	}

	private func _sign(_ app: Imported) {
		_phase = .signing
		_log("簽名 \(app.name ?? "App") \(app.version ?? "")…")

		var options = OptionsManager.shared.options
		// 與 SigningView 相同：套用已儲存的識別碼/名稱對應與 PPQ 保護
		if options.ppqProtection,
		   let identifier = app.identifier,
		   let cert = _selectedCertificate,
		   cert.ppQCheck {
			options.appIdentifier = "\(identifier).\(options.ppqString)"
		}
		if let identifier = app.identifier,
		   let mapped = options.identifiers[identifier] {
			options.appIdentifier = mapped
		}
		if let name = app.name,
		   let mapped = options.displayNames[name] {
			options.appName = mapped
		}

		FR.signPackageFile(
			app,
			using: options,
			icon: nil,
			certificate: _selectedCertificate,
			onProgress: { message in
				_log(message)
			}
		) { error in
			if let error {
				_fail("簽名失敗：\(error.localizedDescription)")
				return
			}
			if options.post_deleteAppAfterSigned {
				Storage.shared.deleteApp(for: app)
			}
			_phase = .done
			_log("簽名完成")
			_proceedToInstall()
		}
	}

	private func _proceedToInstall() {
		if installViaNotification {
			// 與 SigningView 相同交接：先關閉，稍等再發通知讓程式庫開安裝頁
			dismiss()
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
				NotificationCenter.default.post(
					name: Notification.Name("Feather.installApp"),
					object: nil
				)
			}
		} else if let signed = _latestSigned() {
			_signedAppPresenting = AnyApp(base: signed)
		} else {
			_fail("簽名完成但找不到已簽名 App，請到程式庫手動安裝")
		}
	}

	// MARK: - Core Data 查詢

	private func _importedUUIDs() -> Set<String> {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		let results = (try? Storage.shared.context.fetch(request)) ?? []
		return Set(results.compactMap { $0.uuid })
	}

	private func _latestImported(excluding knownUUIDs: Set<String>) -> Imported? {
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		let results = (try? Storage.shared.context.fetch(request)) ?? []
		return results.first { app in
			guard let uuid = app.uuid else { return false }
			return !knownUUIDs.contains(uuid)
		}
	}

	private func _latestSigned() -> Signed? {
		let request: NSFetchRequest<Signed> = Signed.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		request.fetchLimit = 1
		return (try? Storage.shared.context.fetch(request))?.first
	}
}
