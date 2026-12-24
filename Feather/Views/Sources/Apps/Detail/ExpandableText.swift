//
//  ExpandableText.swift
//  SSign — 可展開文字（介紹／更新說明，左對齊）
//

import SwiftUI

struct ExpandableText: View {
	let text: String
	let lineLimit: Int

	@State private var expanded: Bool = false
	@State private var truncated: Bool = false

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(text)
				.font(.system(size: 15))
				.lineSpacing(3)
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
				.lineLimit(expanded ? nil : lineLimit)
				.background(
					Text(text)
						.font(.system(size: 15))
						.lineSpacing(3)
						.lineLimit(nil)
						.background(GeometryReader { proxy in
							Color.clear
								.onAppear {
									let totalHeight = proxy.size.height
									let lineHeight = UIFont.systemFont(ofSize: 15).lineHeight + 3
									truncated = totalHeight > lineHeight * CGFloat(lineLimit) + 1
								}
						})
						.hidden()
				)

			if truncated {
				Button {
					withAnimation {
						expanded.toggle()
					}
				} label: {
					Text(expanded ? "收合" : "顯示更多")
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(SSignTheme.accent)
						.frame(minHeight: 28)
				}
				.buttonStyle(.plain)
			}
		}
	}
}
