//
//  Server+Compute.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import UIKit.UIGraphicsImageRenderer

extension ServerInstaller {
	var plistEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = self.getServerMethod() == 1 ? "http" : "https"
		comps.host = sni()
		comps.path = "/\(id).plist"
		comps.port = port
		return comps.url!
	}

	var payloadEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = self.getServerMethod() == 1 ? "http" : "https"
		comps.host = sni()
		comps.path = "/\(id).ipa"
		comps.port = port
		return comps.url!
	}
	
	var pageEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = self.getServerMethod() == 1 ? "http" : "https"
		comps.host = sni()
		comps.path = "/install"
		comps.port = port
		return comps.url!
	}
	
	/// SSign v1.5.5 Semi Local：manifest 改由新加坡節點 genPlist 產生
	/// （HTTPS，itms-services 強制要求），IPA 本體仍由裝置本機 HTTP
	/// 伺服器供應（payloadEndpoint，零上傳）。不再依賴 api.palera.in。
	/// 回傳未編碼的 genPlist URL；query 值以 URLComponents 正確編碼，
	/// App 名稱含中文／空格／& 也不會破壞參數。
	var semiLocalManifestURL: URL? {
		// manifest 必須 HTTPS；自訂節點 URL 若非 https 退回預設新加坡節點
		let configured = InstallNodeSettings.nodeBaseURL
		let base = (configured?.scheme == "https" ? configured : nil)
			?? URL(string: InstallNodeSettings.defaultNodeURL)
		guard let base, var comps = URLComponents(
			url: base.appendingPathComponent("genPlist"),
			resolvingAgainstBaseURL: false
		) else { return nil }
		comps.fragment = nil
		comps.queryItems = [
			URLQueryItem(name: "bundleid", value: app.identifier ?? ""),
			URLQueryItem(name: "name", value: app.name ?? "App"),
			URLQueryItem(name: "version", value: app.version ?? ""),
			URLQueryItem(name: "fetchurl", value: payloadEndpoint.absoluteString),
		]
		return comps.url
	}

	/// itms-services 的 url 參數值：整條 genPlist URL 再 percent-encode
	/// 一層（同 Feather 原作法），系統解碼一次後 query 參數保持完整，
	/// App 內直接 open 即跳安裝彈窗，不經 Safari 頁面。
	var externalServerLink: String {
		guard let manifest = semiLocalManifestURL?.absoluteString else { return "" }
		return manifest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
	}

	var iTunesLink: String {
		_iTunesLink(with: plistEndpoint.absoluteString)
	}
	
	var iTunesLinkExternal: String {
		_iTunesLink(with: externalServerLink)
	}
	
	private func _iTunesLink(with url: String) -> String {
		return "itms-services://?action=download-manifest&url=\(url)"
	}

	var displayImageSmallEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = "https"
		comps.host = sni()
		comps.path = "/app57x57.png"
		comps.port = port
		return comps.url!
	}

	var displayImageLargeEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = "https"
		comps.host = sni()
		comps.path = "/app512x512.png"
		comps.port = port
		return comps.url!
	}
	
	var displayImageSmallData: Data {
		_createIcon(57)
	}
	
	var displayImageLargeData: Data {
		_createIcon(512)
	}
	
	private func _createIcon(_ r: CGFloat) -> Data {
		let renderer = UIGraphicsImageRenderer(size: .init(width: r, height: r))
		let image = renderer.image { ctx in
			UIColor.tintColor.setFill()
			ctx.fill(.init(x: 0, y: 0, width: r, height: r))
		}
		return image.pngData()!
	}

	var html: String {
		"""
		<html style="background-color: black;">
		<script type="text/javascript">window.location="\(iTunesLinkExternal)"</script>
		</html>
		"""
	}

	var installManifest: [String: Any] {[
		"items": [[
			"assets": [
				[
					"kind": "software-package",
					"url": payloadEndpoint.absoluteString,
				],
				[
					"kind": "display-image",
					"url": displayImageSmallEndpoint.absoluteString,
				],
				[
					"kind": "full-size-image",
					"url": displayImageLargeEndpoint.absoluteString,
				],
			],
			"metadata": [
				"bundle-identifier": app.identifier,
				"bundle-version": app.version,
				"kind": "software",
				"title": app.name,
			],
		],],
	]}

	var installManifestData: Data {
		(try? PropertyListSerialization.data(
			fromPropertyList: installManifest,
			format: .xml,
			options: .zero
		)) ?? .init()
	}
}
