//
//  AboutView.swift
//  SSign
//

import SwiftUI
import NimbleViews

// MARK: - View
struct AboutView: View {
	// MARK: Body
	var body: some View {
		NBList("關於") {
			Section {
				VStack(spacing: 8) {
					FRAppIconView(size: 72)

					Text("SSign")
						.font(.largeTitle)
						.bold()
						.foregroundStyle(Color.accentColor)

					HStack(spacing: 4) {
						Text("版本")
						Text(Bundle.main.version)
					}
					.font(.footnote)
					.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity)
			.listRowBackground(EmptyView())

			NBSection("說明") {
				Text("SSign 是自用的 iOS 簽名與安裝工具，用自己的證書簽名 IPA 後安裝到裝置上，不對外提供服務。")
					.foregroundStyle(.secondary)
			}

			NBSection("致謝") {
				Text("基於開源專案 Feather（GPL-3.0）修改，感謝原作者與貢獻者。")
					.foregroundStyle(.secondary)
			}
		}
	}
}
