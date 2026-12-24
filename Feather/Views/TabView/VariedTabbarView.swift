//
//  VariedTabbarView.swift
//  SSign
//

import SwiftUI

struct VariedTabbarView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass

	init() {}

	var body: some View {
		// iPhone（compact）：浮動玻璃膠囊 Tab；iPad/寬螢幕保留 Feather 側邊欄版
		if horizontalSizeClass == .regular, #available(iOS 18, *) {
			ExtendedTabbarView()
				.preferredColorScheme(.dark)
				.tint(SSignTheme.accent)
		} else {
			TabbarView()
		}
	}
}
