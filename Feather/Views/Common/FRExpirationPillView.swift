//
//  FRExpirationPillView.swift
//  SSign — 共用到期／動作膠囊（暗色簡潔，尺寸統一）
//

import SwiftUI

// MARK: - View
/// 統一膠囊：13pt semibold、高 28、左右內距 12。
/// 已撤銷＝紅底白字；有到期資訊＝到期色底白字顯示剩餘時間；
/// 其餘＝強調色淡底＋強調色字（安裝／簽名／更新等動作）。
struct FRExpirationPillView: View {
	let title: String
	let revoked: Bool
	let expiration: Date.ExpirationInfo?

	var body: some View {
		let textLabel = revoked
			? "已撤銷"
			: expiration?.formatted ?? title

		let textForeground: Color = (revoked || expiration != nil)
			? .white
			: SSignTheme.accent

		let textBackground: Color = revoked
			? .red.opacity(0.9)
			: expiration?.color.opacity(0.85) ?? SSignTheme.accent.opacity(0.18)

		Text(textLabel)
			.lineLimit(1)
			.font(.system(size: 13, weight: .semibold))
			.foregroundStyle(textForeground)
			.padding(.horizontal, 12)
			.frame(minHeight: 28)
			.background(textBackground, in: Capsule())
	}
}
