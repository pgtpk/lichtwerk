import SwiftUI

@main
struct Form35App: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
        }
    }
}

/// Ränder des Geräts (Dynamic Island, Home-Anzeige). Alle Bildschirme füllen die ganze Fläche
/// und halten diese Ränder selbst frei.
private struct SafeInsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
}

extension EnvironmentValues {
    var safeInsets: EdgeInsets {
        get { self[SafeInsetsKey.self] }
        set { self[SafeInsetsKey.self] = newValue }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("form35.body") private var bodyRaw = Theme.Kind.black.rawValue
    @State private var coverVisible = true
    @State private var windowInsets = EdgeInsets()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let kind = Theme.Kind(rawValue: bodyRaw) ?? .black
        let theme = kind.theme
        GeometryReader { proxy in
            // Zwei Quellen für die Ränder; die größere gilt. So bleibt die Leiste auch dann frei,
            // wenn eine der beiden beim ersten Aufbau noch null meldet.
            let insets = EdgeInsets(
                top: max(proxy.safeAreaInsets.top, windowInsets.top),
                leading: 0,
                bottom: max(proxy.safeAreaInsets.bottom, windowInsets.bottom),
                trailing: 0
            )
            ZStack(alignment: .top) {
                theme.body

                // Die Kamera bleibt eingehängt, damit der Sucher beim Zurückkehren sofort steht.
                ViewfinderScreen(bodyKind: Binding(get: { kind }, set: { bodyRaw = $0.rawValue }))
                    .opacity(app.tab == .camera ? 1 : 0)
                    .allowsHitTesting(app.tab == .camera)

                Group {
                    switch app.tab {
                    case .camera: EmptyView()
                    case .darkroom: DarkroomScreen()
                    case .archive: ArchiveScreen()
                    }
                }
                .transition(.opacity)

                // Die Leiste liegt über allem außer Filmmenü und Startseite; nichts darf sie verdecken.
                MenuBar()
                    .padding(.top, insets.top)
                    .opacity(app.chromeHidden ? 0 : 1)
                    .allowsHitTesting(!app.chromeHidden)
                    .zIndex(2)

                FilmDrawer()
                    .zIndex(3)

                if let notice = app.notice {
                    NoticeView(text: notice)
                        .padding(.horizontal, 20)
                        .padding(.bottom, insets.bottom + 216)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity.combined(with: .offset(y: 10)))
                        .zIndex(4)
                        .task(id: notice) {
                            try? await Task.sleep(for: .seconds(3.2))
                            withAnimation(Motion.fade) { app.clearNotice() }
                        }
                }

                if coverVisible {
                    CoverView {
                        withAnimation(Motion.settle) { coverVisible = false }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
                    .zIndex(5)
                }
            }
            .environment(\.safeInsets, insets)
        }
        .ignoresSafeArea()
        .environment(\.theme, theme)
        .animation(Motion.fade, value: app.notice)
        .animation(Motion.fade, value: app.chromeHidden)
        .animation(Motion.settle, value: app.tab)
        .statusBarHidden(true)
        .onAppear(perform: readWindowInsets)
        .task {
            guard !AppModel.isRunningTests else {
                coverVisible = false
                return
            }
            readWindowInsets()
            await app.library.load()
            await app.camera.start()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                readWindowInsets()
                if !AppModel.isRunningTests { Task { await app.camera.start() } }
            case .background:
                app.camera.suspend()
            default:
                break
            }
        }
    }

    private func readWindowInsets() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        guard let window else { return }
        let insets = window.safeAreaInsets
        windowInsets = EdgeInsets(top: insets.top, leading: 0, bottom: insets.bottom, trailing: 0)
    }
}

/// Die Leiste: drei Bereiche mit gleitender Markierung, rechts der eingelegte Film als Taste für das Filmmenü.
/// Sie trägt ihren eigenen Hintergrund und bleibt deshalb über jedem Bild lesbar.
struct MenuBar: View {
    static let height: CGFloat = 44

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var marker

    /// Über Bildern gilt helle Schrift auf dunklem Grund, sonst die Farben des Gehäuses.
    private var overImage: Bool { app.tab != .darkroom && !(app.tab == .archive && app.archiveGrid) }

    var body: some View {
        let ink = overImage ? Palette.ivory : theme.ink
        let dim = overImage ? Palette.ivory.opacity(0.62) : theme.dim
        let plate = overImage ? Palette.carbon.opacity(0.62) : theme.fill
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(AppModel.Tab.allCases) { tab in
                    let selected = tab == app.tab
                    Button {
                        withAnimation(Motion.settle) { app.show(tab) }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected ? ink : dim)
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(ink.opacity(0.14))
                                        .matchedGeometryEffect(id: "marker", in: marker)
                                }
                            }
                            .frame(height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 3)
            .background(plate)
            .clipShape(Capsule())

            Spacer(minLength: 0)

            Button {
                withAnimation(Motion.settle) { app.filmDrawerOpen = true }
            } label: {
                HStack(spacing: 6) {
                    Text(app.library.film.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Palette.brass)
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(plate)
                .clipShape(Capsule())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Film: \(app.library.film.name)")
            .accessibilityHint("Öffnet das Filmmenü")
        }
        .padding(.horizontal, 12)
        .frame(height: MenuBar.height)
    }
}

struct NoticeView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.carbon)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.paper)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
