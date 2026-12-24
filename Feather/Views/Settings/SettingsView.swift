//
//  SettingsView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import NimbleViews
import UIKit
import Darwin
import IDeviceSwift

// MARK: - View
struct SettingsView: View {
	@AppStorage("feather.selectedCert") private var _storedSelectedCert: Int = 0
	// SSign v1.2 安裝節點（鍵名與 InstallNodeSettings 一致）
	@AppStorage("SSign.installNodeMode") private var _installNodeMode: Int = 0
	@AppStorage("SSign.installNodeURL") private var _installNodeURL: String = ""
	@AppStorage("SSign.installNodeToken") private var _installNodeToken: String = ""
	@StateObject private var _iCloudBackup = iCloudBackup.shared
	@State private var _iCloudMessage: String = ""
	@State private var _isICloudMessagePresenting = false
	@State private var _isRestoreConfirmPresenting = false
	@State private var _currentIcon: String? = UIApplication.shared.alternateIconName
	
	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>
	
	private var selectedCertificate: CertificatePair? {
		guard
			_storedSelectedCert >= 0,
			_storedSelectedCert < _certificates.count
		else {
			return nil
		}
		return _certificates[_storedSelectedCert]
	}

    
	private let _donationsUrl = "https://github.com/sponsors/claration"
	private let _githubUrl = "https://github.com/claration/Feather"
    
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Settings")) {
			Form {
				#if !NIGHTLY && !DEBUG
					SettingsDonationCellView(site: _donationsUrl)
				#endif
                
				_feedback()
                
				Section {
					NavigationLink(destination: AppearanceView()) {
						Label(.localized("Appearance"), systemImage: "paintbrush")
					}
					NavigationLink(destination: AppIconView(currentIcon: $_currentIcon)) {
						Label(.localized("App Icon"), systemImage: "app.badge")
					}
				}
                
				NBSection(.localized("Certificates")) {
                    
					if let cert = selectedCertificate {
						CertificatesCellView(cert: cert)
					} else {
						Text(.localized("No Certificate"))
							.font(.footnote)
							.foregroundColor(.disabled())
					}
					NavigationLink(destination: CertificatesView()) {
						Label(.localized("Certificates"), systemImage: "checkmark.seal")
					}
                 
				} footer: {
					Text(.localized("Add and manage certificates used for signing applications."))
				}
                
				NBSection(.localized("Features")) {
					NavigationLink(destination: ConfigurationView()) {
						Label(.localized("Signing Options"), systemImage: "signature")
					}
					NavigationLink(destination: ArchiveView()) {
						Label(.localized("Archive & Compression"), systemImage: "archivebox")
					}
					NavigationLink(destination: InstallationView()) {
						Label(.localized("Installation"), systemImage: "arrow.down.circle")
					}
					// SSign v1.2
					NavigationLink(destination: QuickInstallView()) {
						Label("快捷安裝", systemImage: "bolt.fill")
					}
					NavigationLink(destination: AppLogView()) {
						Label("日誌", systemImage: "doc.text.magnifyingglass")
					}
				} footer: {
					Text(.localized("Configure the apps way of installing, its zip compression levels, and custom modifications to apps."))
				}

				_installNodeSection()

				_iCloudSection()

				_directories()
                
				Section {
					NavigationLink(destination: ResetView()) {
						Label(.localized("Reset"), systemImage: "trash")
					}
				} footer: {
					Text(.localized("Reset the applications sources, certificates, apps, and general contents."))
				}
			}
			.alert("iCloud 備份", isPresented: $_isICloudMessagePresenting) {
				Button("好", role: .cancel) {}
			} message: {
				Text(_iCloudMessage)
			}
			.confirmationDialog(
				"從 iCloud 還原會覆蓋目前設定與證書，確定要還原嗎？",
				isPresented: $_isRestoreConfirmPresenting,
				titleVisibility: .visible
			) {
				Button("還原", role: .destructive) {
					Task {
						_iCloudMessage = await _iCloudBackup.restore()
						_isICloudMessagePresenting = true
					}
				}
				Button("取消", role: .cancel) {}
			}
		}
	}
}

// MARK: - View extension
extension SettingsView {
	@ViewBuilder
	private func _feedback() -> some View {
		Section {
			NavigationLink(destination: AboutView()) {
				Label {
					Text(verbatim: .localized("About %@", arguments: Bundle.main.name))
				} icon: {
					FRAppIconView(size: 23)
				}
			}
            
			Button(.localized("Submit Feedback"), systemImage: "safari") {
				UIApplication.open(URL(string: "\(_githubUrl)/issues/new/choose")!)
			}
			Button(.localized("GitHub Repository"), systemImage: "safari") {
				UIApplication.open(_githubUrl)
			}
		} footer: {
			Text(.localized("If any issues occur within the app please report it via the GitHub repository. When submitting an issue, make sure to submit detailed information."))
		}
	}
    
	// SSign v1.2：安裝節點選擇
	@ViewBuilder
	private func _installNodeSection() -> some View {
		NBSection("安裝節點") {
			Picker("安裝方式", systemImage: "server.rack", selection: $_installNodeMode) {
				Text("本機安裝").tag(0)
				Text("伺服器節點").tag(1)
			}
			if _installNodeMode == 1 {
				TextField("節點 URL（留空用預設新加坡節點）", text: $_installNodeURL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.keyboardType(.URL)
				SecureField("節點 Token", text: $_installNodeToken)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
			}
		} footer: {
			Text("本機安裝：用裝置內建伺服器安裝。伺服器節點：把已簽名 IPA 上傳到你的節點（POST /upload）再用 itms-services 安裝，節點與 manifest 都必須是 HTTPS；上傳失敗會自動退回本機安裝。URL 留空用預設節點 https://sideloadtw.duckdns.org/ssign-node，Token 必填。僅適用「安裝方式＝Server」，idevice 模式不經過節點。")
		}
	}

	// SSign v1.2：iCloud 備份/還原
	@ViewBuilder
	private func _iCloudSection() -> some View {
		NBSection("iCloud 備份") {
			LabeledContent("上次備份") {
				if let date = _iCloudBackup.lastBackupDate {
					Text(date.formatted(date: .abbreviated, time: .shortened))
				} else {
					Text("尚未備份")
						.foregroundStyle(.secondary)
				}
			}
			Button {
				Task {
					_iCloudMessage = await _iCloudBackup.backup()
					_isICloudMessagePresenting = true
				}
			} label: {
				Label("備份到 iCloud", systemImage: "icloud.and.arrow.up")
			}
			.disabled(_iCloudBackup.isWorking)
			Button {
				_isRestoreConfirmPresenting = true
			} label: {
				Label("從 iCloud 還原", systemImage: "icloud.and.arrow.down")
			}
			.disabled(_iCloudBackup.isWorking)
			if _iCloudBackup.isWorking {
				HStack(spacing: 10) {
					ProgressView()
					Text("處理中…")
						.foregroundStyle(.secondary)
				}
			}
		} footer: {
			Text("備份設定與證書檔案到 iCloud。若目前簽名權限沒有 iCloud entitlement，備份會明確提示未同步，不會假裝成功。")
		}
	}

	@ViewBuilder
	private func _directories() -> some View {
		NBSection(.localized("Misc")) {
			Button(.localized("Open Documents"), systemImage: "folder") {
				UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
			}
			Button(.localized("Open Archives"), systemImage: "folder") {
				UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
			}
			Button(.localized("Open Certificates"), systemImage: "folder") {
				UIApplication.open(FileManager.default.certificates.toSharedDocumentsURL()!)
			}
		} footer: {
			Text(.localized("All of the apps files are contained in the documents directory, here are some quick links to these."))
		}
	}
}
