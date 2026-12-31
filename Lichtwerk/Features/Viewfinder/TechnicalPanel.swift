import SwiftUI

/// Technische Einstellungen. Zeit, ISO und Messung sind Messwerte der Kamera;
/// einstellbar sind in dieser Entwicklungsstufe die Belichtungskorrektur und die Sucheranzeige.
struct TechnicalPanel: View {
    let model: CameraModel
    @Binding var showGrid: Bool
    @Binding var dim: Double
    @Binding var bodyKind: Theme.Kind
    let close: () -> Void

    @Environment(\.theme) private var theme
    @State private var biasIndex: Int? = ExposureBias.zeroIndex

    var body: some View {
        VStack(spacing: 14) {
            Button(action: close) { Grabber() }
                .accessibilityLabel("Technische Einstellungen schließen")

            HStack(spacing: Spacing.xs) {
                Readout(title: "Zeit", value: ExposureFormat.shutter(model.reading.duration))
                Readout(title: "Sensor-ISO", value: ExposureFormat.iso(model.reading.iso))
                Readout(title: "Korrektur", value: ExposureFormat.stops(model.exposureBias), highlighted: true)
            }

            Dial(labels: ExposureBias.values.map(ExposureFormat.stops), selection: $biasIndex)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Belichtungskorrektur")
                .accessibilityValue(ExposureFormat.stops(model.exposureBias))
                .accessibilityAdjustableAction { direction in
                    let current = biasIndex ?? ExposureBias.zeroIndex
                    let next = direction == .increment ? current + 1 : current - 1
                    biasIndex = min(max(next, 0), ExposureBias.values.count - 1)
                }

            HStack(spacing: Spacing.m) {
                ChipToggle(title: "Raster", isOn: $showGrid)
                Text("Abdunklung")
                    .font(Typography.label)
                    .foregroundStyle(theme.dim)
                Slider(value: $dim, in: 0...0.85)
                    .tint(theme.ink)
                    .accessibilityLabel("Abdunklung außerhalb des Rahmens")
            }

            Segmented(options: Theme.Kind.allCases, title: { $0.title }, selection: $bodyKind)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .onChange(of: biasIndex) { _, index in
            if let index { model.setExposureBias(index: index) }
        }
    }
}

private struct Readout: View {
    let title: String
    let value: String
    var highlighted = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
            Text(value)
                .font(Typography.readout)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(Spacing.s)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(highlighted ? theme.fill : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
