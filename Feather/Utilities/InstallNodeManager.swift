//
//  InstallNodeManager.swift
//  Feather
//
//  SSign v1.4：LCSign 式安裝節點（本機／新加坡）選擇與安裝。
//  GET {node}/health 為健康檢查兼延遲量測；v1.5.2 起自動模式預設
//  本機安裝（零上傳），本機失敗才自動切新加坡備援。
//
//  節點端規格（新加坡 VM 已架好並實測）：
//    v1.5.0 分塊並行（優先）：
//      POST {node}/chunk?uploadId=<uuid>&index=<0 起>，raw body（16MB/塊，
//        6 路並行），header X-SSign-Token
//      POST {node}/complete，JSON {uploadId,totalChunks,bundleId,version,title}，
//        回 { "manifest_url": "https://.../x.plist" }
//      分塊／complete 失敗（Token 錯誤除外）退回下方舊 multipart 備援
//    POST {node}/upload（備援，背景 session）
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
//    itms-services://?action=download-manifest&url=<manifestURL 未編碼原樣>
//  本機安裝失敗時呼叫端自動切新加坡備援並提示使用者。
//

import Foundation

// MARK: - 節點模型
/// SSign v1.4：LCSign 式節點選擇，目前兩個節點。
enum InstallNode: String, CaseIterable, Identifiable {
	case r2
	case singapore
	case local

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .r2: return "R2 節點"
		case .local: return "本機安裝"
		case .singapore: return "新加坡節點"
		}
	}

	var subtitle: String {
		switch self {
		case .r2: return "Cloudflare R2（更新自己用）"
		case .local: return "Semi Local・零上傳直接彈窗"
		case .singapore: return "sideloadtw.duckdns.org"
		}
	}

	/// 失敗時換另一個節點重試用
	var other: InstallNode {
		self == .r2 ? .singapore : .r2
	}
}

// MARK: - 設定鍵
enum InstallNodeSettings {
	static let modeKey = "SSign.installNodeMode"   // 舊版：0 = 本機安裝，1 = 伺服器節點（保留同步相容）
	static let urlKey = "SSign.installNodeURL"     // 節點基底 URL，空字串 = 用預設節點
	static let tokenKey = "SSign.installNodeToken" // 節點 token（X-SSign-Token header）
	static let selectedNodeKey = "SSign.installNodeSelected" // "local" / "singapore"
	static let autoSelectKey = "SSign.installNodeAutoSelect" // 自動選擇：本機優先、新加坡備援（預設開）
	static let autoInstallKey = "SSign.autoInstallAfterSigning" // 簽名完成後自動安裝（預設開）
	static let localDefaultMigrationKey = "SSign.localDefaultMigrationV156" // v1.5.6 一次性遷移：舊手動 R2 選擇重置回自動本機
	static let defaultNodeURL = "https://sideloadtw.duckdns.org/ssign-node"

	/// 節點 token（未設定回空字串）
	static var token: String {
		(UserDefaults.standard.string(forKey: tokenKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// 手動選定的節點。v1.5.2 起未設定過一律預設本機（零上傳），
	/// 不再沿用舊版 modeKey 的新加坡；寫入時同步舊 modeKey 相容。
	static var selectedNode: InstallNode {
		get {
			if let raw = UserDefaults.standard.string(forKey: selectedNodeKey),
			   let node = InstallNode(rawValue: raw) {
				return node
			}
			return .local
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: selectedNodeKey)
			UserDefaults.standard.set(newValue == .local ? 0 : 1, forKey: modeKey)
		}
	}

	/// 自動選擇（預設開：本機優先、失敗切新加坡；關掉後才用手動選擇）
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

	/// v1.5.0 分塊上傳組裝請求（POST {node}/complete）
	private struct CompleteRequest: Encodable {
		let uploadId: String
		let totalChunks: Int
		let bundleId: String
		let version: String
		let title: String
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

	/// v1.5.0：優先分塊並行上傳；分塊／complete 失敗（Token 錯誤除外）
	/// 退回舊背景 multipart 備援（_uploadOnceMultipart）。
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
		do {
			return try await _uploadChunked(
				ipaURL: ipaURL, bundleId: bundleId, version: version,
				title: title, to: nodeBaseURL, onProgress: onProgress
			)
		} catch {
			if Task.isCancelled { throw error }
			// Token 錯誤退回 multipart 也一樣被拒，直接丟出讓使用者改設定
			if let nodeError = error as? InstallNodeError,
			   case .uploadFailed(let detail) = nodeError,
			   detail.contains("Token") {
				throw error
			}
			// 進度歸零，讓 UI 顯示備援上傳重新開始
			if let size = _fileSize(ipaURL) { onProgress?(0, size) }
			return try await _uploadOnceMultipart(
				ipaURL: ipaURL, bundleId: bundleId, version: version,
				title: title, to: nodeBaseURL, onProgress: onProgress
			)
		}
	}

	private static func _fileSize(_ url: URL) -> Int64? {
		(try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
	}

	/// 前景 session 6 路並行送 16MB 分塊
	/// （POST {node}/chunk?uploadId=&index=，raw body，index 從 0 起），
	/// 全部送完 POST {node}/complete 組裝，回 manifest URL。
	private static func _uploadChunked(
		ipaURL: URL,
		bundleId: String,
		version: String,
		title: String,
		to nodeBaseURL: URL,
		onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
	) async throws -> URL {
		guard let fileSize = _fileSize(ipaURL), fileSize > 0 else {
			throw InstallNodeError.uploadFailed("IPA 檔案不存在或為空")
		}
		let chunkSize = 16 * 1024 * 1024
		let totalChunks = Int((fileSize + Int64(chunkSize) - 1) / Int64(chunkSize))
		let uploadId = UUID().uuidString
		let token = InstallNodeSettings.token
		let runner = _ChunkUploadSession(totalBytes: fileSize, onProgress: onProgress)
		defer { runner.invalidate() }
		onProgress?(0, fileSize)

		// TaskGroup 限流 6 路：先放 6 塊，完成一塊補一塊；
		// 任一塊失敗即取消其餘並往上丟（由 _uploadOnce 退回備援）
		let maxParallel = 6
		try await withThrowingTaskGroup(of: Void.self) { group in
			var nextIndex = 0
			while nextIndex < min(maxParallel, totalChunks) {
				let index = nextIndex
				group.addTask {
					try await _uploadChunk(
						index: index, ipaURL: ipaURL, fileSize: fileSize,
						chunkSize: chunkSize, totalChunks: totalChunks, uploadId: uploadId,
						to: nodeBaseURL, token: token, runner: runner
					)
				}
				nextIndex += 1
			}
			while try await group.next() != nil {
				if nextIndex < totalChunks {
					let index = nextIndex
					group.addTask {
						try await _uploadChunk(
							index: index, ipaURL: ipaURL, fileSize: fileSize,
							chunkSize: chunkSize, totalChunks: totalChunks, uploadId: uploadId,
							to: nodeBaseURL, token: token, runner: runner
						)
					}
					nextIndex += 1
				}
			}
		}

		var request = URLRequest(url: nodeBaseURL.appendingPathComponent("complete"))
		request.httpMethod = "POST"
		request.timeoutInterval = 300
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		if !token.isEmpty {
			request.setValue(token, forHTTPHeaderField: "X-SSign-Token")
		}
		request.httpBody = try JSONEncoder().encode(CompleteRequest(
			uploadId: uploadId, totalChunks: totalChunks,
			bundleId: bundleId, version: version, title: title
		))
		let (data, response) = try await runner.data(for: request)
		try _checkHTTP(response, action: "分塊組裝")
		return try _manifestURL(from: data)
	}

	private static func _uploadChunk(
		index: Int,
		ipaURL: URL,
		fileSize: Int64,
		chunkSize: Int,
		totalChunks: Int,
		uploadId: String,
		to nodeBaseURL: URL,
		token: String,
		runner: _ChunkUploadSession
	) async throws {
		let offset = Int64(index) * Int64(chunkSize)
		let expected = Int(min(Int64(chunkSize), fileSize - offset))
		let data = try _readChunk(ipaURL: ipaURL, offset: offset, count: expected)

		var components = URLComponents(
			url: nodeBaseURL.appendingPathComponent("chunk"),
			resolvingAgainstBaseURL: false
		)
		components?.queryItems = [
			URLQueryItem(name: "uploadId", value: uploadId),
			URLQueryItem(name: "index", value: String(index))
		]
		guard let chunkURL = components?.url else {
			throw InstallNodeError.invalidNodeURL
		}
		var request = URLRequest(url: chunkURL)
		request.httpMethod = "POST"
		request.timeoutInterval = 300
		request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
		if !token.isEmpty {
			request.setValue(token, forHTTPHeaderField: "X-SSign-Token")
		}
		let (_, response) = try await runner.upload(request: request, data: data)
		try _checkHTTP(response, action: "分塊上傳（第 \(index + 1)/\(totalChunks) 塊）")
	}

	/// 讀 IPA 指定範圍（每塊各自開 FileHandle，6 路並行不互搶 seek 位置）
	private static func _readChunk(ipaURL: URL, offset: Int64, count: Int) throws -> Data {
		let reader = try FileHandle(forReadingFrom: ipaURL)
		defer { try? reader.close() }
		try reader.seek(toOffset: UInt64(offset))
		var data = Data()
		data.reserveCapacity(count)
		while data.count < count {
			guard let part = try reader.read(upToCount: count - data.count), !part.isEmpty else { break }
			data.append(part)
		}
		guard data.count == count else {
			throw InstallNodeError.uploadFailed("讀取 IPA 分塊失敗（offset \(offset)）")
		}
		return data
	}

	/// 分塊／complete 共用 HTTP 檢查；401/403 訊息含 Token，
	/// _uploadOnce 據此不退回備援、_isRetryable 據此不自動重試
	private static func _checkHTTP(_ response: URLResponse, action: String, isNode: Bool = true) throws {
		guard let http = response as? HTTPURLResponse else {
			throw InstallNodeError.badResponse("\(action)：節點無 HTTP 回應")
		}
		if isNode && (http.statusCode == 401 || http.statusCode == 403) {
			throw InstallNodeError.uploadFailed("節點拒絕上傳（HTTP \(http.statusCode)），請到「設定 → 安裝節點」檢查 Token 是否正確")
		}
		guard (200..<300).contains(http.statusCode) else {
			throw InstallNodeError.uploadFailed("\(action)失敗：節點回應 HTTP \(http.statusCode)")
		}
	}

	private static func _manifestURL(from data: Data) throws -> URL {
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

	/// 舊版背景 multipart 上傳（v1.5.0 起為分塊失敗時的備援）
	private static func _uploadOnceMultipart(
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

		return try _manifestURL(from: data)
	}


	private struct PresignResponse: Decodable {
		let ipa_put_url: String
		let manifest_put_url: String
		let manifest_url: String
		let ipa_url: String
	}
	private struct MultipartResponse: Decodable {
		let part_urls: [String]
		let complete_url: String
		let manifest_put_url: String
		let manifest_url: String
		let ipa_url: String
	}

	/// v1.5.2 R2 預設節點：向新加坡取 presigned URL，IPA 直傳 R2
	/// （台灣邊緣），manifest 一併放 R2 公開網址，itms 直接彈窗。
	static func uploadR2(
		ipaURL: URL, bundleId: String, version: String, title: String,
		to nodeBaseURL: URL,
		onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
	) async throws -> URL {
		guard let fileSize = _fileSize(ipaURL), fileSize > 0 else {
			throw InstallNodeError.uploadFailed("IPA 檔案不存在或為空")
		}
		// v1.5.3：大檔走 R2 multipart 6 路平行，失敗退回單一 PUT
		if fileSize > 32 * 1024 * 1024 {
			do {
				return try await _uploadR2Multipart(ipaURL: ipaURL, fileSize: fileSize, bundleId: bundleId, version: version, title: title, to: nodeBaseURL, onProgress: onProgress)
			} catch is CancellationError {
				throw CancellationError()
			} catch {
				if (error as? URLError)?.code == .cancelled { throw error }
				if let e = error as? InstallNodeError, case .uploadFailed(let d) = e, d.contains("Token") { throw error }
			}
		}
		var request = URLRequest(url: nodeBaseURL.appendingPathComponent("presign"))
		request.httpMethod = "POST"
		request.timeoutInterval = 30
		let token = InstallNodeSettings.token
		if !token.isEmpty { request.setValue(token, forHTTPHeaderField: "X-SSign-Token") }
		let (data, response) = try await URLSession.shared.data(for: request)
		try _checkHTTP(response, action: "取得 R2 上傳連結")
		guard let presign = try? JSONDecoder().decode(PresignResponse.self, from: data),
		      let ipaPut = URL(string: presign.ipa_put_url),
		      let manifestPut = URL(string: presign.manifest_put_url),
		      let manifestURL = URL(string: presign.manifest_url)
		else { throw InstallNodeError.badResponse("R2 presign 回傳格式不正確") }

		let runner = _ChunkUploadSession(totalBytes: fileSize, onProgress: onProgress)
		defer { runner.invalidate() }
		onProgress?(0, fileSize)
		var put = URLRequest(url: ipaPut)
		put.httpMethod = "PUT"
		put.timeoutInterval = 300
		put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
		let (_, putResponse) = try await runner.uploadFile(request: put, fileURL: ipaURL)
		try _checkHTTP(putResponse, action: "R2 上傳", isNode: false)

		let esc = { (v: String) in v.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
		let plist = """
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0"><dict><key>items</key><array><dict>
		<key>assets</key><array><dict><key>kind</key><string>software-package</string>
		<key>url</key><string>\(esc(presign.ipa_url))</string></dict></array>
		<key>metadata</key><dict><key>bundle-identifier</key><string>\(esc(bundleId))</string>
		<key>bundle-version</key><string>\(esc(version))</string>
		<key>kind</key><string>software</string>
		<key>title</key><string>\(esc(title))</string></dict>
		</dict></array></dict></plist>
		"""
		var mput = URLRequest(url: manifestPut)
		mput.httpMethod = "PUT"
		mput.timeoutInterval = 30
		mput.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
		let (_, mResponse) = try await URLSession.shared.upload(for: mput, from: Data(plist.utf8))
		try _checkHTTP(mResponse, action: "R2 manifest 上傳", isNode: false)
		return manifestURL
	}


	private static func _uploadR2Multipart(ipaURL: URL, fileSize: Int64, bundleId: String, version: String, title: String, to nodeBaseURL: URL, onProgress: (@Sendable (Int64, Int64) -> Void)?) async throws -> URL {
		let partSize = 16 * 1024 * 1024
		let parts = Int((fileSize + Int64(partSize) - 1) / Int64(partSize))
		var request = URLRequest(url: nodeBaseURL.appendingPathComponent("presign-multipart"))
		request.httpMethod = "POST"; request.timeoutInterval = 30
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		let token = InstallNodeSettings.token
		if !token.isEmpty { request.setValue(token, forHTTPHeaderField: "X-SSign-Token") }
		request.httpBody = try JSONSerialization.data(withJSONObject: ["parts": parts])
		let (data, response) = try await URLSession.shared.data(for: request)
		try _checkHTTP(response, action: "取得 R2 分段連結")
		guard let mp = try? JSONDecoder().decode(MultipartResponse.self, from: data), mp.part_urls.count == parts,
		      let completeURL = URL(string: mp.complete_url), let manifestPut = URL(string: mp.manifest_put_url),
		      let manifestURL = URL(string: mp.manifest_url)
		else { throw InstallNodeError.badResponse("R2 multipart 回傳格式不正確") }
		// v1.5.4：每 part 獨立 URLSession 拆連線，避免 HTTP/2 多工擠一條 TCP；
		// 進度由共用 aggregator 彙總，protocol 由 metrics 寫 AppLog 診斷。
		let aggregator = _ProgressAggregator(totalBytes: fileSize, onProgress: onProgress)
		onProgress?(0, fileSize)
		AppLog.write("R2 multipart 開始：\(parts) parts、6 路獨立 session", category: "安裝")
		var etags: [Int: String] = [:]
		let lock = NSLock()
		try await withThrowingTaskGroup(of: Void.self) { group in
			var next = 0
			func add(_ i: Int) {
				group.addTask {
					let offset = Int64(i) * Int64(partSize)
					let count = Int(min(Int64(partSize), fileSize - offset))
					let chunk = try _readChunk(ipaURL: ipaURL, offset: offset, count: count)
					guard let url = URL(string: mp.part_urls[i]) else { throw InstallNodeError.invalidNodeURL }
					var put = URLRequest(url: url); put.httpMethod = "PUT"; put.timeoutInterval = 300
					let runner = _PartUploadSession(partIndex: i, aggregator: aggregator)
					defer { runner.invalidate() }
					let (_, resp) = try await runner.upload(request: put, data: chunk)
					try _checkHTTP(resp, action: "R2 分段上傳", isNode: false)
					guard let etag = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"), !etag.isEmpty else {
						throw InstallNodeError.uploadFailed("R2 分段上傳未回傳 ETag")
					}
					lock.lock(); etags[i] = etag; lock.unlock()
				}
			}
			while next < min(6, parts) { add(next); next += 1 }
			while try await group.next() != nil { if next < parts { add(next); next += 1 } }
		}
		var xml = "<CompleteMultipartUpload>"
		for i in 0..<parts { xml += "<Part><PartNumber>\(i + 1)</PartNumber><ETag>\(etags[i] ?? "")</ETag></Part>" }
		xml += "</CompleteMultipartUpload>"
		var creq = URLRequest(url: completeURL); creq.httpMethod = "POST"; creq.timeoutInterval = 60
		creq.setValue("application/xml", forHTTPHeaderField: "Content-Type")
		let (cdata, cresp) = try await URLSession.shared.upload(for: creq, from: Data(xml.utf8))
		try _checkHTTP(cresp, action: "R2 分段組裝", isNode: false)
		if String(data: cdata, encoding: .utf8)?.contains("<Error>") == true {
			throw InstallNodeError.uploadFailed("R2 分段組裝失敗")
		}
		let esc = { (v: String) in v.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
		let plist = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\"><dict><key>items</key><array><dict><key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>\(esc(mp.ipa_url))</string></dict></array><key>metadata</key><dict><key>bundle-identifier</key><string>\(esc(bundleId))</string><key>bundle-version</key><string>\(esc(version))</string><key>kind</key><string>software</string><key>title</key><string>\(esc(title))</string></dict></dict></array></dict></plist>"
		var mput = URLRequest(url: manifestPut); mput.httpMethod = "PUT"; mput.timeoutInterval = 30
		mput.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
		let (_, mresp) = try await URLSession.shared.upload(for: mput, from: Data(plist.utf8))
		try _checkHTTP(mresp, action: "R2 manifest 上傳", isNode: false)
		return manifestURL
	}

	/// 量測節點延遲（毫秒）。本機回 0；新加坡打 GET {node}/health 計時，
	/// 連不上或非 2xx 回 nil（視為不可用）。
	static func measureLatency(_ node: InstallNode) async -> Int? {
		switch node {
		case .local:
			return 0
		case .r2, .singapore:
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
	/// - 自動模式（預設）：一律先本機 Semi Local（零上傳、最快，
	///   v1.5.5 起 manifest 走新加坡 genPlist、直接跳彈窗）；
	///   本機失敗時使用者可換 R2 節點重試。
	/// - 手動模式：回使用者選定的節點。
	/// 更新 SSign 自己不在這裡處理（呼叫端強制 .r2）。
	static func resolveInstallNode() async -> InstallNode {
		// v1.5.6 一次性遷移：v1.5.2 把 R2 設為預設時，手動選擇會把
		// autoSelect 持久化為 false，升級後仍走 R2 上傳。重置回自動
		// （本機 Semi Local 優先）一次；之後使用者手動改選擇照常生效。
		if !UserDefaults.standard.bool(forKey: InstallNodeSettings.localDefaultMigrationKey) {
			InstallNodeSettings.autoSelect = true
			InstallNodeSettings.selectedNode = .local
			UserDefaults.standard.set(true, forKey: InstallNodeSettings.localDefaultMigrationKey)
		}
		guard InstallNodeSettings.autoSelect else {
			return InstallNodeSettings.selectedNode
		}
		return .local
	}

	/// Safari 跳轉頁（備援）：直接 open itms 沒跳彈窗時，
	/// 由 Safari 再跳 itms-services。
	static func installPageURL(manifestURL: URL) -> URL? {
		let id = manifestURL.deletingPathExtension().lastPathComponent
		guard !id.isEmpty else { return nil }
		return URL(string: "https://sideloadtw.duckdns.org/ssign-node/install/\(id)")
	}

	/// LCSign 式直接安裝連結：url 參數不編碼、原樣帶 https manifest，
	/// App 內直接 open 就跳系統彈窗，不經 Safari。
	static func itmsServicesURL(manifestURL: URL) -> URL? {
		URL(string: "itms-services://?action=download-manifest&url=\(manifestURL.absoluteString)")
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

// MARK: - 前景分塊上傳 session（v1.5.0）
/// default config 前景 session，httpMaximumConnectionsPerHost = 6 配合
/// 6 路並行分塊；彙總各 task 已送 bytes 回報整體進度 onProgress(sent, total)。
/// 前景傳輸切背景會被系統暫停／中斷，失敗由 _uploadOnce 退回背景 multipart。
private final class _ChunkUploadSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
	private struct _Pending {
		var continuation: CheckedContinuation<(Data, URLResponse), Error>
		var data = Data()
	}

	private let _totalBytes: Int64
	private let _onProgress: (@Sendable (Int64, Int64) -> Void)?
	private let _lock = NSLock()
	private var _pending: [Int: _Pending] = [:]
	/// 各 task 已送 bytes（完成後保留，彙總才含已完成分塊）
	private var _sentByTask: [Int: Int64] = [:]

	private lazy var _session: URLSession = {
		let config = URLSessionConfiguration.default
		config.httpMaximumConnectionsPerHost = 6
		config.timeoutIntervalForRequest = 300
		config.timeoutIntervalForResource = 7200
		return URLSession(configuration: config, delegate: self, delegateQueue: nil)
	}()

	init(totalBytes: Int64, onProgress: (@Sendable (Int64, Int64) -> Void)?) {
		_totalBytes = totalBytes
		_onProgress = onProgress
		super.init()
		_ = _session // 單執行緒先建好，6 路並行取用 lazy var 才安全
	}

	func upload(request: URLRequest, data: Data) async throws -> (Data, URLResponse) {
		try await withCheckedThrowingContinuation { continuation in
			let task = _session.uploadTask(with: request, from: data)
			task.priority = 1.0
			_lock.lock()
			_pending[task.taskIdentifier] = _Pending(continuation: continuation)
			_lock.unlock()
			task.resume()
		}
	}

	func uploadFile(request: URLRequest, fileURL: URL) async throws -> (Data, URLResponse) {
		try await withCheckedThrowingContinuation { continuation in
			let task = _session.uploadTask(with: request, fromFile: fileURL)
			task.priority = 1.0
			_lock.lock()
			_pending[task.taskIdentifier] = _Pending(continuation: continuation)
			_lock.unlock()
			task.resume()
		}
	}

	func data(for request: URLRequest) async throws -> (Data, URLResponse) {
		try await _session.data(for: request)
	}

	/// 結束 session 並取消殘留 task（同時解開 session↔delegate 循環參照）
	func invalidate() {
		_session.invalidateAndCancel()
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
		_sentByTask[task.taskIdentifier] = totalBytesSent
		let sent = _sentByTask.values.reduce(0, +)
		_lock.unlock()
		_onProgress?(min(sent, _totalBytes), _totalBytes)
	}

	func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
		_lock.lock()
		_pending[dataTask.taskIdentifier]?.data.append(data)
		_lock.unlock()
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		_lock.lock()
		let pending = _pending.removeValue(forKey: task.taskIdentifier)
		_lock.unlock()
		guard let pending else { return }
		if let error {
			pending.continuation.resume(throwing: error)
		} else if let response = task.response {
			pending.continuation.resume(returning: (pending.data, response))
		} else {
			pending.continuation.resume(throwing: InstallNodeError.badResponse("節點無回應"))
		}
	}
}

// MARK: - v1.5.4 R2 multipart 獨立 session
/// 共用進度彙總：各 part 獨立 session 以 UUID 區分已送 bytes。
private final class _ProgressAggregator: @unchecked Sendable {
	private let _totalBytes: Int64
	private let _onProgress: (@Sendable (Int64, Int64) -> Void)?
	private let _lock = NSLock()
	private var _sentByPart: [UUID: Int64] = [:]
	init(totalBytes: Int64, onProgress: (@Sendable (Int64, Int64) -> Void)?) {
		_totalBytes = totalBytes; _onProgress = onProgress
	}
	func update(id: UUID, sent: Int64) {
		_lock.lock(); _sentByPart[id] = sent
		let total = _sentByPart.values.reduce(0, +); _lock.unlock()
		_onProgress?(min(total, _totalBytes), _totalBytes)
	}
}

/// 單一 part 專屬 URLSession（httpMaximumConnectionsPerHost=1），
/// 強迫每路各自一條連線；metrics 記錄 networkProtocolName 供診斷。
private final class _PartUploadSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
	private let _partIndex: Int
	private let _aggregator: _ProgressAggregator
	private let _id = UUID()
	private let _lock = NSLock()
	private var _continuation: CheckedContinuation<(Data, URLResponse), Error>?
	private var _data = Data()
	private lazy var _session: URLSession = {
		let config = URLSessionConfiguration.default
		config.httpMaximumConnectionsPerHost = 1
		config.timeoutIntervalForRequest = 300
		config.timeoutIntervalForResource = 7200
		return URLSession(configuration: config, delegate: self, delegateQueue: nil)
	}()
	init(partIndex: Int, aggregator: _ProgressAggregator) {
		_partIndex = partIndex; _aggregator = aggregator; super.init(); _ = _session
	}
	func upload(request: URLRequest, data: Data) async throws -> (Data, URLResponse) {
		try await withCheckedThrowingContinuation { continuation in
			_lock.lock(); _continuation = continuation; _lock.unlock()
			let task = _session.uploadTask(with: request, from: data)
			task.priority = 1.0; task.resume()
		}
	}
	func invalidate() { _session.invalidateAndCancel() }
	func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
		_aggregator.update(id: _id, sent: totalBytesSent)
	}
	func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
		_lock.lock(); _data.append(data); _lock.unlock()
	}
	func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
		let proto = metrics.transactionMetrics.last?.networkProtocolName ?? "unknown"
		let reused = metrics.transactionMetrics.last?.isReusedConnection ?? false
		AppLog.write("R2 part \(_partIndex + 1) protocol=\(proto) reused=\(reused)", category: "安裝")
	}
	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		_lock.lock(); let continuation = _continuation; _continuation = nil; let data = _data; _lock.unlock()
		guard let continuation else { return }
		if let error { continuation.resume(throwing: error) }
		else if let response = task.response { continuation.resume(returning: (data, response)) }
		else { continuation.resume(throwing: InstallNodeError.badResponse("R2 無回應")) }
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
