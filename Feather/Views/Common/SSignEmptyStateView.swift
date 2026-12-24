//
//  SSignEmptyStateView.swift
//  SSign — 自製空狀態（ContentUnavailableView 需 iOS 17，
//  deployment target 16.0 不能用，改自製同等呈現）
//

import SwiftUI

// MARK: - View
/// 空狀態：大圖示＋標題＋說明＋可選操作按鈕，置中。
struct SSignEmptyStateView<Actions: View>: View {
	var title: String
	var systemImage: String
	var message: String
	@ViewBuilder var actions: () -> Actions

	var body: some View {
		VStack(spacing: 12) {
			Image(systemName: systemImage)
				.font(.system(size: 44))
				.foregroundStyle(.secondary)
			Text(title)
				.font(.system(size: 20, weight: .semibold))
				.multilineTextAlignment(.center)
			Text(message)
				.font(.system(size: 15))
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
			actions()
		}
		.padding(.horizontal, 32)
		.padding(.vertical, 32)
		.frame(maxWidth: .infinity)
	}
}

extension SSignEmptyStateView where Actions == EmptyView {
	init(title: String, systemImage: String, message: String) {
		self.init(
			title: title,
			systemImage: systemImage,
			message: message
		) {
			EmptyView()
		}
	}
}
