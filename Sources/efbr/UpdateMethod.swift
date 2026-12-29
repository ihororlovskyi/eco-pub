import CryptoKit
import Foundation

/// How the running copy was installed, which decides the update command.
enum UpdateMethod: Equatable {
  case homebrew
  /// The clone whose install.sh built this copy.
  case standalone(String, installerHash: String)
  /// Anything else: no command is suggested.
  case unknown

  static let application = "/Applications/EcoPub.app"
  static let caskrooms = ["/opt/homebrew/Caskroom/eco-pub", "/usr/local/Caskroom/eco-pub"]

  /// Homebrew keeps a folder for each installed version, so a leftover of another one does not
  /// count. A clone must still hold the very install.sh the build was made with.
  static func detect(
    bundlePath: String,
    sourceDirectory: String?,
    installerHash: String?,
    publishedVersion: String?,
    exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
    contents: (String) -> Data? = { FileManager.default.contents(atPath: $0) }
  ) -> Self {
    guard bundlePath == application else { return .unknown }
    if let publishedVersion, let version = AppVersion(publishedVersion), version.candidate == nil {
      return caskrooms.contains { exists($0 + "/" + publishedVersion) } ? .homebrew : .unknown
    }
    guard let sourceDirectory, sourceDirectory.hasPrefix("/"),
          !sourceDirectory.contains(where: \.isNewline),
          let installerHash, installerHash.allSatisfy(\.isHexDigit), let script = contents(sourceDirectory + "/install.sh"),
          SHA256.hash(data: script).map({ String(format: "%02x", $0) }).joined() == installerHash
    else { return .unknown }
    return .standalone(sourceDirectory, installerHash: installerHash)
  }

  /// One line, no trailing newline. The subshell leaves the user's working directory alone.
  /// The script is checked again when the command runs, which may be long after it was prepared.
  var command: String? {
    switch self {
    case .homebrew:
      return "brew update && brew upgrade --cask eco-pub"
    case .standalone(let directory, let hash):
      let quoted = "'" + directory.replacingOccurrences(of: "'", with: "'\\''") + "'"
      return "(cd \(quoted) && echo '\(hash)  install.sh' | shasum -a 256 -c - && sh install.sh update)"
    case .unknown:
      return nil
    }
  }
}
