//
//  UpdateChecker.swift
//  SSign
//
//  自動更新（像 LCSign）：啟動時檢查伺服器 update.json，
//  有新版跳「立即更新／稍後」。更新包未簽名，itms-services
//  直接裝不了，所以立即更新改下載 IPA 進未簽名庫（匯入專案），
//  切到專案頁提示簽名安裝；manifest_url 有值（已簽名包）
//  才走 itms-services 直接安裝。
//  更新檔與 update.json 由 Muse 放伺服器：
//  https://sideloadtw.duckdns.org/ssign/update.json
//  格式 { "version": "1.4.7", "ipa_url": "https://…/SSign.ipa",
//         "manifest_url": "https://…/x.plist", "notes": "更新說明" }
//  ipa_url／manifest_url 至少給一個，manifest_url 有值優先。
//

import UIKit

enum UpdateChecker {
	static let updateURL = URL(string: "https://sideloadtw.duckdns.org/ssign/update.json")!

	/// 切到專案頁通知（SSignTabView 接收）
	static let switchToLibraryNotification = Notification.Name("SSign.switchToLibrary")

	private struct _UpdateInfo: Decodable {
		let version: String
		let ipa_url: String?
		let manifest_url: String?
		let notes: String?
	}

	static var currentVersion: String {
		Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
	}

	private static var _didCheckOnLaunch = false
	private static var _isPresenting = false

	/// App 啟動檢查（只跑一次，延遲等畫面就緒；失敗安靜不打擾）
	static func checkOnLaunch() {
		guard !_didCheckOnLaunch else { return }
		_didCheckOnLaunch = true
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
			Task { await _check(manual: false) }
		}
	}

	/// 設定頁手動檢查（無更新／失敗都給回覆）
	static func checkManually() {
		Task { await _check(manual: true) }
	}

	private static func _check(manual: Bool) async {
		do {
			var request = URLRequest(url: updateURL)
			request.cachePolicy = .reloadIgnoringLocalCacheData
			request.timeoutInterval = 15
			let (data, response) = try await URLSession.shared.data(for: request)
			guard
				(response as? HTTPURLResponse)?.statusCode == 200,
				let info = try? JSONDecoder().decode(_UpdateInfo.self, from: data)
			else {
				throw URLError(.badServerResponse)
			}
			// manifest_url 有值才走 itms；否則用 ipa_url 下載匯入
			let manifestURL = _httpsURL(info.manifest_url)
			let ipaURL = _httpsURL(info.ipa_url)
			guard _isNewer(info.version, than: currentVersion) else {
				AppLog.write("檢查更新：已是最新版 v\(currentVersion)", category: "更新")
				if manual {
					await _present(title: "已是最新版", message: "目前版本 v\(currentVersion)，沒有新版。")
				}
				return
			}

			guard manifestURL != nil || ipaURL != nil else {
				throw URLError(.badServerResponse)
			}
			AppLog.write("檢查更新：有新版 v\(info.version)（目前 v\(currentVersion)）", category: "更新")
			var message = "SSign v\(info.version) 已推出（目前 v\(currentVersion)）。"
			if let notes = info.notes, !notes.isEmpty {
				message += "\n\n\(notes)"
			}
			await _present(
				title: "有新版 v\(info.version)",
				message: message,
				updateVersion: info.version,
				updateManifestURL: manifestURL,
				updateIPAURL: ipaURL
			)
		} catch {
			AppLog.write("檢查更新失敗：\(error.localizedDescription)", category: "更新")
			if manual {
				await _present(title: "檢查更新失敗", message: "連不上更新伺服器，請稍後再試。")
			}
		}
	}

	/// 非空且 https 才算有效連結
	private static func _httpsURL(_ string: String?) -> URL? {
		guard
			let string, !string.isEmpty,
			let url = URL(string: string),
			url.scheme?.lowercased() == "https"
		else { return nil }
		return url
	}

	/// 下載未簽名更新包進未簽名庫（與「從 URL 匯入」同一條路，
	/// 完成後出現在專案頁未簽名專案），切到專案頁等下載完成再提示。
	@MainActor
	private static func _downloadUpdate(ipaURL: URL, version: String) {
		NotificationCenter.default.post(name: switchToLibraryNotification, object: nil)
		let id = "FeatherManualDownload_SSignUpdate_\(UUID().uuidString)"
		let download = DownloadManager.shared.startDownload(from: ipaURL, id: id)
		AppLog.write("下載更新包 v\(version)：\(ipaURL.absoluteString)", category: "更新")
		Task { @MainActor in
			// DownloadManager 下載＋匯入完成（或失敗）後會把任務移除，
			// 以此判斷結束；progress 到 1 才算真的下載完成。
			var waited = 0
			while DownloadManager.shared.downloads.contains(where: { $0.id == download.id }),
			      waited < 1200 {
				try? await Task.sleep(nanoseconds: 500_000_000)
				waited += 1
			}
			if download.progress >= 1 {
				AppLog.write("更新包 v\(version) 已下載匯入未簽名庫", category: "更新")
				_present(
					title: "已下載新版 v\(version)",
					message: "已下載新版，請在專案頁簽名安裝。"
				)
			} else {
				AppLog.write("更新包 v\(version) 下載失敗（進度 \(Int(download.progress * 100))%）", category: "更新")
				_present(
					title: "更新下載失敗",
					message: "新版 v\(version) 下載未完成，請檢查網路後到設定頁再檢查更新一次。"
				)
			}
		}
	}

	/// 版本比較：逐段數字比（1.4.10 > 1.4.6），缺段補 0
	private static func _isNewer(_ candidate: String, than current: String) -> Bool {
		let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
		let b = current.split(separator: ".").map { Int($0) ?? 0 }
		for i in 0..<max(a.count, b.count) {
			let x = i < a.count ? a[i] : 0
			let y = i < b.count ? b[i] : 0
			if x != y { return x > y }
		}
		return false
	}

	@MainActor
	private static func _present(
		title: String,
		message: String,
		updateVersion: String? = nil,
		updateManifestURL: URL? = nil,
		updateIPAURL: URL? = nil
	) {
		guard !_isPresenting, let top = _topViewController() else { return }
		_isPresenting = true
		let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
		if updateManifestURL != nil || updateIPAURL != nil {
			alert.addAction(UIAlertAction(title: "立即更新", style: .default) { _ in
				_isPresenting = false
				if let manifestURL = updateManifestURL {
					// 已簽名包：itms-services 直接安裝
					guard let itmsURL = InstallNodeManager.itmsServicesURL(manifestURL: manifestURL) else {
						AppLog.write("更新安裝連結組裝失敗", category: "更新")
						return
					}
					AppLog.write("開啟更新安裝連結（canOpenURL：\(UIApplication.shared.canOpenURL(itmsURL))）：\(itmsURL.absoluteString)", category: "更新")
					UIApplication.shared.open(itmsURL, options: [:]) { opened in
						AppLog.write("開啟更新安裝連結回傳：\(opened)", category: "更新")
					}
				} else if let ipaURL = updateIPAURL {
					// 未簽名包：下載進未簽名庫，專案頁簽名安裝
					let version = updateVersion ?? ""
					Task { @MainActor in
						_downloadUpdate(ipaURL: ipaURL, version: version)
					}
				}
			})
			alert.addAction(UIAlertAction(title: "稍後", style: .cancel) { _ in
				_isPresenting = false
			})
		} else {
			alert.addAction(UIAlertAction(title: "好", style: .default) { _ in
				_isPresenting = false
			})
		}
		top.present(alert, animated: true)
	}

	@MainActor
	private static func _topViewController() -> UIViewController? {
		let scene = UIApplication.shared.connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.first { $0.activationState == .foregroundActive }
			?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
		guard var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
			?? scene?.windows.first?.rootViewController
		else { return nil }
		while let presented = top.presentedViewController {
			top = presented
		}
		return top
	}
}
