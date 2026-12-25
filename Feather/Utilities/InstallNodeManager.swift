//
//  InstallNodeManager.swift
//  Feather
//
//  SSign v1.4：LCSign 式安裝節點（本機／新加坡）選擇與安裝。
//  GET {node}/health 為健康檢查兼延遲量測；自動模式新加坡通就用新加坡、
//  失敗退本機（resolveInstallNode）。
//
//  節點端規格（新加坡 VM 已架好並實測）：
//    POST {node}/upload
//      header X-SSign-Token: <節點 token>
//      Content-Type: multipart/form-data，欄位：
//        `ipa` = 已簽名 IPA（檔名 app.ipa）
//        `bundleId` / `version` / `title` = App 資訊
//    回傳 JSON：{ "id": "...", "manifest_url": "https://.../x.plist",
//                 "install_url": "itms-services://?action=download-manifest&url=..." }
//    要求：
//      - manifestURL 必須是 HTTPS（itms-services 強制要求，憑證需受 iOS 信任）
//      - manifest.plist 內的 software-package URL 必須 HTTPS，
//        且伺服器需支援 HTTP Range 請求（iOS 分段下載 IPA 用），
//        Content-Type 建議 application/octet-stream 或 application/zip
//      - 上傳端點本身也需 HTTPS（ATS 預設擋明文 HTTP）
//  App 端收到 manifestURL 後開啟：
//    itms-services://?action=download-manifest&url=<manifestURL 百分比編碼>
//  上傳或回傳格式有任何失敗，呼叫端自動退回本機安裝並提示使用者。
//

import Foundation

// MARK: - 節點模型
/// SSign v1.4：LCSign 式節點選擇，目前兩個節點。
enum InstallNode: String, CaseIterable, Identifiable {
	case local
	case singapore

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .local: return "本機安裝"
		case .singapore: return "新加坡節點"
		}
	}

	var subtitle: String {
		switch self {
		case .local: return "裝置內建伺服器"
		case .singapore: return "sideloadtw.duckdns.org"
		}
	}

	/// 失敗時換另一個節點重試用
	var other: InstallNode {
		self == .local ? .singapore : .local
	}
}

// MARK: - 設定鍵
enum InstallNodeSettings {
	static let modeKey = "SSign.installNodeMode"   // 舊版：0 = 本機安裝，1 = 伺服器節點（保留同步相容）
	static let urlKey = "SSign.installNodeURL"     // 節點基底 URL，空字串 = 用預設節點
	static let tokenKey = "SSign.installNodeToken" // 節點 token（X-SSign-Token header）
	static let selectedNodeKey = "SSign.installNodeSelected" // "local" / "singapore"
	static let autoSelectKey = "SSign.installNodeAutoSelect" // 自動選擇最快（預設開）
	static let autoInstallKey = "SSign.autoInstallAfterSigning" // 簽名完成後自動安裝（預設開）
	static let defaultNodeURL = "https://sideloadtw.duckdns.org/ssign-node"

	/// 節點 token（未設定回空字串）
	static var token: String {
		(UserDefaults.standard.string(forKey: tokenKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// 手動選定的節點。未設定過時沿用舊版 modeKey（1 = 新加坡），
	/// 寫入時同步舊 modeKey，讓既有 isEnabled 判斷保持一致。
	static var selectedNode: InstallNode {
		get {
			if let raw = UserDefaults.standard.string(forKey: selectedNodeKey),
			   let node = InstallNode(rawValue: raw) {
				return node
			}
			return UserDefaults.standard.integer(forKey: modeKey) == 1 ? .singapore : .local
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: selectedNodeKey)
			UserDefaults.standard.set(newValue == .singapore ? 1 : 0, forKey: modeKey)
		}
	}

	/// 自動選擇最快可用節點（預設開；使用者關掉後才用手動選擇）
	static var autoSelect: Bool {
		get {
			guard UserDefaults.standard.object(forKey: autoSelectKey) != nil else { return true }
			return UserDefaults.standard.bool(forKey: autoSelectKey)
		}
		set { UserDefaults.standard.set(newValue, forKey: autoSelectKey) }
	}

	/// 簽名完成後自動安裝（預設開；關閉才在日誌頁等使用者按安裝）
	static var autoInstallAfterSigning: Bool {
		get {
			guard UserDefaults.standard.object(forKey: autoInstallKey) != nil else { return true }
			return UserDefaults.standard.bool(forKey: autoInstallKey)
		}
		set { UserDefaults.standard.set(newValue, forKey: autoInstallKey) }
	}

	/// 是否已啟用節點安裝（模式為節點且 URL 非空且合法）
	static var isEnabled: Bool {
		UserDefaults.standard.integer(forKey: modeKey) == 1 && nodeBaseURL != nil
	}

	/// 解析後的節點基底 URL；未設定用預設節點，格式不合法回 nil
	static var nodeBaseURL: URL? {
		var raw = (UserDefaults.standard.string(forKey: urlKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
		if raw.isEmpty { raw = defaultNodeURL }
		guard let url = URL(string: raw), url.host != nil else {
			return nil
		}
		return url
	}
}

// MARK: - 錯誤
enum InstallNodeError: LocalizedError {
	case invalidNodeURL
	case insecureNodeURL
	case uploadFailed(String)
	case uploadTimedOut(responseLost: Bool)
	case badResponse(String)
	case packagingFailed(String)

	var errorDescription: String? {
		switch self {
		case .invalidNodeURL:
			return "安裝節點 URL 不合法"
		case .insecureNodeURL:
			return "安裝節點必須使用 HTTPS"
		case .uploadFailed(let detail):
			return "上傳到安裝節點失敗：\(detail)"
		case .uploadTimedOut(let responseLost):
			return responseLost
				? "上傳已完成，但伺服器回應遺失（可能已收到檔案），自動重試 3 次仍失敗，請手動重試或換本機安裝。"
				: "上傳逾時：60 秒沒有進度，網路可能中斷，自動重試 3 次仍失敗，請手動重試或換本機安裝。"
		case .badResponse(let detail):
			return "安裝節點回傳格式不正確：\(detail)"
		case .packagingFailed(let detail):
			return "打包 IPA 失敗：\(detail)"
		}
	}
}

// MARK: - 上傳
enum InstallNodeManager {
	private struct UploadResponse: Decodable {
		let id: String?
		let manifest_url: String
		let install_url: String?
	}

	/// 上傳已簽名 IPA 到節點，回傳 manifest URL。
	/// - Parameters:
	///   - ipaURL: 已簽名 IPA 的本機檔案 URL
	///   - bundleId/version/title: App 資訊（manifest metadata 用）
	///   - nodeBaseURL: 節點基底 URL（例如 https://sideloadtw.duckdns.org/ssign-node）
	static func upload(
		ipaURL: URL,
		bundleId: String,
		version: String,
		title: String,
		to nodeBaseURL: URL,
		onProgress: (@Sendable (Int64, Int64) -> Void)? = nil,
		onRetry: (@Sendable (Int, Int) -> Void)? = nil
	) async throws -> URL {
		// 逾時／斷線／回應遺失自動重試，最多共 3 次，間隔遞增；
		// 3 次都失敗才把錯誤丟給呼叫端顯示手動重試。
		let maxAttempts = 3
		var lastError: Error?
		for attempt in 1...maxAttempts {
			do {
				return try await _uploadOnce(
					ipaURL: ipaURL, bundleId: bundleId, version: version,
					title: title, to: nodeBaseURL, onProgress: onProgress
				)
			} catch {
				lastError = error
				guard attempt < maxAttempts, _isRetryable(error) else { throw error }
				onRetry?(attempt + 1, maxAttempts)
				let delaySeconds = attempt == 1 ? 3.0 : 8.0
				try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
			}
		}
		throw lastError ?? InstallNodeError.badResponse("節點無回應")
	}

	/// 只有暫時性失敗才自動重試；Token／URL 類錯誤重試也沒用
	private static func _isRetryable(_ error: Error) -> Bool {
		guard let nodeError = error as? InstallNodeError else { return false }
		switch nodeError {
		case .uploadTimedOut, .badResponse:
			return true
		case .uploadFailed(let detail):
			return !detail.contains("Token") && !detail.contains("HTTP 4")
		case .invalidNodeURL, .insecureNodeURL, .packagingFailed:
			return false
		}
	}

	private static func _uploadOnce(
		ipaURL: URL,
		bundleId: String,
		version: String,
		title: String,
		to nodeBaseURL: URL,
		onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
	) async throws -> URL {
		guard nodeBaseURL.host != nil else {
			throw InstallNodeError.invalidNodeURL
		}
		guard nodeBaseURL.scheme?.lowercased() == "https" else {
			throw InstallNodeError.insecureNodeURL
		}

		let uploadURL = nodeBaseURL.appendingPathComponent("upload")
		let boundary = "SSignBoundary-\(UUID().uuidString)"

		// IPA 可能很大，multipart body 先寫到暫存檔再用 upload(fromFile:)，
		// 避免整包讀進記憶體。
		// 背景上傳：body 檔放 Application Support，App 被系統結束後
		// 背景傳輸仍能讀檔續傳；完成後由 _uploadOnce 的 defer 清掉，
		// 被結束的殘檔下次啟動由 BackgroundUploadManager 清理。
		let bodyURL = BackgroundUploadManager.uploadsDirectory
			.appendingPathComponent("SSignNodeUpload-\(UUID().uuidString).multipart")
		defer { try? FileManager.default.removeItem(at: bodyURL) }
		try _writeMultipartBody(ipaURL: ipaURL, bundleId: bundleId, version: version, title: title, boundary: boundary, to: bodyURL)

		var request = URLRequest(url: uploadURL)
		request.httpMethod = "POST"
		request.timeoutInterval = 300 // 背景傳輸可能被系統暫停，閒置逾時放寬；卡住由自動重試接手
		request.setValue(
			"multipart/form-data; boundary=\(boundary)",
			forHTTPHeaderField: "Content-Type"
		)
		let token = InstallNodeSettings.token
		if !token.isEmpty {
			request.setValue(token, forHTTPHeaderField: "X-SSign-Token")
		}

		let runner = BackgroundUploadManager.shared
		let (data, response): (Data, URLResponse)
		do {
			(data, response) = try await runner.upload(request: request, fileURL: bodyURL, onProgress: onProgress)
		} catch let error as URLError {
			let sentComplete = runner.lastSentComplete
			switch error.code {
			case .timedOut:
				throw InstallNodeError.uploadTimedOut(responseLost: sentComplete)
			case .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet:
				if sentComplete {
					throw InstallNodeError.uploadTimedOut(responseLost: true)
				}
				throw InstallNodeError.uploadFailed("網路中斷（\(error.localizedDescription)）")
			default:
				throw InstallNodeError.uploadFailed(error.localizedDescription)
			}
		} catch {
			throw InstallNodeError.uploadFailed(error.localizedDescription)
		}

		if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
			if http.statusCode == 401 || http.statusCode == 403 {
				throw InstallNodeError.uploadFailed("節點拒絕上傳（HTTP \(http.statusCode)），請到「設定 → 安裝節點」檢查 Token 是否正確")
			}
			throw InstallNodeError.uploadFailed("節點回應 HTTP \(http.statusCode)")
		}

		guard
			let decoded = try? JSONDecoder().decode(UploadResponse.self, from: data),
			let manifestURL = URL(string: decoded.manifest_url),
			manifestURL.scheme?.lowercased() == "https"
		else {
			let preview = String(data: data.prefix(200), encoding: .utf8) ?? ""
			throw InstallNodeError.badResponse(preview.isEmpty ? "無 manifest_url" : preview)
		}
		return manifestURL
	}

	/// 量測節點延遲（毫秒）。本機回 0；新加坡打 GET {node}/health 計時，
	/// 連不上或非 2xx 回 nil（視為不可用）。
	static func measureLatency(_ node: InstallNode) async -> Int? {
		switch node {
		case .local:
			return 0
		case .singapore:
			guard let baseURL = InstallNodeSettings.nodeBaseURL else { return nil }
			var request = URLRequest(url: baseURL.appendingPathComponent("health"))
			request.httpMethod = "GET"
			request.timeoutInterval = 5
			request.cachePolicy = .reloadIgnoringLocalCacheData
			let start = Date()
			guard
				let (_, response) = try? await URLSession.shared.data(for: request),
				let http = response as? HTTPURLResponse,
				(200..<300).contains(http.statusCode)
			else {
				return nil
			}
			return max(1, Int(Date().timeIntervalSince(start) * 1000))
		}
	}

	/// 依設定決定實際安裝節點：
	/// - 自動模式（預設）：量測新加坡健康檢查，通就用新加坡（本機伺服器
	///   需 App 保持存活供下載、可靠性較差，故不以 0ms 直接勝出），
	///   失敗退回本機。
	/// - 手動模式：回使用者選定的節點。
	static func resolveInstallNode() async -> InstallNode {
		guard InstallNodeSettings.autoSelect else {
			return InstallNodeSettings.selectedNode
		}
		return await measureLatency(.singapore) != nil ? .singapore : .local
	}

	/// 組 itms-services 安裝連結。
	/// url 值必須全百分比編碼（只留 unreserved 字元）：URLComponents
	/// queryItems 不編碼巢狀 https:// 的 :/，iOS 解析到一半就放棄，
	/// manifest 從未被抓、彈窗不跳（伺服器 log 證實，open 還回 true）。
	/// Safari 中介跳轉頁：App 內直接 open itms-services 被 iOS 擋
	/// （open 回 true、manifest 從未被抓），改開伺服器 install 頁，
	/// 由 Safari 再跳 itms-services 才會出系統安裝彈窗。
	static func installPageURL(manifestURL: URL) -> URL? {
		let id = manifestURL.deletingPathExtension().lastPathComponent
		guard !id.isEmpty else { return nil }
		return URL(string: "https://sideloadtw.duckdns.org/ssign-node/install/\(id)")
	}

	static func itmsServicesURL(manifestURL: URL) -> URL? {
		var unreserved = CharacterSet.alphanumerics
		unreserved.insert(charactersIn: "-._~")
		guard let encoded = manifestURL.absoluteString
			.addingPercentEncoding(withAllowedCharacters: unreserved)
		else { return nil }
		var components = URLComponents()
		components.scheme = "itms-services"
		components.percentEncodedQuery = "action=download-manifest&url=\(encoded)"
		return components.url
	}

	// MARK: Private

	private static func _writeMultipartBody(
		ipaURL: URL,
		bundleId: String,
		version: String,
		title: String,
		boundary: String,
		to bodyURL: URL
	) throws {
		FileManager.default.createFile(atPath: bodyURL.path, contents: nil)
		let writer = try FileHandle(forWritingTo: bodyURL)
		defer { try? writer.close() }

		// 文字欄位：bundleId / version / title
		for (field, value) in [("bundleId", bundleId), ("version", version), ("title", title)] {
			let part = "--\(boundary)\r\n"
				+ "Content-Disposition: form-data; name=\"\(field)\"\r\n\r\n"
				+ "\(value)\r\n"
			try writer.write(contentsOf: Data(part.utf8))
		}

		let header = "--\(boundary)\r\n"
			+ "Content-Disposition: form-data; name=\"ipa\"; filename=\"app.ipa\"\r\n"
			+ "Content-Type: application/octet-stream\r\n\r\n"
		try writer.write(contentsOf: Data(header.utf8))

		let reader = try FileHandle(forReadingFrom: ipaURL)
		defer { try? reader.close() }
		while let chunk = try reader.read(upToCount: 1_048_576), !chunk.isEmpty {
			try writer.write(contentsOf: chunk)
		}

		try writer.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
	}
}

// MARK: - 背景上傳（URLSession background configuration）
/// SSign v1.4.2：節點上傳走背景 session，App 切到背景（甚至被系統
/// 結束）上傳不中斷，完成後回前景接續安裝（Feather/LCSign 行為）。
/// 固定 identifier 單例：系統喚醒 App 處理背景事件時，必須用同一個
/// identifier 重建 session 才能接回未完成任務的 delegate 回呼。
final class BackgroundUploadManager: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate, @unchecked Sendable {
	static let shared = BackgroundUploadManager()
	static let sessionIdentifier = "tw.sideload.SSign.background-upload"
	private static let _pendingManifestKey = "SSign.pendingInstallManifestURL"

	/// 上傳 body 暫存目錄（Application Support，背景傳輸期間不被清掉）
	static var uploadsDirectory: URL {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? FileManager.default.temporaryDirectory
		let dir = base.appendingPathComponent("SSignUploads", isDirectory: true)
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private struct _Pending {
		var continuation: CheckedContinuation<(Data, URLResponse), Error>?
		var onProgress: (@Sendable (Int64, Int64) -> Void)?
		var data = Data()
		var sentBytes: Int64 = 0
		var totalBytes: Int64 = 0
	}

	private let _lock = NSLock()
	private var _pending: [Int: _Pending] = [:]
	private var _backgroundCompletionHandler: (() -> Void)?
	/// 最近一次上傳是否已送完才失敗（回應遺失判斷用）
	private(set) var lastSentComplete = false

	private lazy var _session: URLSession = {
		let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
		config.sessionSendsLaunchEvents = true
		config.isDiscretionary = false
		config.timeoutIntervalForRequest = 300
		config.timeoutIntervalForResource = 7200
		return URLSession(configuration: config, delegate: self, delegateQueue: nil)
	}()

	private override init() {
		super.init()
		_ = _session // 啟動即接回背景任務（系統喚醒時 delegate 才收得到事件）
		_cleanupOrphanBodies()
	}

	/// AppDelegate handleEventsForBackgroundURLSession 轉交的 completion handler；
	/// 所有背景事件處理完（urlSessionDidFinishEvents）才呼叫。
	func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
		_lock.lock(); _backgroundCompletionHandler = handler; _lock.unlock()
		_ = _session
	}

	func upload(
		request: URLRequest,
		fileURL: URL,
		onProgress: (@Sendable (Int64, Int64) -> Void)?
	) async throws -> (Data, URLResponse) {
		try await withCheckedThrowingContinuation { continuation in
			let task = _session.uploadTask(with: request, fromFile: fileURL)
			_lock.lock()
			_pending[task.taskIdentifier] = _Pending(continuation: continuation, onProgress: onProgress)
			lastSentComplete = false
			_lock.unlock()
			task.resume()
		}
	}

	/// App 被結束期間上傳完成、沒人接的 manifest；回前景時取走接續安裝
	static func consumePendingManifestURL() -> URL? {
		guard let raw = UserDefaults.standard.string(forKey: _pendingManifestKey) else { return nil }
		UserDefaults.standard.removeObject(forKey: _pendingManifestKey)
		return URL(string: raw)
	}

	// MARK: URLSession delegate

	func urlSession(
		_ session: URLSession,
		task: URLSessionTask,
		didSendBodyData bytesSent: Int64,
		totalBytesSent: Int64,
		totalBytesExpectedToSend: Int64
	) {
		_lock.lock()
		_pending[task.taskIdentifier]?.sentBytes = totalBytesSent
		_pending[task.taskIdentifier]?.totalBytes = totalBytesExpectedToSend
		let onProgress = _pending[task.taskIdentifier]?.onProgress
		_lock.unlock()
		onProgress?(totalBytesSent, totalBytesExpectedToSend)
	}

	func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
		_lock.lock()
		_pending[dataTask.taskIdentifier]?.data.append(data)
		_lock.unlock()
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		_lock.lock()
		let pending = _pending.removeValue(forKey: task.taskIdentifier)
		if let pending, pending.totalBytes > 0 {
			lastSentComplete = pending.sentBytes >= pending.totalBytes
		}
		_lock.unlock()

		if let continuation = pending?.continuation {
			if let error {
				continuation.resume(throwing: error)
			} else if let response = task.response {
				continuation.resume(returning: (pending?.data ?? Data(), response))
			} else {
				continuation.resume(throwing: InstallNodeError.badResponse("節點無回應"))
			}
			return
		}
		// 沒有 continuation = App 被結束後由系統喚醒完成的上傳：
		// 解析 manifest 存起來，回前景由 NodeInstallController 接續安裝。
		guard error == nil, let data = pending?.data,
		      let decoded = try? JSONDecoder().decode(_UploadResponse.self, from: data) else { return }
		UserDefaults.standard.set(decoded.manifest_url, forKey: Self._pendingManifestKey)
	}

	func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
		_lock.lock()
		let handler = _backgroundCompletionHandler
		_backgroundCompletionHandler = nil
		_lock.unlock()
		DispatchQueue.main.async { handler?() }
	}

	private struct _UploadResponse: Decodable { let manifest_url: String }

	/// 清掉上次被結束時殘留的 body 檔（背景任務還在跑的由系統持有，不在此清）
	private func _cleanupOrphanBodies() {
		_session.getAllTasks { tasks in
			guard tasks.isEmpty else { return }
			let dir = Self.uploadsDirectory
			let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
			for file in files { try? FileManager.default.removeItem(at: file) }
		}
	}
}
