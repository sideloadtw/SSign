//
//  SigningPropertiesView.swift
//  Feather
//
//  SSign v1.4 組D：工作區修改欄位頁（名稱／識別碼／版本共用）。
//  一個大輸入框、清除鈕、底部大顆儲存；沒改就不能存，避免誤觸。
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningPropertiesView: View {
	@Environment(\.dismiss) var dismiss
	@FocusState private var _isFocused: Bool

	@State private var text: String = ""

	var saveButtonDisabled: Bool {
		text == initialValue
	}

	var title: String
	var initialValue: String
	@Binding var bindingValue: String?

	// MARK: Body
	var body: some View {
		NBList("修改\(title)") {
			NBSection(title, systemName: "pencil") {
				HStack(spacing: 12) {
					TextField(initialValue, text: $text)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.focused($_isFocused)
						.frame(maxWidth: .infinity, alignment: .leading)

					if !text.isEmpty {
						Button {
							text = ""
						} label: {
							Image(systemName: "xmark.circle.fill")
								.foregroundStyle(.secondary)
								.frame(width: 28, height: 36, alignment: .center)
								.contentShape(Rectangle())
						}
						.buttonStyle(.borderless)
						.accessibilityLabel("清除")
					}
				}
				.frame(minHeight: 44)
			} footer: {
				Text("目前值：\(initialValue.isEmpty ? "（空白）" : initialValue)。儲存後回到工作區，開始簽名時套用。")
			}

			if text != initialValue {
				Section {
					Button {
						text = initialValue
					} label: {
						Label("還原為目前值", systemImage: "arrow.counterclockwise")
					}
				}
			}
		}
		.labelStyle(NBAlignedLabelStyle())
		.safeAreaInset(edge: .bottom) {
			Button {
				_save()
			} label: {
				Text("儲存")
					.font(.headline)
					.frame(maxWidth: .infinity, alignment: .center)
					.frame(height: 52)
					.foregroundStyle(.white)
					.background(
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.fill(Color.accentColor)
					)
					.opacity(saveButtonDisabled ? 0.45 : 1)
			}
			.buttonStyle(.plain)
			.disabled(saveButtonDisabled)
			.padding(.horizontal, 16)
			.padding(.top, 10)
			.padding(.bottom, 8)
			.background(.bar)
		}
		.toolbar {
			NBToolbarButton(
				"儲存",
				style: .text,
				placement: .topBarTrailing,
				isDisabled: saveButtonDisabled
			) {
				_save()
			}
		}
		.onAppear {
			text = initialValue
			_isFocused = true
		}
	}

	private func _save() {
		guard !saveButtonDisabled else { return }
		bindingValue = text
		dismiss()
	}
}
