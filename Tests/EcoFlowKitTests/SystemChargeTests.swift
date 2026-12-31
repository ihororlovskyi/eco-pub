import Foundation
import Testing
@testable import EcoFlowKit

/// Answers per serial number, shaped like the ones a real STREAM system gave on 2026-12-29:
/// only `cmsBattSoc` carries a charge, and only on the main device. The others send 0.
private struct SystemTransport: HTTPTransport {
  var devices: [(sn: String, online: Bool)] = [
    ("BK12MAIN", true), ("BK12MEMB", true), ("BK11MEMA", true), ("BK11MEMB", true),
  ]
  var quotas: [String: String] = [
    "BK12MAIN": #"{"cmsBattSoc":99.0,"relay2Onoff":true,"relay3Onoff":true}"#,
    "BK12MEMB": #"{"cmsBattSoc":0.0,"relay2Onoff":true,"relay3Onoff":false}"#,
    "BK11MEMA": #"{"cmsBattSoc":0.0,"relay2Onoff":false,"relay3Onoff":true}"#,
    "BK11MEMB": #"{"cmsBattSoc":0.0,"relay3Onoff":false}"#,
  ]
  /// The body of a main device answer; nil fails the request.
  var main: String? = #"{"code":"0","data":{"sn":"BK12MAIN"}}"#
  /// Answers that differ from `main`.
  var mains: [String: String] = [:]

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let url = request.url!
    let sn = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "sn" }?.value ?? ""
    let body: String?
    switch url.path {
    case "/iot-open/sign/device/list":
      let items = devices.map { #"{"sn":"\#($0.sn)","online":\#($0.online ? 1 : 0)}"# }.joined(separator: ",")
      body = #"{"code":"0","data":[\#(items)]}"#
    case "/iot-open/sign/device/quota/all":
      body = quotas[sn].map { $0.hasPrefix(#"{"code""#) ? $0 : #"{"code":"0","data":\#($0)}"# }
    case "/iot-open/sign/device/system/main/sn":
      body = sn.isEmpty ? nil : mains[sn] ?? main
    default:
      body = nil
    }
    let response = HTTPURLResponse(url: url, statusCode: body == nil ? 500 : 200, httpVersion: nil, headerFields: nil)!
    return (Data((body ?? "").utf8), response)
  }

  func read() async throws -> [String: DeviceSnapshot] {
    let credentials = Credentials(accessKey: "fake-access", secretKey: "fake-secret", region: .europe)
    let snapshots = try await OpenAPIClient(credentials: credentials, transport: self).snapshots()
    return Dictionary(uniqueKeysWithValues: snapshots.map { ($0.sn, $0) })
  }
}

@Suite struct SystemChargeTests {
  private func levels(_ transport: SystemTransport) async throws -> [Double?] {
    let read = try await transport.read()
    return transport.devices.map { read[$0.sn]?.batteryPercent }
  }

  @Test func everyBatteryShowsTheChargeOfTheMainDevice() async throws {
    #expect(try await levels(SystemTransport()) == [99, 99, 99, 99])
  }

  @Test func zeroOfTheMainDeviceIsAReading() async throws {
    var system = SystemTransport()
    system.quotas["BK12MAIN"] = #"{"cmsBattSoc":0.0}"#
    #expect(try await levels(system) == [0, 0, 0, 0])
  }

  @Test(arguments: [#"{"relay2Onoff":true}"#, #"{"cmsBattSoc":null}"#, #"{"cmsBattSoc":101}"#, #"{"cmsBattSoc":false}"#])
  func mainDeviceWithoutAChargeLeavesItUnknown(_ quotas: String) async throws {
    var system = SystemTransport()
    system.quotas["BK12MAIN"] = quotas
    #expect(try await levels(system) == [nil, nil, nil, nil])
  }

  /// The numbers of a real system while it was charging from the grid.
  @Test func powerOfTheSystemComesFromTheMainDevice() async throws {
    var system = SystemTransport()
    system.quotas["BK12MAIN"] = #"{"cmsBattSoc":77,"gridConnectionPower":-2138.4,"powGetSysGrid":4279.3,"powGetSysLoad":366,"powGetPvSum":0}"#
    system.quotas["BK11MEMA"] = #"{"cmsBattSoc":0,"gridConnectionPower":-1107.2,"powGetSysGrid":0,"powGetSysLoad":0}"#
    let read = try await system.read()
    let expected = StreamSystem(id: "BK12MAIN", batteryPercent: 77, inputWatts: 4279.3, outputWatts: 366)
    #expect(read["BK11MEMA"]?.system == expected && read["BK12MAIN"]?.system == expected)
    #expect(read["BK11MEMA"]?.inputWatts == 1107.2 && read["BK11MEMA"]?.outputWatts == nil)
  }

  @Test func feedingTheGridCountsAsOutput() {
    let system = QuotaParser.system(sn: "a", quotas: [
      "powGetSysGrid": .number(-300), "powGetSysLoad": .number(200), "powGetPvSum": .number(500),
    ])
    #expect(system.inputWatts == 500 && system.outputWatts == 500)
    let plug = QuotaParser.snapshot(device: DeviceListItem(sn: "BK11A", name: "s", online: true), quotas: ["gridConnectionPower": .number(80)])
    #expect(plug.outputWatts == 80 && plug.inputWatts == nil)
  }

  @Test func offlineMainDeviceLeavesTheChargeUnknown() async throws {
    var system = SystemTransport()
    system.devices[0].online = false
    #expect(try await levels(system) == [nil, nil, nil, nil])
  }

  @Test func unreadMainDeviceLeavesTheChargeUnknown() async throws {
    var system = SystemTransport()
    system.quotas["BK12MAIN"] = nil
    #expect(try await levels(system) == [nil, nil, nil, nil])
  }

  @Test(arguments: [nil, #"{"code":"0","data":{}}"#, #"{"code":"0","data":{"sn":"BK12GONE"}}"#])
  func unknownMainDeviceLeavesTheChargeUnknown(_ answer: String?) async throws {
    var system = SystemTransport()
    system.main = answer
    #expect(try await levels(system) == [nil, nil, nil, nil])
  }

  /// A zero placeholder in another field must not bring the false 0% back.
  @Test func otherChargeFieldsAreIgnored() async throws {
    var system = SystemTransport()
    system.quotas["BK11MEMA"] = #"{"cmsBattSoc":0.0,"soc":0,"bmsBattSoc":0,"f32ShowSoc":0}"#
    #expect(try await levels(system) == [99, 99, 99, 99])
  }

  @Test func eachSystemHasItsOwnCharge() async throws {
    var system = SystemTransport()
    system.quotas["BK11MEMA"] = #"{"cmsBattSoc":40}"#
    system.mains["BK11MEMA"] = #"{"code":"0","data":{"sn":"BK11MEMA"}}"#
    system.mains["BK11MEMB"] = #"{"code":"0","data":{"sn":"BK11MEMA"}}"#
    #expect(try await levels(system) == [99, 99, 40, 40])
  }

  @Test func unreadBatteryKeepsTheChargeOfTheSystem() async throws {
    var system = SystemTransport()
    system.quotas["BK12MEMB"] = nil
    system.quotas["BK11MEMA"] = #"{"code":"1006","message":"current device is not allowed to get device info"}"#
    let read = try await system.read()
    #expect(read["BK12MEMB"]?.readFailed == true && read["BK12MEMB"]?.batteryPercent == 99)
    #expect(read["BK12MEMB"]?.outlets.isEmpty == true)
    #expect(read["BK11MEMA"]?.isUnsupported == true && read["BK11MEMA"]?.batteryPercent == nil)
    #expect(read["BK11MEMB"]?.batteryPercent == 99)
  }

  @Test func refusedMainDeviceLookupIsUnsupported() async throws {
    var system = SystemTransport()
    system.mains["BK11MEMA"] = #"{"code":"1006","message":"current device is not allowed to get device info"}"#
    let read = try await system.read()
    #expect(read["BK11MEMA"]?.isUnsupported == true && read["BK11MEMA"]?.batteryPercent == nil)
    #expect(read["BK11MEMA"]?.outlets.count == 2)
  }

  /// A power station is no part of a STREAM system: nobody is asked for its main device.
  @Test func powerStationKeepsItsOwnCharge() async throws {
    var system = SystemTransport()
    system.devices.append(("R331TEST", true))
    system.quotas["R331TEST"] = #"{"pd.soc":64,"pd.wattsOutSum":45}"#
    system.mains["R331TEST"] = #"{"code":"1006","message":"current device is not allowed to get device info"}"#
    let read = try await system.read()
    #expect(read["R331TEST"]?.batteryPercent == 64 && read["R331TEST"]?.isUnsupported == false)
    #expect(read["BK11MEMA"]?.batteryPercent == 99)
  }

  @Test func cancelledReadThrows() async {
    let read = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await LastCallCancelled().snapshots()
    }
    await #expect(throws: CancellationError.self) { try await read.value }
    let late = Task { try await LastCallCancelled().snapshots() }
    await #expect(throws: CancellationError.self) { try await late.value }
  }

  @Test func refusedDeviceIsNotAFailedRead() async throws {
    var system = SystemTransport()
    system.devices = [("SM2AAAAA", true), ("SM2ABBBB", true)]
    system.quotas = ["SM2AAAAA": #"{"code":"1006","message":"current device is not allowed to get device info"}"#]
    let read = try await system.read()
    #expect(read["SM2AAAAA"]?.isUnsupported == true && read["SM2AAAAA"]?.readFailed == false)
    #expect(read["SM2ABBBB"]?.isUnsupported == false && read["SM2ABBBB"]?.readFailed == true)
  }

  @Test func outletsComeFromTheirOwnDevice() async throws {
    let read = try await SystemTransport().read()
    func states(_ sn: String) -> [OutletID: Bool] {
      Dictionary(uniqueKeysWithValues: (read[sn]?.outlets ?? []).map { ($0.id, $0.isOn) })
    }
    #expect(states("BK12MAIN") == [.ac1: true, .ac2: true])
    #expect(states("BK12MEMB") == [.ac1: true, .ac2: false])
    #expect(states("BK11MEMA") == [.ac1: false, .ac2: true])
    // AC1 is missing in the answer: unknown is not Off.
    #expect(states("BK11MEMB") == [.ac2: false])
  }
}

/// The task is cancelled during the last call, the main device lookup.
private struct LastCallCancelled: EcoFlowAPI {
  func devices() async throws -> [DeviceListItem] { [DeviceListItem(sn: "BK11LAST", name: "s", online: true)] }
  func allQuotas(sn: String) async throws -> [String: JSONValue] { ["cmsBattSoc": .number(99)] }
  func mainSerial(sn: String) async throws -> String {
    withUnsafeCurrentTask { $0?.cancel() }
    throw URLError(.cancelled)
  }
  func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {}
  func setChargeLimit(sn: String, watts: Int) async throws {}
}
