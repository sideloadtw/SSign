//
//  LibraryCellView.swift
//  Feather
//
//  SSign v1.4 組D：專案卡片（照 LCSign 工作區清單）。
//  圖示／名稱／Bundle ID／版本／簽名狀態一列看完；
//  點卡片進簽名工作區，右側膠囊是主操作（未簽＝簽名、已簽＝安裝），
//  「…」選單放分享／重新簽名／資訊／刪除，不必靠長按猜。
//

import SwiftUI
import NimbleExtensions
import NimbleViews

// MARK: - View
struct LibraryCellView: View {
	@Environment(\.editMode) private var editMode
	@ObservedObject private var updateManager = UpdateManager.shared
	@State private var _signedUpdateConfirmation: AppUpdate?
	@State private var _isSignedUpdateConfirmationPresented = false

	var certInfo: Date.ExpirationInfo? {
		Storage.shared.getCertificate(from: app)?.expiration?.expirationInfo()
	}

	var certRevoked: Bool {
		Storage.shared.getCertificate(from: app)?.revoked == true
	}

	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	@Binding var selectedInstallAppPresenting: AnyApp?
	@Binding var selectedAppUUIDs: Set<String>

	// MARK: Selections
	private var _isSelected: Bool {
		guard let uuid = app.uuid else { return false }
		return selectedAppUUIDs.contains(uuid)
	}

	private func _toggleSelection() {
		guard let uuid = app.uuid else { return }
		if selectedAppUUIDs.contains(uuid) {
			selectedAppUUIDs.remove(uuid)
		} else {
			selectedAppUUIDs.insert(uuid)
		}
	}

	// MARK: Body
	var body: some View {
		let isEditing = editMode?.wrappedValue == .active

		HStack(alignment: .center, spacing: 12) {
			if isEditing {
				Button {
					_toggleSelection()
				} label: {
					Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
						.foregroundColor(_isSelected ? .accentColor : .secondary)
						.font(.title2)
						.frame(width: 28, alignment: .center)
				}
				.buttonStyle(.borderless)
				.accessibilityLabel(_isSelected ? "取消選取" : "選取")
			}

			_appIcon(for: app)

			VStack(alignment: .leading, spacing: 3) {
				Text(app.name ?? .localized("Unknown"))
					.font(.headline)
					.lineLimit(1)
					.multilineTextAlignment(.leading)

				Text(app.identifier ?? .localized("Unknown"))
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.middle)
					.multilineTextAlignment(.leading)

				HStack(spacing: 6) {
					_statusChip
					if let version = app.version {
						_chip("版本 \(version)", color: .secondary)
					}
					if updateManager.update(for: app) != nil {
						_chip("有更新", color: .accentColor)
					}
				}
				.padding(.top, 1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if !isEditing {
				VStack(alignment: .trailing, spacing: 8) {
					_buttonActions(for: app)

					Menu {
						_contextActions(for: app)
						Divider()
						_contextActionsExtra(for: app)
						Divider()
						_actions(for: app)
					} label: {
						Image(systemName: "ellipsis.circle")
							.font(.title3)
							.foregroundStyle(.secondary)
							.frame(width: 28, height: 28, alignment: .center)
							.contentShape(Rectangle())
					}
					.buttonStyle(.borderless)
					.accessibilityLabel("更多操作")
				}
			}
		}
		.padding(12)
		.background(
			RoundedRectangle(cornerRadius: 18, style: .continuous)
				.fill(_isSelected && isEditing ? Color.accentColor.opacity(0.12) : Color(.quaternarySystemFill))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 18, style: .continuous)
				.strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
		)
		.contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
		.onTapGesture {
			if isEditing {
				_toggleSelection()
			} else {
				// LCSign：點專案進工作區（注入／修改／簽名都在裡面）
				selectedSigningAppPresenting = AnyApp(base: app)
			}
		}
		.swipeActions {
			if !isEditing {
				_actions(for: app)
			}
		}
		.contextMenu {
			if !isEditing {
				_contextActions(for: app)
				Divider()
				_contextActionsExtra(for: app)
				Divider()
				_actions(for: app)
			}
		}
		.confirmationDialog(
			.localized("Update Available"),
			isPresented: $_isSignedUpdateConfirmationPresented,
			titleVisibility: .visible
		) {
			Button(.localized("Install Current Version"), systemImage: "square.and.arrow.down") {
				selectedInstallAppPresenting = AnyApp(base: app)
			}
			if let update = _signedUpdateConfirmation {
				Button(.localized("Download Update"), systemImage: "arrow.down.circle") {
					_startUpdateDownload(update)
				}
			}
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			if let update = _signedUpdateConfirmation {
				Text(verbatim: "\(update.appName) \(update.remoteVersion)")
			}
		}
	}

	/// 簽名狀態徽章：未簽名／已簽名（證書撤銷時改紅字提示）
	@ViewBuilder
	private var _statusChip: some View {
		if app.isSigned && certRevoked {
			_chip("證書已撤銷", color: .red)
		} else if app.isSigned {
			_chip("已簽名", color: .green)
		} else {
			_chip("未簽名", color: .orange)
		}
	}

	private func _chip(_ title: String, color: Color) -> some View {
		Text(title)
			.font(.caption2.bold())
			.lineLimit(1)
			.padding(.horizontal, 7)
			.padding(.vertical, 3)
			.background(color.opacity(0.15))
			.foregroundStyle(color)
			.clipShape(Capsule())
	}
}

// MARK: - Extension: View
extension LibraryCellView {
	private func _appIcon(for app: AppInfoPresentable) -> some View {
		FRAppIconView(app: app, size: 56)
			.overlay(alignment: .topTrailing) {
				if updateManager.update(for: app) != nil {
					Image(systemName: "arrow.down.circle.fill")
						.font(.system(size: 18, weight: .semibold))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, Color.accentColor)
						.background(
							Circle()
								.fill(Color(.systemBackground))
								.frame(width: 20, height: 20)
						)
						.offset(x: 5, y: -5)
						.accessibilityLabel(.localized("Update Available"))
				}
			}
	}

	@ViewBuilder
	private func _actions(for app: AppInfoPresentable) -> some View {
		Button("刪除專案", systemImage: "trash", role: .destructive) {
			Storage.shared.deleteApp(for: app)
		}
	}

	@ViewBuilder
	private func _contextActions(for app: AppInfoPresentable) -> some View {
		Button("開啟工作區", systemImage: "signature") {
			selectedSigningAppPresenting = AnyApp(base: app)
		}
		Button("App 資訊", systemImage: "info.circle") {
			selectedInfoAppPresenting = AnyApp(base: app)
		}
	}

	@ViewBuilder
	private func _contextActionsExtra(for app: AppInfoPresentable) -> some View {
		if let update = updateManager.update(for: app) {
			Button(.localized("Update"), systemImage: "arrow.down.circle") {
				if app.isSigned {
					_signedUpdateConfirmation = update
					_isSignedUpdateConfirmationPresented = true
				} else {
					_startUpdateDownload(update)
				}
			}
		}

		if app.isSigned {
			Button(.localized("Install"), systemImage: "square.and.arrow.down") {
				selectedInstallAppPresenting = AnyApp(base: app)
			}
			if let id = app.identifier {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					UIApplication.openApp(with: id)
				}
			}
			Button("分享已簽名 IPA", systemImage: "square.and.arrow.up") {
				selectedInstallAppPresenting = AnyApp(base: app, archive: true)
			}
		} else {
			Button("開始簽名", systemImage: "signature") {
				selectedSigningAppPresenting = AnyApp(base: app)
			}
		}
	}

	/// 主操作膠囊：未簽＝簽名、已簽＝安裝（顯示證書到期／撤銷）、有更新＝更新
	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if let update = updateManager.update(for: app) {
				if app.isSigned {
					Button {
						_signedUpdateConfirmation = update
						_isSignedUpdateConfirmationPresented = true
					} label: {
						FRExpirationPillView(
							title: .localized("Install"),
							revoked: certRevoked,
							expiration: certInfo
						)
					}
				} else {
					Button {
						_startUpdateDownload(update)
					} label: {
						FRExpirationPillView(
							title: .localized("Update"),
							revoked: false,
							expiration: nil
						)
					}
				}
			} else if app.isSigned {
				Button {
					selectedInstallAppPresenting = AnyApp(base: app)
				} label: {
					FRExpirationPillView(
						title: .localized("Install"),
						revoked: certRevoked,
						expiration: certInfo
					)
				}
			} else {
				Button {
					selectedSigningAppPresenting = AnyApp(base: app)
				} label: {
					FRExpirationPillView(
						title: .localized("Sign"),
						revoked: false,
						expiration: nil
					)
				}
			}
		}
		.buttonStyle(.borderless)
	}

	private func _startUpdateDownload(_ update: AppUpdate) {
		_ = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "FeatherManualDownload_Update_\(update.localUUID)",
			sourceProvenance: update.sourceProvenance
		)
	}
}
