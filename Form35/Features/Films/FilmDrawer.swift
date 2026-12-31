import SwiftUI

/// Das Filmmenü. Fährt von rechts herein und lässt links einen Streifen des Bilds frei,
/// in dem der gewählte Film sofort zu sehen ist. Jeder Film zeigt seinen Tonwertkeil und seine Kurve,
/// beide aus derselben Rechnung wie das Bild.
struct FilmDrawer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets
    @State private var drag: CGFloat = 0

    private var library: Library { app.library }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width * 0.8, 340)
            let open = app.filmDrawerOpen
            ZStack(alignment: .trailing) {
                Color.black
                    .opacity(open ? 0.28 * (1 - drag / width) : 0)
                    .allowsHitTesting(open)
                    .onTapGesture(perform: close)

                panel
                    .frame(width: width)
                    .background(theme.panel)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(theme.line).frame(width: 1)
                    }
                    .offset(x: open ? drag : width + 2)
                    .gesture(dismissDrag(width: width))
                    .accessibilityHidden(!open)
            }
            .animation(Motion.settle, value: open)
        }
    }

    private func close() {
        withAnimation(Motion.settle) {
            app.filmDrawerOpen = false
            drag = 0
        }
    }

    private func dismissDrag(width: CGFloat) -> some Gesture {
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
        let film = library.film
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Film")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.dim)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .frame(width: Spacing.touch, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Filmmenü schließen")
            }
            .padding(.leading, 24)
            .padding(.trailing, 8)

            hero(film)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)

            Rectangle().fill(theme.line).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Schwarz-Weiß", films: library.profiles.films.filter(\.isMonochrome), offset: 0)
                    section("Farbe", films: library.profiles.films.filter { !$0.isMonochrome }, offset: 6)

                    if film.isMonochrome {
                        Text("Filter")
                            .font(Typography.label)
                            .foregroundStyle(theme.dim)
                            .padding(.top, 22)
                            .padding(.bottom, 8)
                            .padding(.horizontal, 24)
                        ChipPicker(options: ColorFilter.allCases, title: { $0.title }, selection: library.filter) {
                            library.selectFilter($0)
                        }
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                    }
                }
                .padding(.bottom, insets.bottom + 24)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, insets.top + 4)
    }

    /// Der eingelegte Film groß: Name, Nennwert, Keil, Kurve.
    private func hero(_ film: FilmProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                Text(film.name)
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                Spacer(minLength: 8)
                Text("\(film.iso)")
                    .font(.system(size: 30, weight: .light).monospacedDigit())
                    .foregroundStyle(theme.dim)
                    .contentTransition(.numericText())
            }
            ToneCurve(film: film)
                .stroke(theme.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(height: 84)
                .background(alignment: .bottom) {
                    Rectangle().fill(theme.line).frame(height: 1)
                }
            FilmWedge(film: film, steps: 21)
                .frame(height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .animation(Motion.settle, value: film.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Eingelegt: \(film.name), Nennwert ISO \(film.iso)")
    }

    private func section(_ title: String, films: [FilmProfile], offset: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
                .padding(.top, 20)
                .padding(.bottom, 6)
                .padding(.horizontal, 24)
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

/// Eine Zeile des Filmmenüs. Fährt beim Öffnen gestaffelt ein.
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
                    .frame(width: 3, height: selected ? 34 : 0)
                    .frame(width: 24, height: 34, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(film.name)
                            .font(.system(size: 17, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? theme.ink : theme.ink.opacity(0.82))
                        Spacer(minLength: 8)
                        Text("\(film.iso)")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.dim)
                    }
                    FilmWedge(film: film, steps: 15)
                        .frame(height: 7)
                        .clipShape(Capsule())
                        .opacity(selected ? 1 : 0.8)
                }
                .padding(.trailing, 24)
            }
            .frame(height: 60)
            .background(selected ? theme.fill : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .opacity(visible ? 1 : 0)
        .offset(x: visible ? 0 : 24)
        .animation(Motion.settle.delay(visible ? 0.04 + Double(order) * 0.022 : 0), value: visible)
        .accessibilityLabel("\(film.name), Nennwert ISO \(film.iso)")
        .accessibilityAddTraits(selected ? .isSelected : [])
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

/// Die Tonwertkurve eines Films: log-Belichtung nach rechts, Ausgabe nach oben. Gezeichnet mit derselben Formel wie der Shader.
struct ToneCurve: Shape {
    let film: FilmProfile

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 48
        for step in 0...steps {
            let logExposure = -2 + 3 * Double(step) / Double(steps)
            let value = FilmMath.tone(
                logExposure + film.channelOffset[1], contrast: film.contrast[1], toe: film.toe,
                shoulder: film.shoulder, black: film.blackPoint, white: film.whitePoint
            )
            let point = CGPoint(
                x: rect.minX + rect.width * CGFloat(step) / CGFloat(steps),
                y: rect.maxY - rect.height * CGFloat(min(max(value, 0), 1))
            )
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
