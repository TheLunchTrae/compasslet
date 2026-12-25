import CompassCore
import SwiftUI

/// North is marked by shape as well as color: its rim tick is a pointed marker, so it stays
/// identifiable with cardinal labels hidden, in grayscale and with Differentiate Without Color on.
struct CompassDial: View {
  let bearing: Double?
  let appearance: AppearanceValues
  var unavailableSymbol = "safari"
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var colorScheme
  /// Follows the system text size, not the readout's custom size.
  @ScaledMetric(relativeTo: .caption) private var labelScale: CGFloat = 1

  private var increasedContrast: Bool { contrast == .increased }
  private var labelColor: Color { increasedContrast ? .primary : .secondary }
  private var north: Color { .north(for: colorScheme) }

  /// Labels don't rotate, and inside ones move inward by half their growth, so capped at 12% of
  /// the diameter their corners stay clear of the north marker (0.80r) and the major ticks (0.84r)
  /// at any heading.
  private static func labelSize(diameter: CGFloat, scale: CGFloat) -> CGFloat {
    let dialRelative = max(11, min(18, diameter * 0.085))
    return max(11, min(dialRelative * scale, diameter * 0.12))
  }

  var body: some View {
    GeometryReader { geometry in
      let available = max(0, min(geometry.size.width, geometry.size.height))
      let outside = appearance.cardinalLabels == .outside
      let baseDiameter = max(0, available - (outside ? 42 : 12))
      let labelSize = Self.labelSize(diameter: baseDiameter, scale: labelScale)
      // Growth past the default text size. Labels move away from the rim by half of it, so their
      // edge nearest the rim stays about where it is at the default size.
      let growth = max(0, labelSize - Self.labelSize(diameter: baseDiameter, scale: 1))
      // Outside labels reserve space inside the view instead of overflowing the tile.
      let diameter = max(0, baseDiameter - (outside ? growth * 2 : 0))
      let radius = diameter / 2
      let rotation = appearance.rotation == .dial ? -(bearing ?? 0) : 0
      let rim: HierarchicalShapeStyle = increasedContrast ? .tertiary : .quaternary
      ZStack {
        Circle().stroke(rim, lineWidth: increasedContrast ? 1.5 : 1)
        DialTicks(
          minorTicks: appearance.minorTicks, diameter: diameter,
          increasedContrast: increasedContrast, colorScheme: colorScheme
        )
        .equatable()
        .rotationEffect(.degrees(rotation))
        if appearance.cardinalLabels != .hidden {
          ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { index, label in
            let angle = (Double(index) * 90 + rotation - 90) * .pi / 180
            let distance = outside ? radius + 13 + growth / 2 : radius * 0.7 - growth / 2
            Text(label).font(.system(size: labelSize, weight: .semibold))
              .foregroundStyle(index == 0 ? north : labelColor)
              .offset(x: distance * CGFloat(cos(angle)), y: distance * CGFloat(sin(angle)))
          }
        }
        if let bearing {
          if appearance.rotation == .dial {
            Image(systemName: "triangle.fill")
              .font(.system(size: diameter * 0.075)).foregroundStyle(.tint)
              .rotationEffect(.degrees(180)).offset(y: -radius)
          } else {
            Image(systemName: "location.north.fill")
              .font(
                .system(size: diameter * 0.4, weight: increasedContrast ? .regular : .ultraLight)
              )
              .foregroundStyle(.tint)
              .rotationEffect(.degrees(bearing))
          }
        } else {
          Image(systemName: unavailableSymbol).font(.largeTitle).foregroundStyle(.tertiary)
        }
      }
      .opacity(bearing == nil ? (increasedContrast ? 0.6 : 0.35) : 1)
      .frame(width: diameter, height: diameter)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// The rim's ticks as they stand at north. Nothing here depends on the bearing: the dial rotates
/// the whole layer, and equal values skip the body, so readings at the heading rate don't rebuild
/// up to 72 ticks each.
private struct DialTicks: View, Equatable {
  let minorTicks: MinorTicks
  let diameter: CGFloat
  let increasedContrast: Bool
  let colorScheme: ColorScheme

  var body: some View {
    let radius = diameter / 2
    ZStack {
      ForEach(Array(minorTicks.angles.enumerated()), id: \.offset) { index, angle in
        let major = index % (minorTicks.rawValue + 1) == 0
        Group {
          if index == 0 {
            // Spans 0.80r to 0.96r: longer than a major tick, clear of the inside labels,
            // and ending before the fixed index triangle so the two never merge near north.
            NorthMarker()
              .fill(Color.north(for: colorScheme))
              .frame(width: diameter * 0.06, height: diameter * 0.08)
              .offset(y: radius * 0.02)
          } else {
            Capsule()
              .fill(major ? Color.primary : Color.secondary)
              .frame(
                width: major ? 2 : (increasedContrast ? 1.5 : 1),
                height: diameter * (major ? 0.06 : 0.025))
          }
        }
        .offset(y: -radius * 0.9)
        .rotationEffect(.degrees(angle))
      }
    }
    // The dial's size, so the layer turns about the dial's center.
    .frame(width: diameter, height: diameter)
  }
}

extension Color {
  fileprivate static func north(for colorScheme: ColorScheme) -> Color {
    switch colorScheme {
    case .dark: Color(.sRGB, red: 1, green: 0x69 / 255, blue: 0x61 / 255)
    default: Color(.sRGB, red: 0xD7 / 255, green: 0, blue: 0x15 / 255)
    }
  }
}

private struct NorthMarker: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: rect.midX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}
