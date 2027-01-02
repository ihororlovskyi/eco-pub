import Foundation

/// Turns `quota/all` payloads into what the device list shows.
public enum QuotaParser {
  /// Classifies by the quota keys first (device names are user-editable),
  /// then by the serial number prefix.
  public static func kind(sn: String, product: String? = nil, quotas: [String: JSONValue]) -> DeviceKind {
    if quotas["2_1.switchSta"] != nil { return .smartPlug }
    if sn.hasPrefix("BK01") { return .streamMicroinverter }
    if quotas["relay3Onoff"] != nil { return .streamWithTwoOutlets }
    // The known two-outlet serials: an answer without relay3 must not hide AC1.
    if sn.hasPrefix("BK11") || sn.hasPrefix("BK12"), quotas["relay2Onoff"] != nil { return .streamWithTwoOutlets }
    if sn.hasPrefix("BK41") { return quotas["relay2Onoff"] != nil ? .streamWithOneOutlet : .streamOther }
    if sn.hasPrefix("HW52") { return .smartPlug }
    if sn.hasPrefix("BK") { return .streamOther }
    // The model also tells a power station whose values could not be read.
    if quotas["pd.soc"] != nil || ["DELTA", "RIVER"].contains(where: { product?.hasPrefix($0) == true }) { return .powerStation }
    return .other
  }

  /// `reports` is what a STREAM battery sent on its own: `quota/all` lacks these values. The charge of the
  /// system is not known here, it comes from its main device.
  public static func snapshot(device: DeviceListItem, quotas: [String: JSONValue],
                              reports: [String: JSONValue] = [:]) -> DeviceSnapshot {
    let kind = kind(sn: device.sn, product: device.productName, quotas: quotas)
    var outlets: [Outlet] = []
    var charge: Double?, input: Double?, output: Double?, limit: Int?

    // An outlet without a reported relay state is left out: unknown is not Off.
    func add(_ id: OutletID, _ key: String, watts: Double?) {
      if let isOn = quotas[key]?.bool { outlets.append(Outlet(id: id, isOn: isOn, watts: watts)) }
    }

    switch kind {
    case .streamWithTwoOutlets, .streamWithOneOutlet, .streamOther:
      // Negative while the battery takes power from the grid.
      if let plug = power(quotas["gridConnectionPower"]) {
        if plug > 0 { output = plug } else { input = -plug }
      }
      let watts = ["powGetSchuko1", "powGetSchuko2"].map { positivePower(quotas[$0]) ?? positivePower(reports[$0]) }
      if watts.contains(where: { $0 != nil }) { output = watts.reduce(output ?? 0) { $0 + ($1 ?? 0) } }
      if kind == .streamWithTwoOutlets {
        add(.ac1, "relay2Onoff", watts: watts[0])
        add(.ac2, "relay3Onoff", watts: watts[1])
      } else if kind == .streamWithOneOutlet {
        add(.ac, "relay2Onoff", watts: nil)
      }
    case .smartPlug:
      // 2_1.watts is reported in 0.1 W.
      add(.plug, "2_1.switchSta", watts: quotas["2_1.watts"]?.double.map { $0 / 10 })
    case .powerStation:
      charge = level(quotas["pd.soc"])
      output = positivePower(quotas["pd.wattsOutSum"])
      input = positivePower(quotas["pd.wattsInSum"])
      // A RIVER 2 Pro sends no sum, only its AC and its solar input.
      if quotas["pd.wattsInSum"] == nil, let ac = positivePower(quotas["inv.inputWatts"]),
         let solar = positivePower(quotas["mppt.inWatts"]) {
        input = ac + solar
      }
      // Other models have other limits and commands.
      if device.productName == "DELTA 2" {
        limit = positivePower(quotas["mppt.cfgChgWatts"]).flatMap { $0 > 0 ? Int($0.rounded()) : nil }
      }
    case .streamMicroinverter, .other:
      break
    }

    var snapshot = DeviceSnapshot(sn: device.sn, name: device.name, online: device.online, kind: kind, batteryPercent: charge, outlets: outlets)
    snapshot.inputWatts = input
    snapshot.outputWatts = output
    snapshot.chargeLimit = limit
    if kind.isStreamBattery {
      snapshot.ownPercent = ownLevel(reports)
      snapshot.hasWallPower = wallPower(reports["gridConnectionSta"])
      // 0 rests, 1 discharges, 2 charges.
      snapshot.reportedCharging = reports["bmsChgDsgState"]?.double.map { $0 == 2 }
    }
    return snapshot
  }

  /// A model can leave one of these fields at 0, so a zero counts only when no other field has a charge.
  private static func ownLevel(_ reports: [String: JSONValue]) -> Double? {
    let levels = ["f32ShowSoc", "bmsBattSoc", "soc"].compactMap { level(reports[$0]) }
    return levels.first { $0 > 0 } ?? levels.first
  }

  private static func wallPower(_ state: JSONValue?) -> Bool? {
    switch state?.string {
    case "PANEL_GRID_IN", "PANEL_FEED_GRID", "1", "3": return true
    case "PANEL_GRID_NOT_ONLINE", "2": return false
    default: return nil
    }
  }

  /// The whole STREAM system, from the answer of its main device.
  static func system(sn: String, quotas: [String: JSONValue]) -> StreamSystem {
    var system = StreamSystem(id: sn, batteryPercent: systemLevel(quotas))
    if let grid = power(quotas["powGetSysGrid"]) {
      system.inputWatts = max(grid, 0) + (positivePower(quotas["powGetPvSum"]) ?? 0)
      system.outputWatts = positivePower(quotas["powGetSysLoad"]).map { $0 + max(-grid, 0) }
    }
    return system
  }

  private static func power(_ value: JSONValue?) -> Double? {
    value?.double.flatMap { abs($0) <= 100_000 ? $0 : nil }
  }

  private static func positivePower(_ value: JSONValue?) -> Double? {
    power(value).flatMap { $0 >= 0 ? $0 : nil }
  }

  /// The charge of the whole STREAM system. Only the answer of its main device counts:
  /// the other devices send 0 here whatever the charge is.
  static func systemLevel(_ q: [String: JSONValue]) -> Double? { level(q["cmsBattSoc"]) }

  private static func level(_ value: JSONValue?) -> Double? {
    // A flag is not a level, although it reads as 0 or 1 elsewhere.
    if case .bool = value { return nil }
    // Above 100 is not a charge level; a float may overshoot a full battery slightly.
    guard let level = value?.double, level >= 0, level <= 100.5 else { return nil }
    return min(level, 100)
  }
}
