//
//  UTType+ipa.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import UniformTypeIdentifiers

extension UTType {
	static var dylib: UTType = .init(filenameExtension: "dylib")!
	static var deb: UTType = .init(filenameExtension: "deb")!
	static var ipa: UTType = .init(filenameExtension: "ipa")!
	static var tipa: UTType = .init(filenameExtension: "tipa")!
	static var entitlements: UTType = .init(filenameExtension: "entitlements", conformingTo: .data)!
	static var p12: UTType = .init(filenameExtension: "p12", conformingTo: .data)!
	static var mobileProvision: UTType = .init(filenameExtension: "mobileprovision", conformingTo: .data)!

	// SSign: 注入檔案型別。
	// .zip 與 .bundle 系統已內建（UTType.zip / UTType.bundle），直接使用，不要在此重複定義，
	// 否則會與 SDK 的宣告衝突造成編譯錯誤。
	//
	// 已知限制：.framework / .bundle / .appex 本質是目錄（package）。
	// 這裡以 filenameExtension + conformingTo .package 宣告動態型別，讓檔案選擇器能辨識；
	// 但 App 的 Info.plist 若沒有對應的 UTExportedTypeDeclarations，Files 可能仍把它們當一般
	// 資料夾「點進去」而不是「選取」，或顯示為不可選。若實機選不到，替代做法是先把
	// framework/bundle/appex 壓成 .zip 再選入，或在 Info.plist 補上 exported type 宣告
	// （該檔不在本次修改範圍內）。
	static var framework: UTType = .init(filenameExtension: "framework", conformingTo: .package)!
	static var appex: UTType = .init(filenameExtension: "appex", conformingTo: .package)!

	// SSign: 插件交換包（內容為 zip，副檔名 .lcplugin）。
	// conformingTo .data 而非 .archive，避免 Files 把它當壓縮檔提供解壓、干擾選取。
	static var lcplugin: UTType = .init(filenameExtension: "lcplugin", conformingTo: .data)!
}
