import AppKit
import EcoFlowKit

/// A store with nothing in it: previews never read the Keychain.
struct EmptyStore: CredentialStore {
  func read() -> StoredCredentials { .none }
  func save(_ credentials: Credentials) -> Bool { false }
  func remove() -> Bool { false }
}

/// Draws views into PNG files without showing them (`--snapshot <path>` and the tests).
@MainActor
enum SnapshotRenderer {
  static func render(to url: URL) async -> Int32 {
    // Its own empty settings: the saved Enabled switch must not hide the sample devices.
    let defaults = UserDefaults(suiteName: "efbr-snapshot") ?? .standard
    let model = AppModel(store: EmptyStore(), startPolling: false, defaults: defaults)
    await model.refresh()
    let menu = StatusMenu(model: model, versionTag: BuildInfo(info: Bundle.main.infoDictionary).tag)
    menu.rebuild()
    do {
      try png(of: preview(of: menu), appearance: .aqua, scale: 2).write(to: url)
      print("snapshot: \(url.path)")
      return 0
    } catch {
      print("snapshot failed: \(error.localizedDescription)")
      return 1
    }
  }

  /// The menu content as one view, at the width NSMenu computes for it. AppKit draws the real
  /// menu, so this is a likeness only. Rows are placed by frame, and a menu item view goes into
  /// a wrapper: AppKit keeps its origin at zero.
  static func preview(of status: StatusMenu) -> NSView {
    let menu = status.menu
    let width = menu.size.width
    var about: NSView?
    let rows: [NSView] = menu.items.map { item in
      if item.isSeparatorItem {
        let row = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 11))
        let line = NSBox(frame: NSRect(x: MenuRowView.inset, y: 5, width: width - MenuRowView.inset - MenuRowView.trailingInset, height: 1))
        line.boxType = .separator
        row.addSubview(line)
        return row
      }
      let view: NSView
      if let own = item.view {
        view = own
      } else {
        let title = Views.label(item.title, size: NSFont.menuFont(ofSize: 0).pointSize)
        view = MenuRowView(views: item.keyEquivalent.isEmpty
          ? [title, spacer()] + (item.hasSubmenu ? [Views.label("›", size: 13)] : [])
          : [title, spacer(), Views.label("⌘" + item.keyEquivalent.uppercased(), size: 13, color: .secondaryLabelColor)])
      }
      let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: width, height: view.frame.height))
      wrapper.addSubview(view)
      if item.state == .on {
        let mark = Views.label("✓", size: NSFont.menuFont(ofSize: 0).pointSize)
        mark.setFrameOrigin(NSPoint(x: 8, y: (view.frame.height - mark.frame.height) / 2))
        wrapper.addSubview(mark)
      }
      view.setFrameSize(NSSize(width: width, height: view.frame.height))
      if item === status.aboutItem { about = wrapper }
      return wrapper
    }
    let padding: CGFloat = 6
    let height = rows.reduce(2 * padding) { $0 + $1.frame.height }
    let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    var top = height - padding
    for row in rows {
      top -= row.frame.height
      row.setFrameOrigin(NSPoint(x: 0, y: top))
      container.addSubview(row)
    }
    if let about { status.placeVersion(in: about, row: about.bounds) }
    return container
  }

  static func png(of view: NSView, appearance: NSAppearance.Name, scale: CGFloat) throws -> Data {
    let background = NSBox()
    background.boxType = .custom
    background.borderWidth = 0
    background.fillColor = .windowBackgroundColor
    background.contentViewMargins = .zero
    background.appearance = NSAppearance(named: appearance)
    // A view without constraints has no fitting size; its frame is the size then.
    let size = view.fittingSize.height == 0 ? view.frame.size : view.fittingSize
    view.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.isReleasedWhenClosed = false
    background.frame = view.frame
    background.contentView = view
    window.contentView = background
    background.layoutSubtreeIfNeeded()
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    rep.size = size
    background.cacheDisplay(in: background.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
  }
}
