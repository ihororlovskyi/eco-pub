import EcoFlowKit
import Foundation
import Testing
@testable import efbr

private let plugged: [String: JSONValue] = ["gridConnectionSta": .string("PANEL_GRID_IN")]
private let unplugged: [String: JSONValue] = ["gridConnectionSta": .string("PANEL_GRID_NOT_ONLINE")]

@MainActor
@Suite struct PowerAlertTests {
  private func streams(_ count: Int = 4) async -> (MockAPI, AppModel, MockNotifier) {
    let api = MockAPI(levels: Array(repeating: (50, true), count: count)), notifier = MockNotifier()
    for index in 0..<count { await api.report("BK11MOCK\(index)", plugged.merging(["soc": .number(50)]) { $1 }) }
    let model = account(api, notifier: notifier)
    await model.refresh()
    return (api, model, notifier)
  }

  @Test func lostWallPowerIsToldOnceForAllDevices() async {
    let (api, model, notifier) = await streams()
    #expect(notifier.isPrepared && notifier.take().isEmpty)
    for index in 0..<4 { await api.report("BK11MOCK\(index)", unplugged) }
    await model.refresh()
    let alerts = notifier.take()
    #expect(alerts == [.wallPowerLost(names: ["STREAM 0", "STREAM 1", "STREAM 2", "STREAM 3"])])
    #expect(alerts.first?.body == "4 STREAM devices are disconnected from the wall: STREAM 0, STREAM 1, STREAM 2, STREAM 3")
    await model.refresh()
    #expect(notifier.take().isEmpty)
  }

  @Test func laterDeviceIsAddedToTheEarlierOnes() async {
    let (api, model, notifier) = await streams(2)
    await api.report("BK11MOCK1", unplugged)
    await model.refresh()
    let first = notifier.take()
    #expect(first.first?.body == "1 STREAM device is disconnected from the wall: STREAM 1")
    await api.report("BK11MOCK0", unplugged)
    await model.refresh()
    #expect(notifier.take() == [.wallPowerLost(names: ["STREAM 0", "STREAM 1"])])
    // Power is back for one, then lost again.
    await api.report("BK11MOCK0", plugged)
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", unplugged)
    await model.refresh()
    #expect(notifier.take().count == 1)
  }

  /// The router can lose power together with the devices.
  @Test func deviceBackOnlineWithoutWallPowerIsTold() async {
    let (api, model, notifier) = await streams(1)
    await api.setOnline(0, false)
    await api.report("BK11MOCK0", unplugged)
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.setOnline(0, true)
    await model.refresh()
    #expect(notifier.take() == [.wallPowerLost(names: ["STREAM 0"])])
  }

  @Test func deviceNeverSeenPluggedInIsNoNews() async {
    let api = MockAPI(levels: [(50, true)]), notifier = MockNotifier()
    await api.report("BK11MOCK0", unplugged)
    await account(api, notifier: notifier).refresh()
    #expect(notifier.take().isEmpty)
  }

  @Test func lowBatteryIsToldOnceWhileDischarging() async {
    let (api, model, notifier) = await streams(1)
    await api.report("BK11MOCK0", ["soc": .number(11), "bmsChgDsgState": .number(1)])
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", ["soc": .number(10)])
    await model.refresh()
    #expect(notifier.take() == [.lowBattery(sn: "BK11MOCK0", name: "STREAM 0", percent: 10)])
    for level in [9.0, 11, 10] {
      await api.report("BK11MOCK0", ["soc": .number(level)])
      await model.refresh()
    }
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", ["soc": .number(40)])
    await model.refresh()
    await api.report("BK11MOCK0", ["soc": .number(8)])
    await model.refresh()
    #expect(notifier.take() == [.lowBattery(sn: "BK11MOCK0", name: "STREAM 0", percent: 8)])
  }

  @Test func chargingBatteryIsNotLowUntilItDischarges() async {
    let (api, model, notifier) = await streams(1)
    await api.report("BK11MOCK0", ["soc": .number(5), "bmsChgDsgState": .number(2)])
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", ["bmsChgDsgState": .number(1)])
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", ["soc": .number(4)])
    await model.refresh()
    #expect(notifier.take().count == 1)
  }

  @Test func emptyBatteryAtRestIsNoNews() async {
    let api = MockAPI(levels: [(50, true)]), notifier = MockNotifier()
    await api.report("BK11MOCK0", ["soc": .number(5), "bmsChgDsgState": .number(0)])
    let model = account(api, notifier: notifier)
    await model.refresh()
    await model.refresh()
    #expect(notifier.take().isEmpty)
  }

  @Test func batteryThatStopsAtItsLimitWarns() async {
    let (api, model, notifier) = await streams(1)
    await api.report("BK11MOCK0", ["soc": .number(11), "bmsChgDsgState": .number(1)])
    await model.refresh()
    #expect(notifier.take().isEmpty)
    await api.report("BK11MOCK0", ["soc": .number(10), "bmsChgDsgState": .number(0)])
    await model.refresh()
    #expect(notifier.take() == [.lowBattery(sn: "BK11MOCK0", name: "STREAM 0", percent: 10)])
  }

  /// A hidden device and a power station count too.
  @Test func everyDeviceWithABatteryIsWatched() async throws {
    try await withDefaults("alerts") { defaults in
      let api = MockAPI(levels: [(50, true)]), notifier = MockNotifier()
      await api.addStation(11)
      let model = account(api, defaults: defaults, notifier: notifier)
      model.setHidden(true, sn: "R331MOCK0")
      await model.refresh()
      await api.setStation(0, 10)
      await model.refresh()
      #expect(notifier.take() == [.lowBattery(sn: "R331MOCK0", name: "Garage", percent: 10)])
    }
  }

  @Test func sampleDevicesAndFailedReadingsTellNothing() async {
    let notifier = MockNotifier()
    let demo = AppModel(store: MemoryStore(), startPolling: false, notifier: notifier)
    await demo.refresh()
    #expect(!notifier.isPrepared && notifier.take().isEmpty)
    let (api, model, other) = await streams(1)
    await api.report("BK11MOCK0", unplugged)
    await api.fail(.http(500))
    await model.refresh()
    #expect(other.take().isEmpty)
  }

  @Test func switchedOffAppEndsTheConnection() async throws {
    try await withDefaults("feed") { defaults in
      let api = MockAPI(), model = account(api, defaults: defaults)
      await model.refresh()
      model.setEnabled(false)
      var stops = 0
      for _ in 0..<100 where stops == 0 {
        try await Task.sleep(for: .milliseconds(10))
        stops = await api.stops
      }
      #expect(stops == 1)
    }
  }
}
