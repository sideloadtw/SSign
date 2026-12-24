//
//  FRIconCellView.swift
//  SSign — 共用圖示列（LCSign 式列表列：圖示＋名稱＋副標，左對齊）
//

import SwiftUI
import NukeUI

// MARK: - View
/// 全 App 統一的圖示列：左圖示、右標題（16pt semibold）＋副標（13pt 次要色），
/// 間距 12、左對齊。軟體源列、App 列、精選列共用，確保對齊一致。
struct FRIconCellView: View {
	var title: String
	var subtitle: String
	var iconUrl: URL?
	var size: CGFloat = 52
	var isCircle: Bool = false
	var subtitleLineLimit: Int = 1

	// MARK: Body
	var body: some View {
		HStack(spacing: 12) {
			if let iconURL = iconUrl {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image.appIconStyle(size: size, isCircle: isCircle)
					} else {
						standardIcon
					}
				}
				.frame(width: size, height: size)
			} else {
				standardIcon
			}

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.system(size: 16, weight: .semibold))
					.foregroundStyle(.primary)
					.multilineTextAlignment(.leading)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
				if !subtitle.isEmpty {
					Text(subtitle)
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.leading)
						.lineLimit(subtitleLineLimit)
						.truncationMode(.tail)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.vertical, 2)
		.contentShape(Rectangle())
	}

	var standardIcon: some View {
		Image("App_Unknown")
			.appIconStyle(size: size, isCircle: isCircle)
			.frame(width: size, height: size)
	}
}
