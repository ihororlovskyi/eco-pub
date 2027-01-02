import Foundation
import Network

/// Listens to what the devices report over the MQTT side of the Open API. A STREAM battery sends its own
/// charge and the state of its plug only there. Nothing is sent to a device.
public actor DeviceFeed {
  struct Login: Equatable, Sendable {
    var host: String, port: UInt16, account: String, password: String
  }

  /// A device repeats everything about every two minutes. Without news for longer a value is unknown.
  static let freshness: TimeInterval = 300
  static let keepAlive: UInt16 = 60
  /// Two answers to a ping are missing: the connection is dead, as after sleep.
  static let silence: TimeInterval = 75

  private let clientID: String
  private let security: NWParameters
  private let now: @Sendable () -> Date
  private var values: [String: [String: (value: JSONValue, date: Date)]] = [:]
  private var listening: [String] = []
  private var opening: Task<Void, Never>?
  private var connection: NWConnection?
  private var session: Task<Void, Never>?
  private var lastSign = Date.distantPast

  /// EcoFlow accepts ten client names a day for one account, so `clientID` must stay the same.
  public init(clientID: String) { self.init(clientID: clientID, security: .tls) }

  init(clientID: String, security: NWParameters, now: @escaping @Sendable () -> Date = { Date() }) {
    self.clientID = clientID
    self.security = security
    self.now = now
  }

  /// What the devices reported lately. Opens the connection when there is none and does not wait for it.
  func reports(of serials: [String], login: @escaping @Sendable () async throws -> Login) -> [String: [String: JSONValue]] {
    let serials = serials.sorted()
    if connection != nil, serials != listening || now().timeIntervalSince(lastSign) > Self.silence { stop() }
    // A cancelled reading belongs to an app that is switched off or has other keys.
    if connection == nil, opening == nil, !serials.isEmpty, !Task.isCancelled {
      opening = Task {
        let login = try? await login()
        guard !Task.isCancelled else { return }
        opening = nil
        if let login { open(login, serials) }
      }
    }
    return fresh()
  }

  public func stop() {
    opening?.cancel()
    opening = nil
    session?.cancel()
    connection?.cancel()
    session = nil
    connection = nil
  }

  func fresh() -> [String: [String: JSONValue]] {
    let oldest = now().addingTimeInterval(-Self.freshness)
    return values.mapValues { $0.filter { $0.value.date >= oldest }.mapValues(\.value) }
  }

  func take(_ packet: MQTTPacket) {
    guard case .message(let topic, let payload) = packet, topic.hasSuffix("/quota"),
          let sn = topic.split(separator: "/").dropLast().last.map(String.init),
          let report = try? JSONValue.parse(payload) else { return }
    guard case .object(let fields) = report["params"] ?? report else { return }
    for (key, value) in fields { values[sn, default: [:]][key] = (value, now()) }
  }

  private func open(_ login: Login, _ serials: [String]) {
    guard let port = NWEndpoint.Port(rawValue: login.port) else { return }
    let connection = NWConnection(host: .init(login.host), port: port, using: security)
    self.connection = connection
    listening = serials
    lastSign = now()
    connection.start(queue: .global())
    session = Task {
      let pings = Task {
        while !Task.isCancelled {
          try await Task.sleep(for: .seconds(Int(Self.keepAlive) / 2))
          connection.send(content: MQTTPacket.ping, completion: .idempotent)
        }
      }
      try? await listen(connection, login, serials)
      pings.cancel()
      // The next reading opens a new one.
      if self.connection === connection { stop() }
    }
  }

  private func listen(_ connection: NWConnection, _ login: Login, _ serials: [String]) async throws {
    func send(_ data: Data) { connection.send(content: data, completion: .idempotent) }
    send(MQTTPacket.connect(clientID: clientID, user: login.account, password: login.password, keepAlive: Self.keepAlive))
    var reader = MQTTReader()
    while !Task.isCancelled, let data = try await connection.nextData() {
      guard self.connection === connection else { return }
      lastSign = now()
      reader.add(data)
      while let packet = try reader.next() {
        if case .connectAnswer(let code) = packet {
          guard code == 0 else { return }
          send(MQTTPacket.subscribe(to: serials.map { "/open/\(login.account)/\($0)/quota" }))
        } else {
          take(packet)
        }
      }
    }
  }
}

private extension NWConnection {
  /// Nil when the server has closed the connection.
  func nextData() async throws -> Data? {
    try await withCheckedThrowingContinuation { continuation in
      receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
        if let data, !data.isEmpty {
          continuation.resume(returning: data)
        } else if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: nil)
        }
      }
    }
  }
}
