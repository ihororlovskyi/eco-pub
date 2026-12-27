import ServiceManagement

@MainActor
protocol LoginItem {
  var isEnabled: Bool { get }
  /// Registered, but switched off in System Settings.
  var needsApproval: Bool { get }
  func set(_ enabled: Bool) throws
  func openSystemSettings()
}

struct SystemLoginItem: LoginItem {
  var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
  var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

  func set(_ enabled: Bool) throws {
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try SMAppService.mainApp.unregister()
    }
  }

  func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
