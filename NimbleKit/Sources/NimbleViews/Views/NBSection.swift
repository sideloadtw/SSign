//
//  SectionProminentHeaderWrapper.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI

public struct NBSection<Content, Footer>: View
	where 	Content: View,
	Footer: View
{
	private var _headerText: String
	private var _headerTextSecondary: String?
	private var _systemName: String?
	private var _content: Content
	private var _footer: Footer
	
	public init(_ headerText: String,
	            secondary headerTextSecondary: String? = nil,
	            systemName: String? = nil,
	            @ViewBuilder content: () -> Content,
	            @ViewBuilder footer: () -> Footer
	) {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = footer()
	}
	
	public init(_ headerText: String,
	            secondary headerTextSecondary: String? = nil,
	            systemName: String? = nil,
	            @ViewBuilder content: () -> Content
	) where Footer == EmptyView {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = EmptyView()
	}
	
	public var body: some View {
		// SSign v1.4 對齊：標題／footer／列內容共用系統 section inset
		// （卡片邊緣起 16pt），標題不再 offset 微調、footer 全寬左對齊
		// 並 fixedSize 垂直，避免長文被擠壓成單字斷行；多個 footer
		// View 用 VStack 上下排，不會被 section footer 橫向擠壓。
		if Footer.self == EmptyView.self {
			Section(header: _header) {
				_content
					.labelStyle(NBAlignedLabelStyle())
			}
			.headerProminence(.increased)
		} else {
			Section(header: _header, footer: _footerView) {
				_content
					.labelStyle(NBAlignedLabelStyle())
			}
			.headerProminence(.increased)
		}
	}

	private var _header: some View {
		HStack(alignment: .center, spacing: 12) {
			if let _systemName {
				// 圖示欄寬與列內容一致（28pt），標題文字與列文字對齊
				Image(systemName: _systemName)
					.font(.system(size: 12))
					.frame(width: 28, alignment: .center)
			}

			Text(_headerText)
				.fontWeight(.bold)
				.font(.title2)
				.foregroundStyle(.primary)
				.multilineTextAlignment(.leading)
				.fixedSize(horizontal: false, vertical: true)

			Spacer(minLength: 0)

			if let _headerTextSecondary {
				if #available(iOS 26.0, *) {
					Text(_headerTextSecondary)
						.font(.caption)
						.foregroundStyle(.secondary)
						.contentTransition(.numericText())
						.padding(.horizontal, 8)
						.padding(.vertical, 4)
						.background(Color(uiColor: .quaternarySystemFill))
						.clipShape(Capsule())
						.glassEffect()
				} else {
					Text(_headerTextSecondary)
						.font(.caption)
						.foregroundStyle(.secondary)
						.contentTransition(.numericText())
						.padding(.horizontal, 8)
						.padding(.vertical, 4)
						.background(Color(uiColor: .quaternarySystemFill))
						.clipShape(Capsule())
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private var _footerView: some View {
		VStack(alignment: .leading, spacing: 4) {
			_footer
		}
		.font(.caption)
		.foregroundColor(.secondary)
		.multilineTextAlignment(.leading)
		.frame(maxWidth: .infinity, alignment: .leading)
		.fixedSize(horizontal: false, vertical: true)
	}
}

/// SSign v1.4：列圖示欄寬統一 28pt、圖示與文字間距 12pt，
/// 不同 SF Symbol 寬度不會讓每列文字左緣參差不齊。
public struct NBAlignedLabelStyle: LabelStyle {
	public init() {}

	public func makeBody(configuration: Configuration) -> some View {
		HStack(alignment: .center, spacing: 12) {
			configuration.icon
				.frame(width: 28, alignment: .center)
			configuration.title
				.multilineTextAlignment(.leading)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}
