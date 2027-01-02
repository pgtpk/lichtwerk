import SwiftUI
import UIKit

/// Nimmt Striche von Stift oder Finger auf, mit dem Druck des Stifts. Liegt durchsichtig über dem Bild.
struct StrokeCanvas: UIViewRepresentable {
    /// Ein Stück eines Strichs in den Koordinaten der Fläche; `pressure` von 0 bis 1.
    var onSegment: (_ from: CGPoint, _ to: CGPoint, _ pressure: Double) -> Void
    var onEnd: () -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false
        view.onSegment = onSegment
        view.onEnd = onEnd
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.onSegment = onSegment
        view.onEnd = onEnd
    }

    final class Surface: UIView {
        var onSegment: ((CGPoint, CGPoint, Double) -> Void)?
        var onEnd: (() -> Void)?
        private var last: CGPoint?

        /// Der Stift meldet seinen Druck; ein Finger malt mit mittlerer Stärke.
        private func pressure(of touch: UITouch) -> Double {
            guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 0.5 }
            return Double(min(max(touch.force / touch.maximumPossibleForce * 1.6, 0.08), 1))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            let point = touch.location(in: self)
            last = point
            onSegment?(point, point, pressure(of: touch))
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            // Der Stift liefert zwischen zwei Bildern mehrere Punkte; alle zählen, damit der Strich rund bleibt.
            for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                let point = sample.location(in: self)
                onSegment?(last ?? point, point, pressure(of: sample))
                last = point
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            last = nil
            onEnd?()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            last = nil
            onEnd?()
        }
    }
}
