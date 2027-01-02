import CoreVideo
import Foundation
@preconcurrency import Vision

/// Ob bei einer Selbstaufnahme in die Kamera geblickt wird.
enum GazeState: Sendable, Equatable {
    /// Kein Gesicht im Bild.
    case noFace
    /// Ein Gesicht, aber der Blick geht an der Kamera vorbei.
    case away
    /// Kopf und Augen sind auf die Kamera gerichtet.
    case contact
}

/// Was die Gesichtserkennung über ein Gesicht meldet. Punkte sind auf das Gesicht normiert.
struct GazeSample: Sendable, Equatable {
    /// Drehung des Kopfs um die Hochachse, im Bogenmaß.
    var yaw: Double
    /// Neigung des Kopfs nach oben oder unten, im Bogenmaß.
    var pitch: Double
    var leftEye: [CGPoint]
    var leftPupil: CGPoint?
    var rightEye: [CGPoint]
    var rightPupil: CGPoint?
}

/// Schätzt aus Kopfhaltung und Lage der Pupillen, ob der Blick zur Kamera geht.
///
/// Das ist eine Näherung: Der Kopf muss der Kamera zugewandt sein und die Pupillen müssen mittig im Auge stehen.
/// Wer bei gedrehtem Kopf aus dem Augenwinkel in die Kamera schaut, gilt als abgewandt.
enum GazeEstimator {
    static let maximumYaw = 12.0 * Double.pi / 180
    static let maximumPitch = 15.0 * Double.pi / 180
    /// So weit darf die Pupille von der Mitte des Auges abweichen, in Anteilen der Augenbreite.
    static let pupilTolerance = 0.17

    /// Waagerechte Abweichung der Pupille von der Augenmitte: −0,5 am einen Rand, +0,5 am anderen.
    static func pupilOffset(eye: [CGPoint], pupil: CGPoint?) -> Double? {
        guard let pupil, eye.count >= 3 else { return nil }
        let xs = eye.map(\.x)
        guard let low = xs.min(), let high = xs.max(), high - low > 0.0001 else { return nil }
        return Double((pupil.x - low) / (high - low)) - 0.5
    }

    static func state(for sample: GazeSample?) -> GazeState {
        guard let sample else { return .noFace }
        guard abs(sample.yaw) <= maximumYaw, abs(sample.pitch) <= maximumPitch else { return .away }
        let offsets = [
            pupilOffset(eye: sample.leftEye, pupil: sample.leftPupil),
            pupilOffset(eye: sample.rightEye, pupil: sample.rightPupil)
        ].compactMap { $0 }
        guard !offsets.isEmpty else { return .away }
        let mean = offsets.reduce(0, +) / Double(offsets.count)
        return abs(mean) <= pupilTolerance ? .contact : .away
    }
}

/// Beruhigt die Anzeige: Blickkontakt gilt erst nach drei Messungen in Folge, jeder andere Wechsel nach zwei.
struct GazeFilter: Sendable {
    private(set) var state: GazeState = .noFace
    private var candidate: GazeState = .noFace
    private var count = 0

    mutating func update(_ raw: GazeState) -> GazeState {
        if raw == state {
            candidate = raw
            count = 0
            return state
        }
        if raw == candidate {
            count += 1
        } else {
            candidate = raw
            count = 1
        }
        if count >= (raw == .contact ? 3 : 2) {
            state = raw
            count = 0
        }
        return state
    }
}

/// Wertet bei der Frontkamera einige Sucherbilder pro Sekunde aus. Alles geschieht auf dem Gerät;
/// die Bilder werden weder gespeichert noch weitergegeben.
final class GazeTracker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "form35.camera.gaze", qos: .utility)
    private let lock = NSLock()
    private var enabled = false
    private var busy = false
    private var lastRun: TimeInterval = 0
    private var handler: (@Sendable (GazeState) -> Void)?
    /// Nur auf `queue`.
    private var filter = GazeFilter()

    /// Zeit zwischen zwei Auswertungen.
    private static let interval: TimeInterval = 0.12

    func setHandler(_ handler: @escaping @Sendable (GazeState) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func setEnabled(_ value: Bool) {
        lock.withLock { enabled = value }
        guard !value else { return }
        queue.async {
            self.filter = GazeFilter()
            self.report(.noFace)
        }
    }

    /// Wird für jedes Sucherbild aufgerufen und nimmt nur so viele an, wie die Auswertung schafft.
    func consider(_ pixelBuffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        let accepted: Bool = lock.withLock {
            guard enabled, !busy, now - lastRun >= Self.interval else { return false }
            busy = true
            lastRun = now
            return true
        }
        guard accepted else { return }
        let frame = Frame(buffer: pixelBuffer)
        queue.async {
            let state = self.filter.update(GazeEstimator.state(for: Self.detect(in: frame.buffer)))
            let stillEnabled: Bool = self.lock.withLock {
                self.busy = false
                return self.enabled
            }
            if stillEnabled { self.report(state) }
        }
    }

    private func report(_ state: GazeState) {
        let handler = lock.withLock { self.handler }
        handler?(state)
    }

    /// Das größte Gesicht im Bild. Das Sucherbild steht bereits aufrecht.
    private static func detect(in buffer: CVPixelBuffer) -> GazeSample? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        let faces = request.results ?? []
        guard let face = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let landmarks = face.landmarks else { return nil }
        return GazeSample(
            yaw: face.yaw?.doubleValue ?? 0,
            pitch: face.pitch?.doubleValue ?? 0,
            leftEye: landmarks.leftEye?.normalizedPoints ?? [],
            leftPupil: landmarks.leftPupil?.normalizedPoints.first,
            rightEye: landmarks.rightEye?.normalizedPoints ?? [],
            rightPupil: landmarks.rightPupil?.normalizedPoints.first
        )
    }

    private struct Frame: @unchecked Sendable {
        let buffer: CVPixelBuffer
    }
}
