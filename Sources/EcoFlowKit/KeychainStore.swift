import Foundation
import Security

/// Stores the developer keys as one generic-password item in the login keychain.
public struct KeychainStore: CredentialStore, Sendable {
  /// The Security calls that change the item, replaceable so tests never reach the Keychain.
  struct Operations: Sendable {
    var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
    var add: @Sendable (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
    var delete: @Sendable (CFDictionary) -> OSStatus = { SecItemDelete($0) }
  }

  public let service: String
  public let account: String
  private let operations: Operations

  public init(service: String = "com.ihororlovskyi.efbr", account: String = "open-api") {
    self.init(service: service, account: account, operations: Operations())
  }

  init(service: String = "com.ihororlovskyi.efbr", account: String = "open-api", operations: Operations) {
    self.service = service
    self.account = account
    self.operations = operations
  }

  /// The keys, or nil when there are none or they cannot be read.
  public func load() -> Credentials? {
    if case .found(let credentials) = read() { return credentials }
    return nil
  }

  public func read() -> StoredCredentials {
    var query = baseQuery
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return .none }
    guard status == errSecSuccess, let data = item as? Data,
          let credentials = try? JSONDecoder().decode(Credentials.self, from: data) else { return .unreadable }
    return .found(credentials)
  }

  /// Replaces the item in place: a failed write keeps the previous keys.
  @discardableResult
  public func save(_ credentials: Credentials) -> Bool {
    guard let data = try? JSONEncoder().encode(credentials) else { return false }
    let changes: [String: Any] = [kSecValueData as String: data]
    let status = operations.update(baseQuery as CFDictionary, changes as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    var query = baseQuery
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return operations.add(query as CFDictionary) == errSecSuccess
  }

  public func delete() {
    _ = remove()
  }

  /// True when no item is left.
  public func remove() -> Bool {
    let status = operations.delete(baseQuery as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }

  private var baseQuery: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }
}
