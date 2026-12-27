import Foundation
import Security
import Testing
@testable import EcoFlowKit

/// Scripted statuses instead of Security calls: nothing here reaches the Keychain.
private final class FakeKeychain: @unchecked Sendable {
  var updateStatus = errSecSuccess
  var addStatus = errSecSuccess
  var deleteStatus = errSecSuccess
  var calls: [String] = []

  var store: KeychainStore {
    KeychainStore(service: "test", account: "test", operations: .init(
      update: { _, _ in self.calls.append("update"); return self.updateStatus },
      add: { _ in self.calls.append("add"); return self.addStatus },
      delete: { _ in self.calls.append("delete"); return self.deleteStatus }))
  }
}

@Suite struct KeychainStoreTests {
  private let credentials = Credentials(accessKey: "a", secretKey: "b", region: .europe)

  @Test func replacesInPlaceAndNeverDeletesFirst() {
    let keychain = FakeKeychain()
    #expect(keychain.store.save(credentials))
    #expect(keychain.calls == ["update"])
  }

  @Test func failedReplaceKeepsTheItem() {
    let keychain = FakeKeychain()
    keychain.updateStatus = errSecAuthFailed
    #expect(!keychain.store.save(credentials))
    #expect(keychain.calls == ["update"])
  }

  @Test func addsTheFirstItem() {
    let keychain = FakeKeychain()
    keychain.updateStatus = errSecItemNotFound
    #expect(keychain.store.save(credentials))
    #expect(keychain.calls == ["update", "add"])
  }

  @Test func deleteReportsARefusal() {
    let keychain = FakeKeychain()
    #expect(keychain.store.remove())
    keychain.deleteStatus = errSecItemNotFound
    #expect(keychain.store.remove())
    keychain.deleteStatus = errSecAuthFailed
    #expect(!keychain.store.remove())
  }
}
