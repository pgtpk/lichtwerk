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

struct RootView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("form35.body") private var bodyRaw = Theme.Kind.black.rawValue
    @State private var coverVisible = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let kind = Theme.Kind(rawValue: bodyRaw) ?? .black
        let theme = kind.theme
        ZStack(alignment: .top) {
            theme.body.ignoresSafeArea()

            // Die Kamera bleibt eingehängt, damit der Sucher beim Zurückkehren sofort steht.
            ViewfinderScreen(bodyKind: Binding(get: { kind }, set: { bodyRaw = $0.rawValue }))
                .opacity(app.tab == .camera ? 1 : 0)
                .allowsHitTesting(app.tab == .camera)

            Group {
                switch app.tab {
                case .camera: EmptyView()
                case .films: FilmsScreen()
                case .darkroom: DarkroomScreen()
                case .archive: ArchiveScreen()
                }
            }
            .padding(.top, TabBar.height + Spacing.xs)
            .transition(.opacity.combined(with: .offset(y: 12)))

            TabBar(selection: Binding(get: { app.tab }, set: { tab in
                withAnimation(Motion.settle) { app.tab = tab }
            }))
            .opacity(app.fullscreen && app.tab == .camera ? 0 : 1)
            .offset(y: app.fullscreen && app.tab == .camera ? -10 : 0)
            .allowsHitTesting(!(app.fullscreen && app.tab == .camera))

            if let notice = app.notice {
                NoticeView(text: notice)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 250)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .offset(y: 10)))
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
                .zIndex(1)
            }
        }
        .environment(\.theme, theme)
        .animation(Motion.settle, value: app.fullscreen)
        .animation(Motion.fade, value: app.notice)
        .statusBarHidden(true)
        .task {
            guard !AppModel.isRunningTests else {
                coverVisible = false
                return
            }
            await app.library.load()
            await app.camera.start()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if !AppModel.isRunningTests { Task { await app.camera.start() } }
            case .background:
                app.camera.suspend()
            default:
                break
            }
        }
    }
}

/// Die Leiste der vier Bereiche: eine weiche Markierung gleitet zum aktiven Eintrag.
struct TabBar: View {
    static let height: CGFloat = 40

    @Binding var selection: AppModel.Tab
    @Environment(\.theme) private var theme
    @Namespace private var marker

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppModel.Tab.allCases) { tab in
                let selected = tab == selection
                Button {
                    selection = tab
                } label: {
                    Text(tab.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selected ? theme.ink : theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(theme.fill)
                                    .overlay(Capsule().strokeBorder(theme.line))
                                    .matchedGeometryEffect(id: "marker", in: marker)
                            }
                        }
                        .frame(height: TabBar.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, Spacing.m)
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
