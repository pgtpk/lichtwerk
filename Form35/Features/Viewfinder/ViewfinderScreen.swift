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
    @AppStorage(Pref.grid) private var showGrid = false
    @AppStorage(Pref.peaking) private var peaking = false
    @AppStorage(Pref.zebra) private var zebra = false
    @State private var blackout = false
    /// Der Wert, dessen Skala gerade offen ist, und wie weit sie unter dem Finger verschoben ist.
    @State private var adjusting: Adjust?
    @State private var dragStart: Int?
    @State private var scaleDrift: CGFloat = 0
    @State private var scaleTick = 0
    /// Auslöser gehalten; in der Serie läuft die Aufnahme so lange weiter.
    @State private var holding = false
    @State private var shooting = false
    @State private var seriesCount = 0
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

    /// Griff 18, Nebentasten 44, Auslöser 96.
    private let controlsHeight: CGFloat = 158

    /// Was sich mit einem Wisch verstellen lässt: die Werte im Leuchtrahmen, das Licht und der Farbfilter.
    private enum Adjust: Hashable {
        case value(FrameValue)
        case torch
        case filter
    }

    private struct IdleKey: Hashable {
        var activity: Int
        var blocked: Bool
        var enabled: Bool
        var delay: Double
    }

    /// Solange etwas eingestellt wird oder eine Aufnahme läuft, blendet nichts aus.
    private var idleBlocked: Bool {
        showSettings || app.filmDrawerOpen || infoDetail != nil || adjusting != nil || holding
            || model.longExposure != nil || model.isCapturing || app.tab != .camera
    }

    /// Ob die Anzeigen im Leuchtrahmen, Kamerawechsel und Nebentasten zu sehen sind. Der Auslöser bleibt immer.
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
                    onCapture: {
                        // Die Taste am Gehäuse löst einzeln aus.
                        holding = false
                        startShooting()
                    }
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

                LensFlash(name: app.library.lens.name, character: app.library.lens.character, origin: app.library.lens.origin, index: lensIndex, count: app.library.profiles.lenses.count, trigger: lensFlash)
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

                controls
                    .frame(height: controlsHeight)
                    .padding(.bottom, insets.bottom)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .environment(\.theme, .overImage)
            }
            .animation(Motion.settle, value: model.focal)
            .animation(Motion.fade, value: model.manualFocus)
            .animation(Motion.quick, value: adjusting)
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
        .task(id: scaleTick) {
            // Die Skala bleibt nach dem Loslassen einen Augenblick stehen und tritt dann zurück.
            guard scaleTick > 0 else { return }
            try? await Task.sleep(for: .seconds(0.9))
            guard !Task.isCancelled, dragStart == nil else { return }
            adjusting = nil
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

    /// Die Anzeigen im Leuchtrahmen: oben Info-Icons und Kamerawechsel, unten die Werte der Aufnahme.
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
            if let adjusting {
                ValueScale(
                    title: title(adjusting), labels: labels(adjusting),
                    position: CGFloat(index(adjusting)) + scaleDrift, tint: tint(adjusting)
                )
                .padding(.bottom, 6)
                .transition(.opacity.combined(with: .offset(y: 8)))
                .allowsHitTesting(false)
            }
            valueRow
                .opacity(secondaryVisible ? 1 : 0)
                .allowsHitTesting(secondaryVisible)
        }
    }

    /// Die Werte der Aufnahme in einer Reihe. Über einen Wert wischen verstellt ihn, fest drücken wechselt
    /// zwischen Automatik (rot) und Handeinstellung (orange).
    private var valueRow: some View {
        HStack(spacing: 0) {
            ForEach(FrameValue.allCases) { value in
                let manual = model.isManual(value)
                Text(model.text(for: value))
                    .lineLimit(1)
                    .foregroundStyle(manual ? Palette.amber : Palette.signalRed)
                    .opacity(model.isAdjustable(value) ? 1 : 0.5)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    .gesture(adjustGesture(.value(value)))
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.4, maximumDistance: 8).onEnded { _ in
                            touched()
                            model.toggleAuto(value)
                            adjusting = .value(value)
                            scaleTick += 1
                        }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(value.title)
                    .accessibilityValue(model.text(for: value) + (manual ? ", von Hand gesetzt" : ", automatisch"))
                    .accessibilityAdjustableAction { direction in
                        model.setIndex(model.index(for: value) + (direction == .increment ? 1 : -1), for: value)
                    }
                    .accessibilityAction(named: "Automatik umschalten") { model.toggleAuto(value) }
            }
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .padding(.horizontal, 4)
        .background(Palette.carbon.opacity(0.55))
        .clipShape(Capsule())
        .animation(Motion.quick, value: model.mode)
    }

    // MARK: - Verstellen per Wisch

    private func title(_ target: Adjust) -> String {
        switch target {
        case .value(let value): value.title
        case .torch: "Licht"
        case .filter: "Filter"
        }
    }

    private func labels(_ target: Adjust) -> [String] {
        switch target {
        case .value(let value): model.labels(for: value)
        case .torch: (0...TorchLevel.steps).map { TorchLevel(step: $0).title }
        case .filter: ColorFilter.allCases.map(\.title)
        }
    }

    private func index(_ target: Adjust) -> Int {
        switch target {
        case .value(let value): model.index(for: value)
        case .torch: model.torch.step
        case .filter: ColorFilter.allCases.firstIndex(of: app.library.filter) ?? 0
        }
    }

    private func isAdjustable(_ target: Adjust) -> Bool {
        switch target {
        case .value(let value): model.isAdjustable(value)
        case .torch: model.capabilities?.hasTorch == true
        case .filter: app.library.film.isMonochrome
        }
    }

    private func setIndex(_ target: Adjust, _ index: Int) {
        switch target {
        case .value(let value):
            model.setIndex(index, for: value)
        case .torch:
            model.setTorchStep(index)
        case .filter:
            guard ColorFilter.allCases.indices.contains(index) else { return }
            app.library.selectFilter(ColorFilter.allCases[index])
            model.haptics.detent()
        }
    }

    private func tint(_ target: Adjust) -> Color {
        switch target {
        case .value(let value): model.isManual(value) ? Palette.amber : Palette.signalRed
        case .torch: Palette.ivory
        case .filter: app.library.filter == .neutral ? Palette.ivory : app.library.filter.tint
        }
    }

    /// Die Skala folgt dem Finger wie ein Band: nach links ziehen holt den nächsten Wert in die Mitte.
    private func adjustGesture(_ target: Adjust) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                touched()
                if dragStart == nil || adjusting != target {
                    if case .value(let frameValue) = target { model.beginAdjusting(frameValue) }
                    guard isAdjustable(target) else { return }
                    dragStart = index(target)
                    adjusting = target
                }
                guard let start = dragStart else { return }
                let count = labels(target).count
                let position = min(max(CGFloat(start) - value.translation.width / 44, 0), CGFloat(max(count - 1, 0)))
                let wanted = Int(position.rounded())
                if wanted != index(target) { setIndex(target, wanted) }
                scaleDrift = min(max(position - CGFloat(index(target)), -0.5), 0.5)
            }
            .onEnded { _ in
                dragStart = nil
                withAnimation(Motion.quick) { scaleDrift = 0 }
                scaleTick += 1
            }
    }

    /// Unter dem Leuchtrahmen, außerhalb des Bilds: links die Auflösung, rechts das Objektiv.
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
        let size = model.megapixels.map { String(format: "%.1f MP", $0) } ?? ""
        guard model.series else { return size }
        return "Serie \(seriesCount)" + (size.isEmpty ? "" : " · " + size)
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
            Button { showSettings = true } label: { Grabber() }
                .accessibilityLabel("Einstellungen")
                .opacity(secondaryVisible ? 1 : 0)

            HStack(spacing: 0) {
                lamp
                Spacer(minLength: 0)
                filterButton
                Spacer(minLength: 0)
                IconToggle(symbol: "square.stack.3d.down.right", isOn: model.series, label: "Serie") {
                    model.series.toggle()
                    seriesCount = 0
                    model.haptics.detent()
                }
                Spacer(minLength: 0)
                IconToggle(
                    symbol: "square.on.square", isOn: model.setup.dual,
                    label: "Beide Kameras gleichzeitig auslösen"
                ) {
                    Task { await model.toggleDual() }
                }
                .opacity(model.capabilities?.supportsDualCapture == false ? 0.3 : 1)
            }
            .padding(.horizontal, Spacing.l)
            .frame(height: Spacing.touch)
            .opacity(secondaryVisible ? 1 : 0)
            .allowsHitTesting(secondaryVisible)

            ShutterButton(series: model.series, onDown: {
                holding = true
                startShooting()
            }, onUp: { holding = false })
                .frame(maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            // Nach oben wischen öffnet die Einstellungen.
            DragGesture(minimumDistance: 24).onEnded { value in
                let y = value.predictedEndTranslation.height
                if y < -90, abs(value.translation.height) > abs(value.translation.width) * 1.5 { showSettings = true }
            }
        )
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() })
    }

    /// Dauerlicht: Tippen schaltet ein und aus, seitlich wischen dimmt in zehn Stufen wie an einem Drehregler.
    private var lamp: some View {
        let level = model.torch
        return VStack(spacing: 3) {
            Image(systemName: level == .off ? "flashlight.off.fill" : "flashlight.on.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(level == .off ? Palette.ivory.opacity(0.66) : Palette.carbon)
                .frame(width: 36, height: 30)
                .background(level == .off ? Color.clear : Palette.ivory)
                .clipShape(Capsule())
            HStack(spacing: 1.5) {
                ForEach(1...TorchLevel.steps, id: \.self) { step in
                    Capsule()
                        .fill(step <= level.step ? Palette.ivory : Palette.ivory.opacity(0.22))
                        .frame(width: 2, height: 4)
                }
            }
        }
        .frame(width: 56, height: Spacing.touch)
        .contentShape(Rectangle())
        .opacity(model.capabilities?.hasTorch == true ? 1 : 0.3)
        .onTapGesture {
            touched()
            model.toggleTorch()
        }
        .gesture(adjustGesture(.torch))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Licht")
        .accessibilityValue(level == .off ? "aus" : "Stufe \(level.step) von \(TorchLevel.steps)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            model.setTorchStep(level.step + (direction == .increment ? 1 : -1))
        }
    }

    /// Farbfilter für Schwarz-Weiß-Film: Tippen geht zum nächsten, seitlich wischen wählt auf der Skala.
    private var filterButton: some View {
        let filter = app.library.filter
        let active = app.library.film.isMonochrome
        return Circle()
            .fill(filter.tint)
            .frame(width: 16, height: 16)
            .overlay(Circle().strokeBorder(Palette.ivory.opacity(0.35)))
            .padding(5)
            .overlay(Circle().strokeBorder(active && filter != .neutral ? Palette.ivory : .clear, lineWidth: 1.5))
            .frame(width: 56, height: Spacing.touch)
            .contentShape(Rectangle())
            .opacity(active ? 1 : 0.3)
            .onTapGesture {
                touched()
                guard active else {
                    model.notice = "Farbfilter wirken nur mit Schwarz-Weiß-Film."
                    return
                }
                let all = ColorFilter.allCases
                setIndex(.filter, ((all.firstIndex(of: filter) ?? 0) + 1) % all.count)
                adjusting = .filter
                scaleTick += 1
            }
            .gesture(adjustGesture(.filter))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Farbfilter")
            .accessibilityValue(active ? filter.title : "nur mit Schwarz-Weiß-Film")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: - Aktionen

    /// Nimmt auf. Einzeln springt die App danach ins Archiv auf das neue Bild. In der Serie bleibt sie im Sucher
    /// und nimmt weiter auf, solange der Auslöser gehalten wird.
    private func startShooting() {
        guard app.tab == .camera, !app.filmDrawerOpen, model.phase == .running, !model.isCapturing, !shooting else { return }
        shooting = true
        Task {
            defer { shooting = false }
            repeat {
                blackout = true
                withAnimation(.easeOut(duration: 0.22).delay(0.06)) { blackout = false }
                let known = Set(app.library.shots.map(\.id))
                await model.capture()
                app.tagPending()
                // Bei zwei Kameras zählt das Bild der gewählten.
                guard let shot = app.library.shots.first(where: { !known.contains($0.id) }) else { return }
                guard model.series else {
                    if app.tab == .camera {
                        withAnimation(Motion.settle) { app.openInArchive(shot) }
                    }
                    return
                }
                seriesCount += 1
            } while holding && model.series && app.tab == .camera
        }
    }

}

/// Zeigt nach dem Wischen kurz den Namen des Objektivs und seine Stelle in der Reihe.
private struct LensFlash: View {
    let name: String
    let character: String?
    let origin: String?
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
                    .foregroundStyle(Palette.ivory.opacity(0.85))
            }
            if let origin {
                Text(origin)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Palette.ivory.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 230)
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
            try? await Task.sleep(for: .seconds(2.4))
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

/// Die Skala eines Werts: ein Band aus Stufen, der gewählte Wert steht in der Mitte über der Marke.
private struct ValueScale: View {
    let title: String
    let labels: [String]
    /// Stelle auf der Skala; zwischen zwei Stufen, solange der Finger zieht.
    let position: CGFloat
    let tint: Color

    private let cell: CGFloat = 50

    var body: some View {
        GeometryReader { proxy in
            let mid = proxy.size.width / 2
            let center = Int(position.rounded())
            let last = max(0, min(labels.count - 1, center + 4))
            let range = min(max(0, center - 4), last)...last
            ZStack {
                ForEach(Array(range), id: \.self) { index in
                    if labels.indices.contains(index) {
                        let distance = CGFloat(index) - position
                        let selected = index == center
                        Text(labels[index])
                            .font(.system(size: 15, weight: selected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(selected ? tint : Palette.ivory)
                            .opacity(Double(max(0, 1 - abs(distance) * 0.28)))
                            .scaleEffect(selected ? 1.1 : 1)
                            .lineLimit(1)
                            .fixedSize()
                            .position(x: mid + distance * cell, y: proxy.size.height / 2 + 4)
                    }
                }
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(Palette.ivory.opacity(0.55))
                    .position(x: mid, y: 9)
                Capsule()
                    .fill(tint)
                    .frame(width: 14, height: 2)
                    .position(x: mid, y: proxy.size.height - 5)
            }
        }
        .frame(height: 54)
        .background(Palette.carbon.opacity(0.66))
        .mask {
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                startPoint: .leading, endPoint: .trailing
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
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
