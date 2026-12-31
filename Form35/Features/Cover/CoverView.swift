import SwiftUI

/// Startseite: Leuchtrahmen und Messfeld zeichnen sich, darunter die kursive Wortmarke. Antippen öffnet die Kamera.
struct CoverView: View {
    let onOpen: () -> Void
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Palette.carbon.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                CoverMark(progress: drawn ? 1 : 0)
                    .aspectRatio(393.0 / 470.0, contentMode: .fit)
                LogoShape()
                    .fill(Palette.ivory)
                    .aspectRatio(LogoShape.aspectRatio, contentMode: .fit)
                    .frame(height: 64)
                    .opacity(drawn ? 1 : 0)
                    .offset(y: drawn ? 0 : 14)
                    .padding(.horizontal, 28)
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Form 35")
        .accessibilityHint("Öffnet die Kamera")
        .accessibilityAddTraits(.isButton)
        .task {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 1.4)) { drawn = true }
            try? await Task.sleep(for: .seconds(2.4))
            onOpen()
        }
    }
}

/// Die Zeichnung der Startseite in einem Raster von 393 × 470 Punkten.
private struct CoverMark: View {
    var progress: CGFloat

    var body: some View {
        ZStack {
            CoverShape(part: .baseline)
                .trim(from: 0, to: progress)
                .stroke(Palette.ivory.opacity(0.16), lineWidth: 1)
            CoverShape(part: .circle)
                .trim(from: 0, to: progress)
                .stroke(Palette.ivory.opacity(0.38), lineWidth: 1)
            CoverShape(part: .frame)
                .trim(from: 0, to: progress)
                .stroke(Palette.ivory, lineWidth: 1.5)
            CoverShape(part: .patch)
                .trim(from: 0, to: progress)
                .stroke(Palette.brass, lineWidth: 1.5)
        }
    }
}

private struct CoverShape: Shape {
    enum Part { case baseline, circle, frame, patch }
    let part: Part

    func path(in rect: CGRect) -> Path {
        let k = rect.width / 393
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        switch part {
        case .baseline:
            path.move(to: p(0, 262))
            path.addLine(to: p(393, 262))
        case .circle:
            path.addArc(center: p(196.5, 262), radius: 150 * k, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false)
        case .frame:
            let lines: [[(CGFloat, CGFloat)]] = [
                [(146, 127), (106.5, 127), (106.5, 167)],
                [(247, 127), (286.5, 127), (286.5, 167)],
                [(146, 397), (106.5, 397), (106.5, 357)],
                [(247, 397), (286.5, 397), (286.5, 357)],
                [(186.5, 127), (206.5, 127)],
                [(186.5, 397), (206.5, 397)],
                [(106.5, 252), (106.5, 272)],
                [(286.5, 252), (286.5, 272)]
            ]
            for line in lines {
                path.move(to: p(line[0].0, line[0].1))
                for point in line.dropFirst() { path.addLine(to: p(point.0, point.1)) }
            }
        case .patch:
            path.addRect(CGRect(origin: p(174.5, 247), size: CGSize(width: 44 * k, height: 30 * k)))
        }
        return path
    }
}
