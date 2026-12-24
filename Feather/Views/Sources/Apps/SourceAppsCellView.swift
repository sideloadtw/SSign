//
//  SourceAppsCellView.swift
//  SSign — App 清單列（LCSign：圖示／名稱／版本・大小／下載膠囊，左對齊）
//

import SwiftUI
import AltSourceKit
import NimbleViews
import Combine
import NukeUI

struct SourceAppsCellView: View {
	@AppStorage("Feather.storeCellAppearance") private var _storeCellAppearance: Int = 0

	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 12) {
				FRIconCellView(
					title: app.currentName,
					subtitle: Self.appMeta(app: app),
					iconUrl: app.iconURL
				)
				.overlay(alignment: .bottomLeading) {
					if let iconURL = source.currentIconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image
									.appIconStyle(size: 18, isCircle: true, background: Color(uiColor: .secondarySystemBackground))
									.offset(x: 38, y: 2)
							}
						}
					}
				}
				DownloadButtonView(sourceURL: sourceURL, source: source, app: app)
			}

			if
				_storeCellAppearance != 0,
				let desc = app.currentDescription,
				!desc.isEmpty
			{
				Text(desc)
					.frame(maxWidth: .infinity, alignment: .leading)
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.padding(.vertical, 2)
	}

	/// 版本・大小・更新日期（缺哪項就略過哪項）
	static func appMeta(app: ASRepository.App) -> String {
		var parts: [String] = []
		if let version = app.currentVersion, !version.isEmpty {
			parts.append("版本 \(version)")
		}
		if let size = app.currentAppVersion?.size {
			parts.append(Int64(size).formattedByteCount)
		} else if let size = app.size {
			parts.append(size.formattedByteCount)
		}
		if let date = app.currentDate?.date {
			parts.append(date.formatted(date: .abbreviated, time: .omitted))
		}
		if parts.isEmpty {
			return app.currentDescription ?? ""
		}
		return parts.joined(separator: " · ")
	}
}
