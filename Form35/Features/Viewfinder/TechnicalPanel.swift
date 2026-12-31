import SwiftUI

/// Technische Einstellungen: Belichtungsmodus, Zeit, ISO und Korrektur am Einstellrad, Fokus, Licht, Sucherhilfen.
/// Alle Werte sind auf die Grenzen begrenzt, die das Gerät meldet.
struct TechnicalPanel: View {
    @Binding var showGrid: Bool
    @Binding var peaking: Bool
    @Binding var zebra: Bool
    @Binding var dim: Double
    @Binding var bodyKind: Theme.Kind
    let close: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var dialSelection: Int?

    private var model: CameraModel { app.camera }

    var body: some View {
        VStack(spacing: 12) {
            Button(action: close) { Grabber() }
                .accessibilityLabel("Technische Einstellungen schließen")

            HStack(spacing: Spacing.xs) {
                readout("Zeit", ExposureFormat.shutter(model.displayedShutter), .shutter)
                readout("ISO", ExposureFormat.iso(model.reading.iso), .iso)
                readout("Korrektur", ExposureFormat.stops(model.exposureBias), .bias)
                readout("Blende", ExposureFormat.aperture(app.library.aperture), .aperture)
            }

            Dial(labels: model.dialLabels, selection: $dialSelection)
                .id(dialIdentity)
                .opacity(model.isDialEnabled ? 1 : 0.3)
                .allowsHitTesting(model.isDialEnabled)
                .overlay(alignment: .topTrailing) {
                    if !model.isDialEnabled {
                        Text("automatisch")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.dim)
                            .padding(.top, 6)
                            .padding(.trailing, 12)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Einstellrad")
                .accessibilityValue(model.dialLabels.indices.contains(model.dialIndex) ? model.dialLabels[model.dialIndex] : "")
                .accessibilityAdjustableAction { direction in
                    model.setDialIndex(model.dialIndex + (direction == .increment ? 1 : -1))
                    dialSelection = model.dialIndex
                }

            Segmented(
                options: ExposureMode.allCases, title: { $0.title },
                selection: Binding(get: { model.mode }, set: { model.setMode($0) })
            )

            HStack(spacing: Spacing.xs) {
                ChipToggle(title: "Raster", isOn: $showGrid)
                ChipToggle(title: "Peaking", isOn: $peaking)
                ChipToggle(title: "Zebra", isOn: $zebra)
                ChipToggle(title: "MF", isOn: Binding(get: { model.manualFocus }, set: { model.setManualFocus($0) }))
                Spacer(minLength: 0)
            }

            if model.manualFocus {
                labelled("Fokus") {
                    Slider(value: Binding(get: { Double(model.lensPosition) }, set: { model.setLensPosition(Float($0)) }), in: 0...1)
                        .tint(theme.ink)
                        .accessibilityLabel("Fokusposition, nah bis fern")
                }
            }

            if model.capabilities?.hasTorch == true {
                labelled("Licht") {
                    Segmented(
                        options: TorchLevel.allCases, title: { $0.title },
                        selection: Binding(get: { model.torch }, set: { model.setTorch($0) })
                    )
                }
            }

            labelled("Abdunklung") {
                Slider(value: $dim, in: 0...0.85)
                    .tint(theme.ink)
                    .accessibilityLabel("Abdunklung außerhalb des Rahmens")
            }

            labelled("Gehäuse") {
                Segmented(options: Theme.Kind.allCases, title: { $0.title }, selection: $bodyKind)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .onAppear { dialSelection = model.dialIndex }
        .onChange(of: dialIdentity) { _, _ in dialSelection = model.dialIndex }
        .onChange(of: dialSelection) { _, index in
            if let index, index != model.dialIndex { model.setDialIndex(index) }
        }
        .onChange(of: model.selectedShutter) { _, _ in
            if model.dialParameter == .shutter { dialSelection = model.dialIndex }
        }
        .onChange(of: model.exposureBias) { _, _ in
            // Camera Control kann die Korrektur von außen ändern.
            if model.dialParameter == .bias { dialSelection = model.dialIndex }
        }
    }

    /// Wechselt der Parameter oder die Zahl der Stufen, wird das Rad neu aufgebaut.
    private var dialIdentity: String {
        "\(model.dialParameter)-\(model.dialLabels.count)"
    }

    private func readout(_ title: String, _ value: String, _ parameter: DialParameter) -> some View {
        let selected = model.dialParameter == parameter
        return Button {
            withAnimation(Motion.quick) { model.dialParameter = parameter }
        } label: {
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
            .padding(.horizontal, 10)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(selected ? theme.fill : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? theme.line : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(value)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: Spacing.m) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
                .frame(width: 84, alignment: .leading)
            content()
        }
    }
}
