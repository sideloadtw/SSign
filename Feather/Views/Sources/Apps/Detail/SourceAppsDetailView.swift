//
//  SourceAppsDetailView.swift
//  SSign — App 詳情（LCSign 流程：圖示／名稱／版本大小 → 整寬下載鈕 →
//  更新說明／版本歷史 → 介紹 → 截圖 → 資訊 → 權限，左對齊 16pt）
//
//  後端不變：DownloadButtonView（DownloadManager 下載並匯入程式庫）。
//  Feather 的模糊英雄圖結構已移除。
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NimbleExtensions
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0

	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				_header()
				DownloadButtonView(sourceURL: sourceURL, source: source, app: app, style: .prominent)
				_versionSection()
				_descriptionSection()
				_screenshotSection()
				_informationSection()
				_permissionsSection()
			}
			.padding(.horizontal, 16)
			.padding(.top, 16)
			.padding(.bottom, 32)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.navigationTitle(app.currentName)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Menu {
					if let downloadURL = app.currentDownloadUrl {
						Button {
							UIPasteboard.general.string = downloadURL.absoluteString
						} label: {
							Label("複製下載連結", systemImage: "doc.on.clipboard")
						}
					}
					Button {
						let sharedString = """
						\(app.currentName) - \(app.currentVersion ?? "")
						\(app.currentDescription ?? "")
						---
						\(source.website?.absoluteString ?? source.name ?? "")
						"""
						UIActivityViewController.show(activityItems: [sharedString])
					} label: {
						Label("分享 App 資訊", systemImage: "square.and.arrow.up")
					}
				} label: {
					Image(systemName: "ellipsis.circle")
				}
				.accessibilityLabel("更多操作")
			}
		}
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			if let screenshotURLs = app.screenshotURLs {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
	}

	// MARK: 標頭（圖示／名稱／副標／版本・大小・日期）
	@ViewBuilder
	private func _header() -> some View {
		HStack(alignment: .center, spacing: 16) {
			if let iconURL = app.iconURL {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image.appIconStyle(size: 76, isCircle: false)
					} else {
						standardIcon
					}
				}
				.frame(width: 76, height: 76)
			} else {
				standardIcon
			}

			VStack(alignment: .leading, spacing: 4) {
				Text(app.currentName)
					.font(.system(size: 20, weight: .bold))
					.foregroundStyle(.primary)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
				if let subtitle = app.currentDescription, !subtitle.isEmpty {
					Text(subtitle)
						.font(.system(size: 14))
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.lineLimit(2)
				}
				Text(SourceAppsCellView.appMeta(app: app))
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}

	var standardIcon: some View {
		Image("App_Unknown")
			.appIconStyle(size: 76, isCircle: false)
			.frame(width: 76, height: 76)
	}

	// MARK: 區段標題
	@ViewBuilder
	private func _sectionTitle(_ title: String) -> some View {
		Text(title)
			.font(.system(size: 17, weight: .bold))
			.foregroundStyle(.primary)
			.frame(maxWidth: .infinity, alignment: .leading)
	}

	// MARK: 最新版本＋版本歷史入口
	@ViewBuilder
	private func _versionSection() -> some View {
		if let currentVersion = app.currentVersion {
			VStack(alignment: .leading, spacing: 12) {
				_sectionTitle("最新版本")
				AppVersionInfo(
					version: currentVersion,
					date: app.currentDate?.date,
					size: app.currentAppVersion?.size.map(Int64.init) ?? app.size,
					description: app.currentAppVersion?.localizedDescription ?? app.versionDescription ?? ""
				)

				if let versions = app.versions, versions.count > 1 {
					NavigationLink {
						VersionHistoryView(
							sourceURL: sourceURL,
							source: source,
							app: app,
							versions: versions
						)
					} label: {
						HStack(spacing: 8) {
							Image(systemName: "clock.arrow.circlepath")
								.foregroundStyle(SSignTheme.accent)
							Text("版本歷史（共 \(versions.count) 版）")
								.font(.system(size: 15, weight: .semibold))
								.foregroundStyle(.primary)
							Spacer(minLength: 0)
							Image(systemName: "chevron.right")
								.font(.system(size: 12, weight: .semibold))
								.foregroundStyle(.tertiary)
						}
						.padding(.horizontal, 16)
						.frame(minHeight: 48)
						.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
						.overlay {
							RoundedRectangle(cornerRadius: 12, style: .continuous)
								.strokeBorder(SSignTheme.border, lineWidth: 1)
						}
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
			}
		}
	}

	// MARK: 介紹
	@ViewBuilder
	private func _descriptionSection() -> some View {
		if let appDesc = app.localizedDescription, !appDesc.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
				_sectionTitle("介紹")
				ExpandableText(text: appDesc, lineLimit: 4)
			}
		}
	}

	// MARK: 截圖
	@ViewBuilder
	private func _screenshotSection() -> some View {
		if let screenshotURLs = app.screenshotURLs, !screenshotURLs.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
				_sectionTitle("截圖")
				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 12) {
						ForEach(screenshotURLs.indices, id: \.self) { index in
							LazyImage(url: screenshotURLs[index]) { state in
								if let image = state.image {
									image
										.resizable()
										.aspectRatio(contentMode: .fit)
										.frame(maxHeight: 320)
										.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
										.overlay {
											RoundedRectangle(cornerRadius: 12, style: .continuous)
												.strokeBorder(SSignTheme.border, lineWidth: 1)
										}
										.onTapGesture {
											_selectedScreenshotIndex = index
											_isScreenshotPreviewPresented = true
										}
								}
							}
						}
					}
					.padding(.horizontal, 16)
				}
				.padding(.horizontal, -16)
			}
		}
	}

	// MARK: 資訊
	@ViewBuilder
	private func _informationSection() -> some View {
		VStack(alignment: .leading, spacing: 12) {
			_sectionTitle("資訊")
			VStack(alignment: .leading, spacing: 0) {
				if let sourceName = source.name {
					_infoRow(title: "軟體源", value: sourceName)
				}
				if let developer = app.developer {
					_infoRow(title: "開發者", value: developer)
				}
				if let version = app.currentVersion {
					_infoRow(title: "版本", value: version)
				}
				if let size = app.currentAppVersion?.size {
					_infoRow(title: "大小", value: Int64(size).formattedByteCount)
				} else if let size = app.size {
					_infoRow(title: "大小", value: size.formattedByteCount)
				}
				if let date = app.currentDate?.date {
					_infoRow(title: "更新日期", value: date.formatted(date: .abbreviated, time: .omitted))
				}
				if let category = app.category {
					_infoRow(title: "分類", value: category)
				}
				if let bundleId = app.id {
					_infoRow(title: "Bundle ID", value: bundleId, isLast: true)
				}
			}
			.padding(.horizontal, 16)
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
			.overlay {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
			}
		}
	}

	@ViewBuilder
	private func _infoRow(title: String, value: String, isLast: Bool = false) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(alignment: .top, spacing: 16) {
				Text(title)
					.font(.system(size: 14))
					.foregroundStyle(.secondary)
					.frame(width: 88, alignment: .leading)
				Text(value)
					.font(.system(size: 14))
					.foregroundStyle(.primary)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.vertical, 10)
			if !isLast {
				Divider()
			}
		}
	}

	// MARK: 權限
	@ViewBuilder
	private func _permissionsSection() -> some View {
		if let appPermissions = app.appPermissions {
			VStack(alignment: .leading, spacing: 12) {
				_sectionTitle("權限")
				VStack(alignment: .leading, spacing: 12) {
					if let entitlements = appPermissions.entitlements, !entitlements.isEmpty {
						VStack(alignment: .leading, spacing: 4) {
							Text("Entitlements")
								.font(.system(size: 15, weight: .semibold))
							Text(entitlements.map(\.name).joined(separator: "\n"))
								.font(.system(size: 13))
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.leading)
								.fixedSize(horizontal: false, vertical: true)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					} else {
						Text("未列出任何 Entitlements")
							.font(.system(size: 14))
							.foregroundStyle(.secondary)
					}

					if let privacyItems = appPermissions.privacy, !privacyItems.isEmpty {
						Divider()
						ForEach(privacyItems, id: \.self) { item in
							VStack(alignment: .leading, spacing: 2) {
								Text(item.name)
									.font(.system(size: 15, weight: .semibold))
									.multilineTextAlignment(.leading)
								Text(item.usageDescription)
									.font(.system(size: 13))
									.foregroundStyle(.secondary)
									.multilineTextAlignment(.leading)
									.fixedSize(horizontal: false, vertical: true)
							}
							.frame(maxWidth: .infinity, alignment: .leading)
						}
					} else {
						Text("未列出隱私權限")
							.font(.system(size: 14))
							.foregroundStyle(.secondary)
					}
				}
				.padding(16)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
				.overlay {
					RoundedRectangle(cornerRadius: 12, style: .continuous)
						.strokeBorder(SSignTheme.border, lineWidth: 1)
				}
			}
		}
	}
}
