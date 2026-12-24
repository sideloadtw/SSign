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

// MARK: - 安裝流程控制器
@MainActor
final class NodeInstallController: ObservableObject {
	enum Phase: Equatable {
		case idle
		case packaging
		case uploading(InstallNode)
		case opening(InstallNode)
		case opened(InstallNode)
		case failed(message: String, node: InstallNode)

		var isBusy: Bool {
			switch self {
			case .packaging, .uploading, .opening: return true
			case .idle, .opened, .failed: return false
			}
		}
	}

	@Published private(set) var phase: Phase = .idle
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
		case .uploading(let node): return "上傳到\(node.displayName)中…"
		case .opening(let node): return "開啟安裝（\(node.displayName)）…"
		case .opened: return "已開啟安裝，請在系統彈窗點「安裝」"
		case .failed(let message, _): return message
		}
	}

	/// 直接安裝：node 為 nil 時依設定解析（自動選最快／手動選擇）
	func install(node forcedNode: InstallNode? = nil) async {
		guard !phase.isBusy, let app else { return }
		let node = forcedNode ?? await InstallNodeManager.resolveInstallNode()

		// 本機伺服器隨 App 被取代而消失，不能用來更新 SSign 自己；
		// 新加坡節點在伺服器端，沒這個問題。
		if node == .local, app.identifier == Bundle.main.bundleIdentifier {
			phase = .failed(
				message: "不能用本機安裝更新 SSign 自己，請換新加坡節點重試。",
				node: node
			)
			return
		}
		if node == .singapore, InstallNodeSettings.token.isEmpty {
			phase = .failed(
				message: "尚未設定節點 Token，請到「設定 → 安裝節點」填寫，或換本機安裝。",
				node: node
			)
			return
		}

		do {
			let packageURL = try await _packageIfNeeded(app: app)
			switch node {
			case .singapore:
				phase = .uploading(node)
				guard let nodeURL = InstallNodeSettings.nodeBaseURL else {
					throw InstallNodeError.invalidNodeURL
				}
				let manifestURL = try await InstallNodeManager.upload(
					ipaURL: packageURL,
					bundleId: app.identifier ?? "",
					version: app.version ?? "",
					title: app.name ?? "App",
					to: nodeURL
				)
				guard let itmsURL = InstallNodeManager.itmsServicesURL(manifestURL: manifestURL) else {
					throw InstallNodeError.badResponse("無法組裝 itms-services 連結")
				}
				phase = .opening(node)
				_ = await UIApplication.shared.open(itmsURL)
			case .local:
				phase = .opening(node)
				// Feather 舊設定 serverMethod=1 走 http+網頁，itms-services
				// 要求 https manifest；該設定入口已移除，強制遷移回 https。
				UserDefaults.standard.set(0, forKey: "Feather.serverMethod")
				let installer = try ServerInstaller(app: app, viewModel: viewModel)
				installer.packageUrl = packageURL
				_localInstaller = installer
				Self._retainedLocalInstall = self
				#if !targetEnvironment(macCatalyst)
				BackgroundAudioManager.shared.start()
				#endif
				guard let itmsURL = URL(string: installer.iTunesLink) else {
					throw InstallNodeError.badResponse("無法組裝本機安裝連結")
				}
				_ = await UIApplication.shared.open(itmsURL)
			}
			phase = .opened(node)
			AppLog.write("已開啟安裝：\(app.name ?? "App")（\(node.displayName)）", category: "安裝")
		} catch {
			let message = (error as? LocalizedError)?.errorDescription
				?? "安裝失敗：\(error.localizedDescription)"
			phase = .failed(message: message, node: node)
			AppLog.write("安裝失敗：\(app.name ?? "App")（\(node.displayName)）；\(message)", category: "安裝")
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
			return _packageURL
		}
		phase = .packaging
		let viewModel = self.viewModel
		do {
			let packageURL = try await Task.detached {
				let handler = ArchiveHandler(app: app, viewModel: viewModel)
				try await handler.move()
				return try await handler.archive()
			}.value
			_packageURL = packageURL
			return packageURL
		} catch {
			throw InstallNodeError.packagingFailed(error.localizedDescription)
		}
	}
}

// MARK: - View
/// Library／快捷安裝的安裝入口：開啟即直接安裝，僅顯示狀態與失敗重試。
struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss

	@AppStorage("Feather.useShareSheetForArchiving") private var _useShareSheet: Bool = false
	@StateObject private var _controller: NodeInstallController
	@State private var _started = false

	var app: AppInfoPresentable
	var isSharing: Bool

	init(app: AppInfoPresentable, isSharing: Bool = false) {
		self.app = app
		self.isSharing = isSharing
		self._controller = StateObject(wrappedValue: NodeInstallController(app: app))
	}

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
		} else if case .opened = _controller.phase {
			Label(_controller.statusText, systemImage: "checkmark.circle.fill")
				.font(.subheadline)
				.foregroundStyle(.green)
				.multilineTextAlignment(.center)
		} else {
			HStack(spacing: 8) {
				ProgressView()
				Text(_controller.statusText)
					.font(.subheadline)
					.foregroundStyle(.secondary)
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
		} else if case .opened = _controller.phase {
			Button("開啟 App") {
				UIApplication.openApp(with: app.identifier ?? "")
			}
			.buttonStyle(.bordered)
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
