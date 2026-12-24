//
//  AppearanceTintColorView.swift
//  SSign
//
//  強調色選色列：點選寫入 Feather.userTintColor，
//  FeatherApp 根層 @AppStorage 讀到就立刻重繪全 App。
//

import SwiftUI
import AltSourceKit

// MARK: - View
struct AppearanceTintColorView: View {
	@AppStorage("Feather.userTintColor")
	private var _selectedColorHex: String = SSignTheme.defaultAccentHex

	private let _tintOptions: [(name: String, hex: String)] = [
		("預設金", "#B9974F"),
		("紫", "#8B7CF0"),
		("薰衣草", "#B496DC"),
		("莓果", "#FF7A83"),
		("酷藍", "#4161F1"),
		("洋紅", "#FF00FF"),
		("綠", "#4CD964"),
		("紅", "#FF2D55"),
		("橙", "#FF9500"),
		("靛藍", "#4860E8"),
		("天藍", "#5394F7"),
		("粉紅", "#E18AAB")
	]

	// MARK: Body
	var body: some View {
		ScrollView(.horizontal, showsIndicators: false) {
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
					let isSelected = _selectedColorHex.caseInsensitiveCompare(option.hex) == .orderedSame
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
							.foregroundColor(.secondary)
					}
					.frame(width: 120, height: 100)
					.background(Color(uiColor: .secondarySystemGroupedBackground))
					.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
							.strokeBorder(isSelected ? color : .clear, lineWidth: 2)
					)
					.onTapGesture {
						_selectedColorHex = option.hex
					}
					.accessibilityLabel(Text(option.name))
				}
			}
			.padding(.horizontal, 4)
		}
	}
}
