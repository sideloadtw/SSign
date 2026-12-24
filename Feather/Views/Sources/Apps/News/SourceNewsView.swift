//
//  SourceNewsView.swift
//  SSign — 軟體源公告（LCSign 公告顯示：簡化公告列，取代 Feather 新聞卡）
//
//  最多顯示 3 則，點按看全文。高度公式與 SourceAppsTableRepresentableView 的
//  tableHeaderView 一致：列高 56、間距 8、上下內距 8。
//

import SwiftUI
import AltSourceKit
import NimbleViews

// MARK: - View
struct SourceNewsView: View {
	@State private var _selectedNewsPresenting: ASRepository.News?

	var news: [ASRepository.News]?

	static let maxVisibleCount = 3
	static let rowHeight: CGFloat = 56
	static let rowSpacing: CGFloat = 8
	static let verticalPadding: CGFloat = 8

	static func headerHeight(newsCount: Int) -> CGFloat {
		let visible = min(newsCount, maxVisibleCount)
		guard visible > 0 else { return 0 }
		return CGFloat(visible) * rowHeight
			+ CGFloat(visible - 1) * rowSpacing
			+ verticalPadding * 2
	}

	// MARK: Body
	var body: some View {
		VStack(alignment: .leading, spacing: Self.rowSpacing) {
			if let news, !news.isEmpty {
				ForEach(Array(news.reversed().prefix(Self.maxVisibleCount)), id: \.id) { new in
					Button {
						_selectedNewsPresenting = new
					} label: {
						SourceNewsCardView(new: new)
					}
					.buttonStyle(.plain)
				}
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, Self.verticalPadding)
		.frame(maxWidth: .infinity, alignment: .leading)
		.sheet(item: $_selectedNewsPresenting) { new in
			SourceNewsCardInfoView(new: new)
		}
	}
}
