import SwiftUI
import UIKit

struct DiagnosticsSettingsSection: View {
  private static let exportURL = URL.temporaryDirectory.appending(path: "compass-diagnostics.json")
  @State private var error: String?
  @State private var sharingExport = false
  @State private var confirmingClear = false

  var body: some View {
    Section("Diagnostics") {
      Toggle("Debug Mode", isOn: Binding(get: { enabled }, set: setEnabled))
      if enabled {
        Button("Export Diagnostics", action: export)
        Button("Clear Logs", role: .destructive) { confirmingClear = true }
      }
      if let error { Text(error).font(.footnote).foregroundStyle(.primary) }
    }
    .sheet(isPresented: $sharingExport, onDismiss: removeExport) {
      DiagnosticsShareSheet(url: Self.exportURL)
    }
    .task {
      do { _ = try store() } catch { self.error = error.localizedDescription }
    }
    .confirmationDialog("Delete the saved diagnostic logs?", isPresented: $confirmingClear) {
      Button("Clear Logs", role: .destructive) {
        do { try store().clear(); error = nil } catch { self.error = error.localizedDescription }
      }
    }
  }

  private var enabled: Bool { CompassDiagnostics.shared?.isEnabled ?? false }

  private func store() throws -> CompassDiagnostics {
    guard let store = CompassDiagnostics.shared else {
      throw CompassDiagnostics.Failure.unavailable
    }
    return store
  }

  private func setEnabled(_ value: Bool) {
    do {
      try store().setEnabled(value)
      error = nil
      if !value { removeExport() }
    } catch { self.error = error.localizedDescription }
  }

  private func export() {
    do {
      try store().exportJSON().write(to: Self.exportURL, options: .atomic)
      sharingExport = true
      error = nil
    } catch { self.error = error.localizedDescription }
  }

  private func removeExport() {
    guard FileManager.default.fileExists(atPath: Self.exportURL.path) else { return }
    do { try FileManager.default.removeItem(at: Self.exportURL) } catch {
      self.error = "Compasslet couldn’t delete its copy of the exported diagnostics."
    }
  }
}

struct DiagnosticsShareSheet: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
