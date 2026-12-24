//
//  SigningProgressView.swift
//  SSign — LCSign 式簽名進度：即時日誌＋完成後安裝/分享
//

import SwiftUI

struct SigningLogEntry: Identifiable {
	let id = UUID()
	let time: Date
	let message: String
}

struct SigningProgressView: View {
	var appName: String
	@Binding var entries: [SigningLogEntry]
	@Binding var isFinished: Bool
	@Binding var errorMessage: String?
	var onInstall: () -> Void
	var onShare: () -> Void
	var onClose: () -> Void

	private static let _timeFormatter: DateFormatter = {
		let f = DateFormatter()
		f.dateFormat = "HH:mm:ss.SSS"
		return f
	}()

	var body: some View {
		ZStack {
			SSignTheme.background.ignoresSafeArea()
			VStack(spacing: 16) {
				_header
				_logList
				if isFinished {
					_actionButtons
				}
			}
			.padding(20)
		}
		.preferredColorScheme(.dark)
		.interactiveDismissDisabled(!isFinished)
	}

	private var _header: some View {
		VStack(spacing: 10) {
			HStack(spacing: 12) {
				if errorMessage != nil {
					Image(systemName: "xmark.circle.fill")
						.font(.system(size: 34))
						.foregroundStyle(.red)
				} else if isFinished {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 34))
						.foregroundStyle(.green)
				} else {
					ProgressView()
						.controlSize(.large)
						.tint(SSignTheme.accent)
				}
				VStack(alignment: .leading, spacing: 2) {
					Text(errorMessage != nil ? "簽名失敗" : (isFinished ? "簽名完成" : "簽名中…"))
						.font(.title3.bold())
						.foregroundStyle(SSignTheme.text)
					Text(appName)
						.font(.subheadline)
						.foregroundStyle(SSignTheme.secondaryText)
				}
				Spacer()
			}
			ProgressView(value: isFinished ? 1.0 : min(0.9, Double(entries.count) / 8.0))
				.tint(errorMessage != nil ? .red : SSignTheme.accent)
		}
	}

	private var _logList: some View {
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 6) {
					ForEach(entries) { entry in
						HStack(alignment: .top, spacing: 8) {
							Text(Self._timeFormatter.string(from: entry.time))
								.font(.system(size: 12, design: .monospaced))
								.foregroundStyle(SSignTheme.secondaryText)
							Text(entry.message)
								.font(.system(size: 13, design: .monospaced))
								.foregroundStyle(SSignTheme.text)
							Spacer(minLength: 0)
						}
						.id(entry.id)
					}
					if let errorMessage {
						// SSign: 失敗顯示一律經繁中映射（冪等，已映射過不會重複加工）
						Text(SigningErrorMessages.friendlyMessage(forRawMessage: errorMessage))
							.font(.system(size: 13, design: .monospaced))
							.foregroundStyle(.red)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
				.padding(14)
			}
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 18))
			.overlay {
				RoundedRectangle(cornerRadius: 18)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
			}
			.onChange(of: entries.count) { _ in
				if let last = entries.last {
					withAnimation(.easeOut(duration: 0.25)) {
						proxy.scrollTo(last.id, anchor: .bottom)
					}
				}
			}
		}
	}

	private var _actionButtons: some View {
		HStack(spacing: 12) {
			Button(action: onClose) {
				Text("關閉")
					.font(.headline)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 14)
					.foregroundStyle(SSignTheme.text)
					.background(SSignTheme.card, in: Capsule())
					.overlay { Capsule().strokeBorder(SSignTheme.border, lineWidth: 1) }
			}
			.buttonStyle(.plain)

			if errorMessage == nil {
				Button(action: onShare) {
					Label("分享", systemImage: "square.and.arrow.up")
						.font(.headline)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 14)
						.foregroundStyle(SSignTheme.text)
						.background(SSignTheme.card, in: Capsule())
						.overlay { Capsule().strokeBorder(SSignTheme.border, lineWidth: 1) }
				}
				.buttonStyle(.plain)

				Button(action: onInstall) {
					Label("安裝", systemImage: "square.and.arrow.down")
						.font(.headline)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 14)
						.foregroundStyle(.white)
						.background(SSignTheme.accentGradient, in: Capsule())
						.shadow(color: SSignTheme.accent.opacity(0.5), radius: 14, y: 5)
				}
				.buttonStyle(.plain)
			}
		}
	}
}
