import Foundation

/// In-memory stand-in shaped like a small STREAM system with a power station and smart plugs.
public actor DemoAPI: EcoFlowAPI {
  private var devicesList: [DeviceListItem]
  private var quotas: [String: [String: JSONValue]]

  public init() {
    devicesList = [
      DeviceListItem(sn: "BK11DEMO00000001", name: "STREAM Ultra", online: true),
      DeviceListItem(sn: "BK12DEMO00000002", name: "STREAM Pro", online: true),
      DeviceListItem(sn: "R331DEMO00000005", name: "DELTA 2", online: true, productName: "DELTA 2"),
      DeviceListItem(sn: "HW52DEMO00000003", name: "Smart Plug", online: true),
      DeviceListItem(sn: "HW52DEMO00000004", name: "Spare Plug", online: false),
    ]
    // Only the main device of a system reports its charge; the others send 0.
    func stream(_ charge: Double, _ plug: Double, _ ac1: Bool, _ w1: Double, _ ac2: Bool, _ w2: Double) -> [String: JSONValue] {
      ["cmsBattSoc": .number(charge), "gridConnectionPower": .number(plug), "relay2Onoff": .bool(ac1), "relay3Onoff": .bool(ac2),
       "powGetSchuko1": .number(w1), "powGetSchuko2": .number(w2)]
    }
    func plug(_ on: Bool, _ deciwatts: Double) -> [String: JSONValue] {
      ["2_1.switchSta": .bool(on), "2_1.watts": .number(deciwatts)]
    }
    quotas = [
      "BK11DEMO00000001": stream(87, -620, true, 118, false, 0).merging(
        ["powGetSysGrid": .number(1030), "powGetSysLoad": .number(141), "powGetPvSum": .number(0)]) { $1 },
      "BK12DEMO00000002": stream(0, -410, false, 0, true, 23),
      "R331DEMO00000005": ["pd.soc": .number(64), "pd.wattsInSum": .number(840), "pd.wattsOutSum": .number(45),
                           "mppt.cfgChgWatts": .number(800)],
      "HW52DEMO00000003": plug(true, 352),
      "HW52DEMO00000004": plug(false, 0),
    ]
  }

  public func devices() async throws -> [DeviceListItem] { devicesList }

  public func allQuotas(sn: String) async throws -> [String: JSONValue] { quotas[sn] ?? [:] }

  public func reports(of serials: [String]) async -> [String: [String: JSONValue]] {
    ["BK11DEMO00000001": ["soc": .number(91), "gridConnectionSta": .string("PANEL_GRID_IN")],
     "BK12DEMO00000002": ["soc": .number(83), "gridConnectionSta": .string("PANEL_GRID_IN")]]
  }

  public func mainSerial(sn: String) async throws -> String { "BK11DEMO00000001" }

  public func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {
    // Validate exactly as the real client would.
    _ = try CommandBuilder.setOutlet(sn: sn, kind: kind, outlet: outlet, on: on)
    let key: String
    switch outlet {
    case .ac1, .ac: key = "relay2Onoff"
    case .ac2: key = "relay3Onoff"
    case .plug: key = "2_1.switchSta"
    }
    quotas[sn]?[key] = .bool(on)
    if !on {
      let wattsKey = outlet == .ac2 ? "powGetSchuko2" : outlet == .plug ? "2_1.watts" : "powGetSchuko1"
      quotas[sn]?[wattsKey] = .number(0)
    }
  }

  public func setChargeLimit(sn: String, watts: Int) async throws {
    _ = try CommandBuilder.setChargeLimit(sn: sn, watts: watts)
    quotas[sn]?["mppt.cfgChgWatts"] = .number(Double(watts))
  }
}
