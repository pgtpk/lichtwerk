@preconcurrency import AVFoundation
import Observation
import SwiftUI

enum ExposureMode: String, CaseIterable, Identifiable, Sendable {
    case auto, shutter, manual, classic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .shutter: "Zeit"
        case .manual: "Manuell"
        case .classic: "Classic"
        }
    }
}

/// Welcher Wert am Einstellrad liegt.
enum DialParameter: Sendable {
    case shutter, iso, bias
}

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
    private(set) var isCapturing = false
    private(set) var exposureBias: Double = 0
    private(set) var mode: ExposureMode = .auto
    private(set) var shutterIndex = 0
    private(set) var isoIndex = 0
    private(set) var manualFocus = false
    private(set) var lensPosition: Float = 0.5
    var dialParameter: DialParameter = .bias
    var focal: FocalLength = .f50
    /// Kurze Meldung für die Oberfläche; verschwindet von selbst.
    var notice: String?

    let haptics: Haptics
    let library: Library
    private let session: CameraSession
    private let repository: (any PhotoRepository)?
    private var pollTask: Task<Void, Never>?

    init(session: CameraSession, repository: (any PhotoRepository)?, library: Library, haptics: Haptics) {
        self.session = session
        self.repository = repository
        self.library = library
        self.haptics = haptics
        session.setControlHandler { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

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

    // MARK: - Lebenszyklus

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
            let caps = try await session.start()
            capabilities = caps
            if shutterIndex == 0, isoIndex == 0 {
                shutterIndex = nearestIndex(in: caps.shutterSteps, to: 1.0 / 125)
                isoIndex = nearestIndex(in: caps.isoSteps.map(Double.init), to: 400)
            }
            phase = .running
            applyExposure()
            startPolling()
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? "Die Kamera ließ sich nicht starten.")
        }
    }

    func suspend() {
        pollTask?.cancel()
        pollTask = nil
        session.stop()
        if phase == .running || phase == .starting { phase = .idle }
    }

    // MARK: - Belichtung

    var shutterSteps: [Double] { capabilities?.shutterSteps ?? [1.0 / 125] }
    var isoSteps: [Float] { capabilities?.isoSteps ?? [400] }

    /// Belichtungsmesser: Abweichung von der richtigen Belichtung in Blendenstufen.
    var meterOffset: Double {
        mode == .auto ? Double(reading.offset) + exposureBias : Double(reading.offset)
    }

    var dialLabels: [String] {
        switch dialParameter {
        case .shutter: shutterSteps.map(ExposureFormat.shutter)
        case .iso: isoSteps.map(ExposureFormat.iso)
        case .bias: ExposureBias.values.map(ExposureFormat.stops)
        }
    }

    var dialIndex: Int {
        switch dialParameter {
        case .shutter: shutterIndex
        case .iso: isoIndex
        case .bias: nearestIndex(in: ExposureBias.values, to: exposureBias, logarithmic: false)
        }
    }

    /// In manchen Modi stellt die Kamera den Wert selbst; dann ist das Rad gesperrt.
    var isDialEnabled: Bool {
        switch dialParameter {
        case .shutter: mode != .auto
        case .iso: mode == .manual
        case .bias: mode == .auto || mode == .shutter
        }
    }

    func setMode(_ newMode: ExposureMode) {
        guard capabilities?.supportsCustomExposure == true || newMode == .auto else {
            notice = "Dieses Gerät erlaubt keine manuelle Belichtung."
            return
        }
        mode = newMode
        if newMode == .manual || newMode == .classic { setBias(0) }
        if !isDialEnabled { dialParameter = newMode == .auto ? .bias : .shutter }
        applyExposure()
    }

    func setDialIndex(_ index: Int) {
        guard isDialEnabled else { return }
        switch dialParameter {
        case .shutter:
            guard shutterSteps.indices.contains(index), index != shutterIndex else { return }
            shutterIndex = index
            applyExposure()
        case .iso:
            guard isoSteps.indices.contains(index), index != isoIndex else { return }
            isoIndex = index
            applyExposure()
        case .bias:
            guard ExposureBias.values.indices.contains(index) else { return }
            guard ExposureBias.values[index] != exposureBias else { return }
            setBias(ExposureBias.values[index])
        }
        haptics.detent()
    }

    private func setBias(_ stops: Double) {
        var value = stops
        if let range = capabilities?.biasRange {
            value = min(max(value, Double(range.lowerBound)), Double(range.upperBound))
        }
        exposureBias = value
        session.setExposureBias(Float(value))
    }

    /// Überträgt Modus und Werte an die Kamera. Classic koppelt die Sensor-ISO an den Nennwert des Films.
    func applyExposure() {
        guard phase == .running else { return }
        let time = shutterSteps[min(shutterIndex, shutterSteps.count - 1)]
        switch mode {
        case .auto:
            session.setExposure(.automatic)
        case .shutter:
            session.setExposure(.custom(duration: time, iso: nil))
        case .manual:
            session.setExposure(.custom(duration: time, iso: isoSteps[min(isoIndex, isoSteps.count - 1)]))
        case .classic:
            session.setExposure(.custom(duration: time, iso: Float(library.film.iso)))
        }
    }

    /// Zeitvorwahl: Die Kamera kennt sie nicht, deshalb führt die App die ISO der Messung nach.
    private func followMeter() {
        guard mode == .shutter, reading.iso > 0 else { return }
        let error = Double(reading.offset) - exposureBias
        guard abs(error) > 0.15 else { return }
        let time = shutterSteps[min(shutterIndex, shutterSteps.count - 1)]
        session.setExposure(.custom(duration: time, iso: reading.iso * Float(pow(2, -error * 0.7))))
    }

    // MARK: - Fokus

    func setManualFocus(_ enabled: Bool) {
        guard capabilities?.supportsManualFocus == true || !enabled else {
            notice = "Dieses Gerät erlaubt keinen manuellen Fokus."
            return
        }
        manualFocus = enabled
        if enabled {
            lensPosition = reading.lensPosition
            session.setFocus(lensPosition: lensPosition)
        } else {
            session.setFocus(lensPosition: nil)
        }
    }

    func setLensPosition(_ value: Float) {
        guard manualFocus else { return }
        lensPosition = value
        session.setFocus(lensPosition: value)
    }

    // MARK: - Camera Control

    private func handle(_ event: CameraControlEvent) {
        switch event {
        case .focalIndex(let index):
            if FocalLength.allCases.indices.contains(index) { focal = FocalLength.allCases[index] }
        case .bias(let value):
            if mode == .auto || mode == .shutter { setBias(Double(value)) }
        }
    }

    // MARK: - Aufnahme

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
            guard let slot = await library.nextFrame() else { return }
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
                pixelHeight: max(photo.pixelWidth, photo.pixelHeight),
                rollID: slot.roll.id,
                frameNumber: slot.number,
                filmID: library.film.id,
                lensID: library.lens.id,
                seed: UInt32.random(in: 1...16_000_000),
                settings: DevelopmentSettings(filter: library.effectiveFilter)
            )
            // Erst wenn Original und Metadaten sicher auf dem Speicher liegen, zählt die Aufnahme.
            try await repository.save(original: photo.data, record: record)
            library.add(record)
            if let length = slot.roll.length, slot.number == length {
                library.notice = "Letzte Aufnahme belichtet. Die Rolle kann entwickelt werden."
            }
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
                self.followMeter()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func nearestIndex(in values: [Double], to target: Double, logarithmic: Bool = true) -> Int {
        var best = 0
        var bestDistance = Double.infinity
        for (index, value) in values.enumerated() {
            let distance = logarithmic ? abs(log2(max(value, 1e-9) / target)) : abs(value - target)
            if distance < bestDistance {
                best = index
                bestDistance = distance
            }
        }
        return best
    }
}
