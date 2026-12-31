import SwiftUI

/// Das Filmmenü. Fährt als schmale Spalte von rechts herein; der größte Teil des Bilds bleibt frei,
/// und der gewählte Film ist dort sofort zu sehen. Jede Zeile zeigt den Tonwertkeil des Films,
/// gerechnet mit derselben Kurve wie das Bild.
struct FilmDrawer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets
    @State private var drag: CGFloat = 0

    private var library: Library { app.library }
    private let width: CGFloat = 232

    var body: some View {
        let open = app.filmDrawerOpen
        ZStack(alignment: .trailing) {
            Color.black
                .opacity(open ? 0.2 * (1 - drag / width) : 0)
                .allowsHitTesting(open)
                .onTapGesture(perform: close)

            panel
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background(theme.panel)
                .overlay(alignment: .leading) {
                    Rectangle().fill(theme.line).frame(width: 1)
                }
                .offset(x: open ? drag : width + 2)
                .gesture(dismissDrag)
                .accessibilityHidden(!open)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.settle, value: open)
    }

    private func close() {
        withAnimation(Motion.settle) {
            app.filmDrawerOpen = false
            drag = 0
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = max(0, value.translation.width)
            }
            .onEnded { value in
                if value.predictedEndTranslation.width > width * 0.4 {
                    close()
                } else {
                    withAnimation(Motion.settle) { drag = 0 }
                }
            }
    }

    // MARK: - Inhalt

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Film")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.dim)
                        .frame(width: Spacing.touch, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Filmmenü schließen")
            }
            .padding(.leading, 18)
            .padding(.trailing, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Schwarz-Weiß", films: library.profiles.films.filter(\.isMonochrome), offset: 0)
                    section("Farbe", films: library.profiles.films.filter { !$0.isMonochrome }, offset: 6)

                    if library.film.isMonochrome {
                        header("Filter")
                        FilterRow(selection: library.filter) { library.selectFilter($0) }
                            .padding(.horizontal, 18)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, insets.bottom + 20)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, insets.top)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(Typography.label)
            .foregroundStyle(theme.dim)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .padding(.horizontal, 18)
    }

    private func section(_ title: String, films: [FilmProfile], offset: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(title)
            ForEach(Array(films.enumerated()), id: \.element.id) { index, film in
                FilmRow(film: film, selected: library.film.id == film.id, order: offset + index, visible: app.filmDrawerOpen) {
                    withAnimation(Motion.quick) { library.selectFilm(film.id) }
                    app.camera.haptics.detent()
                    app.camera.applyExposure()
                }
            }
        }
    }
}

/// Eine Zeile des Filmmenüs in der üblichen Zeilenhöhe von iOS. Fährt beim Öffnen gestaffelt ein.
private struct FilmRow: View {
    let film: FilmProfile
    let selected: Bool
    let order: Int
    let visible: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Capsule()
                    .fill(Palette.brass)
                    .frame(width: 3, height: selected ? 22 : 0)
                    .frame(width: 18, height: 22, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(film.name)
                            .font(.system(size: 15, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? theme.ink : theme.ink.opacity(0.8))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(film.iso)")
                            .font(.system(size: 12, weight: .regular).monospacedDigit())
                            .foregroundStyle(theme.dim)
                    }
                    FilmWedge(film: film, steps: 13)
                        .frame(height: 3)
                        .clipShape(Capsule())
                        .opacity(selected ? 1 : 0.7)
                }
                .padding(.trailing, 18)
            }
            .frame(height: Spacing.touch)
            .background(selected ? theme.fill : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .opacity(visible ? 1 : 0)
        .offset(x: visible ? 0 : 18)
        .animation(Motion.settle.delay(visible ? 0.03 + Double(order) * 0.018 : 0), value: visible)
        .accessibilityLabel("\(film.name), Nennwert ISO \(film.iso)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Farbfilter als sechs Punkte in der Farbe des Filters.
private struct FilterRow: View {
    let selection: ColorFilter
    let select: (ColorFilter) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ColorFilter.allCases) { filter in
                let selected = filter == selection
                Button {
                    withAnimation(Motion.quick) { select(filter) }
                } label: {
                    Circle()
                        .fill(Self.color(filter))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(theme.line))
                        .padding(5)
                        .overlay(Circle().strokeBorder(selected ? theme.ink : .clear, lineWidth: 1.5))
                        .frame(maxWidth: .infinity, minHeight: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Filter \(filter.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Die Farbe des Glasfilters, aus seinen Kanalgewichten.
    static func color(_ filter: ColorFilter) -> Color {
        let weights = filter.weights
        let peak = max(weights.max() ?? 1, 0.001)
        return filter == .neutral
            ? Color(hex: 0xA6A7A2)
            : Color(.sRGB, red: weights[0] / peak, green: weights[1] / peak, blue: weights[2] / peak, opacity: 1)
    }
}

/// Tonwertkeil eines Films: von tiefem Schatten bis Spitzlicht, je Farbkanal durch die Kurve des Films gerechnet.
/// Zeigt auf einen Blick Kontrast, Schwarzpunkt und Farbstich.
struct FilmWedge: View {
    let film: FilmProfile
    var steps = 15

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(steps)
            for step in 0..<steps {
                let rect = CGRect(x: CGFloat(step) * width, y: 0, width: width + 0.5, height: size.height)
                context.fill(Path(rect), with: .color(Self.color(film: film, position: Double(step) / Double(steps - 1))))
            }
        }
        .accessibilityHidden(true)
    }

    /// Farbe des Keils an der Stelle `position` (0 = Schatten, 1 = Lichter).
    static func color(film: FilmProfile, position: Double) -> Color {
        let logExposure = -2.1 + 3.0 * position
        func channel(_ index: Int) -> Double {
            let use = film.isMonochrome ? 1 : index
            return FilmMath.tone(
                logExposure + film.channelOffset[use], contrast: film.contrast[use], toe: film.toe,
                shoulder: film.shoulder, black: film.blackPoint, white: film.whitePoint
            )
        }
        var rgb = [channel(0), channel(1), channel(2)]
        let luma = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        let shadow = 1 - min(max(luma / 0.5, 0), 1)
        let highlight = min(max((luma - 0.5) / 0.5, 0), 1)
        for index in 0..<3 {
            // Die Tönung ist im Bild fein; im Keil wird sie verstärkt, damit der Charakter sichtbar wird.
            rgb[index] += 3 * (film.shadowTint[index] * shadow + film.highlightTint[index] * highlight)
            rgb[index] = min(max(rgb[index], 0), 1)
        }
        return Color(.sRGB, red: rgb[0], green: rgb[1], blue: rgb[2], opacity: 1)
    }
}
