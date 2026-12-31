import SwiftUI

/// Darkroom: nichtdestruktive Entwicklung einer Aufnahme. Jede Änderung ist ein Parameter;
/// das Original bleibt unberührt, und dieselben Werte ergeben wieder dasselbe Bild.
struct DarkroomScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    @State private var shot: ShotRecord?
    @State private var session: Developer.Session?
    @State private var image: CGImage?
    @State private var history: [DevelopmentSettings] = []
    @State private var position = 0
    @State private var showBefore = false
    @State private var recipeName = ""

    private var library: Library { app.library }

    private struct RenderKey: Hashable {
        var shot: UUID?
        var session: UUID?
        var settings: DevelopmentSettings?
        var before: Bool
    }

    var body: some View {
        VStack(spacing: 0) {
            if let shot {
                preview(shot)
                toolbar
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Adjustment.allCases.filter { $0.appliesToMonochrome || !library.profiles.film(shot.filmID).isMonochrome }) { adjustment in
                            row(adjustment, shot: shot)
                        }
                        if library.profiles.film(shot.filmID).isMonochrome {
                            SectionLabel(text: "Monochrome filter").padding(.top, 8)
                            ChipPicker(options: ColorFilter.allCases, title: { $0.title }, selection: shot.settings.filter) { filter in
                                change { $0.filter = filter }
                                commit()
                            }
                        }
                        recipes(shot)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 44)
                }
                .scrollIndicators(.hidden)
            } else {
                Text("Noch keine entwickelte Aufnahme.")
                    .font(Typography.value)
                    .foregroundStyle(theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: app.darkroomShotID) { await open() }
        .task(id: RenderKey(shot: shot?.id, session: session?.shotID, settings: shot?.settings, before: showBefore)) {
            await render()
        }
    }

    // MARK: - Bild und Leiste

    private func preview(_ shot: ShotRecord) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            TagLabel(text: title(shot))
                .padding(Spacing.s)
        }
        .frame(height: 320)
    }

    private func title(_ shot: ShotRecord) -> String {
        let roll = library.roll(for: shot)
        return String(format: "%03d · %02d · ", roll?.number ?? 0, shot.frameNumber) + library.profiles.film(shot.filmID).name
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            barButton("‹", label: "Vorherige Aufnahme") { step(-1) }
            barButton("Undo", enabled: position > 0) { travel(-1) }
            barButton("Redo", enabled: position < history.count - 1) { travel(1) }
            Text("Vorher")
                .font(Typography.control)
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(showBefore ? theme.fill : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !showBefore { showBefore = true } }
                    .onEnded { _ in showBefore = false })
                .accessibilityLabel("Vorher. Gedrückt halten zeigt das Original.")
                .accessibilityAddTraits(.isButton)
            barButton("Reset") {
                change { $0 = DevelopmentSettings(filter: $0.filter) }
                commit()
            }
            barButton("›", label: "Nächste Aufnahme") { step(1) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func barButton(_ title: String, label: String? = nil, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typography.control)
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label ?? title)
    }

    // MARK: - Regler

    private func row(_ adjustment: Adjustment, shot: ShotRecord) -> some View {
        let value = adjustment.value(in: shot.settings)
        return VStack(spacing: 0) {
            HStack {
                Text(adjustment.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.ink)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(Typography.tag)
                    .foregroundStyle(theme.dim)
            }
            HStack(spacing: 10) {
                Slider(
                    value: Binding(get: { value }, set: { new in change { adjustment.set(new, in: &$0) } }),
                    in: adjustment.range, step: adjustment.step,
                    onEditingChanged: { editing in if !editing { commit() } }
                )
                .tint(theme.ink)
                .accessibilityLabel(adjustment.title)
                Button {
                    change { adjustment.set(adjustment.neutralValue, in: &$0) }
                    commit()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(width: 40, height: 40)
                        .background(theme.fill)
                        .clipShape(Circle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("\(adjustment.title) zurücksetzen")
            }
        }
    }

    private func recipes(_ shot: ShotRecord) -> some View {
        VStack(spacing: 10) {
            SectionLabel(text: "Rezepte").padding(.top, 12)
            HStack(spacing: 8) {
                TextField("Name des Rezepts", text: $recipeName)
                    .font(.system(size: 14))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button("Sichern") {
                    let name = recipeName
                    recipeName = ""
                    Task {
                        await library.saveRecipe(name: name, settings: shot.settings)
                        library.notice = "Rezept gesichert."
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.body)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background(theme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if !library.recipes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.xs) {
                        ForEach(library.recipes) { recipe in
                            Button(recipe.name) {
                                change { $0 = recipe.settings }
                                commit()
                            }
                            .font(Typography.control)
                            .foregroundStyle(theme.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background(theme.fill)
                            .clipShape(Capsule())
                        }
                    }
                }
            }
            WideButton(title: "Auf ganze Rolle übertragen", prominent: false) {
                Task {
                    let count = await library.apply(shot.settings, toRollOf: shot)
                    library.notice = "Auf \(count) Aufnahmen übertragen. Die Originale bleiben unverändert."
                }
            }
        }
    }

    // MARK: - Ablauf

    private func open() async {
        let shots = library.developedShots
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
        position = 0
        session = await app.developer?.makeSession(for: target, maxLongSide: 1400)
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

    /// Hält den Stand in der Rückgängig-Liste fest und sichert ihn.
    private func commit() {
        guard let shot, history.isEmpty || history[position] != shot.settings else { return }
        history = Array(history.prefix(position + 1)) + [shot.settings]
        position = history.count - 1
        Task { await library.update(shot) }
    }

    private func travel(_ delta: Int) {
        let target = position + delta
        guard history.indices.contains(target), var current = shot else { return }
        position = target
        current.settings = history[target]
        shot = current
        Task { await library.update(current) }
    }

    private func step(_ delta: Int) {
        let shots = library.developedShots
        guard !shots.isEmpty, let index = shots.firstIndex(where: { $0.id == shot?.id }) else { return }
        app.darkroomShotID = shots[(index + delta + shots.count) % shots.count].id
    }
}
