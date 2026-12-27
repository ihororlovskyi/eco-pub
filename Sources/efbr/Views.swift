import AppKit

/// Small AppKit helpers shared by the three windows.
@MainActor
enum Views {
  static func label(_ text: String, size: CGFloat = NSFont.systemFontSize, bold: Bool = false,
                    color: NSColor = .labelColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    field.textColor = color
    return field
  }

  static func paragraph(_ text: String, width: CGFloat, color: NSColor = .secondaryLabelColor,
                        alignment: NSTextAlignment = .center) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.alignment = alignment
    field.textColor = color
    field.isSelectable = false
    field.widthAnchor.constraint(equalToConstant: width).isActive = true
    field.preferredMaxLayoutWidth = width
    return field
  }

  // No Return key equivalent: a default button would turn blue.
  static func button(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    NSButton(title: title, target: target, action: action)
  }

  static func link(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.isBordered = false
    button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    button.contentTintColor = .linkColor
    return button
  }

  static func icon(_ image: NSImage, side: CGFloat) -> NSImageView {
    let view = NSImageView(image: image)
    view.imageScaling = .scaleProportionallyUpOrDown
    view.setAccessibilityElement(false)
    view.widthAnchor.constraint(equalToConstant: side).isActive = true
    view.heightAnchor.constraint(equalToConstant: side).isActive = true
    return view
  }

  static func separator(width: CGFloat) -> NSBox {
    let line = NSBox()
    line.boxType = .separator
    line.widthAnchor.constraint(equalToConstant: width).isActive = true
    return line
  }

  static func window(title: String) -> NSWindow {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.title = title
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.autorecalculatesKeyViewLoop = true
    return window
  }

  /// Resizes to the content and keeps the title bar where it is.
  static func fit(_ window: NSWindow) {
    guard let content = window.contentView else { return }
    let top = window.frame.maxY
    content.layoutSubtreeIfNeeded()
    window.setContentSize(content.fittingSize)
    if window.isVisible { window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top)) }
  }

  static func present(_ window: NSWindow) {
    if !window.isVisible { window.center() }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
}
