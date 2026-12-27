import AppKit

@MainActor
final class AboutWindow: NSObject {
  private static let width: CGFloat = 300

  private let info: BuildInfo
  private let icon: NSImage
  private let updater: Updater
  private let open: (URL) -> Void
  private(set) lazy var window: NSWindow = Views.window(title: "About EcoPub")

  private(set) var updateLink: NSButton?
  private(set) var releaseNotesLink: NSButton?

  init(info: BuildInfo, icon: NSImage, updater: Updater,
       open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
    self.info = info
    self.icon = icon
    self.updater = updater
    self.open = open
    super.init()
  }

  func show() {
    render()
    Views.present(window)
  }

  func render() {
    updateLink = nil
    var views: [NSView] = [Views.icon(icon, side: 112), Views.label(Project.name, size: 20, bold: true)]
    for line in [info.versionLine, info.releasedLine].compactMap({ $0 }) {
      let field = Views.label(line, size: 12, color: .secondaryLabelColor)
      field.isSelectable = true
      views.append(field)
    }
    if updater.state == .noRelease {
      views.append(Views.label(Project.noReleaseMessage, size: 12, color: .secondaryLabelColor))
    } else if let tag = updater.availableTag {
      let link = Views.link("Update available \(tag)", self, #selector(showUpdate))
      updateLink = link
      views.append(link)
    }
    let notes = Views.link("Release Notes", self, #selector(releaseNotes))
    notes.isEnabled = updater.state != .noRelease
    releaseNotesLink = notes
    let links = NSStackView(views: [
      notes, Views.label("·", color: .tertiaryLabelColor),
      Views.link("GitHub", self, #selector(github)), Views.label("·", color: .tertiaryLabelColor),
      Views.link("Report an Issue", self, #selector(report)),
    ])
    links.spacing = 6
    let license = Views.label("MIT License", size: 11, color: .secondaryLabelColor)
    let copyright = Views.label(Project.copyright, size: 11, color: .secondaryLabelColor)
    views += [links, license, copyright]

    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(12, after: views[0])
    stack.setCustomSpacing(16, after: views[views.count - 4])
    stack.setCustomSpacing(4, after: links)
    stack.setCustomSpacing(4, after: license)
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
    window.contentView = stack
    Views.fit(window)
  }

  @objc private func showUpdate() { updater.show() }
  @objc private func releaseNotes() { open(Project.releases) }
  @objc private func github() { open(Project.repository) }
  @objc private func report() { open(Project.newIssue) }
}
