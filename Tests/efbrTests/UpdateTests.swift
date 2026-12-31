import AppKit
import CryptoKit
import Testing
@testable import efbr

@Suite struct VersionTests {
  @Test func candidateIsOlderThanItsRelease() throws {
    let rc1 = try #require(AppVersion("0.0.1-rc1"))
    let rc2 = try #require(AppVersion("v0.0.1-rc2"))
    let release = try #require(AppVersion("v0.0.1"))
    #expect(rc1 < rc2)
    #expect(rc2 < release)
    #expect(release < AppVersion("0.0.2-rc1")!)
    #expect(AppVersion("0.0.9")! < AppVersion("0.0.10")!)
  }

  @Test(arguments: ["", "1.0", "0.0.01", "0.0.1-beta", "0.0.1-rc", "v", "0.0.1.1"])
  func rejectsOtherShapes(_ text: String) {
    #expect(AppVersion(text) == nil)
  }

  @Test func aboutLines() {
    #expect(sampleInfo.versionLine == "Version 0.0.1-rc1 (abc1234)")
    #expect(sampleInfo.releasedLine == "Released 24 Dec 2026")
    #expect(sampleInfo.tag == "v0.0.1-rc1")
  }

  @Test func missingKeysHideTheirPart() {
    let bare = BuildInfo(info: ["CFBundleShortVersionString": "0.0.1"])
    #expect(bare.versionLine == "Version 0.0.1")
    #expect(bare.releasedLine == nil)
    #expect(BuildInfo(info: nil).versionLine == nil)
    #expect(BuildInfo(info: nil).tag == nil)
    #expect(BuildInfo(info: ["AppBuildDate": "soon"]).releasedLine == nil)
  }
}

@Suite struct UpdateMethodTests {
  @Test func onlyTheInstalledCopyOfAKnownCloneGetsACommand() {
    let app = "/Applications/EcoPub.app"
    // printf 'installer' | shasum -a 256
    let hash = SHA256.hash(data: Data("installer".utf8)).map { String(format: "%02x", $0) }.joined()
    let found = { (_: String) -> Data? in Data("installer".utf8) }
    func detect(_ bundle: String = app, _ directory: String? = "/Users/a/efbr", hash: String? = hash,
                contents: (String) -> Data? = found) -> UpdateMethod {
      UpdateMethod.detect(bundlePath: bundle, sourceDirectory: directory, installerHash: hash, publishedVersion: nil, contents: contents)
    }
    #expect(detect().command
      == "(cd '/Users/a/efbr' && echo '\(hash)  install.sh' | shasum -a 256 -c - && sh install.sh update)")
    #expect(detect("/tmp/EcoPub.app") == .unknown)
    #expect(detect(app, nil) == .unknown)
    #expect(detect(app, "/a\nrm") == .unknown)
    #expect(detect(app, "relative") == .unknown)
    #expect(detect(hash: nil) == .unknown)
    #expect(detect(contents: { _ in nil }) == .unknown)
    #expect(detect(contents: { _ in Data("another script".utf8) }) == .unknown)
  }

  @Test func onlyAPublishedBuildInTheCaskroomGetsTheHomebrewCommand() {
    func detect(_ version: String?, in bundle: String = "/Applications/EcoPub.app", folder: String) -> UpdateMethod {
      UpdateMethod.detect(bundlePath: bundle, sourceDirectory: nil, installerHash: nil, publishedVersion: version,
                          exists: { $0 == folder })
    }
    let folder = "/opt/homebrew/Caskroom/eco-pub/0.0.1"
    #expect(detect("0.0.1", folder: folder).command == "brew update && brew upgrade --cask eco-pub")
    // Left from another version, a local build, a candidate, another place, a made-up version.
    #expect(detect("0.0.2", folder: folder) == .unknown)
    #expect(detect(nil, folder: folder) == .unknown)
    #expect(detect("0.0.1-rc1", folder: folder + "-rc1") == .unknown)
    #expect(detect("0.0.1", in: "/tmp/EcoPub.app", folder: folder) == .unknown)
    #expect(detect("..", folder: "/opt/homebrew/Caskroom/eco-pub/..") == .unknown)
  }

  @Test func onlyTheReleaseStampMeansPublished() {
    #expect(BuildInfo(info: ["AppPublished": "yes"]).isPublished)
    #expect(!sampleInfo.isPublished)
  }

  @Test func quotesTheDirectory() {
    #expect(UpdateMethod.standalone("/a/it's here", installerHash: "ab").command
      == #"(cd '/a/it'\''s here' && echo 'ab  install.sh' | shasum -a 256 -c - && sh install.sh update)"#)
  }

  /// Runs the guard of the real command in a temporary folder, with a harmless script.
  @Test(arguments: [true, false]) func commandStopsWhenTheScriptChanged(_ unchanged: Bool) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let script = Data("touch ran\n".utf8)
    let hash = SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
    try (unchanged ? script : Data("touch ran; true\n".utf8)).write(to: folder.appendingPathComponent("install.sh"))
    let command = try #require(UpdateMethod.standalone(folder.path, installerHash: hash).command)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ran").path) == unchanged)
  }
}

@MainActor
@Suite struct UpdaterTests {
  final class Calls {
    var fetched = 0
    var activated = 0
    /// Whether the user still has the terminal open.
    var runs = true
    var launched = 0
    var opened: [URL] = []
    var prepared: [String] = []
  }

  func updater(published: Bool = true, method: UpdateMethod = .standalone("/clone", installerHash: "ab"),
               prepares: Bool = true, calls: Calls = Calls(), launch: @escaping @MainActor () async -> Void = {},
               response: @escaping () throws -> (Data, URLResponse) = { releaseResponse("v0.0.2") }) -> Updater {
    _ = NSApplication.shared
    return Updater(info: sampleInfo, method: { method }, icon: NSImage(), hasPublishedRelease: published,
                   fetch: { _ in
                     calls.fetched += 1
                     return try response()
                   },
                   open: { calls.opened.append($0) },
                   prepare: {
                     calls.prepared.append($0)
                     return prepares
                   },
                   activateTerminal: {
                     calls.activated += 1
                     return calls.runs
                   },
                   launchTerminal: {
                     calls.launched += 1
                     await launch()
                   })
  }

  func checked(_ updater: Updater) async -> Updater.State {
    updater.check()
    _ = await eventually { updater.state != .checking }
    return updater.state
  }

  @Test func beforeTheFirstReleaseNothingIsAsked() async {
    let calls = Calls()
    let updater = updater(published: false, calls: calls)
    updater.render()
    updater.check()
    #expect(updater.state == .noRelease)
    #expect(calls.fetched == 0)
    #expect(updater.status.stringValue == "Updates unavailable until first release")
    for button in [updater.releaseButton, updater.checkButton, updater.runButton] { #expect(!button.isEnabled) }
    #expect(updater.command.isHidden)
  }

  @Test func buttonsKeepTheApprovedOrderAndNoneIsDefault() {
    let updater = updater()
    updater.render()
    let buttons = [updater.releaseButton, updater.checkButton, updater.runButton]
    #expect(buttons.map(\.title) == ["View Release on GitHub", "Check for Updates", "Run in Terminal"])
    #expect((updater.checkButton.superview as? NSStackView)?.arrangedSubviews == buttons)
    #expect(buttons.allSatisfy { $0.keyEquivalent.isEmpty })
  }

  @Test func newerReleaseIsOfferedToACandidate() async {
    let calls = Calls()
    let updater = updater(calls: calls, response: { releaseResponse("0.0.1") })
    #expect(await checked(updater) == .available("v0.0.1"))
    #expect(updater.details.stringValue == "EcoPub v0.0.1 is available.")
    updater.releaseButton.performClick(nil)
    #expect(calls.opened.map(\.absoluteString) == ["https://github.com/ihororlovskyi/eco-pub/releases/tag/0.0.1"])
  }

  @Test func olderReleaseIsNotOffered() async {
    #expect(await checked(updater(response: { releaseResponse("v0.0.0") })) == .ahead)
  }

  @Test(arguments: [(403, Updater.Failure.limited), (429, .limited), (404, .notFound), (500, .response)])
  func httpFailures(_ status: Int, _ failure: Updater.Failure) async {
    #expect(await checked(updater(response: { releaseResponse("v0.0.2", status: status) })) == .failed(failure))
  }

  @Test func unreachableAndUnexpectedAnswersFail() async {
    struct Offline: Error {}
    let offline = updater(response: { throw Offline() })
    #expect(await checked(offline) == .failed(.offline))
    #expect(offline.status.stringValue == "Update Failed")
    #expect(offline.checkButton.isEnabled)
    #expect(await checked(updater(response: { releaseResponse("latest") })) == .failed(.response))
    let elsewhere = URL(string: "https://example.com")!
    #expect(await checked(updater(response: { releaseResponse("v9.0.0", url: elsewhere) })) == .failed(.response))
  }

  @Test func terminalOnlyGetsTheCommandAfterAClick() async {
    let calls = Calls()
    let updater = updater(calls: calls)
    _ = await checked(updater)
    #expect(calls.prepared.isEmpty)
    updater.runButton.performClick(nil)
    #expect(await eventually { !updater.hint.isHidden })
    #expect(calls.prepared == [UpdateMethod.standalone("/clone", installerHash: "ab").command!])
    #expect(updater.copyRow.isHidden)
  }

  @Test func repeatedClicksNeverOpenASecondTerminal() async {
    let calls = Calls()
    let updater = updater(calls: calls)
    _ = await checked(updater)
    // A double click: the second one arrives before the first is prepared.
    updater.runButton.performClick(nil)
    updater.runButton.performClick(nil)
    #expect(await eventually { !updater.hint.isHidden })
    #expect(calls.prepared.count == 1)
    #expect(calls.activated == 0)
    updater.runButton.performClick(nil)
    #expect(calls.prepared.count == 1)
    #expect(calls.activated == 1)
    // A new check result may prepare again.
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { calls.prepared.count == 2 })
  }

  @Test func terminalQuitByTheUserIsOpenedAgain() async {
    let calls = Calls()
    let updater = updater(prepares: false, calls: calls)
    _ = await checked(updater)
    updater.openTerminalButton.performClick(nil)
    #expect(await eventually { calls.launched == 1 && !updater.isLaunchingTerminal })
    calls.runs = false
    updater.openTerminalButton.performClick(nil)
    #expect(await eventually { calls.launched == 2 && !updater.isLaunchingTerminal })
    calls.runs = true
    updater.openTerminalButton.performClick(nil)
    #expect(calls.activated == 2)
    #expect(!updater.isLaunchingTerminal)
  }

  @Test func slowStartOfTheTerminalIsRequestedOnce() async {
    let calls = Calls()
    var start: CheckedContinuation<Void, Never>?
    let updater = updater(prepares: false, calls: calls, launch: { await withCheckedContinuation { start = $0 } })
    _ = await checked(updater)
    // The terminal does not count as running until it has started.
    calls.runs = false
    for _ in 0..<2 { updater.openTerminalButton.performClick(nil) }
    #expect(await eventually { start != nil })
    updater.openTerminalButton.performClick(nil)
    // A new check does not end the start either.
    _ = await checked(updater)
    updater.openTerminalButton.performClick(nil)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(calls.launched == 1)
    calls.runs = true
    start?.resume()
    #expect(await eventually { !updater.isLaunchingTerminal })
    updater.openTerminalButton.performClick(nil)
    #expect(calls.activated == 1)
    #expect(!updater.isLaunchingTerminal)
    calls.runs = false
    start = nil
    updater.openTerminalButton.performClick(nil)
    #expect(await eventually { start != nil })
    #expect(calls.launched == 2)
    start?.resume()
  }

  @Test func commandIsPreparedAgainAfterTheTerminalWasQuit() async {
    let calls = Calls()
    let updater = updater(calls: calls)
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { !updater.hint.isHidden })
    calls.runs = false
    updater.runButton.performClick(nil)
    #expect(await eventually { calls.prepared.count == 2 })
  }

  @Test func changedCommandIsPreparedAgain() async {
    var method = UpdateMethod.standalone("/one", installerHash: "ab")
    var prepared: [String] = []
    _ = NSApplication.shared
    let updater = Updater(info: sampleInfo, method: { method }, icon: NSImage(), hasPublishedRelease: true,
                          fetch: { _ in releaseResponse("v0.0.2") }, open: { _ in },
                          prepare: {
                            prepared.append($0)
                            return true
                          },
                          activateTerminal: { true })
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { prepared.count == 1 })
    method = .standalone("/two", installerHash: "ab")
    updater.runButton.performClick(nil)
    #expect(await eventually { prepared.count == 2 })
  }

  @Test func lateAnswerOfAnAbandonedAttemptOffersNothing() async {
    var answers: [CheckedContinuation<Bool, Never>] = []
    _ = NSApplication.shared
    let updater = Updater(info: sampleInfo, method: { .standalone("/clone", installerHash: "ab") }, icon: NSImage(),
                          hasPublishedRelease: true, fetch: { _ in releaseResponse("v0.0.2") }, open: { _ in },
                          prepare: { _ in await withCheckedContinuation { answers.append($0) } },
                          activateTerminal: { true }, launchTerminal: {})
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { answers.count == 1 })
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { answers.count == 2 })
    answers[1].resume(returning: true)
    #expect(await eventually { !updater.hint.isHidden })
    answers[0].resume(returning: false)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(updater.copyRow.isHidden)
  }

  @Test func copyFallbackRepeatsNothing() async {
    let calls = Calls()
    let updater = updater(prepares: false, calls: calls)
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { !updater.copyRow.isHidden })
    updater.runButton.performClick(nil)
    #expect(calls.prepared.count == 1)
    #expect(calls.activated == 0)
    // Open Terminal opens it once; further clicks only bring it forward.
    updater.openTerminalButton.performClick(nil)
    #expect(await eventually { calls.launched == 1 && !updater.isLaunchingTerminal })
    for _ in 0..<2 { updater.openTerminalButton.performClick(nil) }
    #expect(calls.launched == 1)
    #expect(calls.activated == 2)
    #expect(calls.prepared.count == 1)
  }

  @Test func disabledButtonsDoNothingBeforeTheFirstRelease() {
    let calls = Calls()
    let updater = updater(published: false, calls: calls)
    updater.render()
    updater.runButton.performClick(nil)
    #expect(!updater.runButton.isEnabled)
    #expect(calls.prepared.isEmpty)
  }

  @Test func offersCopyWhenTheTerminalCannotPrefill() async {
    let updater = updater(prepares: false)
    _ = await checked(updater)
    updater.runButton.performClick(nil)
    #expect(await eventually { !updater.copyRow.isHidden })
  }

  @Test func cloneReplacedAfterTheCheckIsNotRun() async {
    var method = UpdateMethod.standalone("/clone", installerHash: "ab")
    var prepared: [String] = []
    _ = NSApplication.shared
    let updater = Updater(info: sampleInfo, method: { method }, icon: NSImage(), hasPublishedRelease: true,
                          fetch: { _ in releaseResponse("v0.0.2") }, open: { _ in },
                          prepare: {
                            prepared.append($0)
                            return true
                          })
    _ = await checked(updater)
    method = .unknown
    updater.runButton.performClick(nil)
    #expect(prepared.isEmpty)
    #expect(!updater.runButton.isEnabled)
    #expect(updater.command.isHidden)
  }

  @Test func unknownInstallSuggestsNoCommand() async {
    let updater = updater(method: .unknown)
    _ = await checked(updater)
    #expect(!updater.runButton.isEnabled)
    #expect(updater.command.isHidden)
    #expect(updater.hint.stringValue.contains("suggests no command"))
  }

  @Test func aboutShowsTheUpdateOnlyWhenOneIsKnown() async {
    let updater = updater()
    let about = AboutWindow(info: sampleInfo, icon: NSImage(), updater: updater)
    about.render()
    #expect(about.updateLink == nil)
    _ = await checked(updater)
    about.render()
    #expect(about.updateLink?.title == "Update available v0.0.2")
  }

  @Test func releaseNotesWaitForTheFirstRelease() {
    let about = AboutWindow(info: sampleInfo, icon: NSImage(), updater: updater(published: false))
    about.render()
    #expect(about.releaseNotesLink?.isEnabled == false)
  }
}

@Suite struct LaunchModeTests {
  @Test func snapshotWithoutAFileNeverStartsTheApp() {
    #expect(LaunchMode(arguments: ["efbr", "--snapshot"]) == .usage)
    #expect(LaunchMode(arguments: ["efbr", "--snapshot", "--demo"]) == .usage)
    #expect(LaunchMode(arguments: ["efbr", "--snapshot", "a.png"]) == .snapshot(path: "a.png"))
    #expect(LaunchMode(arguments: ["efbr", "--demo"]) == .app(forceDemo: true))
    #expect(LaunchMode(arguments: ["efbr"]) == .app(forceDemo: false))
  }
}

/// Runs `build_id` of install.sh on fake bundles. Nothing is built or installed.
@Suite struct InstallerTests {
  private func buildID(_ keys: [String: String], folder: String) throws -> String {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let contents = root.appendingPathComponent(folder + "/Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try PropertyListSerialization.data(fromPropertyList: keys, format: .xml, options: 0)
      .write(to: contents.appendingPathComponent("Info.plist"))
    let installer = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("install.sh")
    let script = try String(contentsOf: installer, encoding: .utf8)
    let start = try #require(script.range(of: "build_id() {"))
    let end = try #require(script.range(of: "\n}\n", range: start.upperBound..<script.endIndex))
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "set -e\n" + script[start.lowerBound..<end.upperBound] + "build_id \"$1\"", "sh",
                         root.appendingPathComponent(folder).path]
    process.standardOutput = output
    try process.run()
    process.waitUntilExit()
    return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .newlines)
  }

  @Test func sameSourceGivesTheSameIdentityInAnyFolder() throws {
    let stable = ["AppCommit": "abc1234", "AppSourceDirectory": "/clone"]
    #expect(try buildID(stable, folder: "installed.app") == "abc1234||/clone")
    #expect(try buildID(stable, folder: "built.app") == "abc1234||/clone")
  }

  @Test func candidateDiffersFromTheReleaseAndDirtyBuildsHaveNone() throws {
    let candidate = ["AppCommit": "abc1234", "AppSourceDirectory": "/clone", "AppPrerelease": "rc1"]
    #expect(try buildID(candidate, folder: "a.app") == "abc1234|rc1|/clone")
    #expect(try buildID(["AppSourceDirectory": "/clone"], folder: "a.app") == "")
  }
}
