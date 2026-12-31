@preconcurrency import AVFoundation
import Observation
import SwiftUI

/// Zustand der Kamera für die Oberfläche. Lebt auf dem MainActor; die Session arbeitet auf ihrer eigenen Queue.
@MainActor
@Observable
final class CameraModel {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        case denied
        case unavailable(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var capabilities: CameraCapabilities?
    private(set) var reading = ExposureReading.zero
    private(set) var lastShot: ShotRecord?
    private(set) var shotCount = 0
    private(set) var isCapturing = false
    private(set) var exposureBias: Double = 0
    var focal: FocalLength = .f50
    /// Kurze Meldung für die Oberfläche; verschwindet von selbst.
    var notice: String?

    let haptics: Haptics
    private let session: CameraSession
    private let repository: (any PhotoRepository)?
    private var pollTask: Task<Void, Never>?
    private var didLoadArchive = false

    init(environment: AppEnvironment) {
        session = environment.session
        repository = environment.repository
        haptics = environment.haptics
    }

    var captureSession: AVCaptureSession { session.session }

    var geometry: ViewfinderGeometry {
        ViewfinderGeometry(
            sensorAspect: 3.0 / 4.0,
            baseFocalLength: CGFloat(capabilities?.baseFocalLength ?? 26),
            focalLength: CGFloat(focal.rawValue)
        )
    }

    /// Megapixel des aktuellen Ausschnitts, sobald die Kamera ihre Auflösung gemeldet hat.
    var megapixels: Double? {
        guard let capabilities else { return nil }
        return geometry.megapixels(
            sensorPixelWidth: capabilities.portraitPixelWidth,
            sensorPixelHeight: capabilities.portraitPixelHeight
        )
    }

    func originalURL(for record: ShotRecord) -> URL? {
        repository?.originalURL(for: record)
    }

    func start() async {
        guard phase != .running, phase != .starting else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                phase = .denied
                return
            }
        default:
            phase = .denied
            return
        }

        phase = .starting
        do {
            capabilities = try await session.start()
            phase = .running
            startPolling()
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? "Die Kamera ließ sich nicht starten.")
        }

        if !didLoadArchive, let repository {
            didLoadArchive = true
            let all = await repository.loadAll()
            lastShot = all.last
            shotCount = all.count
        }
    }

    func suspend() {
        pollTask?.cancel()
        pollTask = nil
        session.stop()
        if phase == .running || phase == .starting { phase = .idle }
    }

    func setExposureBias(index: Int) {
        guard ExposureBias.values.indices.contains(index) else { return }
        var stops = ExposureBias.values[index]
        if let range = capabilities?.biasRange {
            stops = min(max(stops, Double(range.lowerBound)), Double(range.upperBound))
        }
        guard stops != exposureBias else { return }
        exposureBias = stops
        session.setExposureBias(Float(stops))
        haptics.detent()
    }

    func capture() async {
        guard phase == .running, !isCapturing, let capabilities else { return }
        guard let repository else {
            notice = "Der Speicher der App ist nicht erreichbar."
            return
        }
        isCapturing = true
        defer { isCapturing = false }
        do {
            try repository.ensureFreeSpace()
            haptics.shutter()
            let frame = geometry.frameInSensor
            let photo = try await session.capturePhoto()
            let id = UUID()
            let record = ShotRecord(
                id: id,
                capturedAt: Date(),
                originalFile: id.uuidString + "." + photo.fileExtension,
                crop: CropRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
                focalLength: focal.rawValue,
                baseFocalLength: capabilities.baseFocalLength,
                iso: photo.iso,
                exposureTime: photo.exposureTime,
                exposureBias: exposureBias,
                pixelWidth: min(photo.pixelWidth, photo.pixelHeight),
                pixelHeight: max(photo.pixelWidth, photo.pixelHeight)
            )
            try await repository.save(original: photo.data, record: record)
            lastShot = record
            shotCount += 1
        } catch {
            notice = (error as? LocalizedError)?.errorDescription ?? "Die Aufnahme ist fehlgeschlagen. Bitte erneut auslösen."
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let value = await self.session.readExposure()
                if value != self.reading { self.reading = value }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}
