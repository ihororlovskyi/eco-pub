import EcoFlowKit

enum PowerAlert: Equatable {
  /// The STREAM batteries that have no power from the wall now.
  case wallPowerLost(names: [String])
  case lowBattery(sn: String, name: String, percent: Int)

  var title: String {
    switch self {
    case .wallPowerLost: "Wall power is off"
    case .lowBattery(_, let name, let percent): "\(name): \(percent)%"
    }
  }

  var body: String {
    switch self {
    case .wallPowerLost(let names):
      "\(names.count) STREAM \(names.count == 1 ? "device is" : "devices are") disconnected from the wall: "
        + names.joined(separator: ", ")
    case .lowBattery: "The battery is running low."
    }
  }
}

/// Compares every reading with the earlier ones and says what the user has to know once.
struct PowerWatch {
  static let lowLevel = 10
  /// Above this the device can warn again, so a level around 10% does not repeat the message.
  private static let recovered = 12.0

  private var percents: [String: Int] = [:]
  private var wallPower: [String: Bool] = [:]
  private var lost: Set<String> = []
  private var warned: Set<String> = []

  /// Only a change is news: a device seen first without wall power may never have been plugged in, and an
  /// empty battery at rest loses nothing. An offline device keeps its last known state, because the router
  /// can go down together with the power.
  mutating func alerts(for devices: [DeviceSnapshot]) -> [PowerAlert] {
    var alerts: [PowerAlert] = [], hasNews = false
    for device in devices where device.online {
      if let isOn = device.hasWallPower {
        if isOn {
          lost.remove(device.sn)
        } else if wallPower[device.sn] == true {
          lost.insert(device.sn)
          hasNews = true
        }
        wallPower[device.sn] = isOn
      }
      if let charge = device.charge {
        // The fall itself shows the discharge: a battery that stops at its limit already reports rest.
        let percent = Int(charge.rounded()), falls = percents[device.sn].map { percent < $0 } ?? false
        percents[device.sn] = percent
        if charge > Self.recovered {
          warned.remove(device.sn)
        } else if percent <= Self.lowLevel, falls, !device.chargesItself, warned.insert(device.sn).inserted {
          alerts.append(.lowBattery(sn: device.sn, name: device.name, percent: percent))
        }
      }
    }
    if hasNews { alerts.insert(.wallPowerLost(names: devices.filter { lost.contains($0.sn) }.map(\.name)), at: 0) }
    return alerts
  }
}
