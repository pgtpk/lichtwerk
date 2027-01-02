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
                if !AppModel.isPad {
                    ViewfinderScreen(bodyKind: Binding(get: { kind }, set: { bodyRaw = $0.rawValue }))
                        .opacity(app.tab == .camera ? 1 : 0)
                        .allowsHitTesting(app.tab == .camera)
                }

                Group {
                    switch app.tab {
                    case .camera: EmptyView()
                    case .darkroom: DarkroomScreen()
                    case .archive: ArchiveScreen()
                    case .canvas: CanvasScreen()
                    case .live: LiveScreen()
                    }
                }
                // Darkroom und Archiv legen sich weich über den Sucher und sinken beim Verlassen leicht zurück.
                .transition(.opacity.combined(with: .scale(scale: 0.97)))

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
            await app.prepareStorage()
            await app.library.load()
            app.publishPreviews()
            app.tagPending()
            if !AppModel.isPad { await app.camera.start() }
            app.applyLivePreference()
        }
        .alert("iPad verbinden?", isPresented: Binding(get: { invitation != nil }, set: { if !$0 { app.liveHost?.answer(false) } })) {
            Button("Verbinden") { app.liveHost?.answer(true) }
            Button("Ablehnen", role: .cancel) { app.liveHost?.answer(false) }
        } message: {
            Text("„\(invitation ?? "")“ möchte das Livebild dieser Kamera zeigen und auslösen.")
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                readWindowInsets()
                if !AppModel.isRunningTests {
                    if !AppModel.isPad { Task { await app.camera.start() } }
                    app.applyLivePreference()
                    Task {
                        await app.library.refresh()
                        app.publishPreviews()
                    }
                }
            case .background:
                app.camera.suspend()
                // Im Hintergrund gibt es kein Livebild. Die Leitung ruht; das Studio verbindet sich danach von selbst.
                app.liveHost?.suspend()
            default:
                break
            }
        }
    }

    /// Name des iPads, das sich gerade verbinden möchte.
    private var invitation: String? {
        if case .asking(let name) = app.liveHost?.state { return name }
        return nil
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

/// Die Leiste: Der gewählte Bereich steht ausgeschrieben auf rotem Grund, die anderen sind kleine Formen.
/// Tippen oder seitlich über die Leiste wischen wechselt; dabei wächst die eine Form zum Wort und die andere
/// zieht sich zurück. Der Pfeil für das Filmmenü gehört nur zur Kamera.
struct MenuBar: View {
    static let height: CGFloat = 44

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    /// Über Bildern gilt helle Schrift auf dunklem Grund, sonst die Farben des Gehäuses.
    private var overImage: Bool { app.tab != .darkroom && app.tab != .canvas && app.tab != .live && !(app.tab == .archive && app.archiveGrid) }

    var body: some View {
        let dim = overImage ? Palette.ivory.opacity(0.62) : theme.dim
        let plate = overImage ? Palette.carbon.opacity(0.62) : theme.fill
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(app.tabs) { tab in
                    let selected = tab == app.tab
                    Button {
                        withAnimation(Motion.settle) { app.show(tab) }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.ivory)
                            .lineLimit(1)
                            .fixedSize()
                            .opacity(selected ? 1 : 0)
                            .padding(.horizontal, selected ? 12 : 0)
                            .frame(width: selected ? nil : 14, height: selected ? 30 : 6)
                            .background(selected ? Palette.signalRed : dim)
                            .clipShape(Capsule())
                            .frame(minWidth: 30)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 3)
            .background(plate)
            .clipShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 14).onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > 28, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                    step(dx > 0 ? 1 : -1)
                }
            )

            Spacer(minLength: 0)

            if app.tab == .camera {
                Button {
                    withAnimation(Motion.settle) { app.filmDrawerOpen = true }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Palette.signalRed)
                        .frame(width: 36, height: 36)
                        .background(plate)
                        .clipShape(Circle())
                }
                .buttonStyle(PressScale())
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
                .accessibilityLabel("Film: \(app.library.film.name)")
                .accessibilityHint("Öffnet das Filmmenü")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: MenuBar.height)
    }

    /// Ein Wisch nach rechts geht zum nächsten Bereich, einer nach links zum vorigen.
    private func step(_ delta: Int) {
        let tabs = app.tabs
        guard let index = tabs.firstIndex(of: app.tab), tabs.indices.contains(index + delta) else { return }
        app.camera.haptics.detent()
        withAnimation(Motion.settle) { app.show(tabs[index + delta]) }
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
