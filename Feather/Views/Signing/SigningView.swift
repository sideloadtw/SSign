//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//
//  SSign v1.4.1：簽名工作區照 LCSign（資訊卡→修改（收合）→注入→進階摺疊→證書→開始簽名）。
//  簽名引擎與證書檢查邏輯不動，只重組 View 層。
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
	@State private var _advancedExpanded = false
	@State private var _customizationExpanded = false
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
		NBNavigationView("簽名工作區", displayMode: .inline) {
			Form {
				// LCSign 工作區流程：App 資訊卡 → 修改（預設收合，不常改不佔位置）
				// → 注入插件 → 進階（摺疊）→ 簽名證書 → 底部開始簽名
				_appInfoCard(for: app)
				if (_temporaryOptions.appIdentifier ?? app.identifier) == Bundle.main.bundleIdentifier {
					Section {
						Label("更新自己請用新加坡節點安裝（本機安裝會隨 App 被取代而中斷，簽名完成後會自動走新加坡節點）。", systemImage: "info.circle")
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				}
				_customizationOptions(for: app)
				_injectionSection(for: app)
				_advancedSection(for: app)
				_cert()
			}
			.labelStyle(NBAlignedLabelStyle())
			.safeAreaInset(edge: .bottom) {
				_startButton
			}
			.toolbar {
				NBToolbarButton(role: .dismiss)
				NBToolbarButton(
					"還原預設",
					style: .text,
					placement: .topBarTrailing
				) {
					_temporaryOptions = OptionsManager.shared.options
					_normalizeUncheckedOptions()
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
					expectedBundleId: _temporaryOptions.appIdentifier ?? app.identifier,
					entries: $_logEntries,
					isFinished: $_signFinished,
					errorMessage: $_signError,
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
			_normalizeUncheckedOptions()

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

	/// 勾選結果未選的行為不套用舊設定：僅修改設定（不簽名）、
	/// 安裝後自動安裝／刪除都不出現、也不生效。
	private func _normalizeUncheckedOptions() {
		_temporaryOptions.signingOption = .default
		_temporaryOptions.post_installAppAfterSigned = false
		_temporaryOptions.post_deleteAppAfterSigned = false
	}

	/// 底部大顆開始簽名（固定在安全區上方，不隨清單捲走）
	@ViewBuilder
	private var _startButton: some View {
		Button {
			_start()
		} label: {
			HStack(spacing: 8) {
				if _isCheckingCertificate {
					ProgressView()
						.tint(SSignTheme.onAccent)
				} else {
					Image(systemName: "signature")
				}
				Text(_isCheckingCertificate ? "檢查證書中…" : "開始簽名")
					.font(.headline)
			}
			.frame(maxWidth: .infinity, alignment: .center)
			.frame(height: 52)
			.foregroundStyle(SSignTheme.onAccent)
			.background(
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.fill(Color.accentColor)
			)
			.opacity(_isCheckingCertificate || _isSigning ? 0.55 : 1)
		}
		.buttonStyle(.plain)
		.disabled(_isCheckingCertificate || _isSigning)
		.padding(.horizontal, 16)
		.padding(.top, 10)
		.padding(.bottom, 8)
		.background(.bar)
	}
}

// MARK: - Extension: View
extension SigningView {
	@ViewBuilder
	private func _appInfoCard(for app: AppInfoPresentable) -> some View {
		NBSection("App 資訊", systemName: "info.circle") {
			HStack(alignment: .center, spacing: 16) {
				if let icon = appIcon {
					Image(uiImage: icon).appIconStyle(size: 60)
				} else {
					FRAppIconView(app: app, size: 60)
				}
				VStack(alignment: .leading, spacing: 3) {
					Text(_temporaryOptions.appName ?? app.name ?? "未知 App")
						.font(.headline)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
					Text(_temporaryOptions.appIdentifier ?? app.identifier ?? "")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
					HStack(spacing: 6) {
						_chip(app.isSigned ? "已簽名" : "未簽名", color: app.isSigned ? .green : .orange)
						_chip("版本 \(_temporaryOptions.appVersion ?? app.version ?? "-")", color: .secondary)
					}
					.padding(.top, 2)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.vertical, 4)
		}
	}

	private func _chip(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.caption2.bold())
			.lineLimit(1)
			.padding(.horizontal, 7)
			.padding(.vertical, 3)
			.background(color.opacity(0.15))
			.foregroundStyle(color)
			.clipShape(Capsule())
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

	/// 注入插件：工作區最主要的操作，放在資訊卡正下方、已選數一眼可見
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
						.frame(width: 40, height: 40)
						.background(Color.accentColor.opacity(0.15))
						.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

					VStack(alignment: .leading, spacing: 3) {
						Text(count == 0 ? "選擇注入插件" : "已選 \(count) 個插件")
							.font(.headline)
						Text(count == 0 ? "點此加入 .dylib／.deb／.framework 等插件" : "點此查看、調整順序或移除插件")
							.font(.footnote)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
						Text("自動判定，不需設定")
							.font(.caption.bold())
							.foregroundStyle(.tint)
					}
					.frame(maxWidth: .infinity, alignment: .leading)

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

			// 已選插件直接列在下方且可操作：點按進插件頁、左滑刪除、長按刪除/調整載入順序
			if count > 0 {
				ForEach(Array(_temporaryOptions.injectionFiles.enumerated()), id: \.element.absoluteString) { pair in
					NavigationLink {
						SigningTweaksView(app: app, options: $_temporaryOptions)
					} label: {
						HStack(spacing: 10) {
							Text("\(pair.offset + 1)")
								.font(.caption.bold())
								.foregroundStyle(.tint)
								.frame(width: 24, height: 24)
								.background(Color.accentColor.opacity(0.15))
								.clipShape(Circle())

							VStack(alignment: .leading, spacing: 2) {
								Text(pair.element.lastPathComponent)
									.font(.subheadline)
									.lineLimit(1)
									.truncationMode(.middle)
								Text("載入順序 \(pair.offset + 1) · 左滑可刪除")
									.font(.caption2)
									.foregroundStyle(.secondary)
							}
							.frame(maxWidth: .infinity, alignment: .leading)

							let ext = pair.element.pathExtension.lowercased()
							Text(ext.isEmpty ? "檔案" : ext)
								.font(.caption2.bold())
								.padding(.horizontal, 7)
								.padding(.vertical, 3)
								.background(Color.accentColor.opacity(0.15))
								.foregroundStyle(.tint)
								.clipShape(Capsule())
						}
						.padding(.vertical, 4)
						.contentShape(Rectangle())
					}
					.swipeActions(edge: .trailing, allowsFullSwipe: true) {
						Button(role: .destructive) {
							withAnimation { _removeInjection(at: pair.offset) }
						} label: {
							Label("刪除", systemImage: "trash")
						}
					}
					.contextMenu {
						Button {
							withAnimation { _moveInjection(from: pair.offset, by: -1) }
						} label: {
							Label("上移（較早載入）", systemImage: "arrow.up")
						}
						.disabled(pair.offset == 0)
						Button {
							withAnimation { _moveInjection(from: pair.offset, by: 1) }
						} label: {
							Label("下移（較晚載入）", systemImage: "arrow.down")
						}
						.disabled(pair.offset == count - 1)
						Divider()
						Button(role: .destructive) {
							withAnimation { _removeInjection(at: pair.offset) }
						} label: {
							Label("刪除插件", systemImage: "trash")
						}
					}
				}
			}
		} footer: {
			Text("插件預設注入主程式，.deb 依 filter 自動配對擴充功能；不做進階設定就是正確行為。")
		}
	}

	private func _removeInjection(at index: Int) {
		guard _temporaryOptions.injectionFiles.indices.contains(index) else { return }
		_temporaryOptions.injectionFiles.remove(at: index)
	}

	private func _moveInjection(from index: Int, by delta: Int) {
		let target = index + delta
		guard _temporaryOptions.injectionFiles.indices.contains(index),
			  _temporaryOptions.injectionFiles.indices.contains(target) else { return }
		_temporaryOptions.injectionFiles.swapAt(index, target)
	}

	/// 修改：移到注入插件上面、預設收合（LCSign 式，不常改不佔位置）；
	/// 展開才顯示圖示／名稱／識別碼／版本，每列點進去改、改過會標示
	@ViewBuilder
	private func _customizationOptions(for app: AppInfoPresentable) -> some View {
		let modifiedCount = [
			appIcon != nil,
			_temporaryOptions.appName != nil && _temporaryOptions.appName != app.name,
			_temporaryOptions.appIdentifier != nil && _temporaryOptions.appIdentifier != app.identifier,
			_temporaryOptions.appVersion != nil && _temporaryOptions.appVersion != app.version
		].filter { $0 }.count

		NBSection(
			"修改",
			secondary: modifiedCount == 0 ? "未修改" : "已修改 \(modifiedCount) 項",
			systemName: "pencil.and.scribble"
		) {
			DisclosureGroup(isExpanded: $_customizationExpanded) {
			Menu {
				Button("選擇 App 內替代圖示", systemImage: "app.dashed") { _isAltPickerPresenting = true }
				Button("從檔案選擇圖示", systemImage: "folder") { _isFilePickerPresenting = true }
				Button("從照片選擇圖示", systemImage: "photo") { _isImagePickerPresenting = true }
				if appIcon != nil {
					Divider()
					Button("還原原始圖示", systemImage: "arrow.counterclockwise", role: .destructive) {
						appIcon = nil
					}
				}
			} label: {
				HStack(spacing: 12) {
					if let icon = appIcon {
						Image(uiImage: icon)
							.appIconStyle(size: 40)
					} else {
						FRAppIconView(app: app, size: 40)
					}
					VStack(alignment: .leading, spacing: 2) {
						Text("App 圖示")
							.foregroundStyle(.primary)
						Text(appIcon == nil ? "點此更換圖示" : "已更換圖示，點此再換或還原")
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					Image(systemName: "chevron.up.chevron.down")
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			_infoCell(
				"名稱",
				systemImage: "textformat",
				desc: _temporaryOptions.appName ?? app.name,
				isModified: _temporaryOptions.appName != nil && _temporaryOptions.appName != app.name
			) {
				SigningPropertiesView(
					title: "名稱",
					initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
					bindingValue: $_temporaryOptions.appName
				)
			}
			_infoCell(
				"識別碼（Bundle ID）",
				systemImage: "barcode",
				desc: _temporaryOptions.appIdentifier ?? app.identifier,
				isModified: _temporaryOptions.appIdentifier != nil && _temporaryOptions.appIdentifier != app.identifier
			) {
				SigningPropertiesView(
					title: "識別碼（Bundle ID）",
					initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
					bindingValue: $_temporaryOptions.appIdentifier
				)
			}
			_infoCell(
				"版本",
				systemImage: "number",
				desc: _temporaryOptions.appVersion ?? app.version,
				isModified: _temporaryOptions.appVersion != nil && _temporaryOptions.appVersion != app.version
			) {
				SigningPropertiesView(
					title: "版本",
					initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
					bindingValue: $_temporaryOptions.appVersion
				)
			}
			} label: {
				VStack(alignment: .leading, spacing: 2) {
					Label("圖示／名稱／識別碼／版本", systemImage: "pencil.and.scribble")
					Text(modifiedCount == 0 ? "不常需要改，點開才展開" : "已修改 \(modifiedCount) 項，點開查看或再改")
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.leading, 40)
				}
			}
		}
	}

	/// 進階：entitlements／依賴／框架與擴充／簽名選項，預設摺疊
	@ViewBuilder
	private func _advancedSection(for app: AppInfoPresentable) -> some View {
		NBSection("進階", systemName: "slider.horizontal.3") {
			DisclosureGroup(isExpanded: $_advancedExpanded) {
				NavigationLink {
					SigningEntitlementsView(
						bindingValue: $_temporaryOptions.appEntitlementsFile,
						app: app
					)
				} label: {
					_advancedRow(
						"權限（Entitlements）",
						systemImage: "doc.plaintext",
						subtitle: _temporaryOptions.appEntitlementsFile == nil
							? "檢視目前權限，或選擇自訂 entitlements 檔案"
							: "已選自訂檔案：\(_temporaryOptions.appEntitlementsFile?.lastPathComponent ?? "")"
					)
				}

				NavigationLink {
					SigningDylibView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				} label: {
					_advancedRow(
						"依賴編輯",
						systemImage: "link",
						subtitle: "掃描主執行檔依賴，移除、改路徑或新增 load path"
					)
				}

				NavigationLink {
					SigningFrameworksView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				} label: {
					_advancedRow(
						"框架與擴充功能",
						systemImage: "puzzlepiece.extension",
						subtitle: "關閉開關＝簽名時移除該框架或擴充功能"
					)
				}

				NavigationLink {
					Form {
						SigningOptionsView(
							options: $_temporaryOptions,
							temporaryOptions: _optionsManager.options
						)
					}
					.labelStyle(NBAlignedLabelStyle())
					.navigationTitle("簽名選項")
				} label: {
					_advancedRow(
						"簽名選項",
						systemImage: "gearshape",
						subtitle: "最低系統版本、檔案存取、移除描述檔等"
					)
				}
			} label: {
				VStack(alignment: .leading, spacing: 2) {
					Label("進階選項", systemImage: "slider.horizontal.3")
					Text("不展開就是預設正確行為，特殊需求才需要改")
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.leading, 40)
				}
			}
		}
	}

	@ViewBuilder
	private func _advancedRow(_ title: String, systemImage: String, subtitle: String) -> some View {
		HStack(spacing: 12) {
			Image(systemName: systemImage)
				.frame(width: 28, alignment: .center)
				.foregroundStyle(.tint)
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.foregroundStyle(.primary)
				Text(subtitle)
					.font(.footnote)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.vertical, 2)
	}

	/// 簽名證書：開始簽名前最後確認的一列，點進去換證書
	@ViewBuilder
	private func _cert() -> some View {
		NBSection("簽名證書", systemName: "checkmark.seal") {
			if let cert = _selectedCert() {
				NavigationLink {
					CertificatesView(selectedCert: $_temporaryCertificate)
				} label: {
					CertificatesCellView(
						cert: cert
					)
				}
			} else {
				NavigationLink {
					CertificatesView(selectedCert: $_temporaryCertificate)
				} label: {
					Label("尚未選擇證書，點此新增或選擇", systemImage: "exclamationmark.triangle")
						.foregroundStyle(.orange)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		} footer: {
			Text("開始簽名前會先檢查證書撤銷與到期狀態，有問題會先警告再讓你決定。")
		}
	}

	@ViewBuilder
	private func _infoCell<V: View>(
		_ title: String,
		systemImage: String,
		desc: String?,
		isModified: Bool,
		@ViewBuilder destination: () -> V
	) -> some View {
		NavigationLink {
			destination()
		} label: {
			HStack(spacing: 12) {
				Image(systemName: systemImage)
					.frame(width: 28, alignment: .center)
					.foregroundStyle(.tint)
				VStack(alignment: .leading, spacing: 2) {
					HStack(spacing: 6) {
						Text(title)
							.foregroundStyle(.primary)
						if isModified {
							_chip("已修改", color: .accentColor)
						}
					}
					Text(desc ?? .localized("Unknown"))
						.font(.footnote)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.vertical, 2)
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
