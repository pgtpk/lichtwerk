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

    private var library: Library { app.library }

    /// Was unter dem Bild eingestellt wird.
    private enum Tool: Hashable {
        case adjustment(Adjustment)
        case bokeh
        case filter
        case history
        case recipes

        var title: String {
            switch self {
            case .adjustment(let adjustment): adjustment.title
            case .bokeh: "Bokeh"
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
        VStack(spacing: 0) {
            Color.clear.frame(height: insets.top + MenuBar.height + Spacing.xs)
            if let shot {
                picture(shot)
                bench(shot)
                    .padding(.bottom, insets.bottom)
            } else {
                Text("Noch keine Aufnahme.")
                    .font(Typography.value)
                    .foregroundStyle(theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.body)
        .task(id: app.darkroomShotID) { await open() }
        .task(id: RenderKey(shot: shot?.id, session: session?.shotID, settings: shot?.settings, before: showBefore)) {
            await render()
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
                switch tool {            Group {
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
                        let kept = shot.settings
                        change {
                            $0 = recipe.settings
                            $0.aperture = kept.aperture
                            $0.focusX = kept.focusX
                            $0.focusY = kept.focusY
                        }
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

    private func render() async {
        guard let shot, let session, session.shotID == shot.id, let developer = app.developer else { return }
        let result = await developer.render(session, shot: shot, before: showBefore)?.cgImage
        guard !Task.isCancelled, let result else { return }
        image = result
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
