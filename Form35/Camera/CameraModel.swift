@preconcurrency import AVFoundation
import Observation
import SwiftUI

/// Wie belichtet wird. Ergibt sich daraus, welche Werte von Hand gesetzt sind.
enum ExposureMode: String, CaseIterable, Identifiable, Sendable {
    case auto, shutter, iso, manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Automatik"
        case .shutter: "Zeitvorwahl"
        case .iso: "ISO-Vorwahl"
        case .manual: "Manuell"
        }
    }
}

/// Die Werte, die im Leuchtrahmen stehen und dort eingestellt werden.
enum FrameValue: String, CaseIterable, Identifiable, Sendable {
    case shutter, iso, aperture, focal, bias, focus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shutter: "Belichtungszeit"
        case .iso: "ISO"
        case .aperture: "Blende"
        case .focal: "Brennweite"
        case .bias: "Belichtungskorrektur"
        case .focus: "Fokus"
        }
    }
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
    /// Zeit und ISO lassen sich einzeln von Hand setzen; was nicht gesetzt ist, regelt die Kamera.
    private(set) var shutterManual = false
    private(set) var isoManual = false
    /// Serie: Der Auslöser nimmt mehrere Bilder nacheinander auf, ohne danach ins Archiv zu springen.
    var series = false
    private(set) var shutterIndex = 0
    private(set) var isoIndex = 0
    private(set) var manualFocus = false
    private(set) var lensPosition: Float = 0.5
    private(set) var setup = CameraSetup()
    /// Bei der Frontkamera: ob in die Kamera geblickt wird.
    private(set) var gaze: GazeState = .noFace
    private(set) var torch = TorchLevel.off
    /// Helligkeit, mit der das Licht beim nächsten Einschalten leuchtet.
    private(set) var torchPreference = TorchLevel.full
    /// Fortschritt einer laufenden Langzeitbelichtung: belichtete und geplante Einzelbilder.
    private(set) var longExposure: (done: Int, total: Int)?
    private var lastFocusChange = Date.distantPast
    var focal: FocalLength = .f50
    /// Kurze Meldung für die Oberfläche; verschwindet von selbst.
    var notice: String?

    let haptics: Haptics
    let library: Library
    /// Liefert den Ort für den Ortsstempel, falls der Nutzer ihn eingeschaltet hat.
    var placeProvider: (() -> PlaceStamp?)?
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
        session.gazeTracker.setHandler { [weak self] state in
            Task { @MainActor in self?.gazeChanged(state) }
        }
    }

    private func gazeChanged(_ state: GazeState) {
        let state = setup.position == .front ? state : .noFace
        guard state != gaze else { return }
        // Ein leichter Tick, sobald der Blick die Kamera trifft.
        if state == .contact { haptics.detent() }
        gaze = state
    }

    var geometry: ViewfinderGeometry {
        ViewfinderGeometry(
            sensorAspect: CGFloat(capabilities?.sensorAspect ?? 0.75),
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

        await run(setup)
    }

    /// Startet die Session mit der gewünschten Kamera. Scheitert die gleichzeitige Aufnahme, läuft die einzelne Kamera weiter.
    private func run(_ wanted: CameraSetup) async {
        phase = .starting
        do {
            let caps = try await session.start(wanted)
            capabilities = caps
            setup = CameraSetup(position: wanted.position, dual: wanted.dual, depth: wanted.depth && caps.capturesDepth)
            if wanted.depth, !caps.capturesDepth {
                notice = "Diese Kamera liefert keine Tiefenkarte."
            }
            shutterIndex = nearestIndex(in: caps.shutterSteps, to: 1.0 / 125)
            isoIndex = nearestIndex(in: caps.isoSteps.map(Double.init), to: 400)
            phase = .running
            applyExposure()
            session.setTorch(caps.hasTorch ? torch : .off)
            if !caps.hasTorch { torch = .off }
            // Ein gesetzter Fokus bleibt gesetzt, auch nach einer Pause der Kamera.
            if manualFocus { session.setFocus(lensPosition: lensPosition) }
            startPolling()
        } catch CameraError.dualUnavailable where wanted.dual {
            notice = CameraError.dualUnavailable.errorDescription
            await run(CameraSetup(position: wanted.position, dual: false))
        } catch where wanted.depth {
            // Mit Tiefe ließ sich die Kamera nicht einrichten; ohne läuft sie weiter.
            notice = "Die Tiefenkarte steht gerade nicht zur Verfügung."
            await run(CameraSetup(position: wanted.position, dual: wanted.dual))
        } catch {
            phase = .unavailable((error as? LocalizedError)?.errorDescription ?? "Die Kamera ließ sich nicht starten.")
        }
    }

    // MARK: - Kamerawahl

    /// Wechselt zwischen Rück- und Frontkamera.
    func flip() async {
        await change(CameraSetup(position: setup.position.other, dual: setup.dual, depth: setup.depth))
    }

    /// Schaltet die Aufnahme der Tiefenkarte ein oder aus. Sie schließt die gleichzeitige Aufnahme aus.
    func toggleDepth() async {
        await change(CameraSetup(position: setup.position, dual: false, depth: !setup.depth))
    }

    /// Schaltet die gleichzeitige Aufnahme mit beiden Kameras ein oder aus.
    func toggleDual() async {
        await change(CameraSetup(position: setup.position, dual: !setup.dual))
    }

    private func change(_ wanted: CameraSetup) async {
        guard phase == .running, !isCapturing else { return }
        pollTask?.cancel()
        // Belichtung und Fokus gehören zur Kamera; nach dem Wechsel gilt wieder die Automatik.
        shutterManual = false
        isoManual = false
        manualFocus = false
        exposureBias = 0
        focal = .f50
        await run(wanted)
        haptics.detent()
    }

    // MARK: - Licht

    /// Schaltet das Dauerlicht ein oder aus.
    func toggleTorch() {
        setTorch(torch == .off ? torchPreference : .off)
    }

    /// Stellt das Licht auf eine der zehn Stufen; 0 schaltet es aus.
    func setTorchStep(_ step: Int) {
        let level = TorchLevel(step: step)
        guard level != torch else { return }
        setTorch(level)
    }

    func setTorch(_ level: TorchLevel) {
        guard capabilities?.hasTorch == true else {
            notice = "Das Licht gibt es nur an der Rückkamera."
            return
        }
        torch = level
        if level != .off { torchPreference = level }
        session.setTorch(level)
        haptics.detent()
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

    /// Die am Rad gewählte Zeit.
    var selectedShutter: Double { shutterSteps[min(shutterIndex, shutterSteps.count - 1)] }

    /// Zeiten, bei denen der Sucher stocken würde, wirken erst beim Auslösen. Bis dahin misst der Sucher automatisch.
    var isShutterDeferred: Bool { shutterManual && selectedShutter > 1.0 / 15 + 0.001 }

    /// Was der Leuchtrahmen als Zeit zeigt: die gewählte, wenn sie von Hand gesetzt ist, sonst die gemessene.
    var displayedShutter: Double { shutterManual ? selectedShutter : reading.duration }

    var selectedISO: Float { isoSteps[min(isoIndex, isoSteps.count - 1)] }

    var mode: ExposureMode {
        switch (shutterManual, isoManual) {
        case (false, false): .auto
        case (true, false): .shutter
        case (false, true): .iso
        case (true, true): .manual
        }
    }

    /// Stufen der Fokusskala von nah bis fern.
    static let focusSteps = 20

    // MARK: - Werte im Leuchtrahmen

    /// Was im Leuchtrahmen steht.
    func text(for value: FrameValue) -> String {
        switch value {
        case .shutter: ExposureFormat.shutter(displayedShutter)
        case .iso: "ISO " + ExposureFormat.iso(isoManual ? selectedISO : reading.iso)
        case .aperture: ExposureFormat.aperture(library.aperture)
        case .focal: "\(focal.rawValue) mm"
        case .bias: ExposureFormat.stops(mode == .manual ? meterOffset : exposureBias)
        case .focus: manualFocus ? "MF" : "AF"
        }
    }

    /// Ob der Wert von Hand gesetzt ist. Dann steht er orange im Rahmen, sonst rot.
    func isManual(_ value: FrameValue) -> Bool {
        switch value {
        case .shutter: shutterManual
        case .iso: isoManual
        case .aperture: library.aperture != LensProfile.referenceAperture
        case .focal: focal != .f50
        case .bias: mode != .manual && exposureBias != 0
        case .focus: manualFocus
        }
    }

    /// Die Stufen eines Werts, in der Reihenfolge der Skala.
    func labels(for value: FrameValue) -> [String] {
        switch value {
        case .shutter: shutterSteps.map(ExposureFormat.shutter)
        case .iso: isoSteps.map(ExposureFormat.iso)
        case .aperture: LensProfile.apertures.map(ExposureFormat.aperture)
        case .focal: FocalLength.allCases.map { "\($0.rawValue)" }
        case .bias: ExposureBias.values.map(ExposureFormat.stops)
        case .focus: (0...Self.focusSteps).map { $0 == 0 ? "Nah" : ($0 == Self.focusSteps ? "Fern" : "\($0)") }
        }
    }

    /// Die Stufe, auf der ein Wert steht. In der Automatik die Stufe, die der Messung am nächsten liegt.
    func index(for value: FrameValue) -> Int {
        switch value {
        case .shutter:
            shutterManual ? shutterIndex : nearestIndex(in: shutterSteps, to: reading.duration > 0 ? reading.duration : 1.0 / 125)
        case .iso:
            isoManual ? isoIndex : nearestIndex(in: isoSteps.map(Double.init), to: Double(reading.iso > 0 ? reading.iso : 400))
        case .aperture:
            nearestIndex(in: LensProfile.apertures, to: library.aperture)
        case .focal:
            FocalLength.allCases.firstIndex(of: focal) ?? 0
        case .bias:
            nearestIndex(in: ExposureBias.values, to: exposureBias, logarithmic: false)
        case .focus:
            Int(((manualFocus ? lensPosition : reading.lensPosition) * Float(Self.focusSteps)).rounded())
        }
    }

    /// Ob sich der Wert gerade einstellen lässt.
    func isAdjustable(_ value: FrameValue) -> Bool {
        switch value {
        case .shutter, .iso: capabilities?.supportsCustomExposure == true
        case .bias: mode != .manual
        case .focus: capabilities?.supportsManualFocus == true
        case .aperture, .focal: true
        }
    }

    /// Wer einen Wert anfasst, übernimmt ihn: Aus der Automatik wird die Stufe, die gerade gemessen wird.
    func beginAdjusting(_ value: FrameValue) {
        guard isAdjustable(value) else {
            if value == .shutter || value == .iso { notice = "Dieses Gerät erlaubt keine manuelle Belichtung." }
            if value == .focus { notice = "Dieses Gerät erlaubt keinen manuellen Fokus." }
            return
        }
        switch value {
        case .shutter where !shutterManual:
            shutterIndex = index(for: .shutter)
            shutterManual = true
            exposureChanged()
        case .iso where !isoManual:
            isoIndex = index(for: .iso)
            isoManual = true
            exposureChanged()
        case .focus where !manualFocus:
            setManualFocus(true)
        default:
            break
        }
    }

    /// Setzt einen Wert auf eine Stufe seiner Skala.
    func setIndex(_ index: Int, for value: FrameValue) {
        guard isAdjustable(value), labels(for: value).indices.contains(index) else { return }
        beginAdjusting(value)
        guard index != self.index(for: value) else { return }
        switch value {
        case .shutter:
            shutterIndex = index
            applyExposure()
        case .iso:
            isoIndex = index
            applyExposure()
        case .aperture:
            library.selectAperture(LensProfile.apertures[index])
        case .focal:
            focal = FocalLength.allCases[index]
        case .bias:
            setBias(ExposureBias.values[index])
        case .focus:
            setLensPosition(Float(index) / Float(Self.focusSteps))
        }
        haptics.detent()
    }

    /// Fester Druck auf einen Wert: zurück zur Automatik oder zum Ausgangswert, oder von dort in die Handeinstellung.
    func toggleAuto(_ value: FrameValue) {
        switch value {
        case .shutter:
            if shutterManual {
                shutterManual = false
                exposureChanged()
            } else {
                beginAdjusting(.shutter)
            }
        case .iso:
            if isoManual {
                isoManual = false
                exposureChanged()
            } else if isAdjustable(.iso) {
                // Von Hand beginnt die ISO beim Nennwert des Films.
                isoIndex = nearestIndex(in: isoSteps.map(Double.init), to: Double(library.film.iso))
                isoManual = true
                exposureChanged()
            } else {
                beginAdjusting(.iso)
            }
        case .aperture:
            library.selectAperture(LensProfile.referenceAperture)
        case .focal:
            focal = .f50
        case .bias:
            if mode != .manual { setBias(0) }
        case .focus:
            setManualFocus(!manualFocus)
        }
        haptics.press()
    }

    private func exposureChanged() {
        // Sind Zeit und ISO beide gesetzt, gibt es nichts mehr zu korrigieren.
        if mode == .manual { setBias(0) }
        applyExposure()
    }

    private func setBias(_ stops: Double) {
        var value = stops
        if let range = capabilities?.biasRange {
            value = min(max(value, Double(range.lowerBound)), Double(range.upperBound))
        }
        exposureBias = value
        session.setExposureBias(Float(value))
    }

    /// Überträgt die Werte an die Kamera.
    func applyExposure() {
        guard phase == .running else { return }
        if isShutterDeferred {
            session.setExposure(.automatic)
            return
        }
        switch mode {
        case .auto:
            session.setExposure(.automatic)
        case .shutter:
            session.setExposure(.custom(duration: selectedShutter, iso: nil))
        case .iso:
            session.setExposure(.custom(duration: meteredDuration(reading.duration), iso: selectedISO))
        case .manual:
            session.setExposure(.custom(duration: selectedShutter, iso: selectedISO))
        }
    }

    /// Zeit für die ISO-Vorwahl: innerhalb dessen, was die Kamera kann, und nie so lang, dass der Sucher stockt.
    private func meteredDuration(_ wanted: Double) -> Double {
        let shortest = shutterSteps.min() ?? 1.0 / 8000
        return min(max(wanted > 0 ? wanted : 1.0 / 125, shortest), 1.0 / 15)
    }

    /// Zeit- und ISO-Vorwahl kennt die Kamera nicht. Die App führt deshalb den freien Wert der Messung nach.
    private func followMeter() {
        guard !isShutterDeferred, longExposure == nil, reading.iso > 0 else { return }
        let error = Double(reading.offset) - exposureBias
        guard abs(error) > 0.15 else { return }
        switch mode {
        case .shutter:
            session.setExposure(.custom(duration: selectedShutter, iso: reading.iso * Float(pow(2, -error * 0.7))))
        case .iso:
            session.setExposure(.custom(duration: meteredDuration(reading.duration * pow(2, -error * 0.7)), iso: selectedISO))
        default:
            break
        }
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
        lastFocusChange = Date()
        session.setFocus(lensPosition: value)
    }

    /// Stellt im manuellen Fokus einmal auf einen Punkt scharf und hält die Schärfe dort.
    /// `point` ist normiert im aufrechten Sensorbild, wie der Sucher es zeigt.
    func focus(at point: CGPoint) {
        guard manualFocus, phase == .running else { return }
        // Der Sucher der Frontkamera ist gespiegelt.
        let x = setup.position == .front ? 1 - point.x : point.x
        lastFocusChange = Date()
        session.focus(at: CGPoint(x: x, y: point.y))
        haptics.detent()
    }

    /// Nach dem Scharfstellen auf einen Punkt übernimmt der Regler die Stellung, die die Kamera gefunden hat.
    private func followLens() {
        guard manualFocus, Date().timeIntervalSince(lastFocusChange) > 0.8 else { return }
        if abs(reading.lensPosition - lensPosition) > 0.005 { lensPosition = reading.lensPosition }
    }

    // MARK: - Camera Control

    private func handle(_ event: CameraControlEvent) {
        switch event {
        case .focalIndex(let index):
            if FocalLength.allCases.indices.contains(index) { focal = FocalLength.allCases[index] }
        case .bias(let value):
            if mode != .manual { setBias(Double(value)) }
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
            let primaryFrame = geometry.frameInSensor
            let photos: [CapturedPhoto]
            if isShutterDeferred {
                photos = [try await captureDeferred()]
            } else {
                photos = try await session.capturePhotos(fast: series)
            }
            let pairID: UUID? = photos.count > 1 ? UUID() : nil
            for (index, photo) in photos.enumerated() {
                let width = min(photo.pixelWidth, photo.pixelHeight)
                let height = max(photo.pixelWidth, photo.pixelHeight)
                // Die zweite Kamera einer gleichzeitigen Aufnahme speichert ihren vollen Kleinbildausschnitt.
                let secondaryFocal = capabilities.secondaryBaseFocalLength ?? capabilities.baseFocalLength
                let frame = index == 0 ? primaryFrame : ViewfinderGeometry(
                    sensorAspect: CGFloat(width) / CGFloat(max(height, 1)),
                    baseFocalLength: CGFloat(secondaryFocal),
                    focalLength: CGFloat(secondaryFocal)
                ).frameInSensor
                let id = UUID()
                let record = ShotRecord(
                    id: id,
                    capturedAt: Date(),
                    originalFile: id.uuidString + "." + photo.fileExtension,
                    crop: CropRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
                    focalLength: index == 0 ? focal.rawValue : Int(secondaryFocal.rounded()),
                    baseFocalLength: index == 0 ? capabilities.baseFocalLength : secondaryFocal,
                    iso: photo.iso,
                    exposureTime: photo.exposureTime,
                    exposureBias: index == 0 ? exposureBias : 0,
                    pixelWidth: width,
                    pixelHeight: height,
                    rollID: slot.roll.id,
                    frameNumber: slot.number + index,
                    filmID: library.film.id,
                    lensID: library.lens.id,
                    seed: UInt32.random(in: 1...16_000_000),
                    settings: DevelopmentSettings(filter: library.effectiveFilter, aperture: library.aperture),
                    camera: photo.camera,
                    pairID: pairID,
                    place: placeProvider?(),
                    hasDepth: index == 0 && photo.hasDepth
                )
                // Erst wenn Original und Metadaten sicher auf dem Speicher liegen, zählt die Aufnahme.
                try await repository.save(original: photo.data, record: record)
                library.add(record)
            }
            if setup.dual, photos.count < 2, !isShutterDeferred {
                notice = "Die zweite Kamera hat kein Bild geliefert. Die erste Aufnahme ist gesichert."
            }
        } catch {
            notice = (error as? LocalizedError)?.errorDescription ?? "Die Aufnahme ist fehlgeschlagen. Bitte erneut auslösen."
        }
    }

    /// Lange Zeit: Die Belichtung wird erst jetzt umgestellt und danach wieder dem Sucher überlassen.
    private func captureDeferred() async throws -> CapturedPhoto {
        let iso: Float? = isoManual ? selectedISO : nil
        longExposure = (0, capabilities?.frameCount(for: selectedShutter) ?? 1)
        defer {
            longExposure = nil
            session.setExposure(.automatic)
        }
        let result = try await session.captureLongExposure(duration: selectedShutter, iso: iso) { [weak self] done, total in
            Task { @MainActor in
                if self?.longExposure != nil { self?.longExposure = (done, total) }
            }
        }
        if result.plan.overexposure > 0.5 {
            notice = "Zu hell für diese Zeit: etwa \(ExposureFormat.stops(result.plan.overexposure)) Blendenstufen überbelichtet."
        }
        return result.photo
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let value = await self.session.readExposure()
                if value != self.reading { self.reading = value }
                self.followMeter()
                self.followLens()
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
