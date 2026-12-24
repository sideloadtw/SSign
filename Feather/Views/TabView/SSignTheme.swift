//
//  SSignTheme.swift
//  SSign — 曜石配色（A/B 混搭）
//  強調色即時讀設定（Feather.userTintColor），根層 @AppStorage
//  變化會重繪全 App，所以這裡每次取用都是最新色。
//  背景／卡片／文字用 dynamic UIColor，淺色模式自動翻面。
//

import SwiftUI
import UIKit
import AltSourceKit

enum SSignTheme {
	static let defaultAccentHex = "#A98A4B"

	/// 目前強調色（設定→外觀選的顏色，沒選過用預設金）
	static var accent: Color {
		Color(hex: UserDefaults.standard.string(forKey: "Feather.userTintColor") ?? defaultAccentHex)
	}

	/// 金色強調底上的文字色：深棕黑，白字在金底看不清楚（Travis 實機回饋）
	static let onAccent = Color(red: 0x1F / 255, green: 0x18 / 255, blue: 0x0A / 255)

	/// 舊名相容：跟著強調色走，不再寫死藍色
	static var accentBlue: Color { accent }

	static var accentGradient: LinearGradient {
		LinearGradient(
			colors: [accent, accent.opacity(0.65)],
			startPoint: .topLeading,
			endPoint: .bottomTrailing
		)
	}

	static let background = Color(uiColor: UIColor { trait in
		trait.userInterfaceStyle == .dark
			? UIColor(red: 0x0B / 255, green: 0x0B / 255, blue: 0x10 / 255, alpha: 1)
			: UIColor(red: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF7 / 255, alpha: 1)
	})

	static let card = Color(uiColor: UIColor { trait in
		trait.userInterfaceStyle == .dark
			? UIColor(red: 0x14 / 255, green: 0x14 / 255, blue: 0x1C / 255, alpha: 1)
			: UIColor.white
	})

	static let border = Color(uiColor: UIColor { trait in
		trait.userInterfaceStyle == .dark
			? UIColor(red: 0x26 / 255, green: 0x26 / 255, blue: 0x33 / 255, alpha: 1)
			: UIColor(red: 0xD9 / 255, green: 0xD9 / 255, blue: 0xE3 / 255, alpha: 1)
	})

	static let text = Color(uiColor: UIColor { trait in
		trait.userInterfaceStyle == .dark
			? UIColor(red: 0xEC / 255, green: 0xEA / 255, blue: 0xF4 / 255, alpha: 1)
			: UIColor(red: 0x14 / 255, green: 0x14 / 255, blue: 0x1C / 255, alpha: 1)
	})

	static let secondaryText = Color(uiColor: UIColor { trait in
		trait.userInterfaceStyle == .dark
			? UIColor(red: 0x9A / 255, green: 0x96 / 255, blue: 0xAD / 255, alpha: 1)
			: UIColor(red: 0x6B / 255, green: 0x6B / 255, blue: 0x7B / 255, alpha: 1)
	})
}
