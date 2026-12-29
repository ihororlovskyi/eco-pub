import Foundation

/// What the build script stamped into Info.plist. A missing value hides its text.
struct BuildInfo: Equatable {
  var version: String?
  var prerelease: String?
  var commit: String?
  var buildDate: String?
  var sourceDirectory: String?
  var installerHash: String?
  /// Stamped only into the archive of a release, never into a local build.
  var isPublished: Bool

  init(info: [String: Any]?) {
    func value(_ key: String) -> String? {
      guard let text = info?[key] as? String, !text.isEmpty else { return nil }
      return text
    }
    version = value("CFBundleShortVersionString")
    prerelease = value("AppPrerelease")
    commit = value("AppCommit")
    buildDate = value("AppBuildDate")
    sourceDirectory = value("AppSourceDirectory")
    installerHash = value("AppInstallerHash")
    isPublished = value("AppPublished") == "yes"
  }

  /// `0.0.1-rc1`
  var fullVersion: String? {
    version.map { prerelease.map { rc in "-" + rc }.map($0.appending) ?? $0 }
  }

  /// `v0.0.1-rc1`
  var tag: String? { fullVersion.map { "v" + $0 } }

  var versionLine: String? {
    fullVersion.map { "Version " + $0 + (commit.map { " (\($0))" } ?? "") }
  }

  var releasedLine: String? {
    guard let buildDate else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    guard let date = formatter.date(from: buildDate) else { return nil }
    formatter.dateFormat = "dd MMM yyyy"
    return "Released " + formatter.string(from: date)
  }
}

/// `0.0.N` or `0.0.N-rcK`, with an optional `v`. A release candidate is older than its release.
struct AppVersion: Comparable {
  let numbers: [Int]
  let candidate: Int?

  init?(_ text: String) {
    var rest = Substring(text)
    if rest.hasPrefix("v") { rest = rest.dropFirst() }
    let halves = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    func number(_ part: Substring) -> Int? {
      guard let value = Int(part), value >= 0, String(value) == part else { return nil }
      return value
    }
    let parts = halves[0].split(separator: ".", omittingEmptySubsequences: false).map(number)
    guard parts.count == 3, !parts.contains(nil) else { return nil }
    numbers = parts.compactMap { $0 }
    if halves.count == 2 {
      guard halves[1].hasPrefix("rc"), let value = number(halves[1].dropFirst(2)) else { return nil }
      candidate = value
    } else {
      candidate = nil
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.numbers != rhs.numbers { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
    return (lhs.candidate ?? .max) < (rhs.candidate ?? .max)
  }
}

enum Project {
  static let name = "EcoPub"
  static let repository = URL(string: "https://github.com/ihororlovskyi/eco-pub")!
  static let releases = URL(string: "https://github.com/ihororlovskyi/eco-pub/releases")!
  static let newIssue = URL(string: "https://github.com/ihororlovskyi/eco-pub/issues/new")!
  static let latestRelease = URL(string: "https://api.github.com/repos/ihororlovskyi/eco-pub/releases/latest")!
  static let copyright = "© 2026 Ihor Orlovskyi"
  /// While this is off, nothing asks GitHub.
  static let hasPublishedRelease = true
  static let noReleaseMessage = "Updates unavailable until first release"
}
