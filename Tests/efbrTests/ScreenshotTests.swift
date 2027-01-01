import AppKit
import Testing
@testable import efbr

/// `ECOPUB_SCREENSHOTS=<dir> swift test` renders every window and state offscreen.
@MainActor
@Suite struct ScreenshotTests {
  nonisolated static let directory = ProcessInfo.processInfo.environment["ECOPUB_SCREENSHOTS"]

  @Test(.enabled(if: ScreenshotTests.directory != nil)) func render() async throws {
    _ = NSApplication.shared
    let directory = URL(fileURLWithPath: try #require(Self.directory))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let themes: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
    func shot(_ name: String, _ view: () -> NSView) throws {
      for (theme, appearance) in themes {
        for scale in [1, 2] {
          try SnapshotRenderer.png(of: view(), appearance: appearance, scale: CGFloat(scale))
            .write(to: directory.appendingPathComponent("\(name)-\(theme)@\(scale)x.png"))
        }
      }
    }
    func content(_ name: String, _ window: NSWindow) throws {
      let view = try #require(window.contentView)
      for (theme, appearance) in themes {
        window.appearance = NSAppearance(named: appearance)
        for scale in [1, 2] {
          window.contentView = NSView()
          try SnapshotRenderer.png(of: view, appearance: appearance, scale: CGFloat(scale))
            .write(to: directory.appendingPathComponent("\(name)-\(theme)@\(scale)x.png"))
          window.contentView = view
        }
      }
    }

    try menuBar(to: directory)

    let demo = AppModel(store: MemoryStore(), startPolling: false)
    await demo.refresh()
    let mock = account(MockAPI())
    await mock.refresh()
    for (name, model) in [("menu-demo", demo), ("menu-account", mock)] {
      let menu = StatusMenu(model: model, versionTag: sampleInfo.tag)
      menu.rebuild()
      try shot(name) {
        menu.rebuild()
        return SnapshotRenderer.preview(of: menu)
      }
    }

    let defaults = try #require(UserDefaults(suiteName: "efbr-tests-shots"))
    defer { defaults.removePersistentDomain(forName: "efbr-tests-shots") }
    let off = AppModel(store: MemoryStore(), startPolling: false, defaults: defaults)
    off.setEnabled(false)
    let offMenu = StatusMenu(model: off, versionTag: sampleInfo.tag)
    try shot("menu-off") {
      offMenu.rebuild()
      return SnapshotRenderer.preview(of: offMenu)
    }

    // The picture of the README, without the candidate suffix.
    let readme = StatusMenu(model: demo, versionTag: "v0.0.2")
    readme.rebuild()
    try SnapshotRenderer.png(of: SnapshotRenderer.preview(of: readme), appearance: .aqua, scale: 2)
      .write(to: directory.appendingPathComponent("readme-menu@2x.png"))

    let many = account(MockAPI(levels: Array(repeating: (50, true), count: 10)))
    await many.refresh()
    for (name, model) in [("settings-empty", demo), ("settings-stored", mock), ("settings-many", many), ("settings-off", off)] {
      let settings = SettingsWindow(model: model, loginItem: MockLoginItem())
      settings.reload()
      for tab in SettingsWindow.Tab.allCases {
        settings.select(tab)
        try content("\(name)-\(tab.rawValue.lowercased())", settings.window)
      }
    }

    let icon = testIcon()
    func updater(_ name: String, published: Bool = true, method: UpdateMethod = .standalone("/Users/you/efbr", installerHash: String(repeating: "0", count: 64)),
                 prepares: Bool = true, run: Bool = false, info: BuildInfo = sampleInfo,
                 fetch: @escaping () async throws -> (Data, URLResponse)) async throws -> Updater {
      let updater = Updater(info: info, method: { method }, icon: icon, hasPublishedRelease: published,
                            fetch: { _ in try await fetch() }, open: { _ in }, prepare: { _ in prepares })
      updater.render()
      updater.check()
      if name != "checking" { _ = await eventually { updater.state != .checking } }
      if run {
        updater.runButton.performClick(nil)
        _ = await eventually { !updater.hint.isHidden }
      }
      try content("updates-" + name, updater.window)
      return updater
    }
    struct Offline: Error {}
    let gated = try await updater("first-release", published: false) { releaseResponse("v0.0.2") }
    _ = try await updater("checking") {
      try await Task.sleep(for: .seconds(30))
      return releaseResponse("v0.0.2")
    }
    let stable = BuildInfo(info: ["CFBundleShortVersionString": "0.0.1"])
    _ = try await updater("current", info: stable) { releaseResponse("v0.0.1") }
    let available = try await updater("available") { releaseResponse("v0.0.2") }
    _ = try await updater("available-prefilled", run: true) { releaseResponse("v0.0.2") }
    _ = try await updater("available-copy", prepares: false, run: true) { releaseResponse("v0.0.2") }
    _ = try await updater("available-unknown", method: .unknown) { releaseResponse("v0.0.2") }
    _ = try await updater("failed") { throw Offline() }

    for (name, source) in [("about", gated), ("about-update", available)] {
      let about = AboutWindow(info: sampleInfo, icon: icon, updater: source)
      about.render()
      try content(name, about.window)
    }
  }

  /// One sheet of every state of the status item.
  private func menuBar(to directory: URL) throws {
    var states: [(state: StatusIcon.State, showsPercentage: Bool)] = ([
      .noKey, .noData(outletOff: false), .off, .noData(outletOff: true),
    ] + [0, 9, 73, 100].map { .charge($0, isCharging: false, outletOff: false) } + [
      .charge(73, isCharging: true, outletOff: false), .charge(100, isCharging: true, outletOff: false),
      .charge(73, isCharging: false, outletOff: true), .charge(100, isCharging: true, outletOff: true),
    ]).map { ($0, true) }
    states += [(.charge(73, isCharging: true, outletOff: false), false), (.charge(73, isCharging: false, outletOff: true), false)]
    let themes: [(String, NSAppearance.Name, NSColor, NSColor)] = [
      ("light", .aqua, .black, .white), ("dark", .darkAqua, .white, NSColor(white: 0.15, alpha: 1)),
    ]
    for (theme, appearance, ink, paper) in themes {
      for scale in [1, 2, 8] {
        let cell: CGFloat = 32
        let size = NSSize(width: cell * CGFloat(states.count), height: 30)
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
          paper.setFill()
          NSRect(origin: .zero, size: size).fill()
          for (index, state) in states.enumerated() {
            let image = StatusIcon.image(state.state, showsPercentage: state.showsPercentage)
            // Template images are tinted by the menu bar; do the same here.
            let tinted = !image.isTemplate ? image : NSImage(size: image.size, flipped: false) { rect in
              image.draw(in: rect)
              ink.set()
              rect.fill(using: .sourceIn)
              return true
            }
            tinted.draw(in: NSRect(x: cell * CGFloat(index) + 5, y: 4, width: image.size.width, height: image.size.height))
          }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!
          .write(to: directory.appendingPathComponent("menubar-\(theme)@\(scale)x.png"))
      }
    }
  }
}
