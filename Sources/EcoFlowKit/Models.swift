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

public struct DeviceSnapshot: Equatable, Identifiable, Sendable {
  public var id: String { sn }
  public var sn: String
  public var name: String
  public var online: Bool
  public var kind: DeviceKind
  /// The charge of a power station, or of the whole STREAM system: the Open API gives none
  /// for a single STREAM battery.
  public var batteryPercent: Double?
  /// The power all outputs of a power station give together.
  public var outputWatts: Double?
  public var outlets: [Outlet]
  /// The device is connected but its values could not be read.
  public var readFailed = false
  /// EcoFlow does not give the values of this device to the Open API.
  public var isUnsupported = false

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
