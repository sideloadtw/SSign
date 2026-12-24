//
//  AppearanceTintColorView.swift
//  SSign
//
//  Created by samara on 14.06.2025.
//

import SwiftUI

// MARK: - View
struct AppearanceTintColorView: View {
	@AppStorage("Feather.userTintColor") private var _selectedColorHex: String = "#8B7CF0"
	private let _tintOptions: [(name: String, hex: String)] = [
		("預設", 		"#8B7CF0"),
		("V2", 				"#B496DC"),
		("莓果",   		"#ff7a83"),
		("冷藍", 		"#4161F1"),
		("洋紅", 		"#FF00FF"),
		("Protokolle", 		"#4CD964"),
		("Aidoku", 			"#FF2D55"),
		("時鐘橘", 			"#FF9500"),
		("奇異", 		"#4860e8"),
		("非常奇異", 	"#5394F7"),
		("Emily",			"#e18aab")
	]
	// MARK: Body
	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
			// SSign v1.4：首張卡左緣與 section 標題／列內容同為 16pt 邊距
			LazyHGrid(rows: [GridItem(.fixed(100))], spacing: 12) {
				ForEach(_tintOptions, id: \.hex) { option in
					let color = Color(hex: option.hex)
					let cornerRadius = {
						if #available(iOS 26.0, *) {
							28.0
						} else {
							10.5
						}
					}()
					VStack(spacing: 8) {
						Circle()
							.fill(color)
							.frame(width: 30, height: 30)
							.overlay(
								Circle()
									.strokeBorder(Color.black.opacity(0.3), lineWidth: 2)
							)

						Text(option.name)
							.font(.subheadline)
							.multilineTextAlignment(.center)
							.frame(maxWidth: .infinity, alignment: .center)
							.foregroundColor(.secondary)
					}
					.frame(width: 120, height: 100)
					.background(Color(uiColor: .secondarySystemGroupedBackground))
					.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
							.strokeBorder(_selectedColorHex == option.hex ? color : .clear, lineWidth: 2)
					)
					.onTapGesture {
						_selectedColorHex = option.hex
					}
					.accessibilityLabel(Text(option.name))
				}
			}
			.padding(.horizontal, 16)
		}
		.onChange(of: _selectedColorHex) { value in
			UIApplication.topViewController()?.view.window?.tintColor = UIColor(Color(hex: value))
		}
	}
}
