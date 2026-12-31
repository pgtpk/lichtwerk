import SwiftUI

@main
struct LichtwerkApp: App {
    @State private var model = CameraModel(environment: .live())

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    let model: CameraModel
    @AppStorage("lichtwerk.body") private var bodyRaw = Theme.Kind.black.rawValue
    @State private var coverVisible = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let kind = Theme.Kind(rawValue: bodyRaw) ?? .black
        ZStack {
            ViewfinderScreen(
                model: model,
                bodyKind: Binding(get: { kind }, set: { bodyRaw = $0.rawValue })
            )
            if coverVisible {
                CoverView {
                    withAnimation(Motion.settle) { coverVisible = false }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.06)))
                .zIndex(1)
            }
        }
        .environment(\.theme, kind.theme)
        .statusBarHidden(true)
        .task { await model.start() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await model.start() }
            case .background:
                model.suspend()
            default:
                break
            }
        }
    }
}
