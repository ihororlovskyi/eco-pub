import Foundation

/// Where the developer keys live. The app uses the Keychain, tests use memory.
public protocol CredentialStore {
  func read() -> StoredCredentials
  func save(_ credentials: Credentials) -> Bool
  func remove() -> Bool
}

public enum StoredCredentials: Equatable, Sendable {
  case none
  case found(Credentials)
  /// The item exists but could not be read, for example after access was denied.
  case unreadable
}
