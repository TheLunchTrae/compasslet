extension HeadingController.Status {
  var title: String {
    switch self {
    case .inactive: "Compass paused"
    case .waiting: "Finding north…"
    case .live: "Magnetic north"
    case .stale: "Waiting for a fresh heading"
    case .calibration: "Compass needs calibration"
    case .unavailable: "Compass unavailable"
    case .denied: "Heading access unavailable"
    case .interrupted: "Heading interrupted"
    }
  }

  var compactTitle: String {
    switch self {
    case .stale: "Waiting for heading"
    case .calibration: "Calibrate compass"
    case .denied: "Heading access denied"
    case .inactive, .waiting, .live, .unavailable, .interrupted: title
    }
  }

  var detail: String {
    switch self {
    case .inactive: "Return to the app to resume."
    case .waiting: "Hold your phone flat with its top pointing ahead."
    case .live: "The top of your phone points in this direction."
    case .stale, .interrupted: "Move your phone gently. Reopen the app if readings do not resume."
    case .calibration:
      "Move away from magnets and metal. Follow any system calibration instructions."
    case .unavailable: "This device has no compass."
    case .denied: "Check Location Services restrictions and this app’s access in Settings."
    }
  }
}
