import AppKit
import EcoFlowKit

/// Grouped sections as in System Settings. Stored keys are never loaded back into the fields.
@MainActor
final class SettingsWindow: NSObject, NSTextFieldDelegate {
  private static let width: CGFloat = 440
  private static let fieldWidth: CGFloat = 230

  private let model: AppModel
  private let loginItem: LoginItem

  let enabled = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  let login = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  let accessKey = NSSecureTextField()
  let secretKey = NSSecureTextField()
  let server = NSPopUpButton(frame: .zero, pullsDown: false)
  private(set) lazy var forgetButton = Views.button("Forget keys", self, #selector(forget))
  private(set) lazy var cancelButton = Views.button("Cancel", self, #selector(cancel))
  private(set) lazy var saveButton = Views.button("Save", self, #selector(save))
  private(set) lazy var loginNote = Views.paragraph("", width: Self.width - 28, alignment: .left)
  private(set) lazy var keysNote = Views.paragraph("", width: Self.width - 28, alignment: .left)
  private(set) lazy var window: NSWindow = makeWindow()

  init(model: AppModel, loginItem: LoginItem) {
    self.model = model
    self.loginItem = loginItem
    super.init()
  }

  func show() {
    if !window.isVisible { reload() }
    Views.present(window)
  }

  /// Discards unsaved input and reads the current state.
  func reload() {
    _ = window
    accessKey.stringValue = ""
    secretKey.stringValue = ""
    let placeholder = model.hasStoredKeys ? "••••••••••••" : ""
    accessKey.placeholderString = placeholder
    secretKey.placeholderString = placeholder
    server.selectItem(at: Region.allCases.firstIndex(of: model.storedRegion ?? .europe) ?? 0)
    forgetButton.isEnabled = model.hasStoredKeys
    keysNote.stringValue = "Create them at the EcoFlow Developer Platform, section Access Key. "
      + "They are stored in your login Keychain."
    keysNote.textColor = .secondaryLabelColor
    updateSave()
    showEnabled()
    reloadLogin()
    Views.fit(window)
  }

  /// The menu can switch it too, also while this window is open.
  func showEnabled() { enabled.state = model.isEnabled ? .on : .off }

  @objc private func toggleEnabled() { model.setEnabled(enabled.state == .on) }

  private func reloadLogin(error: String? = nil) {
    login.state = loginItem.isEnabled || loginItem.needsApproval ? .on : .off
    let note = error ?? (loginItem.needsApproval ? "Allow EcoPub in System Settings, General, Login Items." : "")
    loginNote.stringValue = note
    loginNote.superview?.isHidden = note.isEmpty
  }

  func controlTextDidChange(_ notification: Notification) { updateSave() }

  private func updateSave() {
    saveButton.isEnabled = [accessKey, secretKey].allSatisfy {
      !$0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  @objc private func toggleLogin() {
    do {
      try loginItem.set(login.state == .on)
      reloadLogin()
      if loginItem.needsApproval { loginItem.openSystemSettings() }
    } catch {
      reloadLogin(error: error.localizedDescription)
    }
    Views.fit(window)
  }

  private func showKeysError(_ message: String) {
    keysNote.stringValue = message
    keysNote.textColor = .systemRed
    Views.fit(window)
  }

  @objc private func save() {
    guard saveButton.isEnabled else { return }
    let region = Region.allCases[max(server.indexOfSelectedItem, 0)]
    if model.saveKeys(accessKey: accessKey.stringValue, secretKey: secretKey.stringValue, region: region) {
      reload()
      window.close()
    } else {
      showKeysError("Could not save the keys to Keychain.")
    }
  }

  @objc private func cancel() {
    reload()
    window.close()
  }

  @objc private func forget() {
    if model.forgetKeys() {
      reload()
    } else {
      showKeysError("Could not remove the keys from Keychain.")
    }
  }

  private func makeWindow() -> NSWindow {
    let window = Views.window(title: "EcoPub Settings")
    enabled.target = self
    enabled.action = #selector(toggleEnabled)
    enabled.setAccessibilityLabel("Enabled")
    login.target = self
    login.action = #selector(toggleLogin)
    login.setAccessibilityLabel("Launch at Login")
    for (field, name) in [(accessKey, "Access key"), (secretKey, "Secret key")] {
      field.delegate = self
      // Return saves, without a default button that would turn blue.
      field.target = self
      field.action = #selector(save)
      field.cell?.sendsActionOnEndEditing = false
      field.setAccessibilityLabel(name)
      field.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
    }
    server.addItems(withTitles: Region.allCases.map(\.title))
    server.setAccessibilityLabel("Server")
    server.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
    cancelButton.keyEquivalent = "\u{1b}"

    let buttons = NSStackView(views: [forgetButton, NSView(), cancelButton, saveButton])
    let stack = NSStackView(views: [
      section("General", [
        row(Views.label("Enabled"), enabled),
        row(Views.label("Launch at Login"), login),
        note(loginNote),
      ]),
      section("EcoFlow developer keys", [
        row(Views.label("Access key"), accessKey),
        row(Views.label("Secret key"), secretKey),
        row(Views.label("Server"), server),
        note(keysNote),
      ]),
      buttons,
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
    for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalToConstant: Self.width).isActive = true }
    window.contentView = stack
    return window
  }

  private func row(_ leading: NSView, _ trailing: NSView) -> NSView {
    let row = NSStackView(views: [leading, NSView(), trailing])
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return row
  }

  private func note(_ text: NSTextField) -> NSView {
    let row = NSStackView(views: [text])
    row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    return row
  }

  private func section(_ header: String, _ rows: [NSView]) -> NSView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.spacing = 0
    for (index, row) in rows.enumerated() {
      // A hidden note keeps no separator above it.
      if index > 0, row !== loginNote.superview {
        let line = Views.separator(width: Self.width - 28)
        stack.addArrangedSubview(line)
      }
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    let card = NSBox()
    card.boxType = .custom
    card.cornerRadius = 10
    card.borderWidth = 1
    card.borderColor = .separatorColor
    card.fillColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.05) : .white
    }
    card.contentViewMargins = .zero
    let content = NSView()
    card.contentView = content
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    let group = NSStackView(views: [Views.label(header, bold: true), card])
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = 8
    card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
    return group
  }
}
