//
//  VersionHistoryView.swift
//  SSign — 歷史版本（LCSign：逐版下載／複製連結，左對齊 16pt）
//
//  後端不變：DownloadManager.startDownload（帶該版本 provenance）。
//

import SwiftUI
import AltSourceKit

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@Environment(\.dismiss) var dismiss

	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	let versions: [ASRepository.App.Version]

	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
					VStack(alignment: .leading, spacing: 10) {
						AppVersionInfo(
							version: version.version,
							date: version.date?.date,
							size: version.size.map(Int64.init),
							description: version.localizedDescription ?? "此版本沒有更新說明"
						)

						if let downloadURL = version.downloadURL {
							HStack(spacing: 12) {
								Button {
									_ = DownloadManager.shared.startDownload(
										from: downloadURL,
										id: app.currentUniqueId,
										sourceProvenance: SourceAppProvenance(
											sourceURL: sourceURL,
											repository: source,
											app: app,
											version: version
										)
									)
									dismiss()
								} label: {
									Label(index == 0 ? "下載最新版" : "下載此版本", systemImage: "arrow.down.circle.fill")
										.font(.system(size: 14, weight: .semibold))
										.foregroundStyle(SSignTheme.accent)
										.padding(.horizontal, 16)
										.frame(minHeight: 36)
										.background(SSignTheme.accent.opacity(0.18), in: Capsule())
								}
								.buttonStyle(.borderless)

								Button {
									UIPasteboard.general.string = downloadURL.absoluteString
								} label: {
									Label("複製下載連結", systemImage: "doc.on.clipboard")
										.font(.system(size: 14))
										.foregroundStyle(.secondary)
										.frame(minHeight: 36)
								}
								.buttonStyle(.borderless)
							}
						}
					}
					.padding(.horizontal, 16)
					.padding(.vertical, 14)

					if index < versions.count - 1 {
						Divider().padding(.leading, 16)
					}
				}
			}
		}
		.navigationTitle("版本歷史")
		.navigationBarTitleDisplayMode(.large)
	}
}
