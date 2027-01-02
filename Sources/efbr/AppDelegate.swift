import AppKit
import EcoFlowKit
import Observation

@main
enum EcoPubMain {
  @MainActor
  static func main() {
    let app = NSApplication.shared
    // Menu bar only: no Dock icon, also when run as a bare SwiftPM executable.
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

enum LaunchMode: Equatable {
  case app(forceDemo: Bool)
  case snapshot(path: String)
  /// `--snapshot` without a file: stop, and never start the app that reads the keys.
  case usage

  init(arguments: [String]) {
    guard let i = arguments.firstIndex(of: "--snapshot") else {
      self = .app(forceDemo: arguments.contains("--demo"))
      return
    }
    guard i + 1 < arguments.count, !arguments[i + 1].hasPrefix("-") else {
      self = .usage
      return
    }
    self = .snapshot(path: arguments[i + 1])
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var model: AppModel!
  private var statusItem: NSStatusItem!
  private var statusMenu: StatusMenu!
  private var settings: SettingsWindow!
  private var updater: Updater!
  private var about: AboutWindow!

  func applicationDidFinishLaunching(_ notification: Notification) {
    let forceDemo: Bool
    switch LaunchMode(arguments: CommandLine.arguments) {
    case .usage:
      FileHandle.standardError.write(Data("Usage: efbr --snapshot <file.png>\n".utf8))
      exit(2)
    case .snapshot(let path):
      Task { exit(await SnapshotRenderer.render(to: URL(fileURLWithPath: path))) }
      return
    case .app(let demo):
      forceDemo = demo
    }

    NSApp.mainMenu = Self.mainMenu()
    let info = BuildInfo(info: Bundle.main.infoDictionary)
    let icon: NSImage = NSApp.applicationIconImage
    model = AppModel(store: KeychainStore(), forceDemo: forceDemo, notifier: SystemNotifier.make())
    updater = Updater(
      info: info,
      method: {
        .detect(bundlePath: Bundle.main.bundlePath, sourceDirectory: info.sourceDirectory,
                installerHash: info.installerHash, publishedVersion: info.isPublished ? info.version : nil)
      },
      icon: icon)
    about = AboutWindow(info: info, icon: icon, updater: updater)
    settings = SettingsWindow(model: model, loginItem: SystemLoginItem())
    updater.onChange = { [unowned self] in
      if about.window.isVisible { about.render() }
    }
    statusMenu = StatusMenu(model: model, versionTag: info.tag, actions: .init(
      about: { [unowned self] in about.show() },
      settings: { [unowned self] in settings.show() },
      updates: { [unowned self] in updater.show() },
      quit: { NSApp.terminate(nil) }))
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.menu = statusMenu.menu
    observeModel()
  }

  /// Redraws the status item and the menu whenever something they read changes.
  private func observeModel() {
    withObservationTracking {
      if let button = statusItem.button {
        StatusIcon.apply(model.indicator, showsPercentage: model.showsPercentage, to: button)
      }
      settings.showEnabled()
      settings.showDevices()
      statusMenu.rebuild()
    } onChange: { [weak self] in
      Task { @MainActor in self?.observeModel() }
    }
  }

  /// Never shown, but it gives the windows Cmd-V, Cmd-W and the other standard shortcuts.
  static func mainMenu() -> NSMenu {
    let main = NSMenu()
    func submenu(_ title: String, _ items: [(String, Selector, String)]) {
      let menu = NSMenu(title: title)
      for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
      let item = NSMenuItem()
      item.submenu = menu
      main.addItem(item)
    }
    submenu("EcoPub", [("Quit EcoPub", #selector(NSApplication.terminate(_:)), "q")])
    submenu("Edit", [
      ("Undo", Selector(("undo:")), "z"),
      ("Cut", #selector(NSText.cut(_:)), "x"),
      ("Copy", #selector(NSText.copy(_:)), "c"),
      ("Paste", #selector(NSText.paste(_:)), "v"),
      ("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    submenu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
    return main
  }
}
