//
//  SourceNewsCardInfoView.swift
//  SSign — 公告全文（標題／日期／內容／開啟連結，左對齊 16pt）
//

import SwiftUI
import AltSourceKit
import NukeUI
import NimbleViews

// MARK: - View
struct SourceNewsCardInfoView: View {
	var new: ASRepository.News

	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					if let imageURL = new.imageURL {
						LazyImage(url: imageURL) { state in
							if let image = state.image {
								image
									.resizable()
									.aspectRatio(contentMode: .fill)
									.frame(maxWidth: .infinity)
									.frame(height: 180)
									.clipped()
									.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
							}
						}
					}

					VStack(alignment: .leading, spacing: 8) {
						Text(new.title)
							.font(.system(size: 22, weight: .bold))
							.foregroundStyle(.primary)
							.multilineTextAlignment(.leading)
							.fixedSize(horizontal: false, vertical: true)

						if let date = new.date?.date {
							Text(date.formatted(date: .abbreviated, time: .omitted))
								.font(.system(size: 13))
								.foregroundStyle(.secondary)
						}

						if !new.caption.isEmpty {
							Text(new.caption)
								.font(.system(size: 15))
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.leading)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)

					if let url = new.url {
						Button {
							UIApplication.shared.open(url)
						} label: {
							Label("開啟連結", systemImage: "arrow.up.right")
								.font(.system(size: 16, weight: .semibold))
								.foregroundStyle(SSignTheme.onAccent)
								.frame(maxWidth: .infinity, minHeight: 50)
								.background(SSignTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
						}
						.buttonStyle(.plain)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(16)
			}
			.navigationTitle("公告")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
	}
}
