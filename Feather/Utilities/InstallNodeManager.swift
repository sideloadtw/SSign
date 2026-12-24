//
//  InstallNodeManager.swift
//  Feather
//
//  SSign v1.2：安裝節點（伺服器節點）安裝。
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

// MARK: - 設定鍵
enum InstallNodeSettings {
	static let modeKey = "SSign.installNodeMode"   // 0 = 本機安裝，1 = 伺服器節點
	static let urlKey = "SSign.installNodeURL"     // 節點基底 URL，空字串 = 用預設節點
	static let tokenKey = "SSign.installNodeToken" // 節點 token（X-SSign-Token header）
	static let defaultNodeURL = "https://sideloadtw.duckdns.org/ssign-node"

	/// 節點 token（未設定回空字串）
	static var token: String {
		(UserDefaults.standard.string(forKey: tokenKey) ?? "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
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
	case badResponse(String)

	var errorDescription: String? {
		switch self {
		case .invalidNodeURL:
			return "安裝節點 URL 不合法"
		case .insecureNodeURL:
			return "安裝節點必須使用 HTTPS"
		case .uploadFailed(let detail):
			return "上傳到安裝節點失敗：\(detail)"
		case .badResponse(let detail):
			return "安裝節點回傳格式不正確：\(detail)"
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
		to nodeBaseURL: URL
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
		let bodyURL = FileManager.default.temporaryDirectory
			.appendingPathComponent("SSignNodeUpload-\(UUID().uuidString).multipart")
		defer { try? FileManager.default.removeItem(at: bodyURL) }
		try _writeMultipartBody(ipaURL: ipaURL, bundleId: bundleId, version: version, title: title, boundary: boundary, to: bodyURL)

		var request = URLRequest(url: uploadURL)
		request.httpMethod = "POST"
		request.timeoutInterval = 600
		request.setValue(
			"multipart/form-data; boundary=\(boundary)",
			forHTTPHeaderField: "Content-Type"
		)
		let token = InstallNodeSettings.token
		if !token.isEmpty {
			request.setValue(token, forHTTPHeaderField: "X-SSign-Token")
		}

		let (data, response): (Data, URLResponse)
		do {
			(data, response) = try await URLSession.shared.upload(for: request, fromFile: bodyURL)
		} catch {
			throw InstallNodeError.uploadFailed(error.localizedDescription)
		}

		if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
			throw InstallNodeError.uploadFailed("HTTP \(http.statusCode)")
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

	/// 組 itms-services 安裝連結
	static func itmsServicesURL(manifestURL: URL) -> URL? {
		var components = URLComponents()
		components.scheme = "itms-services"
		components.queryItems = [
			URLQueryItem(name: "action", value: "download-manifest"),
			URLQueryItem(name: "url", value: manifestURL.absoluteString)
		]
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
