//
//  DownloadHeaderView.swift
//  SSign — 下載任務卡＋下載佇列（LCSign 下載任務管理）
//
//  後端不變：DownloadManager.downloads / cancelDownload。
//  頂部卡顯示第一個任務，點按開佇列清單逐項取消。
//

import SwiftUI
import Combine
import NimbleExtensions

struct DownloadHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager
	@State private var _isQueuePresenting = false

	var body: some View {
		ZStack {
			if !downloadManager.downloads.isEmpty {
				Button {
					_isQueuePresenting = true
				} label: {
					VStack(alignment: .leading, spacing: 8) {
						if let firstDownload = downloadManager.downloads.first {
							DownloadItemView(download: firstDownload)
						}
						if downloadManager.downloads.count > 1 {
							Text("還有 \(downloadManager.downloads.count - 1) 個任務進行中，點按查看下載佇列")
								.font(.system(size: 12))
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.leading)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
					}
					.padding(16)
					.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
					.overlay {
						RoundedRectangle(cornerRadius: 16, style: .continuous)
							.strokeBorder(SSignTheme.border, lineWidth: 1)
					}
					.padding(.horizontal, 16)
					.padding(.top, 8)
				}
				.buttonStyle(.plain)
				.transition(.move(edge: .top).combined(with: .opacity))
			}
		}
		.animation(.spring(), value: downloadManager.downloads.count)
		.sheet(isPresented: $_isQueuePresenting) {
			DownloadQueueView(downloadManager: downloadManager)
		}
	}
}

// MARK: - 下載佇列
struct DownloadQueueView: View {
	@ObservedObject var downloadManager: DownloadManager
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			List {
				if downloadManager.downloads.isEmpty {
					Text("目前沒有進行中的下載任務")
						.font(.system(size: 15))
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				} else {
					Section("下載佇列（\(downloadManager.downloads.count)）") {
						ForEach(downloadManager.downloads) { download in
							HStack(alignment: .center, spacing: 12) {
								DownloadItemView(download: download)
								Button(role: .destructive) {
									downloadManager.cancelDownload(download)
								} label: {
									Image(systemName: "xmark.circle.fill")
										.font(.system(size: 20))
										.foregroundStyle(.secondary)
								}
								.buttonStyle(.borderless)
								.accessibilityLabel("取消下載 \(download.fileName)")
							}
						}
					}
				}
			}
			.listStyle(.insetGrouped)
			.navigationTitle("下載任務")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button("完成") { dismiss() }
				}
			}
		}
	}
}

// MARK: - 單一任務列
struct DownloadItemView: View {
	let download: Download
	@State private var progress: Double = 0
	@State private var bytesDownloaded: Int64 = 0
	@State private var totalBytes: Int64 = 0
	@State private var unpackageProgress: Double = 0

	private var _statusText: String {
		if download.onlyArchiving { return "打包中" }
		return progress >= 1 ? "匯入程式庫中" : "下載中"
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: 8) {
				Image(systemName: download.onlyArchiving ? "archivebox.fill" : "arrow.down.circle.fill")
					.foregroundStyle(SSignTheme.accent)
				Text(download.fileName)
					.font(.system(size: 15, weight: .semibold))
					.multilineTextAlignment(.leading)
					.lineLimit(1)
					.truncationMode(.middle)
				Spacer(minLength: 0)
				Text(verbatim: "\(Int((overallProgress * 100).rounded()))%")
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(.secondary)
					.contentTransition(.numericText())
			}

			ProgressView(value: overallProgress)
				.progressViewStyle(.linear)
				.tint(SSignTheme.accent)

			HStack(spacing: 8) {
				Text(_statusText)
				Spacer(minLength: 0)
				if totalBytes > 0 {
					Text(verbatim: "\(bytesDownloaded.formattedByteCount) / \(totalBytes.formattedByteCount)")
						.contentTransition(.numericText())
				}
			}
			.font(.system(size: 12))
			.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.onReceive(download.$progress) { self.progress = $0 }
		.onReceive(download.$bytesDownloaded) { self.bytesDownloaded = $0 }
		.onReceive(download.$totalBytes) { self.totalBytes = $0 }
		.onReceive(download.$unpackageProgress) { self.unpackageProgress = $0 }
	}

	private var overallProgress: Double {
		download.onlyArchiving
			? unpackageProgress
			: (0.3 * unpackageProgress) + (0.7 * progress)
	}
}
