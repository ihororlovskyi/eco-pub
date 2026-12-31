import AppKit

/// Checks only on request, in one modeless window. It never runs a command.
@MainActor
final class Updater: NSObject {
  enum Failure: Error, Equatable {
    case offline, limited, notFound, response, version
  }

  enum State: Equatable {
    case noRelease, idle, checking, current, ahead
    case available(String)
    case failed(Failure)
  }

  private struct Release: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
  }

  private static let width: CGFloat = 480

  private let info: BuildInfo
  /// Asked again at every use: the clone may change while the app runs.
  private let method: () -> UpdateMethod
  private let icon: NSImage
  private let fetch: @MainActor (URL) async throws -> (Data, URLResponse)
  private let open: (URL) -> Void
  private let prepare: @MainActor (String) async -> Bool
  /// Returns false when the terminal does not run.
  private let activateTerminal: @MainActor () -> Bool
  /// Returns when the terminal has started or could not be started.
  private let launchTerminal: @MainActor () async -> Void
  private var terminalOpened = false
  /// A start can take seconds. Further clicks wait for it instead of asking macOS again.
  private(set) var isLaunchingTerminal = false
  /// The command already handed to the terminal, so repeated clicks open nothing new.
  private var handedOver: (command: String, attempt: Int, prepared: Bool)?
  /// Tells a late answer of an abandoned attempt from the current one with the same command.
  private var attempts = 0
  private(set) var state: State
  /// Lets About add or drop its update line.
  var onChange: () -> Void = {}

  init(info: BuildInfo,
       method: @escaping () -> UpdateMethod,
       icon: NSImage,
       hasPublishedRelease: Bool = Project.hasPublishedRelease,
       fetch: @escaping @MainActor (URL) async throws -> (Data, URLResponse) = Updater.download,
       open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
       prepare: @escaping @MainActor (String) async -> Bool = { await TerminalLauncher.prepare($0) },
       activateTerminal: @escaping @MainActor () -> Bool = { TerminalLauncher.activate() },
       launchTerminal: @escaping @MainActor () async -> Void = { await TerminalLauncher.open() }) {
    self.info = info
    self.method = method
    self.icon = icon
    self.fetch = fetch
    self.open = open
    self.prepare = prepare
    self.activateTerminal = activateTerminal
    self.launchTerminal = launchTerminal
    state = hasPublishedRelease ? .idle : .noRelease
    super.init()
  }

  static func download(_ url: URL) async throws -> (Data, URLResponse) {
    let config = URLSessionConfiguration.ephemeral
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForResource = 15
    let session = URLSession(configuration: config)
    defer { session.finishTasksAndInvalidate() }
    return try await session.data(from: url)
  }

  var availableTag: String? {
    if case .available(let tag) = state { return tag }
    return nil
  }

  /// Opening the window checks once; a known update stays as it is.
  func show() {
    render()
    Views.present(window)
    if availableTag == nil { check() }
  }

  @objc func check() {
    guard state != .noRelease, state != .checking else { return }
    state = .checking
    handedOver = nil
    // A terminal that is still starting stays the one to bring forward.
    if !isLaunchingTerminal { terminalOpened = false }
    copyRow.isHidden = true
    render()
    Task {
      if let current = info.fullVersion.flatMap(AppVersion.init) {
        do { state = try await latest(comparedTo: current) }
        catch { state = .failed(error as? Failure ?? .response) }
      } else {
        state = .failed(.version)
      }
      render()
    }
  }

  private func latest(comparedTo current: AppVersion) async throws -> State {
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await fetch(Project.latestRelease) } catch { throw Failure.offline }
    guard let http = response as? HTTPURLResponse, http.url == Project.latestRelease else { throw Failure.response }
    // GitHub answers 403 or 429 when this network address has used up its requests.
    if [403, 429].contains(http.statusCode) { throw Failure.limited }
    if http.statusCode == 404 { throw Failure.notFound }
    guard http.statusCode == 200, let release = try? JSONDecoder().decode(Release.self, from: data),
          !release.draft, !release.prerelease, let version = AppVersion(release.tag_name),
          version.candidate == nil
    else { throw Failure.response }
    if version > current {
      return .available("v" + version.numbers.map(String.init).joined(separator: "."))
    }
    return current > version ? .ahead : .current
  }

  @objc private func viewRelease() {
    guard let tag = availableTag else { return }
    // Never open a URL supplied by the response. The tags have no `v`.
    open(Project.releases.appendingPathComponent("tag").appendingPathComponent(String(tag.dropFirst())))
  }

  /// Only places the command at the prompt. The user starts it with Return.
  /// A repeated click brings the terminal forward; a new command or check prepares again.
  @objc private func runInTerminal() {
    guard availableTag != nil else { return }
    guard let command = method().command else { return render() }
    if let handedOver, handedOver.command == command {
      // Still being prepared, or offered to copy. A terminal that was quit has lost the command.
      if !handedOver.prepared || activateTerminal() { return }
    }
    // Recorded before the wait, so a double click cannot start a second one.
    attempts += 1
    let attempt = attempts
    handedOver = (command, attempt, false)
    Task {
      let prepared = await prepare(command)
      // A newer check or command has taken over meanwhile.
      guard availableTag != nil, handedOver?.attempt == attempt else { return }
      handedOver = (command, attempt, prepared)
      copyRow.isHidden = prepared
      hint.stringValue = prepared
        ? "The command is ready in the terminal. Press Return there to run it."
        : "Copy the command, paste it in the terminal and press Return."
      hint.isHidden = false
      Views.fit(window)
    }
  }

  @objc private func copyCommand() {
    guard let command = method().command else { return render() }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(command, forType: .string)
  }

  /// Opens the terminal once, and again after the user has quit it: a running one may open a window
  /// on every further request.
  @objc private func openTerminal() {
    // Until it has started, the terminal does not count as running.
    if isLaunchingTerminal || (terminalOpened && activateTerminal()) { return }
    terminalOpened = true
    isLaunchingTerminal = true
    Task {
      await launchTerminal()
      isLaunchingTerminal = false
    }
  }

  private(set) lazy var releaseButton = Views.button("View Release on GitHub", self, #selector(viewRelease))
  private(set) lazy var checkButton = Views.button("Check for Updates", self, #selector(check))
  private(set) lazy var runButton = Views.button("Run in Terminal", self, #selector(runInTerminal))
  private(set) lazy var openTerminalButton = Views.button("Open Terminal", self, #selector(openTerminal))
  private(set) lazy var copyRow = NSStackView(views: [
    Views.button("Copy Command", self, #selector(copyCommand)),
    openTerminalButton,
  ])
  private(set) lazy var command = Views.paragraph("", width: Self.width - 48, color: .labelColor)
  private(set) lazy var hint = Views.paragraph("", width: Self.width - 48)
  private(set) lazy var status = Views.paragraph("", width: Self.width - 48, color: .labelColor)
  private(set) lazy var details = Views.paragraph("", width: Self.width - 48)

  private(set) lazy var window: NSWindow = {
    let window = Views.window(title: "Check for Updates")
    command.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    command.isSelectable = true
    status.font = .boldSystemFont(ofSize: 14)
    let name = Views.label(Project.name, size: 18, bold: true)
    let version = Views.label(info.tag.map { "Installed version: \($0)" } ?? "The installed version is unavailable.",
                              color: .secondaryLabelColor)
    let stack = NSStackView(views: [
      Views.icon(icon, side: 96), name, version, command,
      NSStackView(views: [releaseButton, checkButton, runButton]),
      hint, copyRow, Views.separator(width: Self.width - 48), status, details,
    ])
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 12
    stack.setCustomSpacing(4, after: name)
    stack.setCustomSpacing(4, after: status)
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 22, right: 24)
    stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
    window.contentView = stack
    return window
  }()

  func render() {
    _ = window
    let release = availableTag
    let suggestion = method().command
    checkButton.isEnabled = state != .checking && state != .noRelease
    releaseButton.isEnabled = release != nil
    runButton.isEnabled = release != nil && suggestion != nil
    command.stringValue = suggestion ?? ""
    command.isHidden = release == nil || suggestion == nil
    if release == nil { copyRow.isHidden = true }
    hint.isHidden = copyRow.isHidden
    if release != nil, suggestion == nil {
      hint.stringValue = "EcoPub cannot tell how this copy was installed, so it suggests no command."
      hint.isHidden = false
    }
    status.textColor = .labelColor
    var detail = ""
    switch state {
    case .noRelease: status.stringValue = Project.noReleaseMessage
    case .idle: status.stringValue = ""
    case .checking:
      status.stringValue = "Checking"
      detail = "Checking GitHub for updates…"
    case .current:
      status.stringValue = "Up to date"
      detail = "EcoPub is up to date."
    case .ahead:
      status.stringValue = "Up to date"
      detail = "This version is newer than the latest release."
    case .available(let tag):
      status.stringValue = "Available"
      detail = "EcoPub \(tag) is available."
    case .failed(let failure):
      status.stringValue = "Update Failed"
      status.textColor = .systemRed
      switch failure {
      case .offline: detail = "Couldn’t reach GitHub. Check your internet connection."
      case .limited: detail = "GitHub is limiting requests from this network. Try again later."
      case .notFound: detail = "GitHub shows no release. Try again later."
      case .response: detail = "GitHub sent an unexpected answer. Try again later."
      case .version: detail = "EcoPub could not read its own version. Reinstall the app."
      }
    }
    details.stringValue = detail
    details.isHidden = detail.isEmpty
    Views.fit(window)
    onChange()
    if window.isVisible, !status.stringValue.isEmpty {
      NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
        .announcement: [status.stringValue, detail].filter { !$0.isEmpty }.joined(separator: ". "),
        .priority: NSAccessibilityPriorityLevel.medium.rawValue,
      ])
    }
  }
}
