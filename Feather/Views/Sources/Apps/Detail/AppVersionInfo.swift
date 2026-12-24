//
//  AppVersionInfo.swift
//  SSign — 版本資訊列（版本／大小／日期＋更新說明，左對齊）
//

import SwiftUI
import NimbleExtensions

struct AppVersionInfo: View {
	let version: String
	let date: Date?
	let size: Int64?
	let description: String

	init(
		version: String,
		date: Date? = nil,
		size: Int64? = nil,
		description: String
	) {
		self.version = version
		self.date = date
		self.size = size
		self.description = description
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(alignment: .center, spacing: 8) {
				Text("版本 \(version)")
					.font(.system(size: 16, weight: .semibold))
					.foregroundStyle(.primary)
				if let size {
					Text(size.formattedByteCount)
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 8)
						.frame(minHeight: 24)
						.background(Color.secondary.opacity(0.15), in: Capsule())
				}
				Spacer(minLength: 0)
				if let date {
					Text(date.formatted(date: .abbreviated, time: .omitted))
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
				}
			}

			if !description.isEmpty {
				ExpandableText(text: description, lineLimit: 3)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}
