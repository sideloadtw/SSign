//
//  InstallationView.swift
//  SSign
//
//  SSign v1.4：LCSign 式安裝節點選擇（取代 Feather 的安裝類型／伺服器類型／
//  localhost／SSL 證書／IDevice 那套設定）。進頁面自動量測延遲，
//  可手動選節點或開「自動選擇最快」。
//

import SwiftUI
import NimbleViews

// MARK: - View
struct InstallationView: View {
	@AppStorage(InstallNodeSettings.selectedNodeKey) private var _selectedNodeRaw: String = InstallNode.local.rawValue
	@AppStorage(InstallNodeSettings.autoSelectKey) private var _autoSelect: Bool = true
	@AppStorage(InstallNodeSettings.tokenKey) private var _token: String = ""

	/// 各節點延遲（ms）；nil = 量測中或不可用，以 _measuring 區分
	@State private var _latencies: [InstallNode: Int] = [:]
	@State private var _unavailable: Set<InstallNode> = []
	@State private var _measuring = false
	/// 自動模式量測後實際會用的節點（打勾顯示用）
	@State private var _resolvedNode: InstallNode?

	private var _selectedNode: InstallNode {
		InstallNode(rawValue: _selectedNodeRaw) ?? .local
	}

	/// 目前生效的節點：自動模式看量測結果，手動看選擇
	private var _effectiveNode: InstallNode {
		_autoSelect ? (_resolvedNode ?? _selectedNode) : _selectedNode
	}

	// MARK: Body
	var body: some View {
		NBList("安裝節點") {
			Section {
				ForEach(InstallNode.allCases) { node in
					_nodeRow(node)
				}
			} header: {
				Text("節點")
			} footer: {
				Text("本機安裝（Semi Local）：IPA 由裝置內建伺服器供應、零上傳，直接跳安裝彈窗，安裝期間請勿關閉 SSign。R2／新加坡節點：把已簽名 IPA 上傳後再安裝，不需保持 App 開啟；更新 SSign 自己一律走 R2。")
			}

			Section {
				Toggle("自動選擇最快", systemImage: "bolt.fill", isOn: $_autoSelect)
				Button {
					Task { await _measureAll() }
				} label: {
					Label("重新量測延遲", systemImage: "arrow.clockwise")
				}
				.disabled(_measuring)
			} footer: {
				Text("自動選擇最快：預設用本機 Semi Local（零上傳）；失敗可換 R2 節點重試。點選上方任一節點會改為手動選擇。")
			}

			Section {
				SecureField("節點 Token", text: $_token)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
			} header: {
				Text("新加坡節點")
			} footer: {
				Text("上傳 IPA 到新加坡節點時的身分驗證（X-SSign-Token），使用新加坡節點必填；本機安裝不需要。")
			}
		}
		.task {
			// 舊版只存 modeKey 的使用者：把推導出的節點寫回新鍵，顯示才一致
			if UserDefaults.standard.string(forKey: InstallNodeSettings.selectedNodeKey) == nil {
				_selectedNodeRaw = InstallNodeSettings.selectedNode.rawValue
			}
			await _measureAll()
		}
		.onChange(of: _autoSelect) { auto in
			InstallNodeSettings.autoSelect = auto
			if auto {
				Task { await _measureAll() }
			}
		}
	}

	@ViewBuilder
	private func _nodeRow(_ node: InstallNode) -> some View {
		Button {
			_autoSelect = false
			InstallNodeSettings.autoSelect = false
			_selectedNodeRaw = node.rawValue
			InstallNodeSettings.selectedNode = node
		} label: {
			HStack(spacing: 12) {
				Image(systemName: node == .local ? "iphone" : (node == .r2 ? "bolt.fill" : "server.rack"))
					.foregroundStyle(.secondary)
					.frame(width: 24)
				VStack(alignment: .leading, spacing: 2) {
					Text(node.displayName)
						.foregroundStyle(.primary)
					Text(node.subtitle)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				Spacer()
				_latencyLabel(node)
				if _effectiveNode == node {
					Image(systemName: "checkmark")
						.font(.body.bold())
						.foregroundStyle(Color.accentColor)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}

	@ViewBuilder
	private func _latencyLabel(_ node: InstallNode) -> some View {
		if node == .local {
			Text("本機")
				.font(.footnote)
				.foregroundStyle(.secondary)
		} else if let latency = _latencies[node] {
			Text("\(latency) ms")
				.font(.footnote.monospacedDigit())
				.foregroundStyle(.green)
		} else if _unavailable.contains(node) {
			Text("無法連線")
				.font(.footnote)
				.foregroundStyle(.red)
		} else {
			ProgressView()
				.controlSize(.small)
		}
	}

	/// 量測全部節點延遲並更新自動模式的生效節點
	private func _measureAll() async {
		guard !_measuring else { return }
		_measuring = true
		defer { _measuring = false }

		_latencies[.local] = await InstallNodeManager.measureLatency(.local)
		if let latency = await InstallNodeManager.measureLatency(.singapore) {
			_latencies[.singapore] = latency
			_latencies[.r2] = latency
			_unavailable.remove(.singapore)
			_unavailable.remove(.r2)
		} else {
			_latencies[.singapore] = nil
			_latencies[.r2] = nil
			_unavailable.insert(.singapore)
			_unavailable.insert(.r2)
		}
		_resolvedNode = await InstallNodeManager.resolveInstallNode()
	}
}
