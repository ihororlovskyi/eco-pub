import CryptoKit
import Foundation

/// How the running copy was installed, which decides the update command.
/// There is no Homebrew cask yet, so only the clone built by install.sh is recognised.
enum UpdateMethod: Equatable {
  /// The clone whose install.sh built this copy.
  case standalone(String, installerHash: String)
  /// Anything else: no command is suggested.
  case unknown

  static let application = "/Applications/EcoPub.app"

  /// The folder must still hold the very install.sh the build was made with.
  static func detect(
    bundlePath: String,
    sourceDirectory: String?,
    installerHash: String?,
    contents: (String) -> Data? = { FileManager.default.contents(atPath: $0) }
  ) -> Self {
    guard bundlePath == application, let sourceDirectory, sourceDirectory.hasPrefix("/"),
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
    case .standalone(let directory, let hash):
      let quoted = "'" + directory.replacingOccurrences(of: "'", with: "'\\''") + "'"
      return "(cd \(quoted) && echo '\(hash)  install.sh' | shasum -a 256 -c - && sh install.sh update)"
    case .unknown:
      return nil
    }
  }
}
