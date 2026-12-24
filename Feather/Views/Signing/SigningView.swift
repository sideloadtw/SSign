//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import PhotosUI
import NimbleViews
import Zsign

// MARK: - View
struct SigningView: View {
	@Environment(\.dismiss) var dismiss
	@StateObject private var _optionsManager = OptionsManager.shared
	
	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _temporaryCertificate: Int
	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isSigning = false
	@State private var _isCheckingCertificate = false
	@State private var _showProgress = false
	@State private var _logEntries: [SigningLogEntry] = []
	@State private var _signFinished = false
	@State private var _signError: String? = nil
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?
	
	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>
	
	private func _selectedCert() -> CertificatePair? {
		guard certificates.indices.contains(_temporaryCertificate) else { return nil }
		return certificates[_temporaryCertificate]
	}
	
	var app: AppInfoPresentable
	
	init(app: AppInfoPresentable) {
		self.app = app
		let storedCert = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		__temporaryCertificate = State(initialValue: storedCert)
	}
		
	// MARK: Body
	var body: some View {
		NBNavigationView("", displayMode: .inline) {
			Form {
				// SSign v1.3：App 資訊 → 自訂 → 注入插件（主要位置）→ 其他選項
				// → 簽名證書在最下面，緊接浮動的開始簽名按鈕。
				_appInfoCard(for: app)
				_customizationOptions(for: app)
				_injectionSection(for: app)
				_otherOptions(for: app)
				_cert()
				
				// horrible
				Rectangle()
					.foregroundStyle(.clear)
					.frame(height: 30)
					.listRowBackground(EmptyView())
			}
			.overlay {
				VStack(spacing: 0) {
					Spacer()
					NBVariableBlurView()
						.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 60 : 80)
						.rotationEffect(.degrees(180))
						.overlay {
							Button {
								_start()
							} label: {
								NBSheetButton(
									title: _isCheckingCertificate ? "檢查證書中…" : .localized("Start Signing"),
									style: .prominent
								)
								.padding()
							}
							.buttonStyle(.plain)
							.disabled(_isCheckingCertificate || _isSigning)
							.offset(y: UIDevice.current.userInterfaceIdiom == .pad ? -20 : -40)
						}
				}
				.ignoresSafeArea(edges: .bottom)
			}

			.toolbar {
				NBToolbarButton(role: .dismiss)
				ToolbarItem(placement: .principal) {
					// SSign 自己的標誌（不用 Feather 羽毛圖）
					HStack(spacing: 6) {
						Image(systemName: "signature")
							.font(.title3.bold())
						Text("SSign")
							.font(.headline.bold())
					}
					.accessibilityLabel("SSign")
				}
				NBToolbarButton(
					.localized("Reset"),
					style: .text,
					placement: .topBarTrailing
				) {
					_temporaryOptions = OptionsManager.shared.options
					appIcon = nil
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) { SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: .constant(true)) }
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.image],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self.appIcon = UIImage.fromFile(selectedFileURL)?.resizeToSquare()
					}
				)
				.ignoresSafeArea()
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.fullScreenCover(isPresented: $_showProgress) {
				SigningProgressView(
					appName: _temporaryOptions.appName ?? app.name ?? "App",
					entries: $_logEntries,
					isFinished: $_signFinished,
					errorMessage: $_signError,
					onInstall: { _finishAndNotify("Feather.installApp") },
					onShare: { _finishAndNotify("Feather.shareApp") },
					onClose: { _showProgress = false; dismiss() }
				)
			}
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }
				
				Task {
					if let data = try? await newValue.loadTransferable(type: Data.self),
					   let image = UIImage(data: data)?.resizeToSquare() {
						appIcon = image
					}
				}
			}
			.disabled(_isSigning || _isCheckingCertificate)
			.animation(.smooth, value: _isSigning)
		}
		.onAppear {
			// ppq protection
			if
				_optionsManager.options.ppqProtection,
				let identifier = app.identifier,
				let cert = _selectedCert(),
				cert.ppQCheck
			{
				_temporaryOptions.appIdentifier = "\(identifier).\(_optionsManager.options.ppqString)"
			}
			
			if
				let currentBundleId = app.identifier,
				let newBundleId = _temporaryOptions.identifiers[currentBundleId]
			{
				_temporaryOptions.appIdentifier = newBundleId
			}
			
			if
				let currentName = app.name,
				let newName = _temporaryOptions.displayNames[currentName]
			{
				_temporaryOptions.appName = newName
			}
		}
	}
}

// MARK: - Extension: View
extension SigningView {
	@ViewBuilder
	private func _appInfoCard(for app: AppInfoPresentable) -> some View {
		NBSection("App 資訊") {
			HStack(spacing: 14) {
				if let icon = appIcon {
					Image(uiImage: icon).appIconStyle()
				} else {
					FRAppIconView(app: app, size: 56)
				}
				VStack(alignment: .leading, spacing: 3) {
					Text(_temporaryOptions.appName ?? app.name ?? "未知 App")
						.font(.headline)
					Text(_temporaryOptions.appIdentifier ?? app.identifier ?? "")
						.font(.footnote)
						.foregroundStyle(.secondary)
					Text("版本 \(_temporaryOptions.appVersion ?? app.version ?? "-")")
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				Spacer()
			}
			.padding(.vertical, 4)
		}
	}

	private func _finishAndNotify(_ name: String) {
		// SSign: 安裝／分享觸發點寫入操作日誌
		let appName = _temporaryOptions.appName ?? app.name ?? "App"
		if name == "Feather.installApp" {
			AppLog.write("觸發安裝：\(appName)", category: "安裝")
		} else if name == "Feather.shareApp" {
			AppLog.write("觸發分享：\(appName)", category: "分享")
		}
		_showProgress = false
		dismiss()
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
			NotificationCenter.default.post(name: Notification.Name(name), object: nil)
		}
	}

	@ViewBuilder
	private func _customizationOptions(for app: AppInfoPresentable) -> some View {
		NBSection("自訂") {
			Menu {
				Button(.localized("Select Alternative Icon"), systemImage: "app.dashed") { _isAltPickerPresenting = true }
				Button(.localized("Choose from Files"), systemImage: "folder") { _isFilePickerPresenting = true }
				Button(.localized("Choose from Photos"), systemImage: "photo") { _isImagePickerPresenting = true }
			} label: {
				if let icon = appIcon {
					Image(uiImage: icon)
						.appIconStyle()
				} else {
					FRAppIconView(app: app, size: 56)
				}
			}
			
			_infoCell(.localized("Name"), desc: _temporaryOptions.appName ?? app.name) {
				SigningPropertiesView(
					title: .localized("Name"),
					initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
					bindingValue: $_temporaryOptions.appName
				)
			}
			_infoCell(.localized("Identifier"), desc: _temporaryOptions.appIdentifier ?? app.identifier) {
				SigningPropertiesView(
					title: .localized("Identifier"),
					initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
					bindingValue: $_temporaryOptions.appIdentifier
				)
			}
			_infoCell(.localized("Version"), desc: _temporaryOptions.appVersion ?? app.version) {
				SigningPropertiesView(
					title: .localized("Version"),
					initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
					bindingValue: $_temporaryOptions.appVersion
				)
			}
		}
	}
	
	/// SSign v1.3：注入插件入口放在簽名頁主要位置（自訂之後），
	/// 不再埋在「修改／自訂」摺疊裡；顯示已選插件數。
	@ViewBuilder
	private func _injectionSection(for app: AppInfoPresentable) -> some View {
		let count = _temporaryOptions.injectionFiles.count

		NBSection(
			"注入插件",
			secondary: count == 0 ? "未選插件" : "已選 \(count) 個",
			systemName: "syringe"
		) {
			NavigationLink {
				SigningTweaksView(
					app: app,
					options: $_temporaryOptions
				)
			} label: {
				HStack(spacing: 12) {
					Image(systemName: "syringe.fill")
						.font(.title3)
						.foregroundStyle(.tint)
						.frame(width: 36, height: 36)
						.background(Color.accentColor.opacity(0.15))
						.clipShape(RoundedRectangle(cornerRadius: 9))

					VStack(alignment: .leading, spacing: 3) {
						Text(count == 0 ? "選擇注入插件" : "已選 \(count) 個插件")
							.font(.headline)
						Text(count == 0 ? "點此加入 .dylib／.deb 等插件" : "點此查看或調整注入清單")
							.font(.footnote)
							.foregroundStyle(.secondary)
						Text("自動判定，不需設定")
							.font(.caption.bold())
							.foregroundStyle(.tint)
					}

					Spacer()

					if count > 0 {
						Text("\(count)")
							.font(.subheadline.bold())
							.padding(.horizontal, 9)
							.padding(.vertical, 4)
							.background(Color.accentColor.opacity(0.15))
							.foregroundStyle(.tint)
							.clipShape(Capsule())
					}
				}
				.padding(.vertical, 6)
			}
		} footer: {
			Text("自動判定，不需設定：插件預設注入主程式，.deb 依 filter 自動配對（配到擴充功能就注入該擴充，否則注入主程式）。注入哪些擴充功能、依賴框架等進階勾選收在注入頁的「進階」裡，不設定就是正確行為。")
		}
	}

	@ViewBuilder
	private func _cert() -> some View {
		NBSection("簽名證書") {
			if let cert = _selectedCert() {
				NavigationLink {
					CertificatesView(selectedCert: $_temporaryCertificate)
				} label: {
					CertificatesCellView(
						cert: cert
					)
				}
			} else {
				Text(.localized("No Certificate"))
					.font(.footnote)
					.foregroundColor(.disabled())
			}
		}
	}
	
	@ViewBuilder
	private func _otherOptions(for app: AppInfoPresentable) -> some View {
		NBSection("其他選項") {
			DisclosureGroup(.localized("Modify")) {
				NavigationLink(.localized("Existing Dylibs")) {
					SigningDylibView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
				
				NavigationLink(.localized("Frameworks & PlugIns")) {
					SigningFrameworksView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
			
				NavigationLink(.localized("Entitlements") + " (BETA)") {
					SigningEntitlementsView(
						bindingValue: $_temporaryOptions.appEntitlementsFile,
						app: app
					)
				}
				// SSign v1.3：注入插件已拉到上方主要區塊，這裡不再重複放入口。
			}
			
			NavigationLink(.localized("Properties")) {
				Form { SigningOptionsView(
					options: $_temporaryOptions,
					temporaryOptions: _optionsManager.options
				)}
				.navigationTitle(.localized("Properties"))
			}
		}
	}
	
	@ViewBuilder
	private func _infoCell<V: View>(_ title: String, desc: String?, @ViewBuilder destination: () -> V) -> some View {
		NavigationLink {
			destination()
		} label: {
			LabeledContent(title) {
				Text(desc ?? .localized("Unknown"))
			}
		}
	}
}

// MARK: - Extension: View (import)
extension SigningView {
	private func _start() {
		guard
			_selectedCert() != nil || _temporaryOptions.signingOption != .default
		else {
			UIAlertController.showAlertWithOk(
				title: .localized("No Certificate"),
				message: .localized("Please go to settings and import a valid certificate"),
				isCancel: true
			)
			return
		}

		let generator = UIImpactFeedbackGenerator(style: .light)
		generator.impactOccurred()

		// SSign: 預設簽名且有證書時，先做簽名前證書狀態檢查（撤銷／過期警告、可取消）；
		// 其他簽名方式（僅修改等）不檢查，直接開始。
		guard
			_temporaryOptions.signingOption == .default,
			let cert = _selectedCert()
		else {
			_beginSigning(notes: [])
			return
		}
		_checkCertificate(cert)
	}

	/// 簽名前檢查：先本地（撤銷標記、到期日），再線上 OCSP 撤銷檢查。
	/// 線上檢查失敗／逾時／狀態不明都不擋簽名，只在日誌提示無法確認。
	private func _checkCertificate(_ cert: CertificatePair) {
		_isCheckingCertificate = true
		var notes: [String] = []
		var warnings: [String] = []
		let now = Date()
		let dateFormatter = DateFormatter()
		dateFormatter.dateStyle = .medium
		dateFormatter.timeStyle = .none

		if cert.revoked {
			warnings.append("這組證書已被標記為撤銷，簽出的 App 將無法安裝或開啟。")
		}

		// cert.expiration 存的是描述檔到期日（見 CertificateFileHandler），與下方解碼結果同源，避免重複警告。
		var warnedExpiration = false
		if let expiration = cert.expiration {
			if expiration < now {
				warnings.append("證書或描述檔已過期（到期日 \(dateFormatter.string(from: expiration))）。")
				warnedExpiration = true
			} else if expiration.timeIntervalSince(now) < 7 * 24 * 60 * 60 {
				notes.append("證書或描述檔即將到期（\(dateFormatter.string(from: expiration))）")
			}
		}

		if let decoded = Storage.shared.getProvisionFileDecoded(for: cert) {
			if decoded.ExpirationDate < now && !warnedExpiration {
				warnings.append("描述檔已過期（到期日 \(dateFormatter.string(from: decoded.ExpirationDate))）。")
			}
		} else {
			// 解碼失敗不擋簽名（部分描述檔 zsign 仍可簽），只提示無法確認到期日。
			notes.append("無法讀取描述檔資訊，無法確認描述檔到期日")
		}

		if !warnings.isEmpty {
			_isCheckingCertificate = false
			_showCertificateWarning(warnings.joined(separator: "\n"), notes: notes)
			return
		}

		guard
			let provisionPath = Storage.shared.getFile(.provision, from: cert)?.path,
			let p12Path = Storage.shared.getFile(.certificate, from: cert)?.path,
			!provisionPath.isEmpty,
			!p12Path.isEmpty
		else {
			notes.append("找不到證書或描述檔檔案，無法線上確認撤銷狀態，繼續簽名")
			_beginSigning(notes: notes)
			return
		}

		// 線上 OCSP 撤銷檢查（沿用既有 Zsign.checkRevokage；status 1 = 已撤銷，
		// 與 Storage.revokagedCertificate 相同判讀，2 = 已過期、0 = 未發現撤銷）。
		// 8 秒逾時或未知狀態都不擋簽名，只提示無法確認。
		var finished = false
		DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
			guard !finished else { return }
			finished = true
			var timeoutNotes = notes
			timeoutNotes.append("證書撤銷狀態檢查逾時，無法確認，繼續簽名")
			AppLog.write("證書撤銷狀態檢查逾時，無法確認（證書：\(cert.nickname ?? "預設證書")）", category: "證書")
			_beginSigning(notes: timeoutNotes)
		}

		Zsign.checkRevokage(
			provisionPath: provisionPath,
			p12Path: p12Path,
			p12Password: cert.password ?? ""
		) { status, _, _ in
			DispatchQueue.main.async {
				guard !finished else { return }
				finished = true
				switch status {
				case 1:
					cert.revoked = true
					Storage.shared.saveContext()
					AppLog.write("線上檢查發現證書已撤銷（證書：\(cert.nickname ?? "預設證書")）", category: "證書")
					_isCheckingCertificate = false
					_showCertificateWarning(
						"線上檢查發現這組證書已被撤銷，簽出的 App 將無法安裝或開啟。",
						notes: notes
					)
				case 2:
					AppLog.write("線上檢查顯示證書已過期（證書：\(cert.nickname ?? "預設證書")）", category: "證書")
					_isCheckingCertificate = false
					_showCertificateWarning(
						"線上檢查顯示這組證書已過期，簽出的 App 可能無法安裝或開啟。",
						notes: notes
					)
				case 0:
					var okNotes = notes
					okNotes.append("證書撤銷檢查完成：未發現撤銷")
					_beginSigning(notes: okNotes)
				default:
					var unknownNotes = notes
					unknownNotes.append("無法確認證書撤銷狀態（狀態碼 \(status)），繼續簽名")
					AppLog.write("無法確認證書撤銷狀態，狀態碼 \(status)（證書：\(cert.nickname ?? "預設證書")）", category: "證書")
					_beginSigning(notes: unknownNotes)
				}
			}
		}
	}

	/// 證書警告：可取消簽名，或明知風險仍要簽名。
	private func _showCertificateWarning(_ warning: String, notes: [String]) {
		AppLog.write("簽名前證書警告：\(warning)", category: "證書")
		let cancelAction = UIAlertAction(title: "取消簽名", style: .cancel) { _ in
			AppLog.write("使用者因證書警告取消簽名", category: "證書")
		}
		let proceedAction = UIAlertAction(title: "仍要簽名", style: .destructive) { _ in
			var proceedNotes = notes
			proceedNotes.append("警告：\(warning)（使用者選擇仍要簽名）")
			_beginSigning(notes: proceedNotes)
		}
		UIAlertController.showAlert(
			title: "證書狀態警告",
			message: "\(warning)\n\n仍要繼續簽名嗎？簽出的 App 可能無法安裝或開啟。",
			actions: [cancelAction, proceedAction]
		)
	}

	private func _beginSigning(notes: [String]) {
		_isCheckingCertificate = false
		_isSigning = true
		let appName = _temporaryOptions.appName ?? app.name ?? "App"
		_logEntries = [SigningLogEntry(time: Date(), message: "任務 打包簽名")]
		if let cert = _selectedCert() {
			_logEntries.append(SigningLogEntry(time: Date(), message: "憑證 \(cert.nickname ?? "預設證書")"))
		}
		for note in notes {
			_logEntries.append(SigningLogEntry(time: Date(), message: note))
		}
		_signFinished = false
		_signError = nil
		_showProgress = true

		// SSign: 簽名開始寫入操作日誌（不記密碼等敏感資料）
		let identifier = _temporaryOptions.appIdentifier ?? app.identifier ?? ""
		let certName = _selectedCert()?.nickname ?? "未指定證書"
		var startMessage = "開始簽名：\(appName)"
		if !identifier.isEmpty {
			startMessage += "（\(identifier)）"
		}
		startMessage += "，證書：\(certName)"
		if !notes.isEmpty {
			startMessage += "；\(notes.joined(separator: "；"))"
		}
		AppLog.write(startMessage, category: "簽名")

		FR.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert(),
			onProgress: { message in
				_logEntries.append(SigningLogEntry(time: Date(), message: message))
			}
		) { error in
			_isSigning = false
			if let error {
				// SSign: 失敗顯示經繁中映射，並寫入操作日誌
				let friendly = SigningErrorMessages.friendlyMessage(for: error)
				_signError = friendly
				AppLog.write("簽名失敗：\(appName)；\(friendly)", category: "簽名")
				_signFinished = true
			} else {
				if
					_temporaryOptions.post_deleteAppAfterSigned,
					!app.isSigned
				{
					Storage.shared.deleteApp(for: app)
				}
				AppLog.write("簽名完成：\(appName)", category: "簽名")
				_signFinished = true
			}
		}
	}
}
