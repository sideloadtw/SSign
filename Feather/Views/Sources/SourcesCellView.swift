//
//  SourcesCellView.swift
//  SSign — 軟體源列（圖示／名稱／連結／App 數，左滑刪除、長按複製連結）
//

import SwiftUI
import NimbleViews
import NukeUI

// MARK: - View
struct SourcesCellView: View {
	var source: AltSource
	/// 已載入的 App 數（尚未載入時 nil，不顯示）
	var appCount: Int? = nil

	// MARK: Body
	var body: some View {
		HStack(spacing: 8) {
			FRIconCellView(
				title: source.name ?? "未知軟體源",
				subtitle: source.sourceURL?.absoluteString ?? "",
				iconUrl: source.iconURL
			)
			if let appCount {
				Text("\(appCount) 個 App")
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(.secondary)
					.padding(.horizontal, 8)
					.frame(minHeight: 24)
					.background(Color.secondary.opacity(0.15), in: Capsule())
					.fixedSize()
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: false) {
			_actions(for: source)
		}
		.swipeActions(edge: .leading, allowsFullSwipe: false) {
			_contextActions(for: source)
		}
		.contextMenu {
			_contextActions(for: source)
			Divider()
			_actions(for: source)
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	@ViewBuilder
	private func _actions(for source: AltSource) -> some View {
		Button("刪除訂閱", systemImage: "trash", role: .destructive) {
			Storage.shared.deleteSource(for: source)
		}
	}

	@ViewBuilder
	private func _contextActions(for source: AltSource) -> some View {
		Button("複製軟體源連結", systemImage: "doc.on.clipboard") {
			UIPasteboard.general.string = source.sourceURL?.absoluteString
		}
	}
}
