//
//  LibraryInfoView.swift
//  Feather
//
//  SSign v1.4 組D：App 資訊頁（照 LCSign 應用資訊檢視）。
//  頂部資訊卡（圖示／名稱／Bundle ID／簽名狀態），
//  下方依序：基本資訊、簽名證書、套件內容、執行檔。
//  每列左標籤右值、長按可複製；圖示欄寬統一 28pt。
//

import SwiftUI
import NimbleViews
import Zsign

// MARK: - View
struct LibraryInfoView: View {
	var app: AppInfoPresentable

	@State private var _appSizeText: String?

	// MARK: Body
	var body: some View {
		NBNavigationView("App 資訊", displayMode: .inline) {
			Form {
				_headerCard
				_infoSection(for: app)
				_certSection(for: app)
				_bundleSection(for: app)
				_executableSection(for: app)
				_filesSection(for: app)
			}
			.labelStyle(NBAlignedLabelStyle())
			.toolbar {
				NBToolbarButton(role: .close)
			}
			.task {
				await _loadAppSize()
			}
		}
	}

	/// 頂部資訊卡
	@ViewBuilder
	private var _headerCard: some View {
		Section {
			HStack(alignment: .center, spacing: 16) {
				FRAppIconView(app: app, size: 64)

				VStack(alignment: .leading, spacing: 3) {
					Text(app.name ?? .localized("Unknown"))
						.font(.headline)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
					Text(app.identifier ?? "")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
					_statusChip
						.padding(.top, 2)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.vertical, 4)
		}
	}

	@ViewBuilder
	private var _statusChip: some View {
		let revoked = Storage.shared.getCertificate(from: app)?.revoked == true
		if app.isSigned && revoked {
			_chip("證書已撤銷", color: .red)
		} else if app.isSigned {
			_chip("已簽名", color: .green)
		} else {
			_chip("未簽名", color: .orange)
		}
	}

	private func _chip(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.caption2.bold())
			.padding(.horizontal, 7)
			.padding(.vertical, 3)
			.background(color.opacity(0.15))
			.foregroundStyle(color)
			.clipShape(Capsule())
	}

	/// App 佔用大小（背景計算，避免卡 UI）
	private func _loadAppSize() async {
		guard let directory = Storage.shared.getAppDirectory(for: app) else { return }
		let bytes = await Task.detached(priority: .utility) {
			var total: Int64 = 0
			if let enumerator = FileManager.default.enumerator(
				at: directory,
				includingPropertiesForKeys: [.fileSizeKey]
			) {
				for case let fileURL as URL in enumerator {
					let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
					total += Int64(size)
				}
			}
			return total
		}.value
		guard !Task.isCancelled, bytes > 0 else { return }
		_appSizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
	}
}

// MARK: - Extension: View
extension LibraryInfoView {
	@ViewBuilder
	private func _infoSection(for app: AppInfoPresentable) -> some View {
		NBSection("基本資訊", systemName: "info.circle") {
			if let name = app.name {
				_infoCell(.localized("Name"), desc: name)
			}

			if let id = app.identifier {
				_infoCell("Bundle ID", desc: id)
			}

			if let ver = app.version {
				_infoCell(.localized("Version"), desc: ver)
			}

			if let size = _appSizeText {
				_infoCell("大小", desc: size)
			}

			if
				let appDirectory = Storage.shared.getAppDirectory(for: app),
				let appMinimumOS = Bundle(url: appDirectory)?.minimumOSVersion
			{
				_infoCell(.localized("Minimum OS"), desc: appMinimumOS)
			}

			if let date = app.date {
				_infoCell(app.isSigned ? "簽名日期" : "匯入日期", desc: date.formatted())
			}
		}
	}

	@ViewBuilder
	private func _certSection(for app: AppInfoPresentable) -> some View {
		if let cert = Storage.shared.getCertificate(from: app) {
			NBSection("簽名證書", systemName: "checkmark.seal") {
				CertificatesCellView(
					cert: cert
				)
			}
		} else if app.isSigned {
			NBSection("簽名證書", systemName: "checkmark.seal") {
				Label("找不到簽名用的證書資料", systemImage: "exclamationmark.triangle")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
	}

	@ViewBuilder
	private func _bundleSection(for app: AppInfoPresentable) -> some View {
		NBSection("套件內容", systemName: "shippingbox") {
			NavigationLink {
				SigningAlternativeIconView(app: app, appIcon: .constant(nil), isModifing: .constant(false))
			} label: {
				Label("替代圖示", systemImage: "app.dashed")
			}
			NavigationLink {
				SigningFrameworksView(app: app, options: .constant(nil))
			} label: {
				Label("框架與擴充功能", systemImage: "puzzlepiece.extension")
			}
		}
	}

	@ViewBuilder
	private func _executableSection(for app: AppInfoPresentable) -> some View {
		NBSection("執行檔", systemName: "terminal") {
			NavigationLink {
				SigningDylibView(app: app, options: .constant(nil))
			} label: {
				Label("依賴（dylib）", systemImage: "link")
			}
			NavigationLink {
				if
					let appDirectory = Storage.shared.getAppDirectory(for: app),
					let path = Bundle(url: appDirectory)?.executableURL?.path,
					let data = LCGetMachOEntitlements(path),
					let rawDict = (try? PropertyListSerialization.propertyList(
						from: data,
						options: [],
						format: nil
					)) as? [String: Any]
				{
					let binaryEntitlementsDict = rawDict.mapValues { AnyCodable($0) }
					CertificatesInfoEntitlementView(entitlements: binaryEntitlementsDict)
				} else {
					Text(.localized("No Entitlements listed."))
						.font(.footnote)
						.foregroundColor(.disabled())
				}
			} label: {
				Label("權限（Entitlements）", systemImage: "doc.plaintext")
			}
		}
	}

	@ViewBuilder
	private func _filesSection(for app: AppInfoPresentable) -> some View {
		Section {
			#if targetEnvironment(macCatalyst)
			Button {
				if let directory = Storage.shared.getUuidDirectory(for: app) {
					UIApplication.open(directory)
				}
			} label: {
				Label(.localized("Open in Finder"), systemImage: "folder")
			}
			#else
			Button {
				if
					let directory = Storage.shared.getUuidDirectory(for: app),
					let sharedURL = directory.toSharedDocumentsURL()
				{
					UIApplication.open(sharedURL)
				}
			} label: {
				Label(.localized("Open in Files"), systemImage: "folder")
			}
			#endif
		}
	}

	@ViewBuilder
	private func _infoCell(_ title: String, desc: String) -> some View {
		LabeledContent(title) {
			Text(desc)
				.multilineTextAlignment(.trailing)
				.fixedSize(horizontal: false, vertical: true)
		}
		.copyableText(desc)
	}
}
