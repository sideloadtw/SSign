//
//  SigningToggleCellView.swift
//  Feather
//
//  SSign v1.4 組D：保留／移除切換列。開＝保留、關＝簽名時移除
//  （arrayKeyPath 清單存的是要移除的項目）。圖示欄寬統一 28pt、左對齊。
//

import SwiftUI

struct SigningToggleCellView<T>: View {
	let title: String
	/// 顯示文字（預設同 title；路徑類 title 可顯示繁中、儲存仍用原路徑）
	var displayTitle: String? = nil
	/// 列首圖示（選填）
	var systemImage: String? = nil
	@Binding var options: T?
	let arrayKeyPath: WritableKeyPath<T, [String]>

	private var _isKept: Bool {
		guard let options = options else { return true }
		return !options[keyPath: arrayKeyPath].contains(title)
	}

	var body: some View {
		Toggle(isOn: Binding(
			get: { _isKept },
			set: { isOn in
				if isOn {
					_removeItem()
				} else {
					_addItem()
				}
			}
		)) {
			HStack(spacing: 12) {
				if let systemImage {
					Image(systemName: systemImage)
						.frame(width: 28, alignment: .center)
						.foregroundStyle(_isKept ? Color.accentColor : Color.secondary)
				}
				VStack(alignment: .leading, spacing: 2) {
					Text(displayTitle ?? title)
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
						.foregroundStyle(_isKept ? Color.primary : Color.secondary)
					if !_isKept {
						Text("簽名時將移除")
							.font(.footnote)
							.foregroundStyle(.orange)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
	}

	private func _removeItem() {
		guard var opts = options else { return }
		opts[keyPath: arrayKeyPath].removeAll { $0 == title }
		options = opts
	}

	private func _addItem() {
		guard var opts = options else { return }
		if !opts[keyPath: arrayKeyPath].contains(title) {
			opts[keyPath: arrayKeyPath].append(title)
		}
		options = opts
	}
}
