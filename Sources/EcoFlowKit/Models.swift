import Foundation

public enum Region: String, CaseIterable, Codable, Sendable {
  case europe, global

  public var host: String {
    switch self {
    case .europe: return "api-e.ecoflow.com"
    case .global: return "api.ecoflow.com"
    }
  }

  public var title: String {
    switch self {
    case .europe: return "Europe (api-e)"
    case .global: return "Global (api)"
    }
  }
}

public struct Credentials: Codable, Equatable, Sendable {
  public var accessKey: String
  public var secretKey: String
  public var region: Region

  public init(accessKey: String, secretKey: String, region: Region) {
    self.accessKey = accessKey
    self.secretKey = secretKey
    self.region = region
  }
}

/// One entry of `GET /iot-open/sign/device/list`.
public struct DeviceListItem: Equatable, Sendable {
  public var sn: String
  public var name: String
  public var online: Bool
  public var productName: String?

  public init(sn: String, name: String, online: Bool, productName: String? = nil) {
    self.sn = sn
    self.name = name
    self.online = online
    self.productName = productName
  }
}

public enum DeviceKind: String, Equatable, Sendable {
  /// STREAM Ultra / Pro / AC Pro / Ultra X: battery with AC1 and AC2 relays.
  case streamWithTwoOutlets
  /// STREAM Max: one AC relay (`relay2Onoff`).
  case streamWithOneOutlet
  /// STREAM AC and other STREAM units without a controllable relay.
  case streamOther
  /// STREAM Microinverter: solar input only, no battery.
  case streamMicroinverter
  /// DELTA and RIVER: a battery with a charge of its own.
  case powerStation
  case smartPlug
  case other

  public var isStreamBattery: Bool {
    switch self {
    case .streamWithTwoOutlets, .streamWithOneOutlet, .streamOther: return true
    case .streamMicroinverter, .powerStation, .smartPlug, .other: return false
    }
  }

  public var hasBattery: Bool { isStreamBattery || self == .powerStation }

  /// Known from the serial number alone, before anything is read.
  static func isStreamBattery(sn: String) -> Bool { sn.hasPrefix("BK") && !sn.hasPrefix("BK01") }
}

public enum OutletID: String, CaseIterable, Sendable {
  case ac1, ac2, ac, plug

  public var title: String {
    switch self {
    case .ac1: return "AC1"
    case .ac2: return "AC2"
    case .ac: return "AC"
    case .plug: return "Power"
    }
  }
}

public struct Outlet: Equatable, Identifiable, Sendable {
  public var id: OutletID
  public var isOn: Bool
  public var watts: Double?

  public init(id: OutletID, isOn: Bool, watts: Double?) {
    self.id = id
    self.isOn = isOn
    self.watts = watts
  }
}

/// What the main device reports for a whole STREAM system.
public struct StreamSystem: Equatable, Identifiable, Sendable {
  /// The serial number of the main device.
  public var id: String
  public var batteryPercent: Double?
  /// From the grid and the panels together.
  public var inputWatts: Double?
  /// To the home, and to the grid when the system feeds it.
  public var outputWatts: Double?

  public init(id: String, batteryPercent: Double?, inputWatts: Double? = nil, outputWatts: Double? = nil) {
    self.id = id
    self.batteryPercent = batteryPercent
    self.inputWatts = inputWatts
    self.outputWatts = outputWatts
  }

  public var isCharging: Bool { gains(input: inputWatts, output: outputWatts) }
}

/// The power that enters a battery includes what goes on to the outlets. It charges only while clearly
/// more comes in than goes out: up to 20 W or a tenth can be the loss of the inverter.
private func gains(input: Double?, output: Double?) -> Bool {
  guard let input, let output else { return false }
  return input - output > max(20, input / 10)
}

public struct DeviceSnapshot: Equatable, Identifiable, Sendable {
  public var id: String { sn }
  public var sn: String
  public var name: String
  public var online: Bool
  public var kind: DeviceKind
  /// The charge of a power station, or of the whole STREAM system.
  public var batteryPercent: Double?
  /// The charge of this very STREAM battery, which only the battery itself reports.
  public var ownPercent: Double?
  /// Whether the plug of a STREAM battery has power from the wall.
  public var hasWallPower: Bool?
  /// The STREAM system this battery belongs to, when its main device was read.
  public var system: StreamSystem?
  /// The power that enters a power station, or a STREAM battery through its plug. It includes
  /// what goes on to the outlets.
  public var inputWatts: Double?
  /// The power all outputs of a device give together. A STREAM battery gives it through its outlets and
  /// its plug.
  public var outputWatts: Double?
  /// The AC charging limit in watts, only for a model whose limit can be changed.
  public var chargeLimit: Int?
  public var outlets: [Outlet]
  /// The battery behind `batteryPercent` is charging: for a STREAM battery the whole system.
  /// False also when a power is not known.
  public var isCharging: Bool {
    kind.isStreamBattery ? system?.isCharging ?? false : gains(input: inputWatts, output: outputWatts)
  }
  /// What a STREAM battery says itself: it can rest or discharge while the others of the system charge.
  var reportedCharging: Bool?
  /// The charge of this device alone.
  public var charge: Double? { kind.isStreamBattery ? ownPercent : batteryPercent }
  /// This device alone is charging.
  public var chargesItself: Bool { reportedCharging ?? gains(input: inputWatts, output: outputWatts) }
  /// The device is connected but its values could not be read.
  public var readFailed = false
  /// EcoFlow does not give the values of this device to the Open API.
  public var isUnsupported = false
  /// Nothing to show or switch. A STREAM battery whose system charge is refused can still have its outlets.
  public var isClosed: Bool {
    isUnsupported && outlets.isEmpty && charge == nil && inputWatts == nil && outputWatts == nil
  }

  public init(sn: String, name: String, online: Bool, kind: DeviceKind, batteryPercent: Double?, outlets: [Outlet]) {
    self.sn = sn
    self.name = name
    self.online = online
    self.kind = kind
    self.batteryPercent = batteryPercent
    self.outlets = outlets
  }
}

public enum EcoFlowError: Error, Equatable, LocalizedError {
  /// "current device is not allowed to get device info"
  static let deviceNotAllowed = "1006"

  case http(Int)
  case api(code: String, message: String)
  case malformedResponse
  case unsupported(String)

  public var errorDescription: String? {
    switch self {
    case .http(let status): return "HTTP \(status)"
    case .api(let code, let message): return "API error \(code): \(message)"
    case .malformedResponse: return "Unexpected response from EcoFlow"
    case .unsupported(let what): return "Not supported: \(what)"
    }
  }
}
