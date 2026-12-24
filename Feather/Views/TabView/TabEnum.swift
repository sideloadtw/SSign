//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//

import SwiftUI
import NimbleViews

enum TabEnum: String, CaseIterable, Hashable {
	case library
	case sources
	case files
	case certificates
	case settings
	
	var title: String {
		switch self {
		case .library: 		return "專案"
		case .sources:     	return "應用"
		case .files: 		return "檔案"
		case .certificates:	return "證書"
		case .settings: 	return "設定"
		}
	}
	
	var icon: String {
		switch self {
		case .library: 		return "shippingbox"
		case .sources: 		return "square.grid.2x2"
		case .files: 		return "folder"
		case .certificates: return "person.text.rectangle"
		case .settings: 	return "gearshape.2"
		}
	}
	
	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
		case .library: LibraryView()
		case .sources: SourcesView()
		case .files: NBNavigationView("檔案") { FilesPlaceholderView() }
		case .certificates: NBNavigationView("證書") { CertificatesView() }
		case .settings: SettingsView()
		}
	}
	
	static var defaultTabs: [TabEnum] {
		return [
			.library,
			.sources,
			.files,
			.certificates,
			.settings
		]
	}
	
	static var customizableTabs: [TabEnum] {
		return []
	}
}
