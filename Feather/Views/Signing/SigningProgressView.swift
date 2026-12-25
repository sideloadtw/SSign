//
//  SigningProgressView.swift
//  SSign — LCSign 式簽名進度：即時日誌＋完成後直接節點安裝/分享
//
//  SSign v1.4：按「安裝」直接走選定節點（本機／新加坡，自動選最快）
//  上傳並開啟 itms-services，不再跳 InstallPreview「就緒」卡片；
//  失敗顯示繁中原因並可換另一個節點重試。
//

import SwiftUI

struct SigningLogEntry: Identifiable {
	let id = UUID()
	let time: Date
	let message: String
}

struct SigningProgressView: View {
	var appName: String
	/// 簽名後的 Bundle ID，用來從已簽名清單找出剛簽好的 App
	var expectedBundleId: String?
	@Binding var entries: [SigningLogEntry]
	@Binding var isFinished: Bool
	@Binding var errorMessage: String?
	var onShare: () -> Void
	var onClose: () -> Void

	// 剛簽好的 App（與 LibraryView 以最新已簽名 App 開安裝頁同一假設，
	// 再以 Bundle ID 對齊避免抓錯）
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>

	@StateObject private var _installer = NodeInstallController()
	@AppStorage(InstallNodeSettings.autoInstallKey) private var _autoInstall: Bool = true
	@State private var _autoInstallStarted = false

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
					_installStatus
					_actionButtons
				}
			}
			.padding(20)
		}
		.interactiveDismissDisabled(!isFinished || _installer.phase.isBusy)
		.onChange(of: isFinished) { finished in
			if finished { _autoInstallIfNeeded() }
		}
		.task {
			_installer.onLog = { message in
				Task { @MainActor in _log(message) }
			}
			// 頁面開啟時已完成（例如重新進入）也要觸發自動安裝
			if isFinished { _autoInstallIfNeeded() }
		}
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

	/// 安裝狀態列：上傳中／開啟安裝／已開啟／失敗原因
	@ViewBuilder
	private var _installStatus: some View {
		switch _installer.phase {
		case .idle:
			EmptyView()
		case .packaging, .uploading, .opening:
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 10) {
					ProgressView()
						.tint(SSignTheme.accent)
					Text(_installer.statusText)
						.font(.subheadline)
						.foregroundStyle(SSignTheme.text)
					Spacer()
				}
				if let progress = _installer.uploadProgress {
					ProgressView(value: progress)
						.tint(SSignTheme.accent)
				}
			}
			.padding(14)
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 14))
			.overlay {
				RoundedRectangle(cornerRadius: 14)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
			}
		case .readyToInstall, .opened:
			VStack(alignment: .leading, spacing: 10) {
				Label(_installer.statusText, systemImage: "checkmark.circle.fill")
					.font(.subheadline)
					.foregroundStyle(.green)
					.frame(maxWidth: .infinity, alignment: .leading)
				// 自動開啟常沒跳彈窗：大顆按鈕讓使用者手勢觸發，不重新上傳
				Button {
					_log("手動點此安裝")
					_installer.openPendingInstall()
				} label: {
					Label("點此安裝", systemImage: "square.and.arrow.down")
						.font(.headline)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 14)
						.foregroundStyle(SSignTheme.onAccent)
						.background(SSignTheme.accentGradient, in: Capsule())
						.shadow(color: SSignTheme.accent.opacity(0.5), radius: 14, y: 5)
				}
				.buttonStyle(.plain)
				if _installer.pendingFallbackURL != nil {
					Button {
						_log("用 Safari 安裝（備援）")
						_installer.openFallbackInstall()
					} label: {
						Label("用 Safari 安裝", systemImage: "safari")
							.font(.subheadline)
							.frame(maxWidth: .infinity)
							.padding(.vertical, 10)
							.foregroundStyle(SSignTheme.text)
							.background(SSignTheme.card, in: Capsule())
							.overlay { Capsule().strokeBorder(SSignTheme.border, lineWidth: 1) }
					}
					.buttonStyle(.plain)
				}
			}
			.padding(14)
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 14))
			.overlay {
				RoundedRectangle(cornerRadius: 14)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
			}
		case .failed(let message, let node):
			VStack(alignment: .leading, spacing: 10) {
				Label(message, systemImage: "exclamationmark.triangle.fill")
					.font(.subheadline)
					.foregroundStyle(.red)
					.frame(maxWidth: .infinity, alignment: .leading)
				Button {
					_log("用\(node.displayName)重試安裝")
					Task { await _installer.retrySameNode() }
				} label: {
					Label("重試上傳", systemImage: "arrow.clockwise")
						.font(.subheadline.bold())
				}
				.buttonStyle(.bordered)
			}
			.padding(14)
			.background(SSignTheme.card, in: RoundedRectangle(cornerRadius: 14))
			.overlay {
				RoundedRectangle(cornerRadius: 14)
					.strokeBorder(SSignTheme.border, lineWidth: 1)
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
			.disabled(_installer.phase.isBusy)
			.opacity(_installer.phase.isBusy ? 0.5 : 1)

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
				.disabled(_installer.phase.isBusy)
				.opacity(_installer.phase.isBusy ? 0.5 : 1)

				_installButton
			}
		}
	}

	/// 安裝按鈕依狀態變形：安裝 → 安裝中… → 換節點重試／已開啟安裝
	@ViewBuilder
	private var _installButton: some View {
		switch _installer.phase {
		case .failed(_, let node):
			Button {
				_log("換\(node.other.displayName)重試安裝")
				Task { await _installer.retryWithOtherNode() }
			} label: {
				Label("換\(node.other.displayName)重試", systemImage: "arrow.triangle.2.circlepath")
					.font(.headline)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 14)
					.foregroundStyle(SSignTheme.onAccent)
					.background(SSignTheme.accentGradient, in: Capsule())
					.shadow(color: SSignTheme.accent.opacity(0.5), radius: 14, y: 5)
			}
			.buttonStyle(.plain)
		case .readyToInstall, .opened:
			Button {
				_log("手動點此安裝")
				_installer.openPendingInstall()
			} label: {
				Label("點此安裝", systemImage: "square.and.arrow.down")
					.font(.headline)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 14)
					.foregroundStyle(SSignTheme.text)
					.background(SSignTheme.card, in: Capsule())
					.overlay { Capsule().strokeBorder(SSignTheme.border, lineWidth: 1) }
			}
			.buttonStyle(.plain)
		case .packaging, .uploading, .opening:
			Label("安裝中…", systemImage: "square.and.arrow.down")
				.font(.headline)
				.frame(maxWidth: .infinity)
				.padding(.vertical, 14)
				.foregroundStyle(SSignTheme.onAccent.opacity(0.7))
				.background(SSignTheme.accentGradient, in: Capsule())
				.opacity(0.6)
		case .idle:
			Button(action: _startInstall) {
				Label("安裝", systemImage: "square.and.arrow.down")
					.font(.headline)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 14)
					.foregroundStyle(SSignTheme.onAccent)
					.background(SSignTheme.accentGradient, in: Capsule())
					.shadow(color: SSignTheme.accent.opacity(0.5), radius: 14, y: 5)
			}
			.buttonStyle(.plain)
		}
	}

	/// 簽名完成後自動安裝（設定預設開）：不用再按安裝鈕；
	/// 關閉時維持顯示安裝鈕等使用者按。簽名失敗不自動安裝。
	private func _autoInstallIfNeeded() {
		guard _autoInstall, errorMessage == nil, !_autoInstallStarted,
		      _installer.phase == .idle else { return }
		_autoInstallStarted = true
		Task {
			// 已簽名清單（Core Data）可能晚一步才刷新，等它出現再安裝
			for _ in 0..<20 {
				if _signedApps.first(where: { $0.identifier == expectedBundleId }) != nil
					|| _signedApps.first != nil {
					break
				}
				try? await Task.sleep(nanoseconds: 500_000_000)
			}
			_log("簽名完成，自動開始安裝")
			_startInstall()
		}
	}

	private func _startInstall() {
		// 找出剛簽好的 App：先以 Bundle ID 對齊最新一筆，找不到退回最新一筆
		let signedApp = _signedApps.first { $0.identifier == expectedBundleId }
			?? _signedApps.first
		guard let signedApp else {
			_log("找不到已簽名的 App，無法安裝")
			return
		}
		_installer.app = signedApp
		_log("開始安裝：\(appName)")
		AppLog.write("觸發安裝：\(appName)", category: "安裝")
		Task { await _installer.install() }
	}

	private func _log(_ message: String) {
		entries.append(SigningLogEntry(time: Date(), message: message))
	}
}
