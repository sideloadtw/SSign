//
//  SourcesBrowserView.swift
//  SSign — 內建瀏覽器（LCSign：輸入網址或搜尋、從連結加入軟體源／下載檔案）
//
//  後端不變：加入軟體源走 FR.handleSource，下載 IPA 走 DownloadManager。
//

import SwiftUI
import WebKit
import NimbleViews

// MARK: - View
struct SourcesBrowserView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var _addressText = ""
	@State private var _currentURL: URL?
	@State private var _loadRequest: URL?
	@State private var _isLoading = false
	@State private var _canGoBack = false
	@State private var _canGoForward = false
	@State private var _goBackToken = 0
	@State private var _goForwardToken = 0
	@State private var _reloadToken = 0

	private var _isSourceLink: Bool {
		guard let url = _currentURL else { return false }
		let path = url.path.lowercased()
		return path.hasSuffix(".json") || path.contains("apps") || path.contains("source")
	}

	private var _isPackageLink: Bool {
		guard let url = _currentURL else { return false }
		let ext = url.pathExtension.lowercased()
		return ext == "ipa" || ext == "tipa"
	}

	var body: some View {
		NBNavigationView("內建瀏覽器", displayMode: .inline) {
			VStack(spacing: 0) {
				_addressBar()
				Divider()
				ZStack {
					_BrowserWebView(
						loadRequest: $_loadRequest,
						currentURL: $_currentURL,
						isLoading: $_isLoading,
						canGoBack: $_canGoBack,
						canGoForward: $_canGoForward,
						goBackToken: _goBackToken,
						goForwardToken: _goForwardToken,
						reloadToken: _reloadToken
					)
					if _currentURL == nil {
						SSignEmptyStateView(
							title: "輸入網址或搜尋",
							systemImage: "safari",
							message: "開啟軟體源頁面後，可直接加入訂閱；開啟 IPA 連結可直接下載。"
						)
					}
				}
				if _isSourceLink || _isPackageLink {
					_actionBar()
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
				ToolbarItemGroup(placement: .bottomBar) {
					Button {
						_goBackToken += 1
					} label: {
						Image(systemName: "chevron.left")
					}
					.disabled(!_canGoBack)
					Button {
						_goForwardToken += 1
					} label: {
						Image(systemName: "chevron.right")
					}
					.disabled(!_canGoForward)
					Spacer()
					if _isLoading {
						ProgressView()
					} else {
						Button {
							_reloadToken += 1
						} label: {
							Image(systemName: "arrow.clockwise")
						}
						.disabled(_currentURL == nil)
					}
				}
			}
		}
	}

	@ViewBuilder
	private func _addressBar() -> some View {
		HStack(spacing: 8) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.secondary)
			TextField("輸入網址或搜尋關鍵字", text: $_addressText)
				.font(.system(size: 15))
				.keyboardType(.URL)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.submitLabel(.go)
				.onSubmit { _openAddress() }
			if !_addressText.isEmpty {
				Button {
					_addressText = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(.tertiary)
				}
				.buttonStyle(.plain)
			}
		}
		.padding(.horizontal, 12)
		.frame(minHeight: 44)
		.background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
	}

	@ViewBuilder
	private func _actionBar() -> some View {
		VStack(spacing: 8) {
			Divider()
			if _isPackageLink, let url = _currentURL {
				Button {
					_ = DownloadManager.shared.startDownload(from: url)
					dismiss()
				} label: {
					Label("下載此 IPA 並匯入程式庫", systemImage: "arrow.down.circle.fill")
						.font(.system(size: 16, weight: .semibold))
						.foregroundStyle(SSignTheme.onAccent)
						.frame(maxWidth: .infinity, minHeight: 50)
						.background(SSignTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
				}
				.buttonStyle(.plain)
			} else if let url = _currentURL {
				Button {
					FR.handleSource(url.absoluteString) {
						dismiss()
					}
				} label: {
					Label("將目前連結加入軟體源", systemImage: "plus.circle.fill")
						.font(.system(size: 16, weight: .semibold))
						.foregroundStyle(SSignTheme.onAccent)
						.frame(maxWidth: .infinity, minHeight: 50)
						.background(SSignTheme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
				}
				.buttonStyle(.plain)
			}
			Text(_currentURL?.absoluteString ?? "")
				.font(.system(size: 12))
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.truncationMode(.middle)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.horizontal, 16)
		.padding(.bottom, 12)
	}

	private func _openAddress() {
		let text = _addressText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return }
		if text.contains("."), !text.contains(" ") {
			let withScheme = text.contains("://") ? text : "https://" + text
			if let url = URL(string: withScheme) {
				_loadRequest = url
				return
			}
		}
		var components = URLComponents(string: "https://duckduckgo.com/")
		components?.queryItems = [URLQueryItem(name: "q", value: text)]
		if let url = components?.url {
			_loadRequest = url
		}
	}
}

// MARK: - WKWebView 包裝
private struct _BrowserWebView: UIViewRepresentable {
	@Binding var loadRequest: URL?
	@Binding var currentURL: URL?
	@Binding var isLoading: Bool
	@Binding var canGoBack: Bool
	@Binding var canGoForward: Bool
	var goBackToken: Int
	var goForwardToken: Int
	var reloadToken: Int

	func makeCoordinator() -> Coordinator {
		Coordinator(parent: self)
	}

	func makeUIView(context: Context) -> WKWebView {
		let webView = WKWebView()
		webView.navigationDelegate = context.coordinator
		webView.allowsBackForwardNavigationGestures = true
		return webView
	}

	func updateUIView(_ webView: WKWebView, context: Context) {
		context.coordinator.parent = self
		if let loadRequest {
			webView.load(URLRequest(url: loadRequest))
			DispatchQueue.main.async { self.loadRequest = nil }
		}
		if goBackToken != context.coordinator.lastGoBackToken {
			context.coordinator.lastGoBackToken = goBackToken
			webView.goBack()
		}
		if goForwardToken != context.coordinator.lastGoForwardToken {
			context.coordinator.lastGoForwardToken = goForwardToken
			webView.goForward()
		}
		if reloadToken != context.coordinator.lastReloadToken {
			context.coordinator.lastReloadToken = reloadToken
			webView.reload()
		}
	}

	final class Coordinator: NSObject, WKNavigationDelegate {
		var parent: _BrowserWebView
		var lastGoBackToken = 0
		var lastGoForwardToken = 0
		var lastReloadToken = 0

		init(parent: _BrowserWebView) {
			self.parent = parent
		}

		private func _sync(_ webView: WKWebView) {
			DispatchQueue.main.async {
				self.parent.currentURL = webView.url
				self.parent.isLoading = webView.isLoading
				self.parent.canGoBack = webView.canGoBack
				self.parent.canGoForward = webView.canGoForward
			}
		}

		func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
			_sync(webView)
		}

		func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
			_sync(webView)
		}

		func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
			_sync(webView)
		}

		func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
			_sync(webView)
		}

		func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
			_sync(webView)
		}
	}
}
