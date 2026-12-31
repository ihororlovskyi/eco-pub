import Foundation

/// Bodies for `PUT /iot-open/sign/device/quota`.
public enum CommandBuilder {
  public static func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) throws -> [String: JSONValue] {
    switch (kind, outlet) {
    case (.streamWithTwoOutlets, .ac1), (.streamWithOneOutlet, .ac):
      return streamConfig(sn: sn, params: ["cfgRelay2Onoff": .bool(on)])
    case (.streamWithTwoOutlets, .ac2):
      return streamConfig(sn: sn, params: ["cfgRelay3Onoff": .bool(on)])
    case (.smartPlug, .plug):
      return [
        "sn": .string(sn),
        "cmdCode": .string("WN511_SOCKET_SET_PLUG_SWITCH_MESSAGE"),
        "params": .object(["plugSwitch": .number(on ? 1 : 0)]),
      ]
    default:
      throw EcoFlowError.unsupported("\(outlet.title) on \(kind.rawValue)")
    }
  }

  /// The limits the EcoFlow app allows for AC charging of a DELTA 2, in watts.
  public static let chargeLimits = 200...1200

  /// AC charging limit of a DELTA 2. 255 leaves the charging pause as it is.
  public static func setChargeLimit(sn: String, watts: Int) throws -> [String: JSONValue] {
    guard chargeLimits.contains(watts) else { throw EcoFlowError.unsupported("charging at \(watts) W") }
    return [
      "sn": .string(sn),
      "moduleType": .number(5),
      "operateType": .string("acChgCfg"),
      "params": .object(["chgWatts": .number(Double(watts)), "chgPauseFlag": .number(255)]),
    ]
  }

  static func streamConfig(sn: String, params: [String: JSONValue]) -> [String: JSONValue] {
    [
      "sn": .string(sn),
      "cmdId": .number(17),
      "cmdFunc": .number(254),
      "dirDest": .number(1),
      "dirSrc": .number(1),
      "dest": .number(2),
      "needAck": .bool(true),
      "params": .object(params),
    ]
  }
}
