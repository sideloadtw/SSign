//
//  SettingsView.swift
//  SSign
//
//  SSign v1.4 組F：設定頁照 LCSign 重組，只留 Travis 已勾選項。
//  證書／簽名與安裝／檔案與儲存／日誌；未勾選的快捷安裝、
//  關於頁、主題包等入口不出現。暗色簡潔、左對齊、繁體中文。
//

import SwiftUI
import NimbleViews
import UIKit

// MARK: - View
struct SettingsView: View {
	@AppStorage("feather.selectedCert") private var _storedSelectedCert: Int = 0
	@AppStorage(InstallNodeSettings.autoInstallKey) private var _autoInstall: Bool = true

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _selectedCertificate: CertificatePair? {
		guard
			_storedSelectedCert >= 0,
			_storedSelectedCert < _certificates.count
		else {
			return nil
		}
		return _certificates[_storedSelectedCert]
	}

	// MARK: Body
	var body: some View {
		NBNavigationView("設定") {
			Form {
				_certificatesSection()
				_signingSection()
				_appearanceSection()
				_filesSection()
				_backupSection()
				_updateSection()
				_logSection()
			}
		}
	}
}

// MARK: - View extension
extension SettingsView {
	/// 統一列樣式：圖示欄寬由 NBAlignedLabelStyle 對齊，
	/// 標題與副標題全寬左對齊。
	@ViewBuilder
	private func _row(
		_ title: String,
		subtitle: String,
		systemImage: String
	) -> some View {
		Label {
			NBTitleWithSubtitleView(title: title, subtitle: subtitle)
		} icon: {
			Image(systemName: systemImage)
				.foregroundStyle(SSignTheme.accent)
		}
	}

	@ViewBuilder
	private func _certificatesSection() -> some View {
		NBSection(
			"證書",
			secondary: "\(_certificates.count) 組",
			systemName: "checkmark.seal"
		) {
			if let cert = _selectedCertificate {
				VStack(alignment: .leading, spacing: 4) {
					Text("目前證書")
						.font(.caption)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
					CertificatesCellView(cert: cert)
				}
			} else {
				_row(
					"尚未選擇證書",
					subtitle: "匯入 P12 憑證與描述檔後才能簽名",
					systemImage: "exclamationmark.seal"
				)
			}

			NavigationLink(destination: CertificatesView()) {
				_row(
					"憑證庫",
					subtitle: "匯入、切換與管理簽名證書",
					systemImage: "folder.badge.gearshape"
				)
			}
		} footer: {
			Text("簽名會使用目前證書；點憑證庫可切換或匯入新的證書。")
		}
	}

	@ViewBuilder
	private func _signingSection() -> some View {
		NBSection("簽名與安裝", systemName: "signature") {
			NavigationLink(destination: ConfigurationView()) {
				_row(
					"簽名預設",
					subtitle: "預設簽名選項與自動替換規則",
					systemImage: "slider.horizontal.3"
				)
			}

			Toggle(isOn: $_autoInstall) {
				_row(
					"簽名完成後自動安裝",
					subtitle: "簽名一完成就直接開始安裝，不用再按安裝",
					systemImage: "square.and.arrow.down"
				)
			}

			// 安裝節點入口（本機／新加坡、延遲、Token 都在該頁）
			NavigationLink(destination: InstallationView()) {
				_row(
					"安裝節點",
					subtitle: "選擇本機或新加坡節點安裝",
					systemImage: "server.rack"
				)
			}
		}
	}


	@ViewBuilder
	private func _appearanceSection() -> some View {
		NBSection("外觀", systemName: "paintpalette") {
			NavigationLink(destination: AppearanceView()) {
				_row(
					"外觀與強調色",
					subtitle: "淺色／深色／跟隨系統，強調色即時生效",
					systemImage: "circle.lefthalf.filled"
				)
			}
		}
	}

	@ViewBuilder
	private func _filesSection() -> some View {
		NBSection("檔案與儲存", systemName: "folder") {
			NavigationLink(destination: StorageSpaceView()) {
				_row(
					"儲存空間",
					subtitle: "專案、已簽名、封存檔占用與清理",
					systemImage: "internaldrive"
				)
			}

			NavigationLink(destination: ArchiveView()) {
				_row(
					"封存與壓縮",
					subtitle: "匯出 IPA 的壓縮等級與分享方式",
					systemImage: "archivebox"
				)
			}

			Button {
				UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
			} label: {
				_row(
					"開啟文件資料夾",
					subtitle: "在「檔案」App 查看 SSign 文件",
					systemImage: "folder"
				)
			}

			Button {
				UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
			} label: {
				_row(
					"開啟封存資料夾",
					subtitle: "已匯出的 IPA 封存檔",
					systemImage: "folder"
				)
			}

			Button {
				UIApplication.open(FileManager.default.certificates.toSharedDocumentsURL()!)
			} label: {
				_row(
					"開啟證書資料夾",
					subtitle: "已匯入的憑證與描述檔",
					systemImage: "folder"
				)
			}

			NavigationLink(destination: ResetView()) {
				_row(
					"儲存清理與重置",
					subtitle: "清理快取、專案、證書與設定",
					systemImage: "trash"
				)
				.foregroundStyle(.red)
			}
		} footer: {
			Text("清理與重置會先確認，刪除後無法復原。")
		}
	}

	@ViewBuilder
	private func _backupSection() -> some View {
		NBSection("備份與轉移", systemName: "externaldrive.badge.timemachine") {
			NavigationLink(destination: BackupRestoreView()) {
				_row(
					"備份與還原",
					subtitle: "匯出／還原設定與軟體源，自動備份",
					systemImage: "externaldrive.badge.timemachine"
				)
			}

			NavigationLink(destination: ImportLCSignBackupView()) {
				_row(
					"匯入 LCSign 備份",
					subtitle: "把 LCSign 的證書與設定轉移到 SSign",
					systemImage: "square.and.arrow.down.on.square"
				)
			}
		} footer: {
			Text("SSign 備份不含證書與密碼。LCSign 備份加密且不含證書，匯入只能盡量對應設定。")
		}
	}

	@ViewBuilder
	private func _updateSection() -> some View {
		NBSection("更新", systemName: "arrow.down.circle") {
			Button {
				UpdateChecker.checkManually()
			} label: {
				_row(
					"檢查更新",
					subtitle: "目前版本 v\(UpdateChecker.currentVersion)，有新版會跳出更新",
					systemImage: "arrow.down.circle"
				)
			}
		} footer: {
			Text("打開 App 時也會自動檢查更新。")
		}
	}

	@ViewBuilder
	private func _logSection() -> some View {
		NBSection("日誌", systemName: "doc.text.magnifyingglass") {
			NavigationLink(destination: AppLogView()) {
				_row(
					"操作日誌",
					subtitle: "查看、分享匯出或清除操作記錄",
					systemImage: "doc.text.magnifyingglass"
				)
			}
		}
	}
}
