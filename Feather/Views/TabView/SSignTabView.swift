//
//  SSignTabView.swift
//  SSign
//

import SwiftUI

/// 系統原生 TabView：iOS 26/27 自動呈現 Liquid Glass 浮動膠囊＋泡泡拖動，
/// safe area 由系統處理，不再需要手動底部間距補丁。
struct SSignTabView: View {
	@State private var selection: TabEnum = .library

	var body: some View {
		TabView(selection: $selection) {
			TabEnum.view(for: .library)
				.tabItem { Label(TabEnum.library.title, systemImage: TabEnum.library.icon) }
				.tag(TabEnum.library)

			TabEnum.view(for: .sources)
				.tabItem { Label(TabEnum.sources.title, systemImage: TabEnum.sources.icon) }
				.tag(TabEnum.sources)

			TabEnum.view(for: .files)
				.tabItem { Label(TabEnum.files.title, systemImage: TabEnum.files.icon) }
				.tag(TabEnum.files)

			TabEnum.view(for: .settings)
				.tabItem { Label(TabEnum.settings.title, systemImage: TabEnum.settings.icon) }
				.tag(TabEnum.settings)
		}
		// 外觀模式與強調色由 FeatherApp 根層統一套用，這裡不寫死
		.onReceive(NotificationCenter.default.publisher(for: UpdateChecker.switchToLibraryNotification)) { _ in
			selection = .library
		}
	}
}
