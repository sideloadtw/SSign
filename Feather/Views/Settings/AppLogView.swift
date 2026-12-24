//
//  AppLogView.swift
//  SSign — 操作日誌查看／分享匯出／清除
//
//  型別名：AppLogView（無參數，設定頁入口由另一組以 NavigationLink 接入）。
//  新字串直接用繁中字面值，不動 Localizable.xcstrings。
//

import SwiftUI

struct AppLogView: View {
	@State private var _text: String = ""
	@State private var _isConfirmingClear = false

	init() {
		// 先確保檔案存在，工具列的分享按鈕才不會指向不存在的檔案。
		AppLog.ensureFileExists()
	}

	var body: some View {
		ZStack {
			SSignTheme.background.ignoresSafeArea()
			if _text.isEmpty {
				VStack(spacing: 12) {
					Image(systemName: "doc.text.magnifyingglass")
						.font(.system(size: 40))
						.foregroundStyle(SSignTheme.secondaryText)
					Text("尚無日誌")
						.font(.headline)
						.foregroundStyle(SSignTheme.text)
					Text("簽名、安裝等操作會記錄在這裡")
					.multilineTextAlignment(.center)
						.font(.subheadline)
						.foregroundStyle(SSignTheme.secondaryText)
				}
				.padding(32)
			} else {
				ScrollViewReader { proxy in
					ScrollView {
						Text(_text)
							.font(.system(size: 12, design: .monospaced))
							.foregroundStyle(SSignTheme.text)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(16)
							.id("AppLogBottom")
					}
					.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 18))
					.overlay {
						RoundedRectangle(cornerRadius: 18)
							.strokeBorder(SSignTheme.border, lineWidth: 1)
					}
					.padding(16)
					.onAppear {
						proxy.scrollTo("AppLogBottom", anchor: .bottom)
					}
					.onChange(of: _text) { _ in
						proxy.scrollTo("AppLogBottom", anchor: .bottom)
					}
				}
			}
		}
		.navigationTitle("操作日誌")
		.navigationBarTitleDisplayMode(.inline)
		.preferredColorScheme(.dark)
		.toolbar {
			ToolbarItemGroup(placement: .topBarTrailing) {
				Button {
					_reload()
				} label: {
					Image(systemName: "arrow.clockwise")
				}
				.accessibilityLabel("重新整理")

				ShareLink(item: AppLog.fileURL) {
					Image(systemName: "square.and.arrow.up")
				}
				.accessibilityLabel("分享匯出日誌")

				Button(role: .destructive) {
					_isConfirmingClear = true
				} label: {
					Image(systemName: "trash")
				}
				.accessibilityLabel("清除日誌")
				.disabled(_text.isEmpty)
			}
		}
		.confirmationDialog(
			"清除全部日誌？",
			isPresented: $_isConfirmingClear,
			titleVisibility: .visible
		) {
			Button("清除", role: .destructive) {
				AppLog.clear()
				AppLog.ensureFileExists()
				_reload()
			}
			Button("取消", role: .cancel) {}
		} message: {
			Text("清除後無法復原。")
		}
		.onAppear {
			_reload()
		}
	}

	private func _reload() {
		_text = AppLog.readAll()
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}
