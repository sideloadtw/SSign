//
//  AppearanceView.swift
//  SSign
//
//  外觀模式與強調色：選了立刻全 App 生效。
//  生效路徑在 FeatherApp 根層（@AppStorage 讀同一組 key，
//  套 .preferredColorScheme 與 .tint），這頁只負責寫設定。
//

import SwiftUI
import NimbleViews
import AltSourceKit

// MARK: - View
struct AppearanceView: View {
	/// 0 跟隨系統、1 淺色、2 深色（UIUserInterfaceStyle rawValue）
	@AppStorage("Feather.userInterfaceStyle")
	private var _userInterfaceStyle: Int = UIUserInterfaceStyle.dark.rawValue

	@AppStorage("Feather.userTintColor")
	private var _selectedColorHex: String = SSignTheme.defaultAccentHex

	private var _tintColorBinding: Binding<Color> {
		Binding(
			get: { Color(hex: _selectedColorHex) },
			set: { _selectedColorHex = $0.toHex() }
		)
	}

	// MARK: Body
	var body: some View {
		NBList("外觀") {
			NBSection("外觀模式", systemName: "circle.lefthalf.filled") {
				Picker("外觀模式", selection: $_userInterfaceStyle) {
					Text("跟隨系統").tag(UIUserInterfaceStyle.unspecified.rawValue)
					Text("淺色").tag(UIUserInterfaceStyle.light.rawValue)
					Text("深色").tag(UIUserInterfaceStyle.dark.rawValue)
				}
				.pickerStyle(.segmented)
				.labelsHidden()
			} footer: {
				Text("切換後立刻生效，不用重開 App。")
			}

			NBSection("強調色", systemName: "paintpalette") {
				AppearanceTintColorView()
					.listRowInsets(EdgeInsets())
					.listRowBackground(EmptyView())
			} footer: {
				Text("按鈕、開關、底部列與圖示會跟著變色。")
			}

			NBSection("自訂顏色", systemName: "eyedropper") {
				ColorPicker(
					"自訂強調色",
					selection: _tintColorBinding,
					supportsOpacity: false
				)
			}
		}
	}
}
