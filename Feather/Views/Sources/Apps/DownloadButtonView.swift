//
//  DownloadButtonView.swift
//  SSign — 軟體源 App 下載按鈕（LCSign 式：清單膠囊／詳情整寬大按鈕）
//
//  後端不變：DownloadManager.startDownload（下載並匯入程式庫）。
//  未勾選的「快捷安裝」不在此出現；僅下載／下載後直接安裝後端無此分流，不做假入口。
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews

struct DownloadButtonView: View {
	enum Style {
		/// App 清單列右側膠囊
		case capsule
		/// App 詳情頁整寬大按鈕
		case prominent
	}

	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App
	var style: Style = .capsule

	@ObservedObject private var downloadManager = DownloadManager.shared

	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?

	var body: some View {
		Group {
			if let currentDownload = downloadManager.getDownload(by: app.currentUniqueId) {
				_downloadingView(currentDownload)
			} else {
				_downloadButton()
			}
		}
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			setupObserver()
		}
		.animation(.easeInOut(duration: 0.3), value: downloadManager.getDownload(by: app.currentUniqueId) != nil)
	}

	// MARK: 未下載
	@ViewBuilder
	private func _downloadButton() -> some View {
		Button {
			if let url = app.currentDownloadUrl {
				_ = downloadManager.startDownload(
					from: url,
					id: app.currentUniqueId,
					sourceProvenance: _sourceProvenance()
				)
			}
		} label: {
			switch style {
			case .capsule:
				Text("下載")
					.lineLimit(1)
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(SSignTheme.accent)
					.padding(.horizontal, 16)
					.frame(minHeight: 28)
					.background(SSignTheme.accent.opacity(0.18), in: Capsule())
			case .prominent:
				Label("下載並匯入程式庫", systemImage: "arrow.down.circle.fill")
					.font(.system(size: 16, weight: .semibold))
					.foregroundStyle(SSignTheme.onAccent)
					.frame(maxWidth: .infinity, minHeight: 50)
					.background(SSignTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			}
		}
		.buttonStyle(.borderless)
		.disabled(app.currentDownloadUrl == nil)
		.accessibilityLabel("下載 \(app.currentName)")
	}

	// MARK: 下載中（點按取消，解壓階段不可取消）
	@ViewBuilder
	private func _downloadingView(_ currentDownload: Download) -> some View {
		let percent = Int((downloadProgress * 100).rounded())
		let statusText = downloadProgress >= 0.75 ? "匯入中" : "下載中"

		switch style {
		case .capsule:
			VStack(spacing: 2) {
				ZStack {
					Circle()
						.stroke(SSignTheme.accent.opacity(0.25), lineWidth: 2.5)
						.frame(width: 30, height: 30)
					Circle()
						.trim(from: 0, to: downloadProgress)
						.stroke(SSignTheme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
						.rotationEffect(.degrees(-90))
						.frame(width: 30, height: 30)
						.animation(.smooth, value: downloadProgress)
					Image(systemName: downloadProgress >= 0.75 ? "archivebox" : "square.fill")
						.foregroundStyle(SSignTheme.accent)
						.font(.system(size: 10, weight: .bold))
				}
				Text(verbatim: "\(percent)%")
					.font(.system(size: 11))
					.foregroundStyle(.secondary)
					.contentTransition(.numericText())
			}
			.frame(minWidth: 52)
			.contentShape(Rectangle())
			.onTapGesture {
				if downloadProgress <= 0.75 {
					downloadManager.cancelDownload(currentDownload)
				}
			}
			.accessibilityLabel("\(statusText) \(percent)%")
		case .prominent:
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 8) {
					Text("\(statusText)…")
						.font(.system(size: 15, weight: .semibold))
					Text(verbatim: "\(percent)%")
						.font(.system(size: 15))
						.foregroundStyle(.secondary)
						.contentTransition(.numericText())
					Spacer(minLength: 0)
					if downloadProgress <= 0.75 {
						Button("取消下載", role: .destructive) {
							downloadManager.cancelDownload(currentDownload)
						}
						.font(.system(size: 14, weight: .semibold))
					}
				}
				ProgressView(value: downloadProgress)
					.progressViewStyle(.linear)
					.tint(SSignTheme.accent)
			}
			.padding(16)
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			.overlay {
				RoundedRectangle(cornerRadius: 14, style: .continuous)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
			}
		}
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download = downloadManager.getDownload(by: app.currentUniqueId) else {
			downloadProgress = 0
			return
		}
		downloadProgress = download.overallProgress

		let publisher = Publishers.CombineLatest(
			download.$progress,
			download.$unpackageProgress
		)

		cancellable = publisher.sink { _, _ in
			downloadProgress = download.overallProgress
		}
	}

	private func _sourceProvenance() -> SourceAppProvenance? {
		guard let source else { return nil }
		return SourceAppProvenance(sourceURL: sourceURL, repository: source, app: app)
	}
}
