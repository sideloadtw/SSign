//
//  InstallPreviewView.swift
//  SSign
//
//  SSign v1.4：LCSign 式直接安裝。開啟即依選定節點安裝（本機／新加坡），
//  不再有 Feather 的「就緒」卡片等使用者再按一次；失敗顯示繁中原因，
//  可換另一個節點重試。NodeInstallController 同時供 SigningProgressView
//  簽名完成後直接安裝共用。
//

import SwiftUI
import Combine
import OSLog
import IDeviceSwift
import Network

// MARK: - 安裝流程控制器
@MainActor
final class NodeInstallController: ObservableObject {
	enum Phase: Equatable {
		case idle
		case packaging
		case uploading(InstallNode)
		case opening(InstallNode)
		/// 上傳完成、安裝連結就緒：等使用者按「點此安裝」手勢觸發
		/// （自動開啟即使回傳 true，系統彈窗也可能沒跳，按鈕必須保留）
		case readyToInstall(InstallNode)
		case opened(InstallNode)
		case failed(message: String, node: InstallNode)

		var isBusy: Bool {
			switch self {
			case .packaging, .uploading, .opening: return true
			case .idle, .readyToInstall, .opened, .failed: return false
			}
		}
	}

	@Published private(set) var phase: Phase = .idle
	/// 節點上傳進度 0...1（非上傳中為 nil）
	@Published private(set) var uploadProgress: Double?
	/// 「83/198 MB」
	@Published private(set) var uploadBytesText: String?
	/// 就緒的 itms-services 連結：「點此安裝」按鈕手勢觸發用，不需重新上傳
	@Published private(set) var pendingInstallURL: URL?
	@Published private(set) var pendingInstallNode: InstallNode?
	/// Safari 跳轉頁備援（僅新加坡節點；直接安裝沒跳彈窗時用）
	@Published private(set) var pendingFallbackURL: URL?
	/// 日誌回呼（SigningProgressView 接到即時日誌；每 10% 記一筆）
	var onLog: ((String) -> Void)?
	private var _lastLoggedDecile = -1
	/// 上傳速度（bytes/sec，EMA 平滑；顯示於 uploadBytesText 的 MB/s）
	private var _uploadSpeedEMA: Double?
	private var _lastSpeedSampleDate: Date?
	private var _lastSpeedSampleSent: Int64 = 0
	private var _lastProgressUIUpdate: Date?
	/// 要安裝的 App；SigningProgressView 在簽名完成後才設定
	var app: AppInfoPresentable?

	/// ArchiveHandler／ServerInstaller 需要的狀態物件（打包進度由此讀）
	let viewModel = InstallerStatusViewModel(isIdevice: false)

	private var _packageURL: URL?
	private var _localInstaller: ServerInstaller?
	private var _cancellable: AnyCancellable?

	/// 本機安裝需伺服器在安裝下載期間存活；UI 關閉後仍保留最近一次的
	/// 控制器（下一次本機安裝時取代），避免關掉頁面就斷了下載。
	private static var _retainedLocalInstall: NodeInstallController?

	init(app: AppInfoPresentable? = nil) {
		self.app = app
		// App 被結束期間背景上傳完成：回前景接續開啟安裝
		NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
		) { [weak self] _ in
			Task { @MainActor in self?._resumePendingInstall() }
		}
		Task { @MainActor in self._resumePendingInstall() }
		_cancellable = viewModel.objectWillChange.sink { [weak self] _ in
			self?.objectWillChange.send()
		}
	}

	var statusText: String {
		switch phase {
		case .idle: return "準備安裝…"
		case .packaging:
			let percent = Int(viewModel.packageProgress * 100)
			return percent > 0 ? "打包 IPA 中… \(percent)%" : "打包 IPA 中…"
		case .uploading(let node):
			if let uploadProgress, let uploadBytesText {
				return "上傳到\(node.displayName)中… \(Int(uploadProgress * 100))%（\(uploadBytesText)）"
			}
			return "上傳到\(node.displayName)中…"
		case .opening(let node): return "開啟安裝（\(node.displayName)）…"
		case .readyToInstall: return "上傳完成，請點下方「點此安裝」跳出系統安裝彈窗"
		case .opened: return "已開啟安裝，請在系統彈窗點「安裝」；沒跳出就再點「點此安裝」"
		case .failed(let message, _): return message
		}
	}

	/// 直接安裝：node 為 nil 時依設定解析（自動選最快／手動選擇）
	func install(node forcedNode: InstallNode? = nil) async {
		guard !phase.isBusy, let app else { return }
		let isSelfUpdate = app.identifier == Bundle.main.bundleIdentifier
		let node: InstallNode
		if let forcedNode {
			node = forcedNode
		} else if isSelfUpdate {
			// 更新 SSign 自己一律走新加坡節點（本機伺服器會隨 App 被取代而消失），
			// 不受自動選節點／手動選本機影響；新加坡路徑不擋同 Bundle ID。
			node = .r2
		} else {
			node = await InstallNodeManager.resolveInstallNode()
		}

		// 本機伺服器隨 App 被取代而消失，不能用來更新 SSign 自己；
		// 新加坡節點在伺服器端，沒這個問題。
		if node == .local, isSelfUpdate {
			phase = .failed(
				message: "不能用本機安裝更新 SSign 自己，請換新加坡節點重試。",
				node: node
			)
			return
		}
		if node != .local, InstallNodeSettings.token.isEmpty {
			phase = .failed(
				message: "尚未設定節點 Token，請到「設定 → 安裝節點」填寫，或換本機安裝。",
				node: node
			)
			return
		}

		pendingInstallURL = nil
		pendingInstallNode = nil
		pendingFallbackURL = nil
		do {
			let packageURL = try await _packageIfNeeded(app: app)
			switch node {
			case .r2, .singapore:
				phase = .uploading(node)
				uploadProgress = 0
				uploadBytesText = nil
				_lastLoggedDecile = -1
				_resetUploadSpeed()
				guard let nodeURL = InstallNodeSettings.nodeBaseURL else {
					throw InstallNodeError.invalidNodeURL
				}
				let manifestURL = node == .r2
					? try await InstallNodeManager.uploadR2(
						ipaURL: packageURL, bundleId: app.identifier ?? "",
						version: app.version ?? "", title: app.name ?? "App",
						to: nodeURL,
						onProgress: { [weak self] sent, total in
							Task { @MainActor in self?._updateUploadProgress(sent: sent, total: total) }
						}
					)
					: try await InstallNodeManager.upload(
					ipaURL: packageURL,
					bundleId: app.identifier ?? "",
					version: app.version ?? "",
					title: app.name ?? "App",
					to: nodeURL,
					onProgress: { [weak self] sent, total in
						Task { @MainActor in self?._updateUploadProgress(sent: sent, total: total) }
					},
					onRetry: { [weak self] attempt, maxAttempts in
						Task { @MainActor in
							guard let self else { return }
							self.uploadProgress = 0
							self.uploadBytesText = nil
							self._lastLoggedDecile = -1
							self._resetUploadSpeed()
							let line = "上傳失敗，自動重試第 \(attempt) 次（共 \(maxAttempts) 次）…"
							self.onLog?(line)
							AppLog.write(line, category: "安裝")
						}
					}
				)
				uploadProgress = nil
				uploadBytesText = nil
				guard let itmsURL = InstallNodeManager.itmsServicesURL(manifestURL: manifestURL) else {
					throw InstallNodeError.badResponse("無法組裝 itms-services 連結")
				}
				pendingInstallURL = itmsURL
				pendingFallbackURL = InstallNodeManager.installPageURL(manifestURL: manifestURL)
				pendingInstallNode = node
				await _attemptOpenInstall(node: node, automatic: true)
			case .local:
				phase = .opening(node)
				// SSign v1.5.5 Semi Local（Feather 實測可過的路線）：
				// serverMethod=1 本機 HTTP 伺服器供應 IPA（零上傳），
				// ipFix=true 只用 localhost（同 Feather 設定截圖），
				// manifest 由新加坡節點 genPlist 以 HTTPS 產生。
				// Fully Local 的 backloop TLS 憑證在 iOS 27 已不可用，
				// 不再走那條。設定必須在 ServerInstaller init 前寫入，
				// setupApp/sni 讀的是當下 UserDefaults。
				UserDefaults.standard.set(1, forKey: "Feather.serverMethod")
				UserDefaults.standard.set(true, forKey: "Feather.ipFix")
				let installer = try ServerInstaller(app: app, viewModel: viewModel)
				installer.packageUrl = packageURL
				_localInstaller = installer
				Self._retainedLocalInstall = self
				#if !targetEnvironment(macCatalyst)
				BackgroundAudioManager.shared.start()
				#endif
				// 等本機 HTTP 伺服器真的開始監聽再開 itms-services，
				// 太早開 iOS 抓不到 IPA 就不會跳彈窗。
				guard await Self._waitForLocalServer(port: installer.port) else {
					throw InstallNodeError.badResponse("本機安裝伺服器啟動失敗，請再試一次或換 R2 節點安裝")
				}
				// 直接 open itms-services（url=新加坡 genPlist，整條編碼），
				// 不跳 Safari 頁面；Safari 本機頁只留作手動備援。
				guard installer.semiLocalManifestURL != nil,
				      let itmsURL = URL(string: installer.iTunesLinkExternal) else {
					throw InstallNodeError.badResponse("無法組裝本機安裝連結")
				}
				pendingInstallURL = itmsURL
				pendingFallbackURL = installer.pageEndpoint
				pendingInstallNode = node
				let line = "Semi Local 直接安裝：payload=\(installer.payloadEndpoint.absoluteString)"
				onLog?(line)
				AppLog.write(line, category: "安裝")
				await _attemptOpenInstall(node: node, automatic: true)
			}
			AppLog.write("安裝連結就緒：\(app.name ?? "App")（\(node.displayName)）", category: "安裝")
		} catch {
			uploadProgress = nil
			uploadBytesText = nil
			let message = (error as? LocalizedError)?.errorDescription
				?? "安裝失敗：\(error.localizedDescription)"
			phase = .failed(message: message, node: node)
			AppLog.write("安裝失敗：\(app.name ?? "App")（\(node.displayName)）；\(message)", category: "安裝")
		}
	}

	/// 「點此安裝」按鈕 action 內呼叫：使用者手勢觸發開啟安裝連結，
	/// 不重新上傳。自動開啟沒跳彈窗時靠這個。
	func openPendingInstall() {
		guard let node = pendingInstallNode, pendingInstallURL != nil else { return }
		Task { @MainActor in
			await _attemptOpenInstall(node: node, automatic: false)
		}
	}

	/// 備援：直接安裝沒跳彈窗時，改開 Safari 跳轉頁再跳 itms
	func openFallbackInstall() {
		guard let node = pendingInstallNode, let fallbackURL = pendingFallbackURL else { return }
		Task { @MainActor in
			await _attemptOpenInstall(url: fallbackURL, node: node, automatic: false, viaSafari: true)
		}
	}

	/// 主執行緒開啟 itms-services 並記錄回傳值。自動開啟（上傳完成／
	/// 背景 session 回呼）常被系統擋或回傳 true 卻沒彈窗，所以不論
	/// 成敗都停在 readyToInstall 保留「點此安裝」按鈕；只有使用者
	/// 手勢觸發成功才進 opened（按鈕仍保留可再點）。
	private func _attemptOpenInstall(node: InstallNode, automatic: Bool) async {
		guard let itmsURL = pendingInstallURL else { return }
		await _attemptOpenInstall(url: itmsURL, node: node, automatic: automatic, viaSafari: false)
	}

	private func _attemptOpenInstall(url: URL, node: InstallNode, automatic: Bool, viaSafari: Bool) async {
		phase = .opening(node)
		let canOpen = UIApplication.shared.canOpenURL(url)
		let opened = await UIApplication.shared.open(url, options: [:])
		let line = "開啟安裝連結（\(automatic ? "自動" : "手動")\(viaSafari ? "，Safari 備援" : "")，\(node.displayName)）canOpenURL：\(canOpen)，回傳：\(opened)\n\(url.absoluteString)"
		onLog?(line)
		AppLog.write(line, category: "安裝")
		phase = (!automatic && opened) ? .opened(node) : .readyToInstall(node)
	}

	/// 背景上傳在 App 被結束期間完成時，回前景接續開啟安裝彈窗
	private func _resumePendingInstall() {
		guard !phase.isBusy,
		      let manifestURL = BackgroundUploadManager.consumePendingManifestURL(),
		      let itmsURL = InstallNodeManager.itmsServicesURL(manifestURL: manifestURL)
		else { return }
		pendingInstallURL = itmsURL
		pendingFallbackURL = InstallNodeManager.installPageURL(manifestURL: manifestURL)
		pendingInstallNode = .singapore
		Task { @MainActor in
			await _attemptOpenInstall(node: .singapore, automatic: true)
		}
	}

	private func _resetUploadSpeed() {
		_uploadSpeedEMA = nil
		_lastSpeedSampleDate = nil
		_lastSpeedSampleSent = 0
		_lastProgressUIUpdate = nil
	}

	/// 上傳進度更新：百分比變化或每 0.5 秒刷新 UI（含 MB/s）；每跨 10% 記一筆日誌
	private func _updateUploadProgress(sent: Int64, total: Int64) {
		guard total > 0 else { return }
		let now = Date()
		// 進度倒退 = 退回備援／重試重新開始，速度重新計算
		if sent < _lastSpeedSampleSent { _resetUploadSpeed() }
		if let lastDate = _lastSpeedSampleDate {
			let elapsed = now.timeIntervalSince(lastDate)
			if elapsed >= 0.5 {
				let rate = Double(sent - _lastSpeedSampleSent) / elapsed
				_uploadSpeedEMA = _uploadSpeedEMA.map { $0 * 0.7 + rate * 0.3 } ?? rate
				_lastSpeedSampleDate = now
				_lastSpeedSampleSent = sent
			}
		} else {
			_lastSpeedSampleDate = now
			_lastSpeedSampleSent = sent
		}
		let fraction = min(1, Double(sent) / Double(total))
		let percent = Int(fraction * 100)
		let percentChanged = uploadProgress.map({ Int($0 * 100) }) != percent
		let uiDue = _lastProgressUIUpdate.map { now.timeIntervalSince($0) >= 0.5 } ?? true
		if percentChanged || uiDue {
			uploadProgress = fraction
			_lastProgressUIUpdate = now
			let mb = { (bytes: Int64) in String(format: "%.0f", Double(bytes) / 1_048_576) }
			var text = "\(mb(sent))/\(mb(total)) MB"
			if let speed = _uploadSpeedEMA, speed > 0 {
				text += String(format: " · %.1f MB/s", speed / 1_048_576)
			}
			uploadBytesText = text
		}
		let decile = percent / 10
		if decile > _lastLoggedDecile {
			_lastLoggedDecile = decile
			let line = "上傳進度 \(percent)%（\(uploadBytesText ?? "")）"
			onLog?(line)
			AppLog.write(line, category: "安裝")
		}
	}

	/// 等本機伺服器埠開始接受連線（最多約 5 秒），就緒回 true
	private static func _waitForLocalServer(port: Int) async -> Bool {
		for _ in 0..<25 {
			if await _canConnect(port: port) { return true }
			try? await Task.sleep(nanoseconds: 200_000_000)
		}
		return false
	}

	private static func _canConnect(port: Int) async -> Bool {
		await withCheckedContinuation { continuation in
			let connection = NWConnection(
				host: "127.0.0.1",
				port: NWEndpoint.Port(rawValue: UInt16(port)) ?? 443,
				using: .tcp
			)
			let resumed = _ResumeOnce()
			connection.stateUpdateHandler = { state in
				switch state {
				case .ready:
					connection.cancel()
					if resumed.claim() { continuation.resume(returning: true) }
				case .failed, .cancelled:
					if resumed.claim() { continuation.resume(returning: false) }
				default:
					break
				}
			}
			connection.start(queue: .global(qos: .utility))
			DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
				connection.cancel()
				if resumed.claim() { continuation.resume(returning: false) }
			}
		}
	}

	/// 失敗後換另一個節點重試（已打包的 IPA 直接重用，不重新打包）
	func retryWithOtherNode() async {
		guard case .failed(_, let node) = phase else { return }
		await install(node: node.other)
	}

	/// 用原節點再試一次
	func retrySameNode() async {
		guard case .failed(_, let node) = phase else { return }
		await install(node: node)
	}

	/// 分享／匯出：打包後移到封存資料夾，回傳檔案 URL（shouldOpen 時已開檔案 App）
	func exportPackage(shouldOpen: Bool) async throws -> URL? {
		guard let app else { return nil }
		let packageURL = try await _packageIfNeeded(app: app)
		let viewModel = self.viewModel
		return try await Task.detached {
			let handler = ArchiveHandler(app: app, viewModel: viewModel)
			return try await handler.moveToArchive(packageURL, shouldOpen: shouldOpen)
		}.value
	}

	// MARK: Private

	private func _packageIfNeeded(app: AppInfoPresentable) async throws -> URL {
		if let _packageURL, FileManager.default.fileExists(atPath: _packageURL.path) {
			onLog?("使用已打包 IPA（\(Self._sizeText(_packageURL))）")
			return _packageURL
		}
		phase = .packaging
		onLog?("打包 IPA 中（壓縮：\(ArchiveHandler.compressionLabel)）…")
		let viewModel = self.viewModel
		do {
			let packageURL = try await Task.detached {
				let handler = ArchiveHandler(app: app, viewModel: viewModel)
				try await handler.move()
				return try await handler.archive()
			}.value
			_packageURL = packageURL
			onLog?(ArchiveHandler.lastPackageSummary ?? "打包完成，IPA 大小 \(Self._sizeText(packageURL))")
			return packageURL
		} catch {
			throw InstallNodeError.packagingFailed(error.localizedDescription)
		}
	}

	private static func _sizeText(_ url: URL) -> String {
		let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
		return String(format: "%.1f MB", Double(size) / 1_048_576)
	}
}

/// continuation 只 resume 一次的守衛
private final class _ResumeOnce: @unchecked Sendable {
	private let _lock = NSLock()
	private var _claimed = false
	func claim() -> Bool {
		_lock.lock()
		defer { _lock.unlock() }
		if _claimed { return false }
		_claimed = true
		return true
	}
}

// MARK: - View
/// Library／快捷安裝的安裝入口：開啟即直接安裝，僅顯示狀態與失敗重試。
struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss

	@AppStorage("Feather.useShareSheetForArchiving") private var _useShareSheet: Bool = false
	@StateObject private var _controller = NodeInstallController()
	@State private var _started = false

	var app: AppInfoPresentable
	var isSharing: Bool = false

	var body: some View {
		VStack(spacing: 14) {
			FRAppIconView(app: app, size: 56)
			VStack(spacing: 3) {
				Text(app.name ?? "App")
					.font(.headline)
				Text("版本 \(app.version ?? "-")")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			_status
			_buttons
		}
		.padding(20)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(UIColor.secondarySystemBackground))
		.task {
			guard !_started else { return }
			_started = true
			_controller.app = app
			if isSharing {
				await _export()
			} else {
				await _controller.install()
			}
		}
	}

	@ViewBuilder
	private var _status: some View {
		if case .failed = _controller.phase {
			Label(_controller.statusText, systemImage: "exclamationmark.triangle.fill")
				.font(.subheadline)
				.foregroundStyle(.red)
				.multilineTextAlignment(.center)
		} else if case .readyToInstall = _controller.phase {
			Label(_controller.statusText, systemImage: "arrow.down.app.fill")
				.font(.subheadline)
				.foregroundStyle(.primary)
				.multilineTextAlignment(.center)
		} else if case .opened = _controller.phase {
			Label(_controller.statusText, systemImage: "checkmark.circle.fill")
				.font(.subheadline)
				.foregroundStyle(.green)
				.multilineTextAlignment(.center)
		} else {
			VStack(spacing: 8) {
				HStack(spacing: 8) {
					ProgressView()
					Text(_controller.statusText)
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
				if let progress = _controller.uploadProgress {
					ProgressView(value: progress)
						.frame(maxWidth: 260)
				}
			}
		}
	}

	@ViewBuilder
	private var _buttons: some View {
		if case .failed(_, let node) = _controller.phase {
			HStack(spacing: 10) {
				Button("用\(node.displayName)再試一次") {
					Task { await _controller.retrySameNode() }
				}
				.buttonStyle(.bordered)
				Button("換\(node.other.displayName)重試") {
					Task { await _controller.retryWithOtherNode() }
				}
				.buttonStyle(.borderedProminent)
			}
		} else if _controller.pendingInstallURL != nil {
			VStack(spacing: 10) {
				Button {
					_controller.openPendingInstall()
				} label: {
					Label("點此安裝", systemImage: "square.and.arrow.down")
						.font(.headline)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 14)
				}
				.buttonStyle(.borderedProminent)
				if _controller.pendingFallbackURL != nil {
					Button("用 Safari 安裝") {
						_controller.openFallbackInstall()
					}
					.buttonStyle(.bordered)
				}
				Button("開啟 App") {
					UIApplication.openApp(with: app.identifier ?? "")
				}
				.buttonStyle(.bordered)
			}
		}
	}

	private func _export() async {
		do {
			let package = try await _controller.exportPackage(shouldOpen: !_useShareSheet)
			if _useShareSheet, let package {
				dismiss()
				UIActivityViewController.show(activityItems: [package])
			} else {
				dismiss()
			}
		} catch {
			UIAlertController.showAlertWithOk(
				title: "匯出失敗",
				message: error.localizedDescription,
				action: { dismiss() }
			)
		}
	}
}
