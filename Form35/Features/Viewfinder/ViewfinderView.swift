@preconcurrency import AVFoundation
import SwiftUI

/// Der Messsucher: Livebild, Abdunklung außerhalb des Rahmens, Leuchtrahmen, Messfeld.
/// Die Geometrie kommt vollständig aus `ViewfinderGeometry`; diese Ansicht rechnet nur noch in Punkte um.
struct ViewfinderView: View {
    let session: AVCaptureSession?
    let geometry: ViewfinderGeometry
    var showOverlays: Bool
    var showGrid: Bool
    var dim: Double

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let aspect = size.width / max(size.height, 1)
            let sensor = geometry.sensorInView(viewAspect: aspect).scaled(to: size)
            let frame = geometry.frameInView(viewAspect: aspect).scaled(to: size)
            ZStack {
                Color.black
                if let session {
                    PreviewView(session: session)
                        .frame(width: sensor.width, height: sensor.height)
                        .position(x: sensor.midX, y: sensor.midY)
                }
                OutsideFrame(frame: frame)
                    .fill(Color.black.opacity(dim), style: FillStyle(eoFill: true))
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
                        .position(x: size.width / 2, y: size.height / 2)
                }
                .opacity(showOverlays ? 1 : 0)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sucher")
        .accessibilityHint("Antippen blendet die Anzeigen aus oder ein")
    }
}

/// Vorschau-Ebene der Kamera.
struct PreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {
        view.applyRotation()
    }
}

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass garantiert den Typ.
        layer as! AVCaptureVideoPreviewLayer
    }

    func applyRotation() {
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyRotation()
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

/// Fläche außerhalb des Rahmens, zum Abdunkeln mit Even-Odd-Füllung.
struct OutsideFrame: Shape {
    var frame: CGRect

    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRect(frame)
        return path
    }
}
