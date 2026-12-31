import AVKit
import MetalKit
import SwiftUI

/// Was der Sucher zeigt. Ändert sich ein Wert, rechnet das nächste Bild damit.
struct PreviewState: Equatable {
    var film: FilmProfile
    var lens: LensProfile
    var filter: ColorFilter
    var aperture: Double
    var geometry: ViewfinderGeometry
    /// Die von Bedienelementen freie Fläche, normiert auf die Ansicht. Der Rahmen liegt darin.
    var viewport: CGRect
    var dim: Double
    var peaking: Bool
    var zebra: Bool
}

/// Der Messsucher: Livebild mit Filmsimulation über die ganze Fläche, darüber Leuchtrahmen, Raster und Messfeld.
/// Shader und Rahmen bekommen ihre Lage aus derselben Rechnung in `ViewfinderGeometry`.
struct ViewfinderView: View {
    let renderer: FilmRenderer?
    let isLive: Bool
    let state: PreviewState
    var showOverlays: Bool
    var showGrid: Bool
    var onCapture: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let aspect = size.width / max(size.height, 1)
            let frame = state.geometry.fullBleed(viewAspect: aspect, viewport: state.viewport).frame.scaled(to: size)
            ZStack {
                Color.black
                if let renderer, isLive {
                    MetalPreview(renderer: renderer, state: state, onCapture: onCapture)
                }
                Group {
                    FrameLines(frame: frame)
                        .stroke(Palette.ivory, lineWidth: 1.5)
                    if showGrid {
                        GridLines(frame: frame)
                            .stroke(Palette.ivory.opacity(0.35), lineWidth: 0.5)
                    }
                    Rectangle()
                        .strokeBorder(Palette.ivory.opacity(0.75), lineWidth: 1)
                        .frame(width: 44, height: 30)
                        .position(x: frame.midX, y: frame.midY)
                }
                .opacity(showOverlays ? 1 : 0)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sucher")
        .accessibilityHint("Antippen blendet die Anzeigen aus oder ein. Seitlich wischen wechselt das Objektiv.")
    }
}

/// Metal-Ansicht des Suchers. Nimmt auch den Druck auf Camera Control und die Lautstärketasten als Auslöser entgegen.
struct MetalPreview: UIViewRepresentable {
    let renderer: FilmRenderer
    var state: PreviewState
    var onCapture: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(renderer: renderer, state: state)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 30
        view.isOpaque = true
        view.delegate = context.coordinator
        let coordinator = context.coordinator
        coordinator.onCapture = onCapture
        view.addInteraction(AVCaptureEventInteraction { [weak coordinator] event in
            if event.phase == .ended {
                Task { @MainActor in coordinator?.onCapture?() }
            }
        })
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.state = state
        context.coordinator.onCapture = onCapture
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let renderer: FilmRenderer
        var state: PreviewState
        var onCapture: (() -> Void)?

        init(renderer: FilmRenderer, state: PreviewState) {
            self.renderer = renderer
            self.state = state
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, let descriptor = view.currentRenderPassDescriptor else { return }
            let state = state
            renderer.renderPreview(drawable: drawable, descriptor: descriptor) { source, output in
                let renderView = RenderView.preview(
                    geometry: state.geometry, viewport: state.viewport, sourceSize: source, outputSize: output,
                    dim: state.dim, peaking: state.peaking, zebra: state.zebra
                )
                // Fester Seed: Das Korn im Sucher steht still und flackert nicht.
                return FilmMath.uniforms(
                    film: state.film, lens: state.lens,
                    settings: DevelopmentSettings(filter: state.filter, aperture: state.aperture), seed: 7, view: renderView
                )
            }
        }
    }
}

/// Leuchtrahmen: vier Ecken und vier Mittelmarken.
struct FrameLines: Shape {
    var frame: CGRect

    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = frame
        let arm = f.width * 0.2
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: f.minX, y: f.minY), 1, 1),
            (CGPoint(x: f.maxX, y: f.minY), -1, 1),
            (CGPoint(x: f.minX, y: f.maxY), 1, -1),
            (CGPoint(x: f.maxX, y: f.maxY), -1, -1)
        ]
        for (corner, sx, sy) in corners {
            path.move(to: CGPoint(x: corner.x + sx * arm, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + sy * arm))
        }
        for y in [f.minY, f.maxY] {
            path.move(to: CGPoint(x: f.midX - 10, y: y))
            path.addLine(to: CGPoint(x: f.midX + 10, y: y))
        }
        for x in [f.minX, f.maxX] {
            path.move(to: CGPoint(x: x, y: f.midY - 10))
            path.addLine(to: CGPoint(x: x, y: f.midY + 10))
        }
        return path
    }
}

/// Drittelraster innerhalb des Rahmens.
struct GridLines: Shape {
    var frame: CGRect

    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 1...2 {
            let t = CGFloat(step) / 3
            path.move(to: CGPoint(x: frame.minX + frame.width * t, y: frame.minY))
            path.addLine(to: CGPoint(x: frame.minX + frame.width * t, y: frame.maxY))
            path.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * t))
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * t))
        }
        return path
    }
}
