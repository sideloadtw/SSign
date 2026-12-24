//
//  SigningAlternativeIconView.swift
//  Feather
//
//  SSign v1.4 組D：替代圖示格狀預覽（照 LCSign 修改圖示）。
//  工作區進來點圖示即套用；App 資訊進來唯讀檢視。
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningAlternativeIconView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _alternateIcons: [(name: String, path: String)] = []

	var app: AppInfoPresentable
	@Binding var appIcon: UIImage?
	@Binding var isModifing: Bool

	private let _columns = [GridItem(.adaptive(minimum: 84), spacing: 16)]

	// MARK: Body
	var body: some View {
		NBNavigationView("替代圖示", displayMode: .inline) {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					Text(isModifing
						? "點一個圖示，簽名時就換成這個圖示。"
						: "這是 App 內建的替代圖示（唯讀）。要更換請從簽名工作區的「修改」進來。")
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.frame(maxWidth: .infinity, alignment: .leading)

					if _alternateIcons.isEmpty {
						VStack(spacing: 8) {
							Image(systemName: "app.dashed")
								.font(.system(size: 36))
								.foregroundStyle(.secondary)
							Text("此 App 沒有替代圖示")
								.font(.headline)
							Text("可以回工作區從檔案或照片選擇自訂圖示。")
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.center)
						}
						.frame(maxWidth: .infinity)
						.padding(.vertical, 32)
					} else {
						LazyVGrid(columns: _columns, spacing: 16) {
							ForEach(_alternateIcons, id: \.name) { icon in
								Button {
									appIcon = _iconUrl(icon.path)
									dismiss()
								} label: {
									_iconCell(icon)
								}
								.buttonStyle(.plain)
								.disabled(!isModifing)
							}
						}
					}
				}
				.padding(16)
			}
			.onAppear(perform: _loadAlternateIcons)
			.toolbar {
				if isModifing {
					NBToolbarButton(role: .close)
				}
			}
		}
	}

	@ViewBuilder
	private func _iconCell(_ icon: (name: String, path: String)) -> some View {
		VStack(spacing: 8) {
			if let image = _iconUrl(icon.path) {
				Image(uiImage: image)
					.appIconStyle(size: 60)
			} else {
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.fill(Color(.quaternarySystemFill))
					.frame(width: 60, height: 60)
					.overlay {
						Image(systemName: "app.dashed")
							.foregroundStyle(.secondary)
					}
			}

			Text(icon.name)
				.font(.caption)
				.foregroundStyle(.primary)
				.lineLimit(2)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 12)
		.padding(.horizontal, 6)
		.background(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.fill(Color(.quaternarySystemFill))
		)
		.contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
	}

	private func _iconUrl(_ path: String) -> UIImage? {
		guard let app = Storage.shared.getAppDirectory(for: app) else {
			return nil
		}
		return UIImage(contentsOfFile: app.appendingPathComponent(path).relativePath)?.resizeToSquare()
	}

	private func _loadAlternateIcons() {
		guard let appDirectory = Storage.shared.getAppDirectory(for: app) else { return }

		let infoPlistPath = appDirectory.appendingPathComponent("Info.plist")
		guard
			let infoPlist = NSDictionary(contentsOf: infoPlistPath),
			let iconDict = infoPlist["CFBundleIcons"] as? [String: Any],
			let alternateIconsDict = iconDict["CFBundleAlternateIcons"] as? [String: [String: Any]]
		else {
			return
		}

		_alternateIcons = alternateIconsDict.compactMap { (name, details) in
			if let files = details["CFBundleIconFiles"] as? [String], let path = files.first {
				return (name, path)
			}
			return nil
		}
		.sorted { $0.name < $1.name }
	}
}
