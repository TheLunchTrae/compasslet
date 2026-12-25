extension DriveSessionController {
  /// Whether location lets a drive run, and if not, what the user has to change first.
  enum SetupStatus {
    case ready, permissionRequired, denied, restricted, servicesDisabled, preciseLocationRequired,
      unavailable

    /// Reads the sensor, checking in order: Location Services, whether the app can run travel
    /// location at all, the permission, then precise location. The first check that fails names
    /// the status.
    ///
    /// Location Services being off also denies the app's own access, so an authorized app skips
    /// that question: answering it blocks the main thread on another process, and a drive checks
    /// setup on every reading and heartbeat.
    @MainActor
    init(sensor: some TravelLocationSensor) {
      let authorization = sensor.authorization
      if authorization != .authorized && !sensor.servicesEnabled {
        self = .servicesDisabled
      } else if !sensor.available {
        self = .unavailable
      } else {
        switch authorization {
        case .notDetermined: self = .permissionRequired
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .authorized: self = sensor.fullAccuracy ? .ready : .preciseLocationRequired
        }
      }
    }
  }
}
