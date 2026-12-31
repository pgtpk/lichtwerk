import SwiftUI

/// Films: Aufnahmemodus und Rolle, Filmprofile mit ihrer Kurve, Farbfilter, Objektive.
struct FilmsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var library: Library { app.library }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                rollSection

                VStack(spacing: 6) {
                    SectionLabel(text: "Schwarz-Weiß")
                    ForEach(library.profiles.films.filter(\.isMonochrome)) { filmRow($0) }
                }
                VStack(spacing: 6) {
                    SectionLabel(text: "Farbe")
                    ForEach(library.profiles.films.filter { !$0.isMonochrome }) { filmRow($0) }
                }

                if library.film.isMonochrome {
                    VStack(spacing: 8) {
                        SectionLabel(text: "Farbfilter")
                        ChipPicker(options: ColorFilter.allCases, title: { $0.title }, selection: library.filter) {
                            library.selectFilter($0)
                        }
                    }
                }

                VStack(spacing: 6) {
                    SectionLabel(text: "Objektiv")
                    ForEach(library.profiles.lenses) { lensRow($0) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Rolle

    @ViewBuilder
    private var rollSection: some View {
        VStack(spacing: 12) {
            Segmented(
                options: RollMode.allCases, title: { $0.title },
                selection: Binding(get: { library.activeRoll?.mode ?? library.pendingMode }, set: { mode in
                    if library.activeRoll != nil {
                        library.notice = "Es ist ein Film eingelegt. Erst zurückspulen und entwickeln."
                    } else {
                        library.pendingMode = mode
                    }
                })
            )

            if let roll = library.activeRoll {
                let exposed = library.exposedCount(roll)
                Text("\(library.film.name) · \(RollLogic.counterText(roll, exposed: exposed))")
                    .font(Typography.value)
                    .foregroundStyle(theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                WideButton(title: "Zurückspulen und entwickeln") {
                    Task { await library.develop(roll) }
                }
                .disabled(exposed == 0)
                .opacity(exposed == 0 ? 0.35 : 1)
            } else if library.pendingMode != .digital {
                Segmented(
                    options: RollLength.allCases, title: { "\($0.rawValue)" },
                    selection: Binding(
                        get: { RollLength(rawValue: library.pendingLength) ?? .l36 },
                        set: { library.pendingLength = $0.rawValue }
                    )
                )
                WideButton(title: "\(library.film.name) einlegen") {
                    Task { await library.loadFilm() }
                }
            }
        }
    }

    // MARK: - Zeilen

    private func filmRow(_ film: FilmProfile) -> some View {
        let selected = library.film.id == film.id
        return Button {
            withAnimation(Motion.quick) { library.selectFilm(film.id) }
        } label: {
            HStack(spacing: 14) {
                marker(selected)
                Text(film.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Spacer()
                ToneCurve(film: film)
                    .stroke(selected ? theme.ink : theme.dim, lineWidth: 1.2)
                    .frame(width: 72, height: 36)
            }
            .padding(.trailing, 12)
            .frame(minHeight: 52)
            .background(selected ? theme.fill : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(film.name), Nennwert ISO \(film.iso)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func lensRow(_ lens: LensProfile) -> some View {
        let selected = library.lens.id == lens.id
        return Button {
            withAnimation(Motion.quick) { library.selectLens(lens.id) }
        } label: {
            HStack(spacing: 14) {
                marker(selected)
                Text(lens.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Spacer()
            }
            .frame(minHeight: 52)
            .background(selected ? theme.fill : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func marker(_ selected: Bool) -> some View {
        Capsule()
            .fill(Palette.brass)
            .frame(width: 3, height: selected ? 30 : 0)
            .frame(width: 3, height: 30)
    }
}

/// Längen einer Filmrolle.
enum RollLength: Int, CaseIterable, Identifiable, Sendable {
    case l12 = 12, l24 = 24, l36 = 36
    var id: Int { rawValue }
}

/// Die Tonwertkurve eines Films: log-Belichtung nach rechts, Ausgabe nach oben. Gezeichnet mit derselben Formel wie der Shader.
struct ToneCurve: Shape {
    let film: FilmProfile

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 36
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
