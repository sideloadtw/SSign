//
//  TabbarView.swift
//  SSign — 底部浮動膠囊 Liquid Glass Tab（4 Tab）
//  選中玻璃透鏡泡泡：按住拖動跟隨手指並放大，放開彈到最近 tab。
//  iOS 26 用原生 glassEffect，舊版 ultraThinMaterial＋高光漸層模擬。
//

import SwiftUI

struct TabbarView: View {
	@State private var selectedTab: TabEnum = .library
	/// 透鏡泡泡中心 x（bar 座標系），手動控制，不用 matchedGeometryEffect
	@State private var bubbleCenter: CGFloat = 0
	@State private var isPressing = false
	@State private var isDragging = false

	private let tabs = TabEnum.defaultTabs
	private let barHeight: CGFloat = 60

	var body: some View {
		ZStack {
			SSignTheme.background.ignoresSafeArea()

			TabEnum.view(for: selectedTab)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				// 內容捲動不被 bar 擋：safeAreaInset 讓捲動內容可滑到玻璃底下，
				// 同時底部 inset 保證靜止時最後一列不被 bar 遮住
				.safeAreaInset(edge: .bottom, spacing: 0) {
					_capsuleBar
						.padding(.horizontal, 16)
						.padding(.top, 4)
						.padding(.bottom, 12)
				}
		}
		.preferredColorScheme(.dark)
		.tint(SSignTheme.accent)
	}

	// MARK: - 膠囊 bar

	private var _capsuleBar: some View {
		GeometryReader { geo in
			let width = geo.size.width
			let slot = width / CGFloat(tabs.count)
			let bubbleWidth = slot - 8

			ZStack(alignment: .leading) {
				// 選中透鏡泡泡（在圖示底層）
				_bubble
					.frame(width: bubbleWidth, height: barHeight - 8)
					.scaleEffect(isPressing ? 1.15 : 1.0)
					.offset(x: bubbleCenter - bubbleWidth / 2)
					.allowsHitTesting(false)

				HStack(spacing: 0) {
					ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
						_tabItem(tab, index: index, slot: slot)
							.frame(width: slot, height: barHeight)
					}
				}
				.allowsHitTesting(false)
			}
			.frame(width: width, height: barHeight)
			.background { _barGlass }
			.contentShape(Capsule())
			.gesture(_dragGesture(slot: slot, width: width))
			.onAppear {
				if bubbleCenter == 0 {
					bubbleCenter = _center(of: selectedTab, slot: slot)
				}
			}
			.onChange(of: width) { _ in
				// 旋轉／尺寸改變：泡泡重新對齊選中 tab
				if !isDragging {
					bubbleCenter = _center(of: selectedTab, slot: slot)
				}
			}
		}
		.frame(height: barHeight)
	}

	@ViewBuilder
	private func _tabItem(_ tab: TabEnum, index: Int, slot: CGFloat) -> some View {
		let isNearest = isDragging && index == _nearestIndex(slot: slot)
		let isActive = selectedTab == tab || isNearest

		VStack(spacing: 3) {
			Image(systemName: tab.icon)
				.font(.system(size: 20, weight: .semibold))
				.scaleEffect(isNearest ? 1.14 : (isActive ? 1.08 : 1.0))
			Text(tab.title)
				.font(.system(size: 11, weight: .semibold))
		}
		.foregroundStyle(isActive ? Color.white : SSignTheme.secondaryText)
		.animation(.spring(response: 0.32, dampingFraction: 0.8), value: isActive)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tab.title)
		.accessibilityAddTraits(selectedTab == tab ? AccessibilityTraits([.isButton, .isSelected]) : .isButton)
		.accessibilityAction { _select(tab, slot: slot) }
	}

	// MARK: - 手勢：點擊（位移 <5pt）切換／拖動泡泡跟隨

	private func _dragGesture(slot: CGFloat, width: CGFloat) -> some Gesture {
		DragGesture(minimumDistance: 0)
			.onChanged { value in
				if !isPressing {
					withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) {
						isPressing = true
					}
				}
				let moved = hypot(value.translation.width, value.translation.height)
				if moved >= 5 {
					if !isDragging {
						isDragging = true
						UISelectionFeedbackGenerator().selectionChanged()
					}
					// 泡泡跟隨手指，夾在第一／最後一個 tab 中心之間；
					// spring 跟隨產生液態延遲感
					let clamped = min(max(value.location.x, slot / 2), width - slot / 2)
					withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
						bubbleCenter = clamped
					}
				}
			}
			.onEnded { value in
				let moved = hypot(value.translation.width, value.translation.height)
				if moved < 5 {
					// 點擊：切到點到的 tab
					let index = min(max(Int(value.location.x / slot), 0), tabs.count - 1)
					_select(tabs[index], slot: slot)
				} else {
					// 拖動放開：彈到最近 tab 並切換
					_select(tabs[_nearestIndex(slot: slot)], slot: slot)
				}
				withAnimation(.spring(response: 0.34, dampingFraction: 0.7)) {
					isPressing = false
					isDragging = false
				}
			}
	}

	private func _select(_ tab: TabEnum, slot: CGFloat) {
		if tab != selectedTab {
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
		}
		withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) {
			selectedTab = tab
			bubbleCenter = _center(of: tab, slot: slot)
		}
	}

	private func _center(of tab: TabEnum, slot: CGFloat) -> CGFloat {
		let index = tabs.firstIndex(of: tab) ?? 0
		return slot * (CGFloat(index) + 0.5)
	}

	private func _nearestIndex(slot: CGFloat) -> Int {
		guard slot > 0 else { return 0 }
		return min(max(Int(bubbleCenter / slot), 0), tabs.count - 1)
	}

	// MARK: - 玻璃材質

	/// bar 本體玻璃：iOS 26 原生 glassEffect，舊版 material＋高光模擬
	@ViewBuilder
	private var _barGlass: some View {
		if #available(iOS 26.0, *) {
			Capsule()
				.fill(.clear)
				.glassEffect(.regular, in: Capsule())
				.overlay {
					Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1)
				}
				.shadow(color: .black.opacity(0.45), radius: 24, y: 10)
		} else {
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

	/// 選中透鏡泡泡：玻璃＋紫藍 tint＋折射高光
	@ViewBuilder
	private var _bubble: some View {
		if #available(iOS 26.0, *) {
			Capsule()
				.fill(.clear)
				.glassEffect(.regular.tint(SSignTheme.accent.opacity(0.35)), in: Capsule())
				.overlay { _bubbleHighlight }
				.overlay {
					Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1)
				}
				.shadow(color: SSignTheme.accent.opacity(0.45), radius: 14, y: 5)
		} else {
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
				.overlay { _bubbleHighlight }
				.overlay {
					Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1)
				}
				.shadow(color: SSignTheme.accent.opacity(0.45), radius: 14, y: 5)
		}
	}

	/// 泡泡左上折射高光
	private var _bubbleHighlight: some View {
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
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.clipShape(Capsule())
	}
}
