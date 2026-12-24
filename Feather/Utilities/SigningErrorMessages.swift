//
//  SigningErrorMessages.swift
//  SSign — 簽名錯誤繁中說明：把底層（多為英文）錯誤對應成看得懂的說明＋建議做法
//
//  新字串直接用繁中字面值，不動 Localizable.xcstrings（避免與其他組衝突）。
//  映射是冪等的：已映射過的訊息再丟進來會原樣回傳，
//  所以 SigningHandler、SigningView、SigningProgressView 可以各映射一次不重複加工。
//

import Foundation

enum SigningErrorMessages {

	// MARK: - 入口

	/// 由 Error 產生繁中說明。已知錯誤型別先精確對應，其餘走關鍵字映射。
	static func friendlyMessage(for error: Error) -> String {
		if let signingError = error as? SigningFileHandlerError {
			switch signingError {
			case .appNotFound:
				return _message(
					title: "找不到 App 檔案",
					detail: "簽名用的 App 檔案不存在或已被移動／刪除。",
					advice: "回程式庫重新匯入 IPA 後再簽名一次。",
					raw: error.localizedDescription
				)
			case .infoPlistNotFound:
				return _message(
					title: "IPA 檔案可能已損壞",
					detail: "讀不到 App 的 Info.plist，檔案可能不完整或不是有效的 IPA。",
					advice: "重新下載或重新匯入這個 IPA，確認檔案完整後再試。",
					raw: error.localizedDescription
				)
			case .missingCertifcate:
				return _message(
					title: "未選擇證書",
					detail: "目前沒有可用的簽名證書。",
					advice: "到設定匯入有效的 .p12 證書與 .mobileprovision 描述檔，並在簽名前選好證書。",
					raw: error.localizedDescription
				)
			case .disinjectFailed:
				return _message(
					title: "注入處理失敗",
					detail: "移除或修改 App 執行檔的注入連結（Mach-O load path）失敗。",
					advice: "檢查要移除／注入的 dylib 是否與此 App 相容，或先取消注入選項再簽名確認問題來源。",
					raw: error.localizedDescription
				)
			case .signFailed:
				return _message(
					title: "簽名失敗",
					detail: "簽名核心未能完成簽名，常見原因包括證書／描述檔不符、證書已撤銷或過期、Bundle ID 與描述檔不一致。",
					advice: "先確認證書未撤銷未過期、描述檔與證書是同一組，再檢查 Bundle ID 是否符合描述檔範圍；仍失敗請換一組證書試簽。",
					raw: error.localizedDescription
				)
			}
		}

		if let tweakError = error as? TweakHandlerError {
			let title: String
			let detail: String
			let advice: String
			switch tweakError {
			case .unsupportedFileExtension(let name):
				title = "注入失敗"
				detail = "注入檔案格式不支援：\(name)。只支援 .dylib、.deb、.framework、.bundle、.appex 與 .zip。"
				advice = "改選 .dylib、.deb、.framework、.bundle、.appex 或 .zip 檔案再簽名。"
			case .decompressionFailed(let name):
				title = "注入失敗"
				detail = "注入檔案解壓失敗：\(name)，檔案可能已損壞或不是有效的 deb。"
				advice = "重新下載或重新匯入這個 deb，確認檔案完整後再試。"
			case .missingFile(let name):
				title = "注入失敗"
				detail = "找不到注入需要的檔案：\(name)。"
				advice = "重新匯入 IPA 與注入檔案後再簽名一次。"
			case .noAccess:
				title = "注入失敗"
				detail = "無法存取注入檔案。"
				advice = "重新匯入注入檔案後再試；若檔案在其他 App 的資料夾，先複製到「檔案」App 再匯入。"
			case .noInjectableContent(let name):
				title = "deb 內沒有可注入的內容"
				detail = "\(name) 裡找不到 tweak dylib（MobileSubstrate/DynamicLibraries）或 .bundle。依預設 deb 只萃取這兩種，其餘檔案不會放入 App。"
				advice = "確認這是 tweak 的 deb；若插件是 .framework 形式，可開啟進階「注入 deb 內 framework」，或改選 framework 檔直接注入。"
			case .injectionFailed(let name):
				title = "注入失敗"
				detail = "無法把 \(name) 加入主執行檔的 load command，可能是主執行檔 header 空間不足或已被其他工具改壞。"
				advice = "換未被改過的原始 IPA 再試，或先取消注入簽名確認 App 本身正常。"
			case .integrityCheckFailed(let reason):
				title = "注入完整性檢查失敗"
				detail = reason
				advice = "不要用這個結果安裝。檢查注入檔案是否完整、與此 App 相容，或移除注入插件後重新簽名；簽名日誌有每步檢查結果。"
			case .machOUnreadable(let reason):
				title = "Mach-O 檔案無法解析"
				detail = reason
				advice = "檔案可能已損壞或架構不對（需 arm64）。重新下載 IPA／注入檔案後再試。"
			case .permissionFailed(let name):
				title = "注入失敗"
				detail = "無法把 \(name) 的權限設為 755。"
				advice = "重新簽名一次；若持續失敗，重新匯入 IPA 與注入檔案再試。"
			}
			return _message(
				title: title,
				detail: detail,
				advice: advice,
				raw: error.localizedDescription
			)
		}

		// 常見 Cocoa 檔案錯誤先用錯誤碼判斷，不依賴系統語言的訊息文字。
		let nsError = error as NSError
		if nsError.domain == NSCocoaErrorDomain {
			switch nsError.code {
			case NSFileWriteOutOfSpaceError:
				return _message(
					title: "裝置儲存空間不足",
					detail: "打包簽名檔案時空間不夠。",
					advice: "清除一些檔案或舊的已簽名 App 後再試。",
					raw: error.localizedDescription
				)
			case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
				return _message(
					title: "沒有檔案存取權限",
					detail: "無法讀取或寫入簽名需要的檔案。",
					advice: "重新匯入 IPA 與證書檔案後再試；若檔案在其他 App 的資料夾，先複製到「檔案」App 再匯入。",
					raw: error.localizedDescription
				)
			case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
				return _message(
					title: "找不到檔案",
					detail: "簽名需要的檔案不存在或已被移動／刪除。",
					advice: "重新匯入 IPA（與證書）後再簽名一次。",
					raw: error.localizedDescription
				)
			default:
				break
			}
		}

		return friendlyMessage(forRawMessage: error.localizedDescription)
	}

	/// 由原始錯誤訊息文字產生繁中說明（關鍵字映射）。
	static func friendlyMessage(forRawMessage rawMessage: String) -> String {
		var raw = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
		if raw.hasPrefix("錯誤：") {
			raw = String(raw.dropFirst("錯誤：".count))
				.trimmingCharacters(in: .whitespacesAndNewlines)
		}
		// 已映射過（冪等）：直接回傳，避免說明疊說明。
		if raw.contains("建議：") && raw.contains("（原始錯誤：") {
			return raw
		}
		if raw.isEmpty {
			return _message(
				title: "簽名失敗",
				detail: "發生未知錯誤，沒有取得錯誤訊息。",
				advice: "重新簽名一次；若持續失敗，換一組證書或重新匯入 IPA 再試。",
				raw: rawMessage
			)
		}

		let text = raw.lowercased()

		// 順序由具體到一般：先判斷身分明確的類別，避免被泛用關鍵字搶先。
		if _contains(text, ["revoked", "revocation", "已撤銷", "被撤銷", "證書撤銷", "憑證撤銷"]) {
			return _message(
				title: "證書已撤銷",
				detail: "這組證書已被 Apple 撤銷，用它簽名的 App 將無法安裝或開啟。",
				advice: "換一組未撤銷的證書重新簽名；已用此證書安裝的 App 需用新證書重簽後重新安裝。",
				raw: raw
			)
		}

		if _contains(text, ["password", "密碼錯誤", "密碼不正確", "pkcs12", "p12 password", "mac verify", "failed to decrypt", "decrypt failed"]) {
			return _message(
				title: "證書密碼錯誤",
				detail: ".p12 證書的密碼不正確，或證書檔案與密碼不配對。",
				advice: "確認匯入證書時填的密碼正確（注意大小寫與多餘空白），必要時刪除證書重新匯入。",
				raw: raw
			)
		}

		if _contains(text, ["mobileprovision", "provisioning profile", "provision profile", "描述檔"]) {
			if _contains(text, ["expired", "expire", "過期", "到期"]) {
				return _message(
					title: "描述檔已過期",
					detail: ".mobileprovision 描述檔已超過有效期限。",
					advice: "換用未過期的描述檔（須與證書同一組）重新匯入後再簽名。",
					raw: raw
				)
			}
			return _message(
				title: "描述檔不符",
				detail: "描述檔與證書或 App 的 Bundle ID 不配對，或描述檔內容無效。",
				advice: "確認 .p12 與 .mobileprovision 是同一組、Bundle ID 在描述檔允許範圍內（萬用字元描述檔除外），再重新簽名。",
				raw: raw
			)
		}

		if _contains(text, ["bundle id", "bundle identifier", "application-identifier", "app id", "bundleid"])
			&& _contains(text, ["conflict", "already", "mismatch", "not match", "doesn't match", "does not match", "invalid", "衝突", "不符", "已存在", "重複"]) {
			return _message(
				title: "Bundle ID 衝突或不符",
				detail: "App 的 Bundle ID 與描述檔允許的範圍不一致，或與已安裝的 App 衝突。",
				advice: "把 Bundle ID 改成描述檔允許的格式，或換用對應的描述檔；若與已安裝 App 衝突，改一個不同的 Bundle ID 再簽。",
				raw: raw
			)
		}

		if _contains(text, ["expired", "has expired", "not yet valid", "certificate is not valid", "已過期", "憑證過期", "證書過期"])
			&& _contains(text, ["certificate", "cert", "證書", "憑證", "expired", "過期"]) {
			return _message(
				title: "證書已過期",
				detail: "這組證書已超過有效期限（或尚未生效），簽出的 App 無法正常安裝使用。",
				advice: "換一組在有效期限內的證書與描述檔重新簽名。",
				raw: raw
			)
		}

		if _contains(text, ["inject", "dylib", "load command", "substrate", "ellekit", "tweak", "mach-o", "macho", "注入", "插件"]) {
			return _message(
				title: "注入失敗",
				detail: "注入插件（dylib／deb）時發生錯誤，可能是插件與 App 不相容、架構不對或檔案損壞。",
				advice: "先取消所有注入選項簽名一次確認 App 本身正常，再逐一加回插件找出問題的那個；插件須為 arm64。",
				raw: raw
			)
		}

		if _contains(text, ["corrupt", "damaged", "invalid archive", "unzip", "not a valid", "truncated", "損壞", "檔案損壞", "解壓失敗"])
			|| (_contains(text, ["info.plist"]) && _contains(text, ["not found", "missing", "找不到"])) {
			return _message(
				title: "檔案可能已損壞",
				detail: "IPA 或相關檔案不完整、已損壞，或不是有效的安裝包。",
				advice: "重新下載或重新匯入 IPA，確認下載完整後再簽名；證書檔案損壞時也請重新匯入。",
				raw: raw
			)
		}

		if _contains(text, ["no certificate", "missing certificate", "certificate not found", "未選擇證書", "沒有證書", "找不到證書"]) {
			return _message(
				title: "未選擇證書",
				detail: "目前沒有可用的簽名證書。",
				advice: "到設定匯入有效的 .p12 證書與 .mobileprovision 描述檔，並在簽名前選好證書。",
				raw: raw
			)
		}

		if _contains(text, ["no space", "out of space", "disk full", "空間不足", "儲存空間"]) {
			return _message(
				title: "裝置儲存空間不足",
				detail: "打包簽名檔案時空間不夠。",
				advice: "清除一些檔案或舊的已簽名 App 後再試。",
				raw: raw
			)
		}

		if _contains(text, ["permission denied", "not permitted", "權限不足", "沒有權限"]) {
			return _message(
				title: "沒有檔案存取權限",
				detail: "無法讀取或寫入簽名需要的檔案。",
				advice: "重新匯入 IPA 與證書檔案後再試。",
				raw: raw
			)
		}

		if _contains(text, ["network", "offline", "timed out", "timeout", "網路", "連線逾時", "無法連線"]) {
			return _message(
				title: "網路連線問題",
				detail: "需要網路的步驟未能完成（例如證書狀態檢查或下載）。",
				advice: "確認網路正常後再試；證書狀態無法確認時仍可繼續簽名，但請留意撤銷風險。",
				raw: raw
			)
		}

		if _contains(text, ["signing failed", "sign failed", "failed to sign", "簽名失敗"]) {
			return _message(
				title: "簽名失敗",
				detail: "簽名核心未能完成簽名，常見原因包括證書／描述檔不符、證書已撤銷或過期、Bundle ID 與描述檔不一致。",
				advice: "先確認證書未撤銷未過期、描述檔與證書是同一組，再檢查 Bundle ID 是否符合描述檔範圍；仍失敗請換一組證書試簽。",
				raw: raw
			)
		}

		// 未知錯誤：保留原始訊息，給通用排查建議，不假裝知道原因。
		return _message(
			title: "簽名失敗",
			detail: "發生未預期的錯誤。",
			advice: "重新簽名一次；若持續失敗，檢查證書與描述檔是否同一組且未過期未撤銷，或重新匯入 IPA 再試。回報問題時請附上原始錯誤。",
			raw: raw
		)
	}

	// MARK: - 私有

	private static func _contains(_ text: String, _ keywords: [String]) -> Bool {
		keywords.contains { text.contains($0) }
	}

	private static func _message(title: String, detail: String, advice: String, raw: String) -> String {
		let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmedRaw.isEmpty {
			return "\(title)\n\(detail)\n建議：\(advice)"
		}
		return "\(title)\n\(detail)\n建議：\(advice)\n（原始錯誤：\(trimmedRaw)）"
	}
}
