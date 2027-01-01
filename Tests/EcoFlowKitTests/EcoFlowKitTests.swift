import Foundation
import Testing
@testable import EcoFlowKit

func fixture(_ name: String) throws -> Data {
  let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
  return try Data(contentsOf: url)
}

func quotas(_ name: String) throws -> [String: JSONValue] {
  guard case .object(let q)? = try OpenAPIClient.unwrap(try fixture(name)) else {
    throw EcoFlowError.malformedResponse
  }
  return q
}

@Suite struct SignerTests {
  // Step 8 of the official signing guide: known inputs and the expected signature.
  @Test func matchesOfficialExample() {
    let body: [String: JSONValue] = [
      "sn": .string("123456789"),
      "params": .object(["cmdSet": .number(11), "id": .number(24), "eps": .number(0)]),
    ]
    let message = Signer.stringToSign(params: body, accessKey: "Fp4SvIprYSDPXtYJidEtUAd1o", nonce: "345164", timestamp: "1671171709428")
    #expect(message == "params.cmdSet=11&params.eps=0&params.id=24&sn=123456789&accessKey=Fp4SvIprYSDPXtYJidEtUAd1o&nonce=345164&timestamp=1671171709428")
    let sign = Signer.sign(params: body, accessKey: "Fp4SvIprYSDPXtYJidEtUAd1o", secretKey: "WIbFEKre0s6sLnh4ei7SPUeYnptHG6V", nonce: "345164", timestamp: "1671171709428")
    #expect(sign == "07c13b65e037faf3b153d51613638fa80003c4c38d2407379a7f52851af1473e")
  }

  // Step 2 of the guide: nested objects and arrays.
  @Test func flattensNestedValues() {
    let params: [String: JSONValue] = [
      "name": .string("demo1"),
      "ids": .array([.number(1), .number(2), .number(3)]),
      "deviceInfo": .object(["id": .number(1)]),
      "deviceList": .array([.object(["id": .number(1)]), .object(["id": .number(2)])]),
    ]
    #expect(Signer.canonicalQuery(params) == "deviceInfo.id=1&deviceList[0].id=1&deviceList[1].id=2&ids[0]=1&ids[1]=2&ids[2]=3&name=demo1")
  }

  @Test func emptyParamsSignOnlyTheTail() {
    #expect(Signer.stringToSign(params: [:], accessKey: "a", nonce: "1", timestamp: "2") == "accessKey=a&nonce=1&timestamp=2")
  }

  @Test func booleansSignAsWords() {
    #expect(Signer.canonicalQuery(["needAck": .bool(true)]) == "needAck=true")
  }
}

@Suite struct ParserTests {
  @Test func streamFromOfficialExample() throws {
    let device = DeviceListItem(sn: "BK11TEST00000001", name: "STREAM Ultra", online: true)
    let s = QuotaParser.snapshot(device: device, quotas: try quotas("stream_quota_all"))
    #expect(s.kind == .streamWithTwoOutlets)
    #expect(QuotaParser.systemLevel(try quotas("stream_quota_all")) == 33)
    #expect(s.outlets.map(\.id) == [.ac1, .ac2])
    #expect(s.outlets[0].isOn)
    #expect(!s.outlets[1].isOn)
  }

  @Test func outletPowerComesWithTheOutlets() throws {
    let device = DeviceListItem(sn: "BK11X", name: "STREAM Ultra", online: true)
    let s = QuotaParser.snapshot(device: device, quotas: try quotas("stream_ultra_quota_all"))
    #expect(s.outlets[0] == Outlet(id: .ac1, isOn: true, watts: 41.6))
    #expect(s.outlets[1] == Outlet(id: .ac2, isOn: false, watts: 0))
  }

  @Test func smartPlugWattsAreDeciwatts() throws {
    let device = DeviceListItem(sn: "HW52TEST00000003", name: "Smart Plug", online: true)
    let s = QuotaParser.snapshot(device: device, quotas: try quotas("smart_plug_quota_all"))
    #expect(s.kind == .smartPlug)
    #expect(s.batteryPercent == nil)
    #expect(s.outlets == [Outlet(id: .plug, isOn: true, watts: 352.5)])
  }

  @Test(arguments: [(JSONValue.number(0), 0.0), (.number(99), 99), (.string("99"), 99), (.number(100.4), 100)])
  func systemChargeIsRead(_ value: JSONValue, _ level: Double) {
    #expect(QuotaParser.systemLevel(["cmsBattSoc": value]) == level)
  }

  @Test(arguments: [JSONValue.number(-1), .number(101), .string("nan"), .string("inf"), .number(1e300), .string("x"), .bool(false), .bool(true), .null])
  func impossibleChargeIsNoReading(_ value: JSONValue) {
    #expect(QuotaParser.systemLevel(["cmsBattSoc": value]) == nil)
  }

  @Test func missingChargeIsNoReading() {
    #expect(QuotaParser.systemLevel([:]) == nil)
    // Fields from community reports are not the charge of the system.
    #expect(QuotaParser.systemLevel(["soc": .number(42), "bmsBattSoc": .number(42)]) == nil)
  }

  @Test(arguments: ["BK11AAAA", "BK12AAAA"]) func knownTwoOutletSerialKeepsAC1WhenRelay3IsMissing(_ sn: String) {
    let device = DeviceListItem(sn: sn, name: "s", online: true)
    let snapshot = QuotaParser.snapshot(device: device, quotas: ["relay2Onoff": .bool(true)])
    #expect(snapshot.kind == .streamWithTwoOutlets)
    #expect(snapshot.outlets.map(\.id) == [.ac1])
  }

  @Test func powerStationHasItsOwnChargeAndOutput() {
    let device = DeviceListItem(sn: "R331TEST00000005", name: "DELTA 2", online: true)
    let read = QuotaParser.snapshot(device: device, quotas: ["pd.soc": .number(99), "pd.wattsOutSum": .number(2), "inv.outputWatts": .number(7)])
    #expect(read.kind == .powerStation && read.batteryPercent == 99 && read.outputWatts == 2)
    #expect(read.outlets.isEmpty)
    let empty = QuotaParser.snapshot(device: device, quotas: ["pd.soc": .number(0), "pd.wattsOutSum": .number(0)])
    #expect(empty.batteryPercent == 0 && empty.outputWatts == 0)
    let broken = QuotaParser.snapshot(device: device, quotas: ["pd.soc": .null, "pd.wattsOutSum": .string("nan")])
    #expect(broken.kind == .powerStation && broken.batteryPercent == nil && broken.outputWatts == nil)
  }

  @Test func powerStationInputAndChargeLimit() {
    func read(_ product: String, _ quotas: [String: JSONValue]) -> DeviceSnapshot {
      QuotaParser.snapshot(device: DeviceListItem(sn: "R331TEST", name: "s", online: true, productName: product), quotas: quotas)
    }
    let delta = read("DELTA 2", ["pd.wattsInSum": .number(123), "mppt.cfgChgWatts": .number(1200)])
    #expect(delta.inputWatts == 123 && delta.chargeLimit == 1200)
    #expect(read("DELTA 2 Max", ["mppt.cfgChgWatts": .number(1200)]).chargeLimit == nil)
    #expect(read("DELTA 2", [:]).chargeLimit == nil)
    // A RIVER 2 Pro sends no sum. One of its inputs alone would be too low.
    #expect(read("RIVER 2 Pro", ["inv.inputWatts": .number(90), "mppt.inWatts": .number(0)]).inputWatts == 90)
    #expect(read("RIVER 2 Pro", ["inv.inputWatts": .number(90), "mppt.inWatts": .number(50)]).inputWatts == 140)
    #expect(read("RIVER 2 Pro", ["inv.inputWatts": .number(90)]).inputWatts == nil)
  }

  @Test(arguments: [
    (840, 45, true), (30, 0, true), (4279.3, 366, true),
    // The power only passes through, or the difference is a loss.
    (840, 840, false), (1000, 910, false), (15, 0, false), (0, 300, false), (0, 0, false),
    (nil, 45, false), (840, nil, false),
  ] as [(Double?, Double?, Bool)]) func chargingNeedsMoreInThanOut(_ input: Double?, _ output: Double?, _ isCharging: Bool) {
    #expect(StreamSystem(id: "a", batteryPercent: 50, inputWatts: input, outputWatts: output).isCharging == isCharging)
    var station = DeviceSnapshot(sn: "R331TEST", name: "s", online: true, kind: .powerStation, batteryPercent: 50, outlets: [])
    station.inputWatts = input
    station.outputWatts = output
    #expect(station.isCharging == isCharging)
    // The plug of one STREAM battery says nothing about the system its charge belongs to.
    var stream = station
    stream.kind = .streamWithTwoOutlets
    #expect(!stream.isCharging)
  }

  @Test func missingRelayStateIsNotShownAsOff() {
    let plug = DeviceListItem(sn: "HW52AAAA", name: "Smart Plug", online: true)
    #expect(QuotaParser.snapshot(device: plug, quotas: [:]).outlets.isEmpty)
    let stream = DeviceListItem(sn: "BK11AAAA", name: "s", online: true)
    let partial = QuotaParser.snapshot(device: stream, quotas: ["relay3Onoff": .bool(true)])
    #expect(partial.outlets.map(\.id) == [.ac2])
  }

  @Test func kindFallsBackToSerialPrefix() {
    #expect(QuotaParser.kind(sn: "HW52AAAA", quotas: [:]) == .smartPlug)
    #expect(QuotaParser.kind(sn: "BK41AAAA", quotas: ["relay2Onoff": .bool(true)]) == .streamWithOneOutlet)
    #expect(QuotaParser.kind(sn: "BK11AAAA", quotas: [:]) == .streamOther)
    #expect(QuotaParser.kind(sn: "BK01AAAA", quotas: [:]) == .streamMicroinverter)
    #expect(QuotaParser.kind(sn: "DCTEST", quotas: [:]) == .other)
    #expect(QuotaParser.kind(sn: "R621TEST", product: "RIVER 2 Pro", quotas: [:]) == .powerStation)
    #expect(QuotaParser.kind(sn: "R331TEST", product: "DELTA 2", quotas: ["pd.wattsOutSum": .number(2)]) == .powerStation)
    #expect(QuotaParser.kind(sn: "XXTEST", product: "GLACIER", quotas: [:]) == .other)
  }

  @Test func errorEnvelopeThrows() throws {
    #expect(throws: EcoFlowError.api(code: "8521", message: "signature is wrong")) {
      try OpenAPIClient.unwrap(try fixture("error"))
    }
  }
}

@Suite struct CommandTests {
  @Test func ac1MatchesOfficialSetCommand() throws {
    let body = try CommandBuilder.setOutlet(sn: "BK11TEST00000001", kind: .streamWithTwoOutlets, outlet: .ac1, on: true)
    let expected = try JSONValue.parse(Data("""
    {"sn": "BK11TEST00000001", "cmdId": 17, "cmdFunc": 254, "dirDest": 1, "dirSrc": 1, "dest": 2,
     "needAck": true, "params": {"cfgRelay2Onoff": true}}
    """.utf8))
    #expect(JSONValue.object(body) == expected)
  }

  @Test func ac2UsesRelay3() throws {
    let body = try CommandBuilder.setOutlet(sn: "BK11", kind: .streamWithTwoOutlets, outlet: .ac2, on: false)
    #expect(body["params"] == .object(["cfgRelay3Onoff": .bool(false)]))
  }

  @Test func smartPlugMatchesOfficialSetCommand() throws {
    let body = try CommandBuilder.setOutlet(sn: "HW52TEST00000003", kind: .smartPlug, outlet: .plug, on: false)
    let expected = try JSONValue.parse(Data("""
    {"sn": "HW52TEST00000003", "cmdCode": "WN511_SOCKET_SET_PLUG_SWITCH_MESSAGE", "params": {"plugSwitch": 0}}
    """.utf8))
    #expect(JSONValue.object(body) == expected)
  }

  /// The command a real DELTA 2 accepted and confirmed on 2026-12-31.
  @Test func chargeLimitOfADelta2() throws {
    let body = try CommandBuilder.setChargeLimit(sn: "R331TEST", watts: 1000)
    let expected = try JSONValue.parse(Data("""
    {"sn": "R331TEST", "moduleType": 5, "operateType": "acChgCfg", "params": {"chgWatts": 1000, "chgPauseFlag": 255}}
    """.utf8))
    #expect(JSONValue.object(body) == expected)
    for watts in [0, 199, 1201] {
      #expect(throws: EcoFlowError.self) { try CommandBuilder.setChargeLimit(sn: "R331TEST", watts: watts) }
    }
  }

  @Test func rejectsOutletTheDeviceLacks() {
    #expect(throws: EcoFlowError.self) {
      try CommandBuilder.setOutlet(sn: "BK41", kind: .streamWithOneOutlet, outlet: .ac2, on: true)
    }
  }
}

final class RecordingTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var responses: [String: Data]
  private(set) var requests: [URLRequest] = []

  init(responses: [String: Data]) { self.responses = responses }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    lock.lock()
    requests.append(request)
    let body = responses[request.url?.path ?? ""] ?? Data(#"{"code":"0","message":"Success"}"#.utf8)
    lock.unlock()
    return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
  }
}

@Suite struct ClientTests {
  let credentials = Credentials(accessKey: "Fp4SvIprYSDPXtYJidEtUAd1o", secretKey: "WIbFEKre0s6sLnh4ei7SPUeYnptHG6V", region: .europe)

  func client(_ transport: RecordingTransport) -> OpenAPIClient {
    OpenAPIClient(credentials: credentials, transport: transport, clock: { ("345164", "1671171709428") })
  }

  @Test func deviceListRequestAndParsing() async throws {
    let transport = RecordingTransport(responses: ["/iot-open/sign/device/list": try fixture("device_list")])
    let devices = try await client(transport).devices()
    #expect(devices.count == 4)
    #expect(devices[0] == DeviceListItem(sn: "BK11TEST00000001", name: "STREAM Ultra", online: true))
    // Without a name the serial number is not shown in full.
    #expect(devices[3].name.hasSuffix("-0004") && !devices[3].name.contains("DCTEST"))
    #expect(!devices[3].online)

    let request = try #require(transport.requests.first)
    #expect(request.url?.absoluteString == "https://api-e.ecoflow.com/iot-open/sign/device/list")
    #expect(request.httpMethod == "GET")
    #expect(request.value(forHTTPHeaderField: "nonce") == "345164")
    #expect(request.value(forHTTPHeaderField: "timestamp") == "1671171709428")
    let expectedSign = Signer.sign(params: [:], accessKey: credentials.accessKey, secretKey: credentials.secretKey, nonce: "345164", timestamp: "1671171709428")
    #expect(request.value(forHTTPHeaderField: "sign") == expectedSign)
  }

  @Test(arguments: [(nil, "RIVER 2 Max", "RIVER 2 Max-0007"), ("", "RIVER 2", "RIVER 2-0007"),
                    ("R611TEST00000007", "RIVER 2 Max", "RIVER 2 Max-0007"), (nil, nil, "Device-0007"),
                    ("R611TEST00000007", "", "Device-0007"), ("Kitchen", "RIVER 2", "Kitchen")] as [(String?, String?, String)])
  func deviceWithoutANameIsShownByItsModel(_ name: String?, _ product: String?, _ shown: String) {
    #expect(OpenAPIClient.name(name, product: product, sn: "R611TEST00000007") == shown)
  }

  @Test func quotaAllSignsTheQuery() async throws {
    let transport = RecordingTransport(responses: ["/iot-open/sign/device/quota/all": try fixture("stream_quota_all")])
    let q = try await client(transport).allQuotas(sn: "BK11TEST00000001")
    #expect(q["relay2Onoff"] == .bool(true))
    let request = try #require(transport.requests.first)
    #expect(request.url?.query == "sn=BK11TEST00000001")
    let expectedSign = Signer.sign(params: ["sn": .string("BK11TEST00000001")], accessKey: credentials.accessKey, secretKey: credentials.secretKey, nonce: "345164", timestamp: "1671171709428")
    #expect(request.value(forHTTPHeaderField: "sign") == expectedSign)
  }

  @Test func mainSerialSignsTheQuery() async throws {
    let transport = RecordingTransport(responses: [
      "/iot-open/sign/device/system/main/sn": Data(#"{"code":"0","message":"Success","data":{"sn":"BK12TEST00000009"}}"#.utf8),
    ])
    #expect(try await client(transport).mainSerial(sn: "BK11TEST00000001") == "BK12TEST00000009")
    let request = try #require(transport.requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.url?.query == "sn=BK11TEST00000001")
    let expectedSign = Signer.sign(params: ["sn": .string("BK11TEST00000001")], accessKey: credentials.accessKey, secretKey: credentials.secretKey, nonce: "345164", timestamp: "1671171709428")
    #expect(request.value(forHTTPHeaderField: "sign") == expectedSign)
  }

  @Test func setOutletSendsSignedPut() async throws {
    let transport = RecordingTransport(responses: [:])
    try await client(transport).setOutlet(sn: "BK11TEST00000001", kind: .streamWithTwoOutlets, outlet: .ac2, on: true)
    let request = try #require(transport.requests.first)
    #expect(request.httpMethod == "PUT")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json;charset=UTF-8")
    let body = try JSONValue.parse(try #require(request.httpBody))
    #expect(body["params"] == .object(["cfgRelay3Onoff": .bool(true)]))
    guard case .object(let fields) = body else { Issue.record("body is not an object"); return }
    let expectedSign = Signer.sign(params: fields, accessKey: credentials.accessKey, secretKey: credentials.secretKey, nonce: "345164", timestamp: "1671171709428")
    #expect(request.value(forHTTPHeaderField: "sign") == expectedSign)
  }

  @Test func snapshotsSortStreamsFirst() async throws {
    let transport = RecordingTransport(responses: [
      "/iot-open/sign/device/list": try fixture("device_list"),
      "/iot-open/sign/device/quota/all": try fixture("stream_quota_all"),
    ])
    let snapshots = try await client(transport).snapshots()
    #expect(snapshots.first?.kind == .streamWithTwoOutlets)
    // The offline device gets no call. The others all answer as STREAM here and ask for their main device.
    #expect(transport.requests.map { $0.url?.lastPathComponent } == ["list", "all", "all", "all", "sn", "sn", "sn"])
  }
}

@Suite struct DemoTests {
  @Test func togglesChangeState() async throws {
    let demo = DemoAPI()
    let before = try await demo.snapshots()
    let ultra = try #require(before.first { $0.name == "STREAM Ultra" })
    #expect(ultra.outlets[1].isOn == false)
    try await demo.setOutlet(sn: ultra.sn, kind: ultra.kind, outlet: .ac2, on: true)
    let after = try await demo.snapshots()
    #expect(after.first { $0.sn == ultra.sn }?.outlets[1].isOn == true)
    #expect(after.filter { $0.kind == .streamWithTwoOutlets }.count == 2)
  }
}
