import UserNotifications

@MainActor
protocol Notifier {
  /// Asks for the permission the first time.
  func prepare()
  func show(_ alert: PowerAlert)
}

/// Messages of macOS. The user switches them off in System Settings > Notifications.
@MainActor
final class SystemNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate {
  private static let options: UNAuthorizationOptions = [.alert, .sound]
  private let center: UNUserNotificationCenter

  /// Nil for a bare SwiftPM executable: macOS stops a program without a bundle that asks for the center.
  static func make() -> SystemNotifier? {
    Bundle.main.bundleURL.pathExtension == "app" ? SystemNotifier(center: .current()) : nil
  }

  private init(center: UNUserNotificationCenter) {
    self.center = center
    super.init()
    center.delegate = self
  }

  func prepare() { center.requestAuthorization(options: Self.options) { _, _ in } }

  func show(_ alert: PowerAlert) {
    let content = UNMutableNotificationContent()
    content.title = alert.title
    content.body = alert.body
    content.sound = .default
    // A newer message about the same thing takes the place of the older one. No serial number leaves the app.
    let id = switch alert {
    case .wallPowerLost: "wall-power"
    case .lowBattery(let sn, _, _): "low-battery-" + AppModel.fingerprint(sn)
    }
    let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    // While the question of macOS is open this waits for the answer; later it asks nothing.
    center.requestAuthorization(options: Self.options) { [center] isAllowed, _ in
      if isAllowed { center.add(request) }
    }
  }

  /// Also while a window of EcoPub is in front.
  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                          willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }
}
