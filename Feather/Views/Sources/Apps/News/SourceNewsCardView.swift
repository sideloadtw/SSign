//
//  SourceNewsCardView.swift
//  SSign — 公告列（喇叭圖示＋標題＋摘要＋日期，暗色簡潔）
//

import SwiftUI
import AltSourceKit
import NukeUI
import NimbleViews

// MARK: - View
struct SourceNewsCardView: View {
	var new: ASRepository.News

	// MARK: Body
	var body: some View {
		HStack(spacing: 12) {
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(SSignTheme.accent.opacity(0.18))
				Image(systemName: "megaphone.fill")
					.font(.system(size: 16))
					.foregroundStyle(SSignTheme.accent)
			}
			.frame(width: 40, height: 40)

			VStack(alignment: .leading, spacing: 2) {
				Text(new.title)
					.font(.system(size: 15, weight: .semibold))
					.foregroundStyle(.primary)
					.multilineTextAlignment(.leading)
					.lineLimit(1)
				Text(_subtitle)
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			Image(systemName: "chevron.right")
				.font(.system(size: 12, weight: .semibold))
				.foregroundStyle(.tertiary)
		}
		.padding(.horizontal, 12)
		.frame(height: SourceNewsView.rowHeight)
		.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(SSignTheme.border, lineWidth: 1)
		}
		.contentShape(Rectangle())
	}

	private var _subtitle: String {
		var parts: [String] = []
		if !new.caption.isEmpty {
			parts.append(new.caption)
		}
		if let date = new.date?.date {
			parts.append(date.formatted(date: .abbreviated, time: .omitted))
		}
		return parts.isEmpty ? "軟體源公告" : parts.joined(separator: " · ")
	}
}
