import SwiftUI

/// Der Kamerabildschirm. Das Livebild füllt die ganze Fläche; Leiste und Bedienzone liegen darüber.
/// Der Leuchtrahmen sitzt in der freien Fläche dazwischen und zeigt genau den Ausschnitt, der gespeichert wird.
struct ViewfinderScreen: View {
    @Binding var bodyKind: Theme.Kind

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets
    @Environment(\.openURL) private var openURL
    @State private var overlaysHidden = false
    @State private var panelOpen = false
    @State private var drag: CGFloat = 0
    @State private var showGrid = false
    @State private var peaking = false
    @State private var zebra = false
    @State private var blackout = false
    @State private var showSettings = false
    @State private var infoDetail: InfoItem?
    /// Aufgeräumter Sucher: Nach einer Weile ohne Berührung treten die Nebenanzeigen zurück.
    @State private var idle = false
    @State private var activity = 0
    @AppStorage(Pref.dim) private var dim = 0.45
    @AppStorage(Pref.cleanViewfinder) private var clean = true
    @AppStorage(Pref.idleDelay) private var idleDelay = 3.0
    @AppStorage(Pref.infoAlwaysVisible) private var infoAlways = false
    @AppStorage(Pref.showLocation) private var showLocation = false
    @AppStorage(Pref.showGolden) private var showGolden = false
    @AppStorage(Pref.showBlue) private var showBlue = false
    @AppStorage(Pref.showSun) private var showSun = false
    @State private var lensFlash = 0
    @State private var focusPoint: CGPoint?
    @State private var focusTick = 0

    /// Griff 18, Brennweiten 44, Auslöser 96.
    private let controlsHeight: CGFloat = 158
    private let panelHeight: CGFloat = 520

    private struct IdleKey: Hashable {
        var activity: Int
        var blocked: Bool
        var enabled: Bool
        var delay: Double
    }

    /// Solange etwas eingestellt wird oder eine Aufnahme läuft, blendet nichts aus.
    private var idleBlocked: Bool {
        panelOpen || showSettings || app.filmDrawerOpen || infoDetail != nil
            || model.longExposure != nil || model.isCapturing || app.tab != .camera
    }

    /// Ob die Anzeigen im Leuchtrahmen, Kamerawechsel, Brennweiten und Licht zu sehen sind. Der Auslöser bleibt immer.
    private var secondaryVisible: Bool { !overlaysHidden && !(clean && idle) }

    private var infoWanted: Bool { showLocation || showGolden || showBlue || showSun }

    private func touched() {
        activity += 1
        if idle {
            withAnimation(Motion.fade) { idle = false }
        }
    }

    private var model: CameraModel { app.camera }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let top = insets.top + MenuBar.height + Spacing.xs
            let bottom = insets.bottom + controlsHeight
            let viewport = CGRect(x: 0, y: top, width: size.width, height: max(size.height - top - bottom, 1))
            let travel = panelHeight + insets.bottom
            let panelOffset = panelOpen ? min(max(0, drag), travel) : max(0, travel + min(0, drag))
            let state = previewState(viewport: viewport, size: size)
            let frame = state.geometry
                .fullBleed(viewAspect: size.width / max(size.height, 1), viewport: state.viewport).frame.scaled(to: size)

            ZStack(alignment: .top) {
                ViewfinderView(
                    renderer: app.renderer,
                    isLive: model.phase == .running || model.phase == .starting,
                    state: state,
                    showOverlays: !overlaysHidden,
                    showGrid: showGrid,
                    onCapture: shoot
                )
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    tap(at: point, size: size, viewport: viewport)
                }
                .gesture(lensSwipe)
                // Jede Berührung zählt als Aktivität, ohne dem Fokus-Tipp oder dem Wisch etwas wegzunehmen.
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() })

                FocusMark(point: focusPoint, trigger: focusTick)
                    .allowsHitTesting(false)

                Color.black
                    .opacity(blackout ? 1 : 0)
                    .allowsHitTesting(false)

                frameInfo
                    .padding(8)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)

                tags
                    .frame(width: viewport.width, height: viewport.height, alignment: .bottom)
                    .offset(y: viewport.minY)
                    .opacity(secondaryVisible ? 1 : 0)
                    .allowsHitTesting(false)

                LensFlash(name: app.library.lens.name, character: app.library.lens.character, index: lensIndex, count: app.library.profiles.lenses.count, trigger: lensFlash)
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(y: viewport.minY)
                    .allowsHitTesting(false)

                stateMessage
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(y: viewport.minY)

                if let progress = model.longExposure {
                    TagLabel(text: progress.total > 1 ? "Belichtung \(progress.done) / \(progress.total)" : "Belichtung")
                        .position(x: viewport.midX, y: viewport.midY)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if model.manualFocus {
                    // Im Leuchtrahmen, über der Wertezeile.
                    focusRuler
                        .frame(width: frame.width - 16, height: 46)
                        .offset(y: frame.maxY - 46 - 8 - 36)
                        .transition(.opacity)
                }

                controls
                    .frame(height: controlsHeight)
                    .padding(.bottom, insets.bottom)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .environment(\.theme, .overImage)

                Color.black
                    .opacity(0.4 * (1 - panelOffset / travel))
                    .allowsHitTesting(panelOpen)
                    .onTapGesture { setPanel(false) }

                TechnicalPanel(
                    showGrid: $showGrid, peaking: $peaking, zebra: $zebra,
                    openSettings: { showSettings = true }, close: { setPanel(false) }
                )
                .padding(.bottom, insets.bottom)
                .frame(height: travel, alignment: .top)
                .background(theme.panel)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
                .offset(y: panelOffset)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .simultaneousGesture(panelDrag(opening: false))
                .accessibilityHidden(!panelOpen)
            }
            .animation(Motion.settle, value: model.focal)
            .animation(Motion.fade, value: model.manualFocus)
            .animation(.easeInOut(duration: 0.5), value: secondaryVisible)
        }
        .task(id: IdleKey(activity: activity, blocked: idleBlocked, enabled: clean, delay: idleDelay)) {
            let policy = IdlePolicy(enabled: clean, delay: idleDelay)
            let started = Date()
            guard policy.enabled, !idleBlocked else { return }
            try? await Task.sleep(for: .seconds(policy.delay))
            guard !Task.isCancelled, policy.shouldHide(lastActivity: started, now: Date().addingTimeInterval(0.05), blocked: idleBlocked) else { return }
            infoDetail = nil
            idle = true
        }
        .task(id: infoWanted && app.tab == .camera) {
            // Die Ortung läuft nur, solange ein Info-Icon eingeschaltet und die Kamera zu sehen ist.
            app.location.setActive(infoWanted && app.tab == .camera)
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(bodyKind: $bodyKind)
                .environment(\.theme, theme)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(theme.panel)
        }
    }

    /// Im manuellen Fokus: Schärfe direkt am Lineal ziehen. Der Wert bleibt, bis er geändert wird.
    private var focusRuler: some View {
        HStack(spacing: Spacing.xs) {
            Text("Nah")
            Ruler(
                value: (Double(model.lensPosition) * 100).rounded() / 100, range: 0...1, step: 0.01, neutral: -1,
                onChange: {
                    model.setLensPosition(Float($0))
                    touched()
                },
                onEnd: {}
            )
            .accessibilityLabel("Fokus, nah bis fern")
            Text("Fern")
        }
        .font(Typography.label)
        .foregroundStyle(Palette.ivory.opacity(0.7))
        .padding(.horizontal, Spacing.s)
        .background(Palette.carbon.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.theme, .overImage)
    }

    /// Tipp in den Sucher. Im manuellen Fokus stellt er auf den Punkt scharf. Sonst schließt er eine offene Detailansicht;
    /// ist der aufgeräumte Sucher aus, blendet er die Anzeigen von Hand aus oder ein.
    /// Das Wiedereinblenden nach einer Pause übernimmt die Berührung selbst, der Fokus-Tipp bleibt davon unberührt.
    private func tap(at point: CGPoint, size: CGSize, viewport: CGRect) {
        if infoDetail != nil {
            infoDetail = nil
            return
        }
        guard model.manualFocus else {
            if !clean {
                withAnimation(Motion.fade) { overlaysHidden.toggle() }
            }
            return
        }
        let state = previewState(viewport: viewport, size: size)
        let visible = state.geometry.fullBleed(viewAspect: size.width / max(size.height, 1), viewport: state.viewport).visible
        let sensor = CGPoint(
            x: visible.minX + point.x / max(size.width, 1) * visible.width,
            y: visible.minY + point.y / max(size.height, 1) * visible.height
        )
        // Außerhalb des Sensorbilds gibt es nichts scharfzustellen.
        guard (0...1).contains(sensor.x), (0...1).contains(sensor.y) else { return }
        model.focus(at: sensor)
        focusPoint = point
        focusTick += 1
    }

    // MARK: - Sucher

    private func previewState(viewport: CGRect, size: CGSize) -> PreviewState {
        PreviewState(
            film: app.library.film, lens: app.library.lens, filter: app.library.effectiveFilter,
            aperture: app.library.aperture, geometry: model.geometry,
            viewport: CGRect(
                x: 0, y: viewport.minY / max(size.height, 1),
                width: 1, height: viewport.height / max(size.height, 1)
            ),
            dim: dim, peaking: peaking, zebra: zebra
        )
    }

    private var lensIndex: Int {
        app.library.profiles.lenses.firstIndex { $0.id == app.library.lens.id } ?? 0
    }

    /// Seitlich wischen wechselt das Objektiv.
    private var lensSwipe: some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 48, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                app.library.cycleLens(by: dx < 0 ? 1 : -1)
                model.haptics.detent()
                lensFlash += 1
            }
    }

    /// Die Anzeigen im Leuchtrahmen: oben Info-Icons und Kamerawechsel, unten in Rot die Werte der Aufnahme.
    /// Sie liegen nur im Sucher und kommen nie ins Bild.
    private var frameInfo: some View {
        let infoVisible = secondaryVisible || (infoAlways && !overlaysHidden)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                InfoBar(detail: $infoDetail)
                    .opacity(infoVisible ? 1 : 0)
                    .allowsHitTesting(infoVisible)
                Spacer(minLength: 0)
                if model.setup.position == .front {
                    // Bleibt bei der Selbstaufnahme stehen: Dann berührt niemand den Bildschirm.
                    GazeMark(state: model.gaze)
                        .padding(.trailing, 6)
                        .transition(.opacity)
                }
                if model.capabilities?.supportsDepth == true {
                    // Tiefenkarte mit aufnehmen: Daraus rechnet die Entwicklung die Schärfentiefe.
                    Button {
                        touched()
                        Task { await model.toggleDepth() }
                    } label: {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(model.setup.depth ? Palette.carbon : Palette.ivory)
                            .frame(width: 36, height: 30)
                            .background(model.setup.depth ? Palette.ivory : Palette.carbon.opacity(0.55))
                            .clipShape(Capsule())
                            .frame(width: 42, height: 36, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .opacity(secondaryVisible ? 1 : 0)
                    .allowsHitTesting(secondaryVisible)
                    .accessibilityLabel("Schärfentiefe")
                    .accessibilityValue(model.setup.depth ? "Tiefenkarte wird aufgenommen" : "aus")
                }
                Button {
                    touched()
                    Task { await model.flip() }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 36, height: 30)
                        .background(Palette.carbon.opacity(0.55))
                        .clipShape(Capsule())
                        .frame(width: Spacing.touch, height: 36, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .opacity(secondaryVisible ? 1 : 0)
                .allowsHitTesting(secondaryVisible)
                .accessibilityLabel(model.setup.position == .back ? "Zur Frontkamera wechseln" : "Zur Rückkamera wechseln")
            }
            Spacer(minLength: 0)
            FrameReadout(
                duration: model.displayedShutter, iso: model.reading.iso, offset: model.meterOffset,
                mode: model.mode, status: statusText
            )
            .opacity(secondaryVisible ? 1 : 0)
            .allowsHitTesting(false)
        }
    }

    /// Unter dem Leuchtrahmen, außerhalb des Bilds: links Brennweite und Auflösung, rechts das Objektiv.
    private var tags: some View {
        HStack {
            TagLabel(text: focalText)
            Spacer()
            TagLabel(text: app.library.lens.name)
                .accessibilityLabel("Objektiv \(app.library.lens.name)")
        }
        .padding(.horizontal, Spacing.s)
        .padding(.bottom, 6)
    }

    private var focalText: String {
        if let megapixels = model.megapixels {
            return "\(model.focal.rawValue) mm · " + String(format: "%.1f MP", megapixels)
        }
        return "\(model.focal.rawValue) mm"
    }

    private var statusText: String? {
        var parts: [String] = []
        if model.manualFocus { parts.append("MF") }
        let filter = app.library.effectiveFilter
        if filter != .neutral { parts.append(filter.title) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch model.phase {
        case .denied:
            VStack(spacing: Spacing.m) {
                Text("form35 braucht Zugriff auf die Kamera.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.ivory)
                Button("Einstellungen öffnen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(Typography.control)
                .foregroundStyle(Palette.carbon)
                .padding(.horizontal, 18)
                .frame(minHeight: Spacing.touch)
                .background(Palette.ivory)
                .clipShape(Capsule())
            }
            .padding(Spacing.l)
        case .unavailable(let message):
            Text(message)
                .font(Typography.value)
                .foregroundStyle(Palette.ivory)
                .multilineTextAlignment(.center)
                .padding(Spacing.l)
        default:
            if app.renderer == nil {
                Text("Metal steht auf diesem Gerät nicht zur Verfügung.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.ivory)
                    .padding(Spacing.l)
            }
        }
    }

    // MARK: - Bedienzone

    private var controls: some View {
        VStack(spacing: 0) {
            Button { setPanel(true) } label: { Grabber() }
                .accessibilityLabel("Technische Einstellungen einblenden")
                .opacity(secondaryVisible ? 1 : 0)

            HStack(spacing: 0) {
                TorchButton()
                Spacer(minLength: 0)
                FocalPicker(selection: Binding(get: { model.focal }, set: { model.focal = $0 }))
                Spacer(minLength: 0)
                IconToggle(
                    symbol: "square.on.square", isOn: model.setup.dual,
                    label: "Beide Kameras gleichzeitig auslösen"
                ) {
                    Task { await model.toggleDual() }
                }
                .opacity(model.capabilities?.supportsDualCapture == false ? 0.3 : 1)
            }
            .padding(.horizontal, Spacing.s)
            .frame(height: Spacing.touch)
            .opacity(secondaryVisible ? 1 : 0)
            .allowsHitTesting(secondaryVisible)

            ShutterButton(action: shoot)
                .frame(maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(panelDrag(opening: true))
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() })
    }

    // MARK: - Aktionen

    private func shoot() {
        guard app.tab == .camera, !app.filmDrawerOpen, model.phase == .running, !model.isCapturing else { return }
        blackout = true
        withAnimation(.easeOut(duration: 0.22).delay(0.06)) { blackout = false }
        Task {
            let known = Set(app.library.shots.map(\.id))
            await model.capture()
            // Nach der Aufnahme zeigt das Archiv das neue Bild; bei zwei Kameras das der gewählten.
            app.tagPending()
            guard app.tab == .camera, let shot = app.library.shots.first(where: { !known.contains($0.id) }) else { return }
            withAnimation(Motion.settle) { app.openInArchive(shot) }
        }
    }

    private func setPanel(_ open: Bool) {
        withAnimation(Motion.settle) {
            panelOpen = open
            drag = 0
        }
    }

    /// Das Panel folgt dem Finger und rastet beim Loslassen ein.
    private func panelDrag(opening: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let y = value.translation.height
                // Nur senkrechte Bewegungen zählen, damit Einstellrad und Regler ungestört bleiben.
                guard abs(y) > abs(value.translation.width) else { return }
                let towardsTarget = opening ? (y < 0) : (y > 0)
                if towardsTarget { drag = y }
            }
            .onEnded { value in
                guard drag != 0 else { return }
                let y = value.predictedEndTranslation.height
                if opening {
                    setPanel(y < -80)
                } else {
                    setPanel(!(y > 100))
                }
            }
    }
}

/// Zeigt nach dem Wischen kurz den Namen des Objektivs und seine Stelle in der Reihe.
private struct LensFlash: View {
    let name: String
    let character: String?
    let index: Int
    let count: Int
    let trigger: Int
    @State private var visible = false

    var body: some View {
        VStack(spacing: 10) {
            Text(name)
                .font(.system(size: 17, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Palette.ivory)
            if let character {
                Text(character)
                    .font(Typography.label)
                    .foregroundStyle(Palette.ivory.opacity(0.7))
            }
            HStack(spacing: 6) {
                ForEach(0..<max(count, 1), id: \.self) { dot in
                    Circle()
                        .fill(dot == index ? Palette.brass : Palette.ivory.opacity(0.35))
                        .frame(width: 5, height: 5)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Palette.carbon.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : 0.96)
        .task(id: trigger) {
            guard trigger > 0 else { return }
            withAnimation(Motion.quick) { visible = true }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Motion.fade) { visible = false }
        }
        .accessibilityHidden(true)
    }
}

/// Zeigt kurz, worauf scharfgestellt wurde.
private struct FocusMark: View {
    let point: CGPoint?
    let trigger: Int
    @State private var visible = false

    var body: some View {
        if let point {
            Rectangle()
                .strokeBorder(Palette.brass, lineWidth: 1.5)
                .frame(width: 64, height: 64)
                .scaleEffect(visible ? 1 : 1.3)
                .opacity(visible ? 1 : 0)
                .position(point)
                .task(id: trigger) {
                    visible = false
                    withAnimation(Motion.quick) { visible = true }
                    try? await Task.sleep(for: .seconds(1.2))
                    withAnimation(Motion.fade) { visible = false }
                }
                .accessibilityHidden(true)
        }
    }
}

/// Dauerlicht: Tippen schaltet ein und aus, langes Drücken wechselt die Helligkeit.
private struct TorchButton: View {
    @Environment(AppModel.self) private var app

    private var model: CameraModel { app.camera }

    var body: some View {
        let level = model.torch
        let available = model.capabilities?.hasTorch ?? false
        VStack(spacing: 3) {
            Image(systemName: level == .off ? "flashlight.off.fill" : "flashlight.on.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(level == .off ? Palette.ivory.opacity(0.66) : Palette.carbon)
                .frame(width: 36, height: 30)
                .background(level == .off ? Color.clear : Palette.ivory)
                .clipShape(Capsule())
            HStack(spacing: 3) {
                ForEach([TorchLevel.low, .medium, .full]) { step in
                    Circle()
                        .fill(level != .off && step.rawValue <= level.rawValue ? Palette.ivory : Palette.ivory.opacity(0.25))
                        .frame(width: 3, height: 3)
                }
            }
        }
        .frame(width: Spacing.touch, height: Spacing.touch)
        .contentShape(Rectangle())
        .opacity(available ? 1 : 0.3)
        .onTapGesture { model.toggleTorch() }
        .onLongPressGesture(minimumDuration: 0.35) { model.setTorch(next(after: level)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Licht")
        .accessibilityValue(level.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            model.setTorch(direction == .increment ? next(after: level) : previous(before: level))
        }
    }

    private func next(after level: TorchLevel) -> TorchLevel {
        switch level {
        case .off, .full: .low
        case .low: .medium
        case .medium: .full
        }
    }

    private func previous(before level: TorchLevel) -> TorchLevel {
        switch level {
        case .off, .low: .off
        case .medium: .low
        case .full: .medium
        }
    }
}

/// Kleine Symboltaste mit Ein-Aus-Zustand.
struct IconToggle: View {
    let symbol: String
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isOn ? Palette.carbon : Palette.ivory.opacity(0.66))
                .frame(width: 36, height: 30)
                .background(isOn ? Palette.ivory : Color.clear)
                .clipShape(Capsule())
                .frame(width: Spacing.touch, height: Spacing.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Die Werte der Aufnahme unten im Leuchtrahmen: Zeit, ISO, Belichtungsmesser und Modus in einer Reihe,
/// im Rot des Logos auf derselben grauen Platte wie Info-Icons und Kamerawechsel.
private struct FrameReadout: View {
    let duration: Double
    let iso: Float
    let offset: Double
    let mode: ExposureMode
    let status: String?

    /// Der Belichtungsmesser zeichnet mit den Farben des Themas; hier ist alles rot.
    private static let red = Theme(
        body: Palette.carbon, panel: Palette.graphite, ink: Palette.signalRed, dim: Palette.signalRed,
        line: Palette.signalRed.opacity(0.4), fill: Palette.signalRed.opacity(0.12)
    )

    var body: some View {
        HStack(spacing: 0) {
            cell(ExposureFormat.shutter(duration))
            cell("ISO " + ExposureFormat.iso(iso))
            MeterView(offset: offset)
                .padding(.horizontal, 7)
            cell(mode.title)
            if let status { cell(status) }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(Palette.signalRed)
        .environment(\.theme, Self.red)
        .frame(height: 28)
        .padding(.horizontal, 3)
        .background(Palette.carbon.opacity(0.55))
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Belichtung")
        .accessibilityValue("\(ExposureFormat.shutter(duration)), ISO \(ExposureFormat.iso(iso)), \(mode.title)")
    }

    private func cell(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .padding(.horizontal, 7)
    }
}

/// Blickanzeige bei der Selbstaufnahme. Ohne Gesicht ein blasses Auge, bei abgewandtem Blick ein Auge mit Pfeil
/// zur Kamera, bei Blickkontakt füllt sich die Platte rot.
private struct GazeMark: View {
    let state: GazeState

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state == .contact ? "eye.fill" : "eye")
                .font(.system(size: 13, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
            if state == .away {
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .transition(.opacity.combined(with: .offset(y: 3)))
            }
        }
        .foregroundStyle(Palette.ivory.opacity(state == .noFace ? 0.45 : 1))
        .padding(.horizontal, 9)
        .frame(minWidth: 36, minHeight: 30)
        .background(state == .contact ? Palette.signalRed : Palette.carbon.opacity(0.55))
        .clipShape(Capsule())
        .animation(Motion.quick, value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Blick")
        .accessibilityValue(state == .contact ? "in die Kamera" : (state == .away ? "an der Kamera vorbei" : "kein Gesicht erkannt"))
    }
}

private struct FocalPicker: View {
    @Binding var selection: FocalLength
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FocalLength.allCases) { focal in
                let selected = focal == selection
                Button {
                    selection = focal
                } label: {
                    Text("\(focal.rawValue)")
                        .font(.system(size: 14, weight: selected ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? theme.ink : theme.dim)
                        .scaleEffect(selected ? 1.14 : 1)
                        .frame(width: 48, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(focal.rawValue) Millimeter")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(Motion.quick, value: selection)
    }
}

struct TagLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typography.tag)
            .foregroundStyle(Palette.ivory)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Palette.carbon.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
