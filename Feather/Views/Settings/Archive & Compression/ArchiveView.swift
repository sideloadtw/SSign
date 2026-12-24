//
//  ArchiveView.swift
//  SSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import Zip
import NimbleViews

// MARK: - View
struct ArchiveView: View {
	@AppStorage("Feather.compressionLevel") private var _compressionLevel: Int = 2 // allCases 索引，2 = DefaultCompression
	@AppStorage("Feather.useShareSheetForArchiving") private var _useShareSheet: Bool = false
	
	// MARK: Body
	var body: some View {
		NBList(.localized("Archive & Compression")) {
			NBSection("匯出封存") {
				Picker(.localized("Compression Level"), systemImage: "archivebox", selection: $_compressionLevel) {
					// SSign v1.4.5：拿掉「無壓縮」，只留速度／預設／最佳
					ForEach(Array(ZipCompression.allCases.enumerated()), id: \.offset) { index, level in
						if level != .NoCompression {
							Text(level.label).tag(index)
						}
					}
				}
				Toggle(.localized("Show Sheet when Exporting"), systemImage: "square.and.arrow.up", isOn: $_useShareSheet)
			} footer: {
				Text(.localized("Toggling show sheet will present a share sheet after exporting to your files."))
					.multilineTextAlignment(.leading)
					.frame(maxWidth: .infinity, alignment: .leading)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.onAppear {
			// 舊存值（無壓縮 0／rawValue -1、9）正規化成有效索引，避免 Picker 無對應選項
			_compressionLevel = ArchiveHandler.getCompressionLevel()
		}
	}
}
