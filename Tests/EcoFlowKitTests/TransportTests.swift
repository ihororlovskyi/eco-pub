import Foundation
import Testing
@testable import EcoFlowKit

@Suite struct TransportTests {
  @Test func writesNoRequestToTheDisk() {
    #expect(URLSessionTransport.session.configuration.urlCache?.diskCapacity ?? 0 == 0)
  }
}
