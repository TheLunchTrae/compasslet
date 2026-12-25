/// The phone's copy for each location setup status. CarPlay and Shortcuts word their own.
extension DriveSessionController.SetupStatus {
  var notice: String? {
    switch self {
    case .ready: nil
    case .permissionRequired: "Allow Location"
    case .denied: "Location access denied"
    case .restricted: "Location access is restricted"
    case .servicesDisabled: "Location Services is off"
    case .preciseLocationRequired: "Approximate location · Enable Precise Location"
    case .unavailable: "CarPlay travel direction unavailable"
    }
  }

  /// The notice in the compact layout, which shows it only when `notice` isn't nil.
  var compactNotice: String {
    switch self {
    case .ready: "Location Enabled"
    case .permissionRequired: "Allow Location"
    case .denied: "Location denied"
    case .restricted: "Location restricted"
    case .servicesDisabled: "Location Services off"
    case .preciseLocationRequired: "Approximate location"
    case .unavailable: "CarPlay unavailable"
    }
  }

  var permissionValue: String {
    switch self {
    case .ready: "Allowed"
    // Also after Allow Once ends, or a prompt closed unanswered, so not "Not Asked".
    case .permissionRequired: "Not Set"
    case .denied: "Not Allowed"
    case .restricted: "Restricted"
    case .servicesDisabled: "Off"
    case .preciseLocationRequired: "Approximate"
    case .unavailable: "Unavailable"
    }
  }

  var permissionDetail: String {
    switch self {
    case .ready: "Coordinates, elevation and direction"
    // Also after Allow Once ends, when only the compass screen's notice asks again.
    case .permissionRequired: "Tap Allow Location on the compass screen"
    case .denied: "Choose While Using the App in the Settings app"
    case .restricted: "Restricted by this device’s settings or management"
    // Says where, since Open Settings opens Compasslet's page, not the switch for the iPhone.
    case .servicesDisabled: "Turn on Location Services in Privacy & Security"
    case .preciseLocationRequired: "CarPlay direction needs Precise Location"
    case .unavailable: "Travel direction isn’t available on this device"
    }
  }
}
