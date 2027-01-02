import SwiftUI

/// Die Info-Icons am oberen Rand des Suchers.
enum InfoItem: String, Identifiable, Sendable {
    case location, golden, blue, sun

    var id: String { rawValue }
}

/// Eine schmale Leiste kleiner Symbole mit Kurztext: Ort, goldene Stunde, blaue Stunde, Richtung der Sonne.
/// Jedes Element lässt sich einzeln einschalten; Antippen öffnet eine kompakte Detailansicht.
/// Die Leiste gehört zum Sucher und wird nie in ein Foto geschrieben.
struct InfoBar: View {
    @Binding var detail: InfoItem?

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @AppStorage(Pref.showLocation) private var showLocation = false
    @AppStorage(Pref.showGolden) private var showGolden = false
    @AppStorage(Pref.showBlue) private var showBlue = false
    @AppStorage(Pref.showSun) private var showSun = false
    @AppStorage(Pref.showCoordinates) private var showCoordinates = false

    private var location: LocationService { app.location }

    var body: some View {
        if showLocation || showGolden || showBlue || showSun {
            // Die Countdowns ändern sich minutenweise; öfter muss die Leiste nicht neu rechnen.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    bar(now: context.date)
                    if let detail {
                        detailCard(detail, now: context.date)
                            .transition(.opacity.combined(with: .offset(y: -4)))
                    }
                }
                .animation(Motion.quick, value: detail)
            }
        }
    }

    // MARK: - Leiste

    @ViewBuilder
    private func bar(now: Date) -> some View {
        if location.status == .denied {
            chip("location.slash", "Ortung aus", item: .location, label: "Ortung ist ausgeschaltet")
                .plate()
        } else {
            HStack(spacing: 2) {
                if showLocation {
                    chip("location.fill", location.placeName ?? (location.latitude == nil ? "…" : "Ort"), item: .location, label: "Ort")
                }
                if showGolden {
                    chip("sun.horizon.fill", countdown(.golden, now: now), item: .golden, label: "Goldene Stunde", tint: Palette.brass)
                }
                if showBlue {
                    chip("moon.haze.fill", countdown(.blue, now: now), item: .blue, label: "Blaue Stunde")
                }
                if showSun {
                    sunChip(now: now)
                }
            }
            .plate()
        }
    }

    private func chip(_ symbol: String, _ text: String, item: InfoItem, label: String, tint: Color = Palette.ivory) -> some View {
        Button {
            detail = detail == item ? nil : item
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                Text(text)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Palette.ivory)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(label): \(text)")
    }

    /// Sonne mit Pfeil: Der Pfeil zeigt, wo die Sonne relativ zur Blickrichtung der Kamera steht.
    private func sunChip(now: Date) -> some View {
        let sun = position(now: now)
        let below = (sun?.elevation ?? 0) < 0
        let bearing = sun.flatMap { sun in location.heading.map { SolarCalculator.relativeBearing(azimuth: sun.azimuth, heading: $0) } }
        return Button {
            detail = detail == .sun ? nil : .sun
        } label: {
            HStack(spacing: 4) {
                Image(systemName: below ? "sun.horizon" : "sun.max.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(below ? Palette.ivory.opacity(0.6) : Palette.ivory)
                if let bearing {
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.brass)
                        .rotationEffect(.degrees(bearing))
                        .animation(Motion.quick, value: bearing)
                } else if let sun {
                    Text(SolarCalculator.compassPoint(sun.azimuth))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ivory)
                } else {
                    Text("…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ivory)
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Sonne")
        .accessibilityValue(sunAccessibility(sun: sun, bearing: bearing))
    }

    private func sunAccessibility(sun: SunPosition?, bearing: Double?) -> String {
        guard let sun else { return "noch kein Standort" }
        if sun.elevation < 0 { return "unter dem Horizont" }
        guard let bearing else { return "im \(SolarCalculator.compassPoint(sun.azimuth))" }
        switch abs(bearing) {
        case ..<30: return "vor der Kamera"
        case 150...: return "im Rücken"
        default: return bearing > 0 ? "rechts" : "links"
        }
    }

    // MARK: - Rechnung

    private func position(now: Date) -> SunPosition? {
        guard let latitude = location.latitude, let longitude = location.longitude else { return nil }
        return SolarCalculator.position(at: now, latitude: latitude, longitude: longitude)
    }

    private func window(_ phase: SolarPhase, now: Date) -> SolarWindow? {
        guard let latitude = location.latitude, let longitude = location.longitude else { return nil }
        return SolarCalculator.window(phase, from: now, latitude: latitude, longitude: longitude)
    }

    private func countdown(_ phase: SolarPhase, now: Date) -> String {
        guard location.latitude != nil else { return "…" }
        guard let window = window(phase, now: now) else { return "–" }
        return SolarCalculator.countdown(to: window, now: now)
    }

    // MARK: - Detail

    private func detailCard(_ item: InfoItem, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch item {
            case .location:
                if location.status == .denied {
                    title("Ortung ist ausgeschaltet")
                    line("Die Info-Icons brauchen den Standort.")
                    Button("Einstellungen öffnen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.brass)
                    .frame(minHeight: 32)
                } else if let place = location.place {
                    title(place.name ?? "Standort")
                    line(place.coordinateText)
                } else {
                    title("Standort wird ermittelt")
                }
            case .golden:
                title("Goldene Stunde")
                windowLines(.golden, now: now)
            case .blue:
                title("Blaue Stunde")
                windowLines(.blue, now: now)
            case .sun:
                title("Sonne")
                if let sun = position(now: now) {
                    line(String(format: "Richtung %.0f° %@", sun.azimuth, SolarCalculator.compassPoint(sun.azimuth)))
                    line(String(format: "Höhe %.0f°", sun.elevation))
                    if location.heading == nil { line("Kein Kompass: Der Pfeil fehlt.") }
                } else {
                    line("Noch kein Standort.")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 170, alignment: .leading)
        .background(Palette.carbon.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func windowLines(_ phase: SolarPhase, now: Date) -> some View {
        if location.latitude == nil {
            line("Noch kein Standort.")
        } else if let window = window(phase, now: now) {
            line(window.start.formatted(date: .omitted, time: .shortened) + " bis " + window.end.formatted(date: .omitted, time: .shortened))
            line(SolarCalculator.countdown(to: window, now: now))
        } else {
            line("In den nächsten 36 Stunden nicht.")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ivory)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .regular).monospacedDigit())
            .foregroundStyle(Palette.ivory.opacity(0.75))
    }
}

private extension View {
    /// Ruhiger Grund, auf dem die Leiste über jedem Bild lesbar bleibt.
    func plate() -> some View {
        padding(.horizontal, 3)
            .background(Palette.carbon.opacity(0.55))
            .clipShape(Capsule())
    }
}

/// Einstellungen für Sucher, Info-Icons, Export und Gehäuse.
struct SettingsSheet: View {
    @Binding var bodyKind: Theme.Kind

    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.cleanViewfinder) private var clean = true
    @AppStorage(Pref.liveAllowed) private var liveAllowed = false
    @AppStorage(Pref.idleDelay) private var delay = 3.0
    @AppStorage(Pref.infoAlwaysVisible) private var infoAlways = false
    @AppStorage(Pref.showLocation) private var showLocation = false
    @AppStorage(Pref.showGolden) private var showGolden = false
    @AppStorage(Pref.showBlue) private var showBlue = false
    @AppStorage(Pref.showSun) private var showSun = false
    @AppStorage(Pref.showCoordinates) private var showCoordinates = false
    @AppStorage(Pref.stampOnExport) private var stamp = false
    @AppStorage(Pref.dim) private var dim = 0.45
    @AppStorage(Pref.cloudOffload) private var cloudOffload = true
    @Environment(AppModel.self) private var app
    @AppStorage(Pref.grid) private var grid = false
    @AppStorage(Pref.peaking) private var peaking = false
    @AppStorage(Pref.zebra) private var zebra = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Einstellungen")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.ink)
                    Spacer()
                    Button("Fertig") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .frame(minHeight: Spacing.touch)
                }
                .padding(.bottom, 4)

                section("Sucher")
                toggle("Aufgeräumter Sucher", $clean)
                if clean {
                    row("Ausblenden nach") {
                        Segmented(options: DelayOption.all, title: { $0.title }, selection: Binding(
                            get: { DelayOption(seconds: delay) },
                            set: { delay = $0.seconds }
                        ))
                        .frame(width: 200)
                    }
                }
                row("Abdunklung außen") {
                    Slider(value: $dim, in: 0...0.85)
                        .tint(theme.ink)
                        .frame(width: 200)
                        .accessibilityLabel("Abdunklung außerhalb des Rahmens")
                }

                toggle("Raster", $grid)
                toggle("Schärfekanten (Peaking)", $peaking)
                toggle("Überbelichtung (Zebra)", $zebra)

                section("iPad")
                toggle("iPad als Monitor", $liveAllowed)
                    .onChange(of: liveAllowed) { _, _ in app.applyLivePreference() }
                Text(liveText)
                    .font(Typography.label)
                    .foregroundStyle(theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                // Gekoppelte iPads verbinden sich ohne Rückfrage. Hier lässt sich das zurücknehmen.
                ForEach(app.liveHost?.trusted ?? []) { device in
                    row(device.name) {
                        Button("Entkoppeln") { app.liveHost?.forget(device.id) }
                            .font(Typography.control)
                            .foregroundStyle(Palette.signalRed)
                            .buttonStyle(.plain)
                    }
                }

                section("iCloud")
                if app.usesCloud {
                    toggle("Speicher sparen", $cloudOffload)
                    Text("Das Archiv liegt in iCloud. Mit „Speicher sparen“ bleiben nur die jüngsten \(Pref.cloudKeepLocal) Originale auf dem Gerät; ältere werden bei Bedarf geladen.")
                        .font(Typography.label)
                        .foregroundStyle(theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Nicht aktiv. Das Archiv liegt auf diesem Gerät. Melde Dich in den iOS-Einstellungen bei iCloud an und starte die App neu.")
                        .font(Typography.label)
                        .foregroundStyle(theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("Info-Icons")
                toggle("Ort", $showLocation)
                toggle("Goldene Stunde", $showGolden)
                toggle("Blaue Stunde", $showBlue)
                toggle("Richtung der Sonne", $showSun)
                toggle("Immer sichtbar", $infoAlways)

                section("Export")
                toggle("Ortsstempel im Bild", $stamp)
                toggle("Mit Koordinaten", $showCoordinates)

                section("Gehäuse")
                Segmented(options: Theme.Kind.allCases, title: { $0.title }, selection: $bodyKind)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .animation(Motion.quick, value: clean)
    }

    private var liveText: String {
        if case .connected(let name) = app.liveHost?.state { return "Verbunden mit „\(name)“." }
        return "Ein iPad mit form35 in der Nähe zeigt dann das Livebild und kann auslösen. Ein neues iPad wird einmal auf dem iPhone bestätigt und bleibt dann gekoppelt; die Bilder bleiben zwischen den Geräten."
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(Typography.label)
            .foregroundStyle(theme.dim)
            .padding(.top, 20)
            .padding(.bottom, 2)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(title)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(theme.ink)
        }
        .tint(Palette.brass)
        .frame(minHeight: Spacing.touch)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(theme.ink)
            Spacer(minLength: 12)
            content()
        }
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }
}

/// Wartezeit, nach der der aufgeräumte Sucher die Nebenanzeigen ausblendet.
struct DelayOption: Hashable, Identifiable, Sendable {
    let seconds: Double

    var id: Double { seconds }
    var title: String { "\(Int(seconds)) s" }

    static let all = Pref.delays.map(DelayOption.init(seconds:))
}
