import Foundation

/// Turns `quota/all` payloads into what the device list shows.
public enum QuotaParser {
  /// Classifies by the quota keys first (device names are user-editable),
  /// then by the serial number prefix.
  public static func kind(sn: String, quotas: [String: JSONValue]) -> DeviceKind {
    if quotas["2_1.switchSta"] != nil { return .smartPlug }
    if quotas["relay3Onoff"] != nil { return .streamWithTwoOutlets }
    // The documented two-outlet serial: an answer without relay3 must not hide AC1.
    if sn.hasPrefix("BK11"), quotas["relay2Onoff"] != nil { return .streamWithTwoOutlets }
    if sn.hasPrefix("BK41") { return quotas["relay2Onoff"] != nil ? .streamWithOneOutlet : .streamOther }
    if sn.hasPrefix("HW52") { return .smartPlug }
    if sn.hasPrefix("BK") { return .streamOther }
    return .other
  }

  public static func snapshot(device: DeviceListItem, quotas: [String: JSONValue]) -> DeviceSnapshot {
    let kind = kind(sn: device.sn, quotas: quotas)
    var outlets: [Outlet] = []
    var battery: Double?

    // An outlet without a reported relay state is left out: unknown is not Off.
    func add(_ id: OutletID, _ key: String, watts: Double?) {
      if let isOn = quotas[key]?.bool { outlets.append(Outlet(id: id, isOn: isOn, watts: watts)) }
    }

    switch kind {
    case .streamWithTwoOutlets, .streamWithOneOutlet, .streamOther:
      battery = streamBattery(quotas)
      if kind == .streamWithTwoOutlets {
        add(.ac1, "relay2Onoff", watts: quotas["powGetSchuko1"]?.double)
        add(.ac2, "relay3Onoff", watts: quotas["powGetSchuko2"]?.double)
      } else if kind == .streamWithOneOutlet {
        add(.ac, "relay2Onoff", watts: nil)
      }
    case .smartPlug:
      // 2_1.watts is reported in 0.1 W.
      add(.plug, "2_1.switchSta", watts: quotas["2_1.watts"]?.double.map { $0 / 10 })
    case .other:
      break
    }

    return DeviceSnapshot(sn: device.sn, name: device.name, online: device.online, kind: kind, batteryPercent: battery, outlets: outlets)
  }

  /// STREAM Pro fills `cmsBattSoc`; STREAM Ultra may report 0 there and the real value in `soc`.
  static func streamBattery(_ q: [String: JSONValue]) -> Double? {
    let keys = ["soc", "bmsBattSoc", "cmsBattSoc", "f32ShowSoc"]
    // A flag is not a level, although it reads as 0 or 1 elsewhere.
    let values: [Double] = keys.compactMap {
      if case .bool = q[$0] { return nil }
      return q[$0]?.double
    }
    // Above 100 is not a charge level; a float may overshoot a full battery slightly.
    if let level = values.first(where: { $0 > 0 && $0 <= 100.5 }) { return min(level, 100) }
    // Nothing above zero: a reported zero is still a reading.
    if values.contains(0) { return 0 }
    return nil
  }
}
