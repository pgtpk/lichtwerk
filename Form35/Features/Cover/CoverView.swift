import SwiftUI

/// Startseite: das Zeichen auf rotem Grund, darüber der Leuchtrahmen, darunter die Wortmarke. Antippen öffnet die Kamera.
struct CoverView: View {
    let onOpen: () -> Void
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Palette.signalRed.ignoresSafeArea()
            VStack(spacing: 36) {
                LogoEmblem(progress: drawn ? 1 : 0)
                    .frame(width: 236, height: 236)
                LogoShape()
                    .fill(Palette.ivory)
                    .aspectRatio(LogoShape.aspectRatio, contentMode: .fit)
                    .frame(height: 38)
                    .opacity(drawn ? 1 : 0)
                    .offset(y: drawn ? 0 : 10)
            }
            .offset(y: -24)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("form35")
        .accessibilityHint("Öffnet die Kamera")
        .accessibilityAddTraits(.isButton)
        .task {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 1.2)) { drawn = true }
            try? await Task.sleep(for: .seconds(2.2))
            onOpen()
        }
    }
}

/// Das Zeichen mit Leuchtrahmen, im Raster des App-Icons (1024 Einheiten).
/// Der Rahmen ist auf Rot hell und auf der Scheibe rot.
struct LogoEmblem: View {
    var progress: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let k = min(proxy.size.width, proxy.size.height) / 1024
            let disc = CGRect(x: 209 * k, y: 211 * k, width: 606 * k, height: 606 * k)
            let style = StrokeStyle(lineWidth: 13 * k, lineCap: .butt, lineJoin: .miter)
            ZStack {
                LogoMark()
                    .fill(Palette.ivory)
                    .frame(width: disc.width, height: disc.height)
                    .position(x: disc.midX, y: disc.midY)
                    .scaleEffect(0.94 + 0.06 * progress)
                    .opacity(Double(progress))
                LogoFrame()
                    .trim(from: 0, to: progress)
                    .stroke(Palette.ivory, style: style)
                LogoFrame()
                    .trim(from: 0, to: progress)
                    .stroke(Palette.signalRed, style: style)
                    .mask {
                        LogoMark()
                            .frame(width: disc.width, height: disc.height)
                            .position(x: disc.midX, y: disc.midY)
                    }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Das Zeichen: eine Scheibe, schräg geteilt.
struct LogoMark: Shape {
    /// Neigung des Schnitts gegen die Waagerechte, in Grad. Rechts liegt er höher.
    static let tilt: Double = -22
    /// Breite des Schnitts, bezogen auf den Radius.
    static let gap: CGFloat = 0.1

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        let height = radius * Self.gap
        let cut = Path(CGRect(x: -radius * 2, y: -height / 2, width: radius * 4, height: height))
            .applying(CGAffineTransform(translationX: center.x, y: center.y).rotated(by: Self.tilt * .pi / 180))
        return disc.subtracting(cut)
    }
}

/// Leuchtrahmen des Zeichens: vier Ecken und vier Mittelmarken im Kleinbildformat.
private struct LogoFrame: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 1024
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        let lines: [[(CGFloat, CGFloat)]] = [
            [(381.5, 163.5), (279.5, 163.5), (279.5, 259)],
            [(642.5, 163.5), (744.5, 163.5), (744.5, 259)],
            [(381.5, 861.5), (279.5, 861.5), (279.5, 766)],
            [(642.5, 861.5), (744.5, 861.5), (744.5, 766)],
            [(484, 163.5), (540, 163.5)],
            [(484, 861.5), (540, 861.5)],
            [(279.5, 484), (279.5, 540)],
            [(744.5, 484), (744.5, 540)]
        ]
        var path = Path()
        for line in lines {
            path.move(to: p(line[0].0, line[0].1))
            for point in line.dropFirst() { path.addLine(to: p(point.0, point.1)) }
        }
        return path
    }
}
