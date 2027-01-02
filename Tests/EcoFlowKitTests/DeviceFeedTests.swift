import Foundation
import Network
import Testing
@testable import EcoFlowKit

/// A made-up MQTT server on this Mac. It takes one listener at a time and answers the login and the subscription.
private final class Broker: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "broker")
  private let refuses: Bool
  private var received = Data(), logins = 0
  private var client: NWConnection?

  init(refuses: Bool = false) throws {
    self.refuses = refuses
    listener = try NWListener(using: .tcp, on: .any)
  }

  func start() async -> UInt16 {
    await withCheckedContinuation { continuation in
      listener.stateUpdateHandler = { [listener] state in
        if case .ready = state { continuation.resume(returning: listener.port!.rawValue) }
      }
      listener.newConnectionHandler = { [weak self] connection in
        guard let self else { return }
        client = connection
        logins += 1
        connection.start(queue: queue)
        read(connection)
      }
      listener.start(queue: queue)
    }
  }

  private func read(_ connection: NWConnection) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, _ in
      guard let self, let data else { return }
      received += data
      if data.first == 0x10 { connection.send(content: Data([0x20, 2, 0, refuses ? 5 : 0]), completion: .idempotent) }
      read(connection)
    }
  }

  func publish(_ topic: String, _ text: String) {
    let name = Data(topic.utf8), body = Data([0, UInt8(name.count)]) + name + Data(text.utf8)
    var length = Data()
    if body.count > 127 { length.append(UInt8(body.count % 128) | 0x80) }
    length.append(UInt8(body.count > 127 ? body.count / 128 : body.count))
    // In two parts, as a network can deliver it.
    let bytes = Data([0x30]) + length + body
    queue.sync {
      client?.send(content: bytes.prefix(5), completion: .idempotent)
      client?.send(content: bytes.dropFirst(5), completion: .idempotent)
    }
  }

  func drop() { queue.sync { client?.cancel() } }
  var bytes: Data { queue.sync { received } }
  var count: Int { queue.sync { logins } }
  deinit { listener.cancel() }
}

private func soon(_ condition: () async -> Bool) async -> Bool {
  for _ in 0..<300 {
    if await condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return false
}

private final class Clock: @unchecked Sendable {
  private let lock = NSLock()
  private var seconds = 0.0
  var now: Date { lock.withLock { Date(timeIntervalSince1970: seconds) } }
  func pass(_ time: TimeInterval) { lock.withLock { seconds += time } }
}

@Suite struct DeviceFeedTests {
  private func login(_ port: UInt16) -> @Sendable () async throws -> DeviceFeed.Login {
    { DeviceFeed.Login(host: "127.0.0.1", port: port, account: "open-1", password: "fake-mqtt") }
  }

  @Test func packetsFollowTheProtocol() throws {
    #expect(Array(MQTTPacket.connect(clientID: "a", user: "b", password: "c", keepAlive: 60))
      == [0x10, 19, 0, 4, 77, 81, 84, 84, 4, 0xC2, 0, 60, 0, 1, 97, 0, 1, 98, 0, 1, 99])
    #expect(Array(MQTTPacket.subscribe(to: ["x", "y"])) == [0x82, 10, 0, 1, 0, 1, 120, 0, 0, 1, 121, 0])
    let long = MQTTPacket.subscribe(to: [String(repeating: "x", count: 200)])
    #expect(Array(long.prefix(3)) == [0x82, 0xCD, 1] && long.count == 208)
  }

  @Test func readerWaitsForWholePackets() throws {
    var reader = MQTTReader()
    let bytes: [UInt8] = [0x20, 2, 0, 0, 0x30, 4, 0, 1, 120, 33, 0x32, 6, 0, 1, 120, 0, 7, 34, 0xD0, 0]
    var packets: [MQTTPacket] = []
    for byte in bytes {
      reader.add(Data([byte]))
      while let packet = try reader.next() { packets.append(packet) }
    }
    #expect(packets == [.connectAnswer(code: 0), .message(topic: "x", payload: Data([33])),
                        .message(topic: "x", payload: Data([34])), .other])
  }

  @Test(arguments: [[0x30, 1, 0], [0x30, 2, 0, 9], [0x20, 1, 0], [0x30, 0xFF, 0xFF, 0xFF, 0xFF, 1], [0x30, 0xFF, 0xFF, 0xFF, 0x7F]] as [[UInt8]])
  func readerRefusesNonsense(_ bytes: [UInt8]) {
    var reader = MQTTReader()
    reader.add(Data(bytes))
    #expect(throws: MQTTReader.Malformed.self) { try reader.next() }
  }

  @Test func reportsArriveAndGrowOld() async throws {
    let broker = try Broker(), clock = Clock()
    let port = await broker.start()
    let feed = DeviceFeed(clientID: "test", security: .tcp, now: { clock.now })
    #expect(await feed.reports(of: ["BK11A"], login: login(port)).isEmpty)
    #expect(await soon { broker.bytes.contains(Data("/open/open-1/BK11A/quota".utf8)) })
    broker.publish("/open/open-1/BK11A/quota", #"{"soc":46,"gridConnectionSta":"PANEL_GRID_IN"}"#)
    broker.publish("/open/open-1/BK11A/quota", #"{"id":1,"params":{"soc":45}}"#)
    broker.publish("/open/open-1/BK11A/status", #"{"params":{"soc":1}}"#)
    broker.publish("/open/open-1/BK11A/quota", "nonsense")
    // The last one shows that the two before it have been read.
    broker.publish("/open/open-1/BK11A/quota", #"{"marker":1}"#)
    #expect(await soon { await feed.fresh()["BK11A"]?["marker"] != nil })
    #expect(await feed.fresh()["BK11A"]?["soc"] == .number(45))
    #expect(await feed.fresh()["BK11A"]?["gridConnectionSta"] == .string("PANEL_GRID_IN"))
    #expect(await feed.reports(of: ["BK11A"], login: login(port)).count == 1 && broker.count == 1)
    clock.pass(DeviceFeed.freshness + 1)
    #expect(await feed.fresh()["BK11A"]?.isEmpty == true)
    // So long a silence means a dead connection.
    _ = await feed.reports(of: ["BK11A"], login: login(port))
    #expect(await soon { broker.count == 2 })
    await feed.stop()
  }

  @Test func droppedConnectionIsOpenedAgainByTheNextReading() async throws {
    let broker = try Broker()
    let port = await broker.start()
    let feed = DeviceFeed(clientID: "test", security: .tcp)
    _ = await feed.reports(of: ["BK11A"], login: login(port))
    #expect(await soon { broker.count == 1 && !broker.bytes.isEmpty })
    broker.drop()
    #expect(await soon {
      _ = await feed.reports(of: ["BK11A"], login: login(port))
      return broker.count == 2
    })
    await feed.stop()
  }

  @Test func refusedLoginSubscribesToNothing() async throws {
    let broker = try Broker(refuses: true)
    let port = await broker.start()
    let feed = DeviceFeed(clientID: "test", security: .tcp)
    _ = await feed.reports(of: ["BK11A"], login: login(port))
    #expect(await soon { !broker.bytes.isEmpty })
    try await Task.sleep(for: .milliseconds(100))
    #expect(!broker.bytes.contains(Data("/open/".utf8)))
  }

  @Test func nobodyLogsInWithoutABatteryOrForACancelledReading() async throws {
    let broker = try Broker()
    let port = await broker.start()
    let feed = DeviceFeed(clientID: "test", security: .tcp)
    let unwanted: @Sendable () async throws -> DeviceFeed.Login = {
      Issue.record("asked for the login")
      throw EcoFlowError.malformedResponse
    }
    _ = await feed.reports(of: [], login: unwanted)
    try await Task.sleep(for: .milliseconds(50))
    await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      _ = await feed.reports(of: ["BK11A"], login: unwanted)
    }.value
    try await Task.sleep(for: .milliseconds(50))
    // Stopped while the login was on its way.
    _ = await feed.reports(of: ["BK11A"], login: {
      try? await Task.sleep(for: .milliseconds(50))
      return DeviceFeed.Login(host: "127.0.0.1", port: port, account: "open-1", password: "fake-mqtt")
    })
    await feed.stop()
    try await Task.sleep(for: .milliseconds(200))
    #expect(broker.count == 0)
    // A refused login is asked for again by the next reading.
    _ = await feed.reports(of: ["BK11A"], login: { throw EcoFlowError.http(500) })
    #expect(await soon {
      _ = await feed.reports(of: ["BK11A"], login: login(port))
      return broker.count == 1
    })
    await feed.stop()
  }

  private struct Certification: HTTPTransport {
    let body: String
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
      #expect(request.url?.path == "/iot-open/sign/certification" && request.value(forHTTPHeaderField: "sign") != nil)
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
  }

  @Test func loginComesFromTheCertification() async throws {
    func read(_ data: String) async throws -> DeviceFeed.Login {
      try await OpenAPIClient(credentials: Credentials(accessKey: "fake-access", secretKey: "fake-secret", region: .europe),
                              transport: Certification(body: #"{"code":"0","data":\#(data)}"#)).certification()
    }
    let login = try await read(#"{"url":"mqtt.test","port":"8883","protocol":"mqtts","certificateAccount":"open-1","certificatePassword":"fake-mqtt"}"#)
    #expect(login == DeviceFeed.Login(host: "mqtt.test", port: 8883, account: "open-1", password: "fake-mqtt"))
    for broken in [#"{"url":"mqtt.test","port":"88830","certificateAccount":"a","certificatePassword":"b"}"#, #"{"url":"mqtt.test"}"#] {
      await #expect(throws: EcoFlowError.malformedResponse) { try await read(broken) }
    }
  }

  private actor Household: EcoFlowAPI {
    private(set) var asked: [[String]] = []
    func devices() async throws -> [DeviceListItem] {
      [("BK11A", true), ("BK12B", false), ("BK01C", true), ("R331D", true)].map { DeviceListItem(sn: $0.0, name: $0.0, online: $0.1) }
    }
    func allQuotas(sn: String) async throws -> [String: JSONValue] { ["cmsBattSoc": .number(0), "pd.soc": .number(64)] }
    func mainSerial(sn: String) async throws -> String { sn }
    func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {}
    func setChargeLimit(sn: String, watts: Int) async throws {}
    func reports(of serials: [String]) async -> [String: [String: JSONValue]] {
      asked.append(serials)
      return ["BK11A": ["soc": .number(46)], "BK12B": ["soc": .number(30)], "R331D": ["soc": .number(1)]]
    }
  }

  @Test func onlyConnectedStreamBatteriesTakeTheirReports() async throws {
    let home = Household()
    let charges = Dictionary(uniqueKeysWithValues: try await home.snapshots().map { ($0.sn, $0.charge) })
    #expect(await home.asked == [["BK11A", "BK12B"]])
    #expect(charges == ["BK11A": 46, "BK12B": nil, "BK01C": nil, "R331D": 64])
  }

  private func battery(_ reports: [String: JSONValue], _ quotas: [String: JSONValue] = [:]) -> DeviceSnapshot {
    QuotaParser.snapshot(device: DeviceListItem(sn: "BK11A", name: "a", online: true),
                         quotas: ["relay2Onoff": .bool(true), "relay3Onoff": .bool(true), "cmsBattSoc": .number(0)].merging(quotas) { $1 },
                         reports: reports)
  }

  @Test func batteryShowsItsOwnChargeAndPower() {
    let device = battery(["soc": .number(46), "f32ShowSoc": .number(46.3), "powGetSchuko1": .number(118), "powGetSchuko2": .number(23)],
                         ["gridConnectionPower": .number(-620)])
    #expect(device.charge == 46.3 && device.inputWatts == 620 && device.outputWatts == 141 && device.chargesItself)
    #expect(device.outlets.map(\.watts) == [118, 23])
    #expect(device.batteryPercent == nil)
    // Feeding the home through its plug too.
    #expect(battery(["powGetSchuko1": .number(118)], ["gridConnectionPower": .number(200)]).outputWatts == 318)
    #expect(battery(["powGetSchuko1": .number(118)], ["powGetSchuko1": .null]).outputWatts == 118)
    #expect(battery([:], ["gridConnectionPower": .number(-620)]).outputWatts == nil)
  }

  /// The answer of `quota/all` holds a placeholder, and so can a field of a report.
  @Test func zeroOfOneFieldIsNotTheCharge() {
    #expect(battery([:], ["soc": .number(0)]).charge == nil)
    #expect(battery(["f32ShowSoc": .number(0), "soc": .number(46)]).charge == 46)
    #expect(battery(["f32ShowSoc": .number(0), "soc": .number(0)]).charge == 0)
  }

  @Test func batterySaysWhetherItCharges() {
    #expect(battery(["bmsChgDsgState": .number(2)]).chargesItself)
    #expect(!battery(["bmsChgDsgState": .number(1), "powGetSchuko1": .number(0)], ["gridConnectionPower": .number(-620)]).chargesItself)
  }

  @Test(arguments: [(JSONValue.string("PANEL_GRID_IN"), true), (.string("PANEL_FEED_GRID"), true), (.number(1), true),
                    (.string("PANEL_GRID_NOT_ONLINE"), false), (.number(2), false),
                    (.string("PANEL_GRID_STA_NO_VAILD"), nil), (.number(0), nil), (.number(1e300), nil)] as [(JSONValue, Bool?)])
  func wallPowerComesFromTheStateOfThePlug(_ state: JSONValue, _ expected: Bool?) {
    #expect(battery(["gridConnectionSta": state]).hasWallPower == expected)
  }
}
