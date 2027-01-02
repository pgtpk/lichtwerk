import SwiftUI

/// Darkroom: nichtdestruktive Entwicklung. Das Bild steht groß; darunter ein einziger Wert zur Zeit,
/// eingestellt an einem Lineal. Jede Änderung ist ein Parameter, das Original bleibt unberührt.
struct DarkroomScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets

    @State private var shot: ShotRecord?
    @State private var session: Developer.Session?
    @State private var image: CGImage?
    @State private var history: [DevelopmentSettings] = []
    /// Was jeder Stand im Verlauf geändert hat, in derselben Reihenfolge wie `history`.
    @State private var labels: [String] = []
    @State private var position = 0
    @State private var showBefore = false
    @State private var tool = Tool.adjustment(.exposure)
    @State private var recipeName = ""
    @Namespace private var toolSpace
    /// Teststreifen: das Bild in fünf Streifen mit gestuftem Wert des gewählten Reglers.
    @State private var stripsOn = false
    @State private var strips: [CGImage] = []
    /// Gemaltes Licht: Richtung und Breite des Pinsels, und wann die Vorschau zuletzt neu gerechnet wurde.
    @State private var burning = false
    @State private var brush = Brush.medium
    @State private var draft: LightMask?
    @State private var lastPaint = Date.distantPast
    /// Ausschnitt: der Stand, von dem eine Geste ausgeht.
    @State private var reframeStart: Reframe?
    /// Die App liest gerade das Bild, um den Ausschnitt vorzuschlagen.
    @State private var analysing = false
    /// iPad im Querformat: Seitenleiste mit allen Reglern, und die Helligkeitsverteilung des Bilds.
    @State private var inspectorOpen = true
    @State private var histogram: [Double] = []

    /// Breite des Pinsels als Anteil der Bildbreite.
    private enum Brush: Double, CaseIterable, Identifiable {
        case fine = 0.04, medium = 0.09, wide = 0.18

        var id: Double { rawValue }

        var title: String {
            switch self {
            case .fine: "Fein"
            case .medium: "Mittel"
            case .wide: "Breit"
            }
        }
    }

    private struct LightMode: Hashable, Identifiable {
        let burning: Bool
        var id: Bool { burning }
        var title: String { burning ? "Nachbelichten" : "Abwedeln" }
        static let all = [LightMode(burning: false), LightMode(burning: true)]
    }

    private struct StripKey: Hashable {
        var on: Bool
        var tool: Tool
        var session: UUID?
        var settings: DevelopmentSettings?
    }

    private var library: Library { app.library }

    /// Was unter dem Bild eingestellt wird.
    private enum Tool: Hashable {
        case adjustment(Adjustment)
        case bokeh
        case frame
        case light
        case filter
        case history
        case recipes

        var title: String {
            switch self {
            case .adjustment(let adjustment): adjustment.title
            case .bokeh: "Bokeh"
            case .frame: "Ausschnitt"
            case .light: "Licht"
            case .filter: "Filter"
            case .history: "Verlauf"
            case .recipes: "Rezepte"
            }
        }
    }

    private struct RenderKey: Hashable {
        var shot: UUID?
        var session: UUID?
        var settings: DevelopmentSettings?
        var before: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            // Auf dem iPad im Querformat stehen Bild und Regler nebeneinander; sonst liegt die Werkbank unter dem Bild.
            if AppModel.isPad, proxy.size.width > proxy.size.height, let shot {
                wideLayout(shot)
            } else {
                compactLayout
            }
        }
        .background(theme.body)
        .task(id: app.darkroomShotID) { await open() }
        .task(id: RenderKey(shot: shot?.id, session: session?.shotID, settings: shot?.settings, before: showBefore)) {
            await render()
        }
        .task(id: StripKey(on: stripsOn, tool: tool, session: session?.shotID, settings: shot?.settings)) {
            await renderStrips()
        }
        .onChange(of: tool) { _, new in
            // Der Teststreifen gehört zu einem Regler; bei jedem anderen Werkzeug endet er.
            if case .adjustment = new {} else { stripsOn = false }
            draft = nil
        }
        .background { shortcuts }
    }

    /// Tastatur am iPad: Rückgängig, Wiederholen, vorige und nächste Aufnahme, Seitenleiste.
    private var shortcuts: some View {
        ZStack {
            Button("Rückgängig") { travel(-1) }.keyboardShortcut("z", modifiers: .command)
            Button("Wiederholen") { travel(1) }.keyboardShortcut("z", modifiers: [.command, .shift])
            Button("Vorige Aufnahme") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Nächste Aufnahme") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Seitenleiste") { withAnimation(Motion.settle) { inspectorOpen.toggle() } }
                .keyboardShortcut("i", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var compactLayout: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: insets.top + MenuBar.height + Spacing.xs)
            if let shot {
                picture(shot)
                if AppModel.isPad {
                    // Auf dem iPad schwebt die Werkbank als Platte unter dem Bild, statt die ganze Breite zu füllen.
                    bench(shot)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .frame(maxWidth: 700)
                        .padding(.bottom, max(insets.bottom, Spacing.m))
                } else {
                    bench(shot)
                        .padding(.bottom, insets.bottom)
                }
            } else {
                Text("Noch keine Aufnahme.")
                    .font(Typography.value)
                    .foregroundStyle(theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Bild

    private func picture(_ shot: ShotRecord) -> some View {
        GeometryReader { proxy in
            pictureStack(shot, size: proxy.size)
        }
    }

    /// Lage des Bilds in der Fläche: eingepasst, oben und unten mit Rand.
    private func imageRect(in size: CGSize) -> CGRect? {
        guard let image, image.width > 0, image.height > 0 else { return nil }
        let available = CGSize(width: size.width, height: max(size.height - 2 * Spacing.s, 1))
        let scale = min(available.width / CGFloat(image.width), available.height / CGFloat(image.height))
        let fitted = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
    }

    /// Im Werkzeug Bokeh legt ein Tipp ins Bild die Schärfeebene fest.
    private func setFocus(at point: CGPoint, size: CGSize) {
        guard tool == .bokeh, !showBefore, let rect = imageRect(in: size), rect.contains(point) else { return }
        change {
            $0.focusX = Double((point.x - rect.minX) / rect.width)
            $0.focusY = Double((point.y - rect.minY) / rect.height)
        }
        app.camera.haptics.detent()
        commit("Schärfe gesetzt")
    }

    private func pictureStack(_ shot: ShotRecord, size: CGSize) -> some View {
        ZStack {
            Color.black
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(.vertical, Spacing.s)
                    .transition(.opacity)
            }
            if stripsOn, case .adjustment(let adjustment) = tool, strips.count == Self.stripOffsets.count,
               let rect = imageRect(in: size) {
                stripView(adjustment, shot: shot, rect: rect)
                    .transition(.opacity)
            }
            if tool == .light, !showBefore, let rect = imageRect(in: size) {
                // Stift oder Finger malen das Licht direkt ins Bild.
                StrokeCanvas(
                    onSegment: { from, to, pressure in paint(from: from, to: to, pressure: pressure, rect: rect) },
                    onEnd: { finishPainting() }
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            }
            if tool == .frame, !showBefore, let rect = imageRect(in: size) {
                // Ausschnitt: Ziehen verschiebt das Bild im Rahmen, zwei Finger vergrößern.
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                let start = reframeStart ?? shot.settings.reframe ?? Reframe()
                                reframeStart = start
                                var next = start
                                // Nach einer Vierteldrehung zeigt „rechts“ im Bild in eine andere Richtung der Aufnahme.
                                let move = start.sourceDirection(
                                    dx: Double(value.translation.width / rect.width), dy: Double(value.translation.height / rect.height)
                                )
                                next.x = start.x - move.x * 2.4
                                next.y = start.y - move.y * 2.4
                                setReframe(next.clamped)
                            }
                            .onEnded { _ in
                                reframeStart = nil
                                commit("Ausschnitt verschoben")
                            }
                    )
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let start = reframeStart ?? shot.settings.reframe ?? Reframe()
                                reframeStart = start
                                var next = start
                                next.zoom = start.zoom * Double(value.magnification)
                                setReframe(next.clamped)
                            }
                            .onEnded { _ in
                                reframeStart = nil
                                commit("Ausschnitt vergrößert")
                            }
                    )
                    .accessibilityHidden(true)
            }
            if tool == .bokeh, !showBefore, let rect = imageRect(in: size) {
                // Die Marke zeigt, wo die Schärfe liegt.
                Rectangle()
                    .strokeBorder(Palette.signalRed, lineWidth: 1.5)
                    .frame(width: 44, height: 44)
                    .position(
                        x: rect.minX + rect.width * CGFloat(shot.settings.focusX ?? 0.5),
                        y: rect.minY + rect.height * CGFloat(shot.settings.focusY ?? 0.5)
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            VStack {
                HStack {
                    TagLabel(text: showBefore ? "Original" : title(shot))
                    Spacer()
                }
                Spacer()
            }
            .padding(Spacing.s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // Gedrückt halten zeigt das Original, seitlich wischen wechselt die Aufnahme.
        .onLongPressGesture(minimumDuration: .infinity, perform: {}, onPressingChanged: { pressing in
            showBefore = pressing
        })
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 60, abs(dx) > abs(value.translation.height) * 1.5 else { return }
            step(dx < 0 ? 1 : -1)
        })
        .simultaneousGesture(SpatialTapGesture().onEnded { value in
            setFocus(at: value.location, size: size)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Aufnahme \(shot.frameNumber), \(library.profiles.film(shot.filmID).name)")
        .accessibilityHint("Gedrückt halten zeigt das Original. Seitlich wischen wechselt die Aufnahme.")
    }

    private func title(_ shot: ShotRecord) -> String {
        String(format: "%03d · ", shot.frameNumber) + library.profiles.film(shot.filmID).name
    }

    // MARK: - Werkbank

    /// Die Werkbank: oben Verlaufstasten und der Wert groß in der Mitte, darunter der Regler des gewählten
    /// Werkzeugs, unten die Werkzeuge als Kapseln wie in der Leiste. Was verändert ist, trägt Orange.
    private func bench(_ shot: ShotRecord) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.xs) {
                iconButton("arrow.uturn.backward", label: "Rückgängig", enabled: position > 0) { travel(-1) }
                iconButton("arrow.uturn.forward", label: "Wiederholen", enabled: position < history.count - 1) { travel(1) }
                Spacer()
                if AppModel.isPad, case .adjustment = tool {
                    iconButton(
                        stripsOn ? "rectangle.split.3x1.fill" : "rectangle.split.3x1",
                        label: "Teststreifen", enabled: true
                    ) {
                        app.camera.haptics.detent()
                        withAnimation(Motion.quick) { stripsOn.toggle() }
                    }
                }
                iconButton("arrow.counterclockwise", label: "Zurück zum Original", enabled: shot.settings != shot.settings.cleared) {
                    change { $0 = $0.cleared }
                    commit("Original")
                }
            }
            .padding(.horizontal, Spacing.m)
            .overlay { readout(shot) }
            .frame(height: 64)
            .padding(.top, Spacing.xs)

            ZStack {
            Group {
                switch tool {
                case .adjustment(let adjustment):
                    Ruler(
                        value: adjustment.value(in: shot.settings), range: adjustment.range,
                        step: adjustment.step, neutral: adjustment.neutralValue,
                        tint: adjustment.value(in: shot.settings) == adjustment.neutralValue ? Palette.signalRed : Palette.amber,
                        onChange: { value in
                            change { adjustment.set(value, in: &$0) }
                            app.camera.haptics.detent()
                        },
                        onEnd: {
                            if let current = self.shot {
                                commit(adjustment.title + " " + valueText(adjustment.value(in: current.settings), adjustment: adjustment))
                            }
                        }
                    )
                    .accessibilityLabel(adjustment.title)
                case .bokeh:
                    // Die Blende bestimmt, wie weit alles vor und hinter der Schärfeebene verschwimmt.
                    ChipPicker(
                        options: ApertureStop.all, title: { ExposureFormat.aperture($0.value) },
                        selection: ApertureStop(value: shot.settings.aperture ?? LensProfile.referenceAperture)
                    ) { stop in
                        change { $0.aperture = stop.value }
                        commit("Blende " + ExposureFormat.aperture(stop.value))
                    }
                    .padding(.horizontal, 20)
                case .frame:
                    frameControls(shot)
                        .padding(.horizontal, Spacing.xs)
                case .light:
                    ScrollView(.horizontal, showsIndicators: false) {
                        lightControls
                            .padding(.horizontal, 20)
                    }
                case .filter:
                    ChipPicker(options: ColorFilter.allCases, title: { $0.title }, selection: shot.settings.filter) { filter in
                        change { $0.filter = filter }
                        commit("Filter " + filter.title)
                    }
                    .padding(.horizontal, 20)
                case .history:
                    historyStrip
                case .recipes:
                    recipes(shot)
                }
            }
            .id(tool)
            .transition(.opacity.combined(with: .offset(y: 8)))
            }
            .frame(height: 60)

            toolStrip(shot)
                .padding(.top, Spacing.xxs)
                .padding(.bottom, Spacing.xs)
        }
        .animation(Motion.quick, value: tool)
        .background(theme.panel)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
    }

    /// Name und Wert des gewählten Werkzeugs in der Mitte. Ein veränderter Wert steht orange; Doppeltipp setzt ihn zurück.
    @ViewBuilder
    private func readout(_ shot: ShotRecord) -> some View {
        if case .adjustment(let adjustment) = tool {
            let value = adjustment.value(in: shot.settings)
            let changed = value != adjustment.neutralValue
            VStack(spacing: 3) {
                Text(adjustment.title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(theme.dim)
                Text(valueText(value, adjustment: adjustment))
                    .font(.system(size: 26, weight: .light).monospacedDigit())
                    .foregroundStyle(changed ? Palette.amber : theme.ink)
                    .contentTransition(.numericText())
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                change { adjustment.set(adjustment.neutralValue, in: &$0) }
                commit(adjustment.title + " zurück")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(adjustment.title) \(valueText(value, adjustment: adjustment))")
        } else {
            VStack(spacing: 4) {
                Text(tool.title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(theme.dim)
                Text(detail(for: shot))
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: 190)
            .accessibilityElement(children: .combine)
        }
    }

    /// Was zu einem Werkzeug ohne Regler in der Mitte steht.
    private func detail(for shot: ShotRecord) -> String {
        switch tool {
        case .bokeh: "Ins Bild tippen setzt die Schärfe"
        case .frame: shot.settings.reframe.map { String(format: "%.1f× · %+.1f°", $0.zoom, $0.rotation + Double($0.quarter) * 90) } ?? "Ziehen und mit zwei Fingern vergrößern"
        case .light: "Mit Stift oder Finger ins Bild malen"
        case .filter: shot.settings.filter.title
        case .history: "Stand \(position + 1) von \(history.count)"
        case .recipes: library.recipes.isEmpty ? "Noch kein Rezept" : "\(library.recipes.count) gesichert"
        case .adjustment: ""
        }
    }

    private func valueText(_ value: Double, adjustment: Adjustment) -> String {
        switch adjustment {
        case .grain, .halation, .saturation:
            String(format: "%.0f %%", value * 100)
        default:
            abs(value) < 0.005 ? "0.00" : String(format: "%+.2f", value)
        }
    }

    private func tools(for shot: ShotRecord) -> [Tool] {
        let mono = library.profiles.film(shot.filmID).isMonochrome
        var list = Adjustment.allCases.filter { $0.appliesToMonochrome || !mono }.map(Tool.adjustment)
        // Schärfentiefe gibt es nur für Aufnahmen mit Tiefenkarte; dann steht sie vorn.
        if shot.hasDepth { list.insert(.bokeh, at: 0) }
        list.append(.frame)
        // Gemaltes Licht gehört zum iPad: Es braucht Fläche und am besten den Stift.
        if AppModel.isPad { list.append(.light) }
        if mono { list.append(.filter) }
        list.append(.history)
        list.append(.recipes)
        return list
    }

    private func toolStrip(_ shot: ShotRecord) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tools(for: shot), id: \.self) { entry in
                        let selected = entry == tool
                        let changed = isChanged(entry, shot: shot)
                        Button {
                            app.camera.haptics.detent()
                            withAnimation(Motion.quick) {
                                tool = entry
                                reader.scrollTo(entry, anchor: .center)
                            }
                        } label: {
                            Text(entry.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(selected ? Palette.ivory : theme.dim)
                                .padding(.horizontal, 13)
                                .frame(height: 34)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Palette.signalRed)
                                            .matchedGeometryEffect(id: "tool", in: toolSpace)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    // Verändert: ein oranger Punkt, wie die von Hand gesetzten Werte im Sucher.
                                    Circle()
                                        .fill(changed ? (selected ? Palette.ivory : Palette.amber) : .clear)
                                        .frame(width: 5, height: 5)
                                        .offset(x: -5, y: 5)
                                }
                                .frame(height: Spacing.touch)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(entry)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityValue(changed ? "verändert" : "")
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(height: Spacing.touch)
    }

    private func isChanged(_ entry: Tool, shot: ShotRecord) -> Bool {
        switch entry {
        case .adjustment(let adjustment): adjustment.value(in: shot.settings) != adjustment.neutralValue
        case .bokeh: shot.settings.focusX != nil
        case .frame: shot.settings.reframe != nil
        case .light: shot.settings.light != nil
        case .filter: shot.settings.filter != .neutral
        case .history: position > 0
        case .recipes: false
        }
    }

    private func recipes(_ shot: ShotRecord) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                HStack(spacing: 0) {
                    TextField("Neues Rezept", text: $recipeName)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.ink)
                        .submitLabel(.done)
                        .frame(width: 130)
                        .padding(.leading, 14)
                    Button {
                        let name = recipeName
                        recipeName = ""
                        Task {
                            await library.saveRecipe(name: name, settings: shot.settings)
                            library.notice = "Rezept gesichert."
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .frame(width: Spacing.touch, height: 38)
                    }
                    .accessibilityLabel("Aktuelle Entwicklung als Rezept sichern")
                }
                .background(theme.fill)
                .clipShape(Capsule())

                ForEach(library.recipes) { recipe in
                    Button(recipe.name) {
                        change { $0 = $0.applying(recipe.settings) }
                        commit(recipe.name)
                    }
                    .font(Typography.control)
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(theme.fill)
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 20)
        }
    }

    /// Der Verlauf: jeder Stand dieser Sitzung als Marke. Antippen kehrt zu ihm zurück, ohne die späteren zu verwerfen.
    private var historyStrip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(history.indices, id: \.self) { index in
                        let selected = index == position
                        let passed = index <= position
                        Button {
                            jump(to: index)
                        } label: {
                            VStack(spacing: 7) {
                                HStack(spacing: 0) {
                                    Rectangle()
                                        .fill(index == 0 ? .clear : (passed ? theme.ink : theme.line))
                                        .frame(height: 1)
                                    Circle()
                                        .fill(selected ? Palette.signalRed : (passed ? theme.ink : theme.dim.opacity(0.5)))
                                        .frame(width: selected ? 9 : 6, height: selected ? 9 : 6)
                                    Rectangle()
                                        .fill(index == history.count - 1 ? .clear : (index < position ? theme.ink : theme.line))
                                        .frame(height: 1)
                                }
                                .frame(height: 10)
                                Text(labels.indices.contains(index) ? labels[index] : "")
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium).monospacedDigit())
                                    .foregroundStyle(selected ? theme.ink : theme.dim)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                            }
                            .frame(minWidth: 84, minHeight: Spacing.touch)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityLabel("Stand \(index + 1): \(labels.indices.contains(index) ? labels[index] : "")")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12)
            }
            .onAppear { reader.scrollTo(position, anchor: .center) }
            .onChange(of: position) { _, value in
                withAnimation(Motion.quick) { reader.scrollTo(value, anchor: .center) }
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.ink)
                .frame(width: 38, height: 38)
                .background(theme.fill)
                .clipShape(Circle())
                .frame(width: Spacing.touch, height: Spacing.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.28)
        .accessibilityLabel(label)
    }

    // MARK: - Ablauf

    private func open() async {
        let shots = library.shots
        let target = shots.first { $0.id == app.darkroomShotID } ?? shots.last
        guard let target else {
            shot = nil
            return
        }
        if target.id != shot?.id {
            image = nil
            session = nil
        }
        shot = target
        history = [target.settings]
        labels = ["Geöffnet"]
        position = 0
        if !tools(for: target).contains(tool) { tool = .adjustment(.exposure) }
        session = await app.developer?.makeSession(for: target, maxLongSide: 1600)
    }

    // MARK: - Ausschnitt

    private func setReframe(_ frame: Reframe) {
        change { $0.reframe = frame.isIdentity ? nil : frame }
    }

    /// Ausschnitt: Vierteldrehung, feine Drehung am Lineal, dazu zwei Vorschläge, die das Bild selbst liest.
    private func frameControls(_ shot: ShotRecord) -> some View {
        HStack(spacing: 0) {
            iconButton("rotate.right", label: "Um 90 Grad drehen", enabled: true) {
                setReframe((shot.settings.reframe ?? Reframe()).turned)
                app.camera.haptics.detent()
                commit("Gedreht")
            }
            rotationRuler(shot)
            iconButton("level", label: "Gerade ausrichten", enabled: !analysing) { straighten() }
            iconButton("crop", label: "Auf das Motiv zuschneiden", enabled: !analysing) { frameSubject() }
        }
        .opacity(analysing ? 0.6 : 1)
        .animation(Motion.fade, value: analysing)
    }

    /// Liest die Schieflage an Horizont und Kanten und dreht das Bild gerade.
    private func straighten() {
        guard let shot, let developer = app.developer else { return }
        analysing = true
        Task {
            let plain = await developer.analysisImage(for: shot)
            let tilt = await Task.detached(priority: .userInitiated) { plain.flatMap { FrameAnalyzer.tilt(of: $0.cgImage) } }.value
            analysing = false
            guard self.shot?.id == shot.id else { return }
            guard let tilt else {
                library.notice = "Keine klare Linie zum Ausrichten gefunden."
                return
            }
            var frame = self.shot?.settings.reframe ?? Reframe()
            let rotation = (tilt * 2).rounded() / 2
            guard rotation != frame.rotation else {
                library.notice = "Das Bild steht schon gerade."
                return
            }
            frame.rotation = rotation
            withAnimation(Motion.settle) { setReframe(frame.clamped) }
            app.camera.haptics.detent()
            commit(String(format: "Ausgerichtet %+.1f°", rotation))
        }
    }

    /// Sucht das Motiv und legt den Ausschnitt mit etwas Luft darum.
    private func frameSubject() {
        guard let shot, let developer = app.developer, let session else { return }
        let aspect = Double(session.width) / Double(max(session.height, 1))
        analysing = true
        Task {
            let plain = await developer.analysisImage(for: shot)
            let subject = await Task.detached(priority: .userInitiated) { plain.flatMap { FrameAnalyzer.subject(in: $0.cgImage) } }.value
            analysing = false
            guard self.shot?.id == shot.id else { return }
            let current = self.shot?.settings.reframe ?? Reframe()
            guard let subject, let frame = ReframeMath.framing(subject: subject, keeping: current, aspect: aspect) else {
                library.notice = subject == nil ? "Kein Motiv gefunden, auf das sich zuschneiden ließe." : "Das Motiv füllt das Bild bereits."
                return
            }
            withAnimation(Motion.settle) { setReframe(frame) }
            app.camera.haptics.detent()
            commit("Auf das Motiv zugeschnitten")
        }
    }

    /// Drehung am Lineal, in halben Grad.
    private func rotationRuler(_ shot: ShotRecord) -> some View {
        let rotation = shot.settings.reframe?.rotation ?? 0
        return Ruler(
            value: rotation, range: Reframe.rotationRange, step: 0.5, neutral: 0,
            tint: rotation == 0 ? Palette.signalRed : Palette.amber,
            onChange: { value in
                var frame = self.shot?.settings.reframe ?? Reframe()
                frame.rotation = value
                setReframe(frame.clamped)
                app.camera.haptics.detent()
            },
            onEnd: { commit(String(format: "Drehung %+.1f°", self.shot?.settings.reframe?.rotation ?? 0)) }
        )
        .accessibilityLabel("Drehung")
    }

    /// Abwedeln hellt auf, Nachbelichten dunkelt ab; dahinter die Breite des Pinsels.
    private var lightControls: some View {
        HStack(spacing: Spacing.m) {
            ChipPicker(options: LightMode.all, title: { $0.title }, selection: LightMode(burning: burning)) { mode in
                burning = mode.burning
            }
            ChipPicker(options: Brush.allCases, title: { $0.title }, selection: brush) { brush = $0 }
        }
    }

    // MARK: - iPad im Querformat

    /// Bild links, rechts die Seitenleiste mit allen Reglern auf einmal. Die Leiste lässt sich einklappen,
    /// dann gehört die ganze Fläche dem Bild.
    private func wideLayout(_ shot: ShotRecord) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Color.clear.frame(height: insets.top + MenuBar.height + Spacing.xs)
                picture(shot)
                    .padding(.bottom, insets.bottom)
            }
            if inspectorOpen {
                inspector(shot)
                    .frame(width: 348)
                    .transition(.move(edge: .trailing))
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(Motion.settle) { inspectorOpen.toggle() }
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(inspectorOpen ? theme.ink : Palette.ivory)
                    .frame(width: 36, height: 36)
                    .background(inspectorOpen ? theme.fill : Palette.carbon.opacity(0.62))
                    .clipShape(Circle())
                    .frame(width: Spacing.touch, height: Spacing.touch)
            }
            .buttonStyle(PressScale())
            .hoverEffect(.highlight)
            .padding(.top, insets.top)
            .padding(.trailing, Spacing.s)
            .accessibilityLabel(inspectorOpen ? "Seitenleiste ausblenden" : "Seitenleiste einblenden")
        }
    }

    private func inspector(_ shot: ShotRecord) -> some View {
        let mono = library.profiles.film(shot.filmID).isMonochrome
        return ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack(spacing: Spacing.xs) {
                    iconButton("arrow.uturn.backward", label: "Rückgängig", enabled: position > 0) { travel(-1) }
                    iconButton("arrow.uturn.forward", label: "Wiederholen", enabled: position < history.count - 1) { travel(1) }
                    Spacer()
                    iconButton("arrow.counterclockwise", label: "Zurück zum Original", enabled: shot.settings != shot.settings.cleared) {
                        change { $0 = $0.cleared }
                        commit("Original")
                    }
                }
                .padding(.trailing, Spacing.touch)

                HistogramView(bins: histogram)
                    .frame(height: 56)

                // Was eine Berührung im Bild tut.
                pictureToolPicker(shot)
                switch tool {
                case .frame:
                    frameControls(shot).frame(height: 56)
                case .light:
                    ScrollView(.horizontal, showsIndicators: false) { lightControls }
                case .bokeh:
                    ScrollView(.horizontal, showsIndicators: false) {
                        ChipPicker(
                            options: ApertureStop.all, title: { ExposureFormat.aperture($0.value) },
                            selection: ApertureStop(value: shot.settings.aperture ?? LensProfile.referenceAperture)
                        ) { stop in
                            change { $0.aperture = stop.value }
                            commit("Blende " + ExposureFormat.aperture(stop.value))
                        }
                    }
                default:
                    EmptyView()
                }

                sliderGroup("Ton", [.exposure, .push, .grade, .black, .shadows, .highlights], shot: shot)
                sliderGroup("Zeichnung", [.microcontrast, .grain, .halation, .vignette], shot: shot)
                if mono {
                    SectionLabel(text: "Filter")
                    ScrollView(.horizontal, showsIndicators: false) {
                        ChipPicker(options: ColorFilter.allCases, title: { $0.title }, selection: shot.settings.filter) { filter in
                            change { $0.filter = filter }
                            commit("Filter " + filter.title)
                        }
                    }
                } else {
                    sliderGroup("Farbe", [.temperature, .saturation], shot: shot)
                }
                SectionLabel(text: "Verlauf")
                historyStrip.frame(height: 56).padding(.horizontal, -12)
                SectionLabel(text: "Rezepte")
                recipes(shot).frame(height: 56).padding(.horizontal, -12)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.top, insets.top + Spacing.xs)
            .padding(.bottom, insets.bottom + Spacing.l)
        }
        .scrollIndicators(.hidden)
        .background(theme.panel)
    }

    /// Wählt, was eine Berührung im Bild tut: nichts (nur ansehen), Ausschnitt, Licht malen oder Schärfe setzen.
    private func pictureToolPicker(_ shot: ShotRecord) -> some View {
        var entries: [(Tool?, String)] = [(nil, "Ansehen"), (.frame, "Ausschnitt"), (.light, "Licht")]
        if shot.hasDepth { entries.append((.bokeh, "Bokeh")) }
        let isPictureTool = tool == .frame || tool == .light || tool == .bokeh
        return HStack(spacing: 2) {
            ForEach(entries, id: \.1) { entry in
                let selected = entry.0 == nil ? !isPictureTool : entry.0 == tool
                Button {
                    app.camera.haptics.detent()
                    withAnimation(Motion.quick) { tool = entry.0 ?? .adjustment(.exposure) }
                } label: {
                    Text(entry.1)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Palette.ivory : theme.dim)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(selected ? Palette.signalRed : Color.clear)
                        .clipShape(Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.fill)
        .clipShape(Capsule())
    }

    private func sliderGroup(_ title: String, _ adjustments: [Adjustment], shot: ShotRecord) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SectionLabel(text: title)
            ForEach(adjustments) { adjustment in
                sliderRow(adjustment, shot: shot)
            }
        }
    }

    /// Ein Regler der Seitenleiste. Orange, sobald er verändert ist; Doppeltipp setzt ihn zurück,
    /// das Streifensymbol zeigt ihn als Teststreifen im Bild.
    private func sliderRow(_ adjustment: Adjustment, shot: ShotRecord) -> some View {
        let value = adjustment.value(in: shot.settings)
        let changed = value != adjustment.neutralValue
        let striped = stripsOn && tool == .adjustment(adjustment)
        return VStack(spacing: 0) {
            HStack(spacing: Spacing.xs) {
                Text(adjustment.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.ink)
                Spacer()
                Button {
                    app.camera.haptics.detent()
                    withAnimation(Motion.quick) {
                        if striped {
                            stripsOn = false
                        } else {
                            tool = .adjustment(adjustment)
                            stripsOn = true
                        }
                    }
                } label: {
                    Image(systemName: striped ? "rectangle.split.3x1.fill" : "rectangle.split.3x1")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(striped ? Palette.signalRed : theme.dim)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("Teststreifen für \(adjustment.title)")
                Text(valueText(value, adjustment: adjustment))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(changed ? Palette.amber : theme.dim)
                    .frame(width: 58, alignment: .trailing)
                    .contentTransition(.numericText())
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { raw in
                        let snapped = (raw / adjustment.step).rounded() * adjustment.step
                        change { adjustment.set(snapped, in: &$0) }
                    }
                ),
                in: adjustment.range,
                onEditingChanged: { editing in
                    guard !editing, let current = self.shot else { return }
                    commit(adjustment.title + " " + valueText(adjustment.value(in: current.settings), adjustment: adjustment))
                }
            )
            .tint(changed ? Palette.amber : Palette.signalRed)
            .accessibilityLabel(adjustment.title)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            change { adjustment.set(adjustment.neutralValue, in: &$0) }
            commit(adjustment.title + " zurück")
        }
    }

    // MARK: - Gemaltes Licht

    /// Ein Stück eines Strichs. Der Druck des Stifts bestimmt, wie viel Licht ein Tupfer gibt oder nimmt.
    private func paint(from: CGPoint, to: CGPoint, pressure: Double, rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        var mask = draft ?? shot?.settings.light ?? LightMask()
        func unit(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x / rect.width, 0), 1), y: min(max(point.y / rect.height, 0), 1))
        }
        mask.stroke(from: unit(from), to: unit(to), radius: brush.rawValue, amount: (burning ? -1 : 1) * 0.05 * pressure)
        draft = mask
        // Die Vorschau folgt dem Strich, rechnet aber nicht bei jedem einzelnen Punkt neu.
        guard Date().timeIntervalSince(lastPaint) > 0.05 else { return }
        lastPaint = Date()
        change { $0.light = mask }
    }

    private func finishPainting() {
        guard let mask = draft else { return }
        draft = nil
        change { $0.light = mask.isNeutral ? nil : mask }
        commit(burning ? "Nachbelichtet" : "Abgewedelt")
    }

    // MARK: - Teststreifen

    /// Versatz der fünf Streifen, in Schritten des Reglers.
    private static let stripOffsets: [Double] = [-2, -1, 0, 1, 2]

    /// Abstand zweier Streifen: eine halbe Blende oder Gradation, sonst ein Zehntel des Regelbereichs.
    private func stripStep(_ adjustment: Adjustment) -> Double {
        switch adjustment {
        case .exposure, .push, .grade: 0.5
        default: (adjustment.range.upperBound - adjustment.range.lowerBound) / 10
        }
    }

    private func stripValue(_ adjustment: Adjustment, index: Int, settings: DevelopmentSettings) -> Double {
        let value = adjustment.value(in: settings) + Self.stripOffsets[index] * stripStep(adjustment)
        return min(max(value, adjustment.range.lowerBound), adjustment.range.upperBound)
    }

    private func renderStrips() async {
        guard stripsOn, case .adjustment(let adjustment) = tool, let shot, let session, session.shotID == shot.id,
              let developer = app.developer
        else {
            strips = []
            return
        }
        var images: [CGImage] = []
        for index in Self.stripOffsets.indices {
            var variant = shot
            adjustment.set(stripValue(adjustment, index: index, settings: shot.settings), in: &variant.settings)
            guard let image = await developer.render(session, shot: variant)?.cgImage, !Task.isCancelled else { return }
            images.append(image)
        }
        strips = images
    }

    /// Das Bild in fünf Streifen wie unter dem Vergrößerer. Ein Tipp auf einen Streifen übernimmt seinen Wert.
    private func stripView(_ adjustment: Adjustment, shot: ShotRecord, rect: CGRect) -> some View {
        let count = Self.stripOffsets.count
        let width = rect.width / CGFloat(count)
        return HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                let value = stripValue(adjustment, index: index, settings: shot.settings)
                Image(decorative: strips[index], scale: 1)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.width / 2 - width * (CGFloat(index) + 0.5))
                    .frame(width: width, height: rect.height)
                    .clipped()
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Color.black).frame(width: index == count - 1 ? 0 : 1.5)
                    }
                    .overlay(alignment: .bottom) {
                        Text(valueText(value, adjustment: adjustment))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Self.stripOffsets[index] == 0 ? Palette.amber : Palette.ivory)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Palette.carbon.opacity(0.62))
                            .clipShape(Capsule())
                            .padding(.bottom, Spacing.xs)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        app.camera.haptics.press()
                        change { adjustment.set(value, in: &$0) }
                        commit(adjustment.title + " " + valueText(value, adjustment: adjustment))
                        withAnimation(Motion.quick) { stripsOn = false }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(adjustment.title) \(valueText(value, adjustment: adjustment))")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    private func render() async {
        guard let shot, let session, session.shotID == shot.id, let developer = app.developer else { return }
        let result = await developer.render(session, shot: shot, before: showBefore)?.cgImage
        guard !Task.isCancelled, let result else { return }
        image = result
        if AppModel.isPad { histogram = Histogram.luminance(of: result) }
    }

    /// Ändert die Werte der gezeigten Aufnahme, ohne sie schon zu sichern.
    private func change(_ body: (inout DevelopmentSettings) -> Void) {
        guard var current = shot else { return }
        body(&current.settings)
        shot = current
    }

    /// Hält den Stand im Verlauf fest und sichert ihn. Spätere Stände nach einem Rückschritt werden dabei ersetzt.
    private func commit(_ label: String) {
        guard let shot, history.isEmpty || history[position] != shot.settings else { return }
        history = Array(history.prefix(position + 1)) + [shot.settings]
        labels = Array(labels.prefix(position + 1)) + [label]
        position = history.count - 1
        Task { await library.updateSettings(of: shot.id, to: shot.settings) }
    }

    private func travel(_ delta: Int) {
        jump(to: position + delta)
    }

    /// Kehrt zu einem Stand des Verlaufs zurück. Die späteren Stände bleiben erhalten, bis etwas Neues entsteht.
    private func jump(to target: Int) {
        guard history.indices.contains(target), target != position, var current = shot else { return }
        withAnimation(Motion.quick) { position = target }
        current.settings = history[target]
        shot = current
        app.camera.haptics.detent()
        Task { await library.updateSettings(of: current.id, to: current.settings) }
    }

    private func step(_ delta: Int) {
        let shots = library.shots
        guard !shots.isEmpty, let index = shots.firstIndex(where: { $0.id == shot?.id }) else { return }
        withAnimation(Motion.fade) {
            app.darkroomShotID = shots[(index + delta + shots.count) % shots.count].id
        }
    }
}

/// Ein Lineal als Regler: seitlich ziehen, der Wert unter der Marke gilt. Jede Teilung ist ein Schritt.
struct Ruler: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let neutral: Double
    /// Farbe der Marke in der Mitte; ohne Angabe die Schriftfarbe.
    var tint: Color?
    let onChange: (Double) -> Void
    let onEnd: () -> Void

    @Environment(\.theme) private var theme
    @State private var start: Double?
    private let spacing: CGFloat = 11

    var body: some View {
        Canvas { context, size in
            let centre = size.width / 2
            let current = Int((value / step).rounded())
            let reach = Int(size.width / spacing / 2) + 2
            for index in (current - reach)...(current + reach) {
                let tick = Double(index) * step
                guard tick >= range.lowerBound - step / 2, tick <= range.upperBound + step / 2 else { continue }
                let x = centre + CGFloat((tick - value) / step) * spacing
                let isNeutral = abs(tick - neutral) < step / 2
                let major = isNeutral || index % 5 == 0
                let height: CGFloat = isNeutral ? 24 : (major ? 16 : 8)
                let fade = 1 - min(abs(x - centre) / centre, 1) * 0.85
                let rect = CGRect(x: x - 0.5, y: size.height - 12 - height, width: 1, height: height)
                context.fill(Path(rect), with: .color((major ? theme.ink : theme.dim).opacity(fade)))
            }
            let marker = CGRect(x: centre - 1, y: size.height - 46, width: 2, height: 38)
            context.fill(Path(roundedRect: marker, cornerRadius: 1), with: .color(tint ?? theme.ink))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { gesture in
                let origin = start ?? value
                if start == nil { start = value }
                let raw = origin - Double(gesture.translation.width / spacing) * step
                let snapped = min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
                if abs(snapped - value) > step / 4 { onChange(snapped) }
            }
            .onEnded { _ in
                start = nil
                onEnd()
            })
        .accessibilityElement(children: .ignore)
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { direction in
            let next = value + (direction == .increment ? step : -step)
            onChange(min(max(next, range.lowerBound), range.upperBound))
            onEnd()
        }
    }
}

/// Eine Stufe der Blendenreihe, für die Auswahl im Darkroom.
struct ApertureStop: Hashable, Identifiable {
    let value: Double
    var id: Double { value }
    static let all = LensProfile.apertures.map(ApertureStop.init(value:))
}

/// Die Helligkeitsverteilung des Bilds, von dunkel links nach hell rechts.
struct HistogramView: View {
    let bins: [Double]
    @Environment(\.theme) private var theme

    var body: some View {
        Canvas { context, size in
            guard !bins.isEmpty else { return }
            let width = size.width / CGFloat(bins.count)
            for (index, value) in bins.enumerated() {
                let height = max(CGFloat(value) * size.height, 0.5)
                let bar = CGRect(x: CGFloat(index) * width, y: size.height - height, width: max(width - 1, 0.5), height: height)
                context.fill(Path(bar), with: .color(theme.ink.opacity(0.55)))
            }
        }
        .background(theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("Helligkeitsverteilung")
    }
}
