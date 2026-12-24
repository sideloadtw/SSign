//
//  TabbarView.swift
//  SSign — 浮動玻璃膠囊 Tab：選中泡泡透鏡滑動＋長按浮泡
//

import SwiftUI

struct TabbarView: View {
	@State private var selectedTab: TabEnum = .library
	@State private var pressedTab: TabEnum? = nil
	@Namespace private var _bubbleNamespace

	var body: some View {
		ZStack(alignment: .bottom) {
			SSignTheme.background.ignoresSafeArea()

			TabEnum.view(for: selectedTab)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.padding(.bottom, 92)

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
				_tabButton(tab)
			}
		}
		.padding(7)
		.background {
			Capsule()
				.fill(.ultraThinMaterial)
				.overlay {
					Capsule()
						.fill(
							LinearGradient(
								colors: [.white.opacity(0.14), .white.opacity(0.02)],
								startPoint: .top,
								endPoint: .bottom
							)
						)
				}
				.overlay {
					Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1)
				}
				.shadow(color: .black.opacity(0.55), radius: 24, y: 10)
		}
	}

	@ViewBuilder
	private func _tabButton(_ tab: TabEnum) -> some View {
		let isSelected = selectedTab == tab
		let isPressed = pressedTab == tab

		Button {
			withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
				selectedTab = tab
			}
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
		} label: {
			VStack(spacing: 3) {
				Image(systemName: tab.icon)
					.font(.system(size: 20, weight: .semibold))
					.scaleEffect(isPressed ? 1.18 : (isSelected ? 1.08 : 1.0))
					.offset(y: isPressed ? -3 : 0)
				Text(tab.title)
					.font(.system(size: 11, weight: .semibold))
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 9)
			.foregroundStyle(isSelected || isPressed ? Color.white : SSignTheme.secondaryText)
			.background {
				if isSelected {
					_bubble
						.matchedGeometryEffect(id: "selectedBubble", in: _bubbleNamespace)
				}
			}
			.scaleEffect(isPressed ? 0.96 : 1.0)
			.overlay(alignment: .top) {
				if isPressed {
					_floatingBubble(tab)
						.offset(y: -86)
						.transition(.scale(scale: 0.35, anchor: .bottom).combined(with: .opacity))
				}
			}
			.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.simultaneousGesture(
			DragGesture(minimumDistance: 0)
				.onChanged { _ in
					if pressedTab != tab {
						withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) {
							pressedTab = tab
						}
					}
				}
				.onEnded { _ in
					withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
						pressedTab = nil
					}
				}
		)
	}

	/// 選中透鏡泡泡：玻璃材質＋高光＋紫藍漸層
	private var _bubble: some View {
		Capsule()
			.fill(.ultraThinMaterial)
			.overlay {
				Capsule()
					.fill(
						LinearGradient(
							colors: [
								SSignTheme.accent.opacity(0.42),
								SSignTheme.accentBlue.opacity(0.22)
							],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
			}
			.overlay(alignment: .topLeading) {
				Ellipse()
					.fill(
						RadialGradient(
							colors: [.white.opacity(0.75), .white.opacity(0)],
							center: .center,
							startRadius: 0,
							endRadius: 16
						)
					)
					.frame(width: 34, height: 18)
					.padding(.leading, 10)
					.padding(.top, 3)
					.blur(radius: 2)
			}
			.overlay {
				Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1)
			}
			.shadow(color: SSignTheme.accent.opacity(0.45), radius: 14, y: 5)
	}

	/// 長按浮出膠囊的玻璃泡泡
	private func _floatingBubble(_ tab: TabEnum) -> some View {
		VStack(spacing: 2) {
			Image(systemName: tab.icon)
				.font(.system(size: 24, weight: .semibold))
			Text(tab.title)
				.font(.system(size: 12, weight: .bold))
		}
		.foregroundStyle(.white)
		.frame(width: 72, height: 72)
		.background {
			Circle()
				.fill(.ultraThinMaterial)
				.overlay {
					Circle()
						.fill(
							RadialGradient(
								colors: [
									.white.opacity(0.55),
									SSignTheme.accent.opacity(0.30),
									SSignTheme.accentBlue.opacity(0.18)
								],
								center: UnitPoint(x: 0.32, y: 0.26),
								startRadius: 2,
								endRadius: 52
							)
						)
				}
				.overlay {
					Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1)
				}
				.shadow(color: SSignTheme.accent.opacity(0.5), radius: 18, y: 8)
		}
		.allowsHitTesting(false)
	}
}
