//
//  SSignTheme.swift
//  SSign — 曜石暗色配色（A/B 混搭）
//

import SwiftUI

enum SSignTheme {
	static let background = Color(red: 0x0B / 255, green: 0x0B / 255, blue: 0x10 / 255)
	static let card = Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x1C / 255)
	static let border = Color(red: 0x26 / 255, green: 0x26 / 255, blue: 0x33 / 255)
	static let accent = Color(red: 0x8B / 255, green: 0x7C / 255, blue: 0xF0 / 255)
	static let accentBlue = Color(red: 0x5B / 255, green: 0x8D / 255, blue: 0xEF / 255)
	static let text = Color(red: 0xEC / 255, green: 0xEA / 255, blue: 0xF4 / 255)
	static let secondaryText = Color(red: 0x9A / 255, green: 0x96 / 255, blue: 0xAD / 255)

	static var accentGradient: LinearGradient {
		LinearGradient(colors: [accent, accentBlue], startPoint: .topLeading, endPoint: .bottomTrailing)
	}
}

/// 檔案 Tab 佔位頁（第一版）
struct FilesPlaceholderView: View {
	var body: some View {
		ZStack {
			SSignTheme.background.ignoresSafeArea()
			VStack(spacing: 16) {
				Image(systemName: "folder")
					.font(.system(size: 48))
					.foregroundStyle(SSignTheme.accentGradient)
				Text("檔案管理器即將推出")
					.font(.headline)
					.foregroundStyle(SSignTheme.text)
				Text("檔案瀏覽、壓縮解壓與傳輸功能開發中")
					.font(.subheadline)
					.foregroundStyle(SSignTheme.secondaryText)
			}
			.padding(32)
		}
		.navigationTitle("檔案")
	}
}
