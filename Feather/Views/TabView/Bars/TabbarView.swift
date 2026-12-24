//
//  TabbarView.swift
//  SSign — A/B 混搭：Feather 列表骨架＋浮動玻璃膠囊 Tab
//

import SwiftUI

struct TabbarView: View {
	@State private var selectedTab: TabEnum = .library

	var body: some View {
		ZStack(alignment: .bottom) {
			SSignTheme.background.ignoresSafeArea()

			TabEnum.view(for: selectedTab)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(.bottom, 84)

			_capsuleBar
				.padding(.horizontal, 16)
				.padding(.bottom, 12)
		}
		.preferredColorScheme(.dark)
		.tint(SSignTheme.accent)
	}

	private var _capsuleBar: some View {
		HStack(spacing: 4) {
			ForEach(TabEnum.defaultTabs, id: \.hashValue) { tab in
				Button {
					withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
						selectedTab = tab
					}
				} label: {
					VStack(spacing: 4) {
						Image(systemName: tab.icon)
							.font(.system(size: 20, weight: .semibold))
						Text(tab.title)
							.font(.system(size: 11, weight: .medium))
					}
					.frame(maxWidth: .infinity)
					.padding(.vertical, 8)
					.foregroundStyle(selectedTab == tab ? Color.white : SSignTheme.secondaryText)
					.background {
						if selectedTab == tab {
							Capsule()
								.fill(SSignTheme.accentGradient)
								.shadow(color: SSignTheme.accent.opacity(0.45), radius: 12, y: 4)
						}
					}
				}
				.buttonStyle(.plain)
			}
		}
		.padding(6)
		.background(.ultraThinMaterial, in: Capsule())
		.overlay {
			Capsule().strokeBorder(SSignTheme.border, lineWidth: 1)
		}
		.shadow(color: .black.opacity(0.45), radius: 20, y: 8)
	}
}
