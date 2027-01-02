import SwiftUI

/// Live: Das iPad ist der Monitor der iPhone-Kamera. Großes Bild durch den gewählten Film, Werte mit derselben
/// Geste wie im Sucher, Auslöser, letzte Aufnahme. Alles läuft im lokalen Netz zwischen den beiden Geräten.
struct LiveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets

    @AppStorage(Pref.grid) private var grid = false
    @AppStorage(Pref.zebra) private var warning = false
    @AppStorage(Pref.liveLevel) private var level = true

    /// Die letzte Aufnahme statt des Livebilds.
    @State private var showsLast = false
    @State private var returnTask: Task<Void, Never>?
    /// Wert, über den gerade gewischt wird, mit Stelle auf der Skala.
    @State private var adjusting: String?
    @State private var position: CGFloat = 0
    @State private var dragStart: Int?
    @State private var sentIndex = 0
    @State private var hideScale: Task<Void, Never>?
    /// Einrichthilfe für 3D: das Bild der Nachbarkamera liegt halb durchsichtig über dem gewählten.
    @State private var onion = false

    /// Mit mehreren Kameras: Der Auslöser löst alle gemeinsam aus.
    @AppStorage("form35.live.together") private var together = true

    private var monitor: LiveMonitor { app.liveMonitor }
    private var feed: CameraFeed? { monitor.focus }
    private var loupeActive: Bool { feed?.loupe == true }
    private var releasesAll: Bool { together && monitor.connectedFeeds.count > 1 }
    /// Das Wackelbild des letzten gemeinsamen Auslösens, solange die letzte Aufnahme gezeigt wird.
    private var wiggle: [CGImage] { showsLast && monitor.stereo.count > 1 ? monitor.stereo : [] }

    private func fire() {
        if releasesAll { monitor.shutterTogether() } else { monitor.shutter() }
    }

    private func disconnectFocus() {
        if let id = feed?.id { monitor.disconnect(id) }
    }
    private static let frameAspect = ViewfinderGeometry.frameAspect

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            ZStack {
                theme.body
                Group {
                    if feed?.image != nil, let status = feed?.status {
                        if wide {
                            HStack(spacing: Spacing.m) {
                                picture(status)
                                panel(status, wide: true)
                                    .frame(width: 300)
                            }
                        } else {
                            VStack(spacing: Spacing.m) {
                                picture(status)
                                panel(status, wide: false)
                            }
                        }
                    } else {
                        lobby
                    }
                }
                .padding(.top, insets.top + MenuBar.height + Spacing.xs)
                .padding(.bottom, max(insets.bottom, Spacing.m))
                .padding(.horizontal, Spacing.m)

                if let notice = monitor.notice {
                    NoticeView(text: notice)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, insets.bottom + Spacing.m)
                        .task(id: notice) {
                            try? await Task.sleep(for: .seconds(4))
                            monitor.notice = nil
                        }
                }
            }
        }
        .animation(Motion.settle, value: monitor.state)
        .animation(Motion.fade, value: showsLast)
        .animation(Motion.fade, value: monitor.notice)
        .onAppear {
            monitor.start()
            monitor.setWatching(true)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            // Die Kameras bleiben verbunden; nur das Livebild ruht, bis der Bereich wieder offen ist.
            returnTask?.cancel()
            monitor.setWatching(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: monitor.shotCount) { _, _ in
            // Die neue Aufnahme zeigt sich kurz von selbst, dann kehrt das Livebild zurück.
            showsLast = true
            returnTask?.cancel()
            returnTask = Task {
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled, monitor.stereo.count < 2 { showsLast = false }
            }
        }
        .onChange(of: monitor.stereo.count) { _, count in
            // Ein Wackelbild bleibt stehen, bis es weggetippt wird.
            guard count > 1 else { return }
            returnTask?.cancel()
            showsLast = true
        }
        .background {
            // Tastatur: Leertaste löst aus, L zeigt die letzte Aufnahme, G das Raster.
            Group {
                Button("") { fire() }.keyboardShortcut(.space, modifiers: [])
                Button("") { toggleLast() }.keyboardShortcut("l", modifiers: [])
                Button("") { grid.toggle() }.keyboardShortcut("g", modifiers: [])
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Vor der Verbindung

    private var lobby: some View {
        VStack(spacing: Spacing.m) {
            switch monitor.state {
            case .connecting(let name):
                headline("Warte auf \(name)")
                caption("Bitte die Verbindung am iPhone bestätigen.")
                quiet("Abbrechen") { disconnectFocus() }
            case .incompatible:
                headline("Andere Version")
                caption("Diese Kamera nutzt eine andere Version von form35. Bitte beide Geräte aktualisieren.")
                quiet("Erneut suchen") {
                    monitor.stop()
                    monitor.start()
                }
            case .connected, .reconnecting:
                headline("Verbunden")
                caption("Das Livebild kommt, sobald die Kamera auf dem iPhone offen ist.")
                quiet("Trennen") { disconnectFocus() }
            case .idle, .searching:
                if monitor.available.isEmpty {
                    headline("Kamera suchen")
                    caption("Auf dem iPhone form35 öffnen und in den Einstellungen „iPad als Monitor“ einschalten.")
                } else {
                    headline("Kamera wählen")
                    VStack(spacing: Spacing.xs) {
                        ForEach(monitor.available) { camera in
                            Button {
                                monitor.connect(to: camera)
                            } label: {
                                Text(camera.name)
                                    .font(Typography.value)
                                    .foregroundStyle(Palette.ivory)
                                    .padding(.horizontal, 22)
                                    .frame(height: Spacing.touch)
                                    .background(Palette.signalRed)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func headline(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(theme.ink)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(theme.dim)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(Typography.control)
            .foregroundStyle(theme.ink)
            .buttonStyle(.plain)
            .frame(height: Spacing.touch)
    }

    // MARK: - Bild

    private func picture(_ status: CameraStatus) -> some View {
        let shown = showsLast ? (feed?.lastShot ?? feed?.image) : feed?.image
        let frames = wiggle
        return VStack(spacing: 6) {
            ZStack {
                if !frames.isEmpty {
                    // Die Bilder aller Kameras im Wechsel: Der Raum wird sichtbar.
                    WiggleView(frames: frames)
                        .transition(.opacity)
                } else if let shown {
                    Image(decorative: shown, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        // Bei einem Abriss bleibt das letzte Bild gedämpft stehen und das neue blendet darüber.
                        .opacity(feed?.phase == .reconnecting ? 0.5 : 1)
                        .id(showsLast)
                        .transition(.opacity)
                }
                if onion, !showsLast, !loupeActive,
                   let other = monitor.connectedFeeds.first(where: { $0.id != feed?.id })?.image {
                    // Einrichthilfe: das Bild der Nachbarkamera halb durchsichtig darüber.
                    Image(decorative: other, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(0.5)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if showsLast {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { toggleLast() }
                }
                if !showsLast {
                    if warning, let mask = feed?.clipping, !loupeActive {
                        Image(decorative: mask, scale: 1)
                            .resizable()
                            .interpolation(.none)
                            .allowsHitTesting(false)
                    }
                    if grid, !loupeActive { thirds }
                    if level, let roll = status.roll, !loupeActive { horizon(roll) }
                    GeometryReader { proxy in
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(loupeGesture(in: proxy.size))
                    }
                }
                if adjusting != nil, let value = status.values.first(where: { $0.id == adjusting }) {
                    ValueScale(
                        title: value.title, labels: value.labels, position: position,
                        tint: value.manual ? Palette.amber : Palette.signalRed
                    )
                    .frame(height: 50)
                    .background(Palette.carbon.opacity(0.55))
                    .clipShape(Capsule())
                    .padding(Spacing.s)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
                }
                if let label = overlayLabel {
                    Text(label)
                        .font(Typography.tag)
                        .foregroundStyle(Palette.ivory)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Palette.carbon.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(Spacing.s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }
            }
            .aspectRatio(Self.frameAspect, contentMode: .fit)
            .background(Palette.carbon)
            .animation(Motion.quick, value: adjusting)
            .animation(Motion.settle, value: feed?.phase)
            .animation(Motion.fade, value: onion)
            .animation(Motion.fade, value: overlayLabel)

            HStack {
                Text(status.filmName)
                Spacer()
                Text(status.lensName)
            }
            .font(Typography.tag)
            .foregroundStyle(theme.dim)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Was gerade nicht das gewöhnliche Livebild ist, steht oben im Bild.
    private var overlayLabel: String? {
        if case .reconnecting = monitor.state { return "Verbindung wird wiederhergestellt" }
        if !wiggle.isEmpty { return "3D · \(wiggle.count) Kameras" }
        if showsLast, feed?.lastShot != nil { return feed?.lastFrame.map { "Aufnahme \($0)" } ?? "Letzte Aufnahme" }
        if loupeActive { return "Lupe \(Int(LiveMath.loupeFactor))×" }
        if feed?.status?.capturing == true { return "Belichtet" }
        return nil
    }

    private var thirds: some View {
        Canvas { context, size in
            var path = Path()
            for step in 1...2 {
                let x = size.width * CGFloat(step) / 3
                let y = size.height * CGFloat(step) / 3
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(Palette.ivory.opacity(0.35)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }

    /// Horizont: eine kurze Linie, die der Neigung des iPhones folgt und rot wird, wenn es gerade steht.
    private func horizon(_ roll: Double) -> some View {
        let straight = abs(roll) < 0.75
        return Capsule()
            .fill(straight ? Palette.signalRed : Palette.ivory.opacity(0.8))
            .frame(width: 96, height: 1.5)
            .rotationEffect(.degrees(-roll))
            .animation(Motion.quick, value: roll)
            .allowsHitTesting(false)
            .accessibilityLabel(straight ? "Kamera steht gerade" : "Kamera geneigt um \(Int(abs(roll).rounded())) Grad")
    }

    /// Fest drücken und halten: Die Kamera schickt die Stelle in voller Schärfe. Loslassen kehrt zurück.
    private func loupeGesture(in size: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, let drag) = value, !loupeActive else { return }
                let location = drag?.location ?? CGPoint(x: size.width / 2, y: size.height / 2)
                monitor.setLoupe(CGPoint(x: location.x / max(size.width, 1), y: location.y / max(size.height, 1)))
            }
            .onEnded { _ in monitor.setLoupe(nil) }
            .simultaneously(with: TapGesture().onEnded { monitor.setLoupe(nil) })
    }

    // MARK: - Bedienung

    private func panel(_ status: CameraStatus, wide: Bool) -> some View {
        VStack(spacing: Spacing.s) {
            connection
            VStack(spacing: 4) {
                HistogramView(bins: (feed?.histogram ?? []))
                    .frame(height: wide ? 64 : 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                if (feed?.clippedShare ?? 0) >= 0.01 {
                    Text("Lichter ausgefressen: \(Int(((feed?.clippedShare ?? 0) * 100).rounded())) %")
                        .font(Typography.tag)
                        .foregroundStyle(Palette.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
            .animation(Motion.fade, value: (feed?.clippedShare ?? 0) >= 0.01)

            if wide {
                VStack(spacing: 0) {
                    ForEach(status.values) { valueRow($0, wide: true) }
                }
                Spacer(minLength: 0)
                aids(status)
                release
            } else {
                HStack(spacing: 0) {
                    ForEach(status.values) { valueRow($0, wide: false) }
                }
                HStack {
                    aids(status)
                    Spacer()
                    release
                }
            }
        }
    }

    /// Die Kameras des Studios. Eine allein steht mit ihrem Namen da; mehrere zeigen sich als kleine Livebilder,
    /// ein Tipp holt eine nach vorn.
    private var connection: some View {
        HStack(spacing: 8) {
            if monitor.feeds.count > 1 {
                ForEach(monitor.feeds) { camera in
                    Button {
                        withAnimation(Motion.quick) { monitor.focusID = camera.id }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            if let image = camera.image {
                                Image(decorative: image, scale: 1)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                theme.fill
                            }
                            Text(camera.letter)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Palette.ivory)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(camera.id == feed?.id ? Palette.signalRed : Palette.carbon.opacity(0.6))
                        }
                        .frame(width: 40, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .opacity(camera.phase == .connected ? 1 : 0.5)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kamera \(camera.letter), \(camera.name)")
                    .accessibilityAddTraits(camera.id == feed?.id ? .isSelected : [])
                }
            } else {
                Circle()
                    .fill(monitor.isConnected ? Palette.signalRed : Palette.amber)
                    .frame(width: 7, height: 7)
                Text(feed?.name ?? "")
            }
            if monitor.canAddCamera {
                // Eine weitere Kamera dazunehmen.
                Menu {
                    ForEach(monitor.available) { camera in
                        Button(camera.name) { monitor.connect(to: camera) }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .frame(width: Spacing.touch, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Weitere Kamera verbinden")
            }
            Spacer()
            Button("Trennen") { disconnectFocus() }
                .buttonStyle(.plain)
                .foregroundStyle(theme.dim)
        }
        .font(Typography.label)
        .foregroundStyle(theme.ink)
        .lineLimit(1)
        .frame(height: monitor.feeds.count > 1 ? 60 : 30)
    }

    /// Ein Wert der Kamera. Wischen verstellt, fest drücken wechselt zwischen Automatik (rot) und Hand (orange).
    private func valueRow(_ value: LiveValue, wide: Bool) -> some View {
        let text = adjusting == value.id && value.labels.indices.contains(sentIndex) ? value.labels[sentIndex] : value.text
        return Group {
            if wide {
                HStack {
                    Text(value.title)
                        .font(.system(size: 15))
                        .foregroundStyle(theme.dim)
                    Spacer(minLength: 8)
                    Text(text)
                        .font(Typography.readout)
                        .foregroundStyle(value.manual ? Palette.amber : Palette.signalRed)
                        .contentTransition(.numericText())
                }
                .frame(height: 48)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 0.5) }
            } else {
                Text(text)
                    .font(Typography.value)
                    .foregroundStyle(value.manual ? Palette.amber : Palette.signalRed)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                    .frame(height: Spacing.touch)
            }
        }
        .lineLimit(1)
        .opacity(value.adjustable ? 1 : 0.5)
        .contentShape(Rectangle())
        .gesture(adjustGesture(value))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4, maximumDistance: 8).onEnded { _ in monitor.toggleAuto(value) }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.title)
        .accessibilityValue(value.text + (value.manual ? ", von Hand gesetzt" : ", automatisch"))
        .accessibilityAdjustableAction { direction in
            monitor.setIndex(value.index + (direction == .increment ? 1 : -1), for: value)
        }
        .accessibilityAction(named: "Automatik umschalten") { monitor.toggleAuto(value) }
    }

    private func adjustGesture(_ value: LiveValue) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag in
                guard value.adjustable, !value.labels.isEmpty else { return }
                if adjusting != value.id || dragStart == nil {
                    hideScale?.cancel()
                    adjusting = value.id
                    dragStart = value.index
                    sentIndex = value.index
                }
                // Das Band folgt dem Finger, wie im Sucher.
                let raw = CGFloat(dragStart ?? value.index) - drag.translation.width / 44
                position = min(max(raw, 0), CGFloat(value.labels.count - 1))
                let index = Int(position.rounded())
                if index != sentIndex {
                    sentIndex = index
                    monitor.setIndex(index, for: value)
                }
            }
            .onEnded { _ in
                dragStart = nil
                position = CGFloat(sentIndex)
                hideScale?.cancel()
                hideScale = Task {
                    try? await Task.sleep(for: .seconds(0.9))
                    if !Task.isCancelled { adjusting = nil }
                }
            }
    }

    private func aids(_ status: CameraStatus) -> some View {
        HStack(spacing: Spacing.xs) {
            aid("squareshape.split.3x3", "Raster", on: grid) { grid.toggle() }
            aid("level", "Horizont", on: level) { level.toggle() }
            aid("sun.max", "Warnung bei ausgefressenen Lichtern", on: warning) { warning.toggle() }
            if monitor.connectedFeeds.count > 1 {
                aid("square.on.square", "Nachbarkamera überlagern", on: onion) { onion.toggle() }
            }
            aid("arrow.triangle.2.circlepath", status.front ? "Zur Rückkamera" : "Zur Frontkamera", on: false) { monitor.flip() }
        }
    }

    private func aid(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(on ? Palette.ivory : theme.ink)
                .frame(width: Spacing.touch, height: Spacing.touch)
                .background(on ? Palette.signalRed : theme.fill)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Auslöser und, sobald es eine gibt, die letzte Aufnahme.
    private var release: some View {
        HStack(spacing: Spacing.l) {
            if let last = feed?.lastShot {
                Button(action: toggleLast) {
                    Image(decorative: last, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(showsLast ? Palette.signalRed : .clear, lineWidth: 2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsLast ? "Zurück zum Livebild" : "Letzte Aufnahme zeigen")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if monitor.connectedFeeds.count > 1 {
                // Alle gemeinsam oder nur die gewählte Kamera.
                Button {
                    together.toggle()
                } label: {
                    Text("Alle")
                        .font(Typography.control)
                        .foregroundStyle(together ? Palette.ivory : theme.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(together ? Palette.signalRed : theme.fill)
                        .clipShape(Capsule())
                        .frame(height: Spacing.touch)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Alle Kameras gemeinsam auslösen")
                .accessibilityAddTraits(together ? .isSelected : [])
                .transition(.opacity)
            }
            ShutterButton(series: releasesAll, onDown: {}, onUp: { fire() })
                .opacity(monitor.isConnected ? 1 : 0.4)
                .allowsHitTesting(monitor.isConnected)
        }
        .animation(Motion.settle, value: feed?.lastShot != nil)
    }

    private func toggleLast() {
        guard feed?.lastShot != nil else { return }
        returnTask?.cancel()
        showsLast.toggle()
    }
}
