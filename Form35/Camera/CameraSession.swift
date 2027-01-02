@preconcurrency import AVFoundation
import ImageIO

/// Besitzt die AVCaptureSession. Jeder veränderliche Zustand wird ausschließlich auf `queue` angefasst;
/// deshalb ist die Klasse `@unchecked Sendable`. Die Oberfläche spricht sie nur über ihre Methoden an.
///
/// Für eine Kamera arbeitet eine gewöhnliche Session mit der Voreinstellung Foto.
/// Sollen Rück- und Frontkamera gleichzeitig auslösen, wird eine Mehrkamera-Session aufgebaut.
final class CameraSession: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "form35.camera.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "form35.camera.video", qos: .userInteractive)
    private let renderer: FilmRenderer?
    /// Blickerkennung für Selbstaufnahmen; arbeitet nur bei der Frontkamera.
    let gazeTracker = GazeTracker()
    /// Livebilder für einen verbundenen Monitor.
    let liveFrames = LiveFrameSource()

    private var session = AVCaptureSession()
    private var photoOutput = AVCapturePhotoOutput()
    private var secondaryPhotoOutput: AVCapturePhotoOutput?
    private var frameTap: FrameTap?
    private var device: AVCaptureDevice?
    private var torchDevice: AVCaptureDevice?
    private var capabilities: CameraCapabilities?
    private var inFlight: [Int64: PhotoCaptureProcessor] = [:]

    private let handlerLock = NSLock()
    private var controlHandler: (@Sendable (CameraControlEvent) -> Void)?

    init(renderer: FilmRenderer?) {
        self.renderer = renderer
    }

    /// Empfänger für Eingaben über Camera Control. Wird auf der Session-Queue aufgerufen.
    func setControlHandler(_ handler: @escaping @Sendable (CameraControlEvent) -> Void) {
        handlerLock.lock()
        controlHandler = handler
        handlerLock.unlock()
    }

    private func emit(_ event: CameraControlEvent) {
        handlerLock.lock()
        let handler = controlHandler
        handlerLock.unlock()
        handler?(event)
    }

    /// Richtet die Session für `setup` ein, falls sie noch anders eingerichtet ist, und startet sie.
    func start(_ setup: CameraSetup) async throws -> CameraCapabilities {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let capabilities = try self.configure(setup)
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume(returning: capabilities)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.renderer?.clearPreview()
        }
    }

    func readExposure() async -> ExposureReading {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let device = self.device else {
                    continuation.resume(returning: .zero)
                    return
                }
                continuation.resume(returning: ExposureReading(
                    iso: device.iso,
                    duration: device.exposureDuration.seconds,
                    offset: device.exposureTargetOffset,
                    lensPosition: device.lensPosition
                ))
            }
        }
    }

    // MARK: - Belichtung, Fokus, Licht

    private func configureDevice(torch: Bool = false, _ body: @escaping @Sendable (AVCaptureDevice) -> Void) {
        queue.async {
            guard let device = torch ? self.torchDevice : self.device else { return }
            do {
                try device.lockForConfiguration()
                body(device)
                device.unlockForConfiguration()
            } catch {
                // Die Kamera gehört gerade einer anderen App; der Wert wird beim nächsten Setzen übernommen.
            }
        }
    }

    /// Belichtungskorrektur in Blendenstufen, auf den Bereich des Geräts begrenzt.
    func setExposureBias(_ stops: Float) {
        configureDevice { device in
            let clamped = min(max(stops, device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(clamped, completionHandler: nil)
        }
    }

    /// Automatik oder feste Werte. Alle Werte werden auf die Grenzen des aktiven Formats begrenzt.
    func setExposure(_ command: ExposureCommand) {
        configureDevice { device in
            switch command {
            case .automatic:
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            case .custom(let duration, let iso):
                guard device.isExposureModeSupported(.custom) else { return }
                let format = device.activeFormat
                let time: CMTime
                if let duration {
                    let low = format.minExposureDuration.seconds
                    let high = format.maxExposureDuration.seconds
                    time = CMTime(seconds: min(max(duration, low), high), preferredTimescale: 1_000_000)
                } else {
                    time = AVCaptureDevice.currentExposureDuration
                }
                let sensitivity = iso.map { min(max($0, format.minISO), format.maxISO) } ?? AVCaptureDevice.currentISO
                device.setExposureModeCustom(duration: time, iso: sensitivity, completionHandler: nil)
            }
        }
    }

    /// Feste Fokusposition (0 nah … 1 fern) oder `nil` für kontinuierlichen Autofokus.
    func setFocus(lensPosition: Float?) {
        configureDevice { device in
            if let lensPosition {
                guard device.isLockingFocusWithCustomLensPositionSupported else { return }
                device.setFocusModeLocked(lensPosition: min(max(lensPosition, 0), 1), completionHandler: nil)
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        }
    }

    /// Stellt einmal auf einen Punkt scharf und hält die Schärfe dort.
    /// `point` ist normiert im aufrechten Sensorbild, Ursprung oben links.
    func focus(at point: CGPoint) {
        configureDevice { device in
            // Die Kamera rechnet im Querformat: oben im Hochformat ist dort links.
            let devicePoint = CGPoint(x: min(max(point.y, 0), 1), y: min(max(1 - point.x, 0), 1))
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = devicePoint }
            if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
        }
    }

    /// Dauerlicht mit einstellbarer Helligkeit. Das Licht gehört zur Rückkamera.
    func setTorch(_ level: TorchLevel) {
        configureDevice(torch: true) { device in
            guard device.hasTorch, device.isTorchAvailable else { return }
            if level == .off {
                device.torchMode = .off
            } else {
                try? device.setTorchModeOn(level: min(level.fraction, AVCaptureDevice.maxAvailableTorchLevel))
            }
        }
    }

    // MARK: - Aufnahme

    /// Löst aus. Bei gleichzeitiger Aufnahme liefert das Ergebnis zwei Fotos: zuerst die Kamera des Suchers.
    /// Scheitert nur die zweite Kamera, kommt das erste Foto trotzdem zurück.
    /// `primaryOnly` und `compact` gelten für die Einzelbilder einer Langzeitbelichtung:
    /// nur die Kamera des Suchers, in der kleinsten Fotogröße des Formats und ohne aufwendige Nachbearbeitung.
    /// `fast` verzichtet auf die aufwendige Nachbearbeitung der Kamera, damit Bilder einer Serie dichter folgen.
    func capturePhotos(primaryOnly: Bool = false, compact: Bool = false, fast: Bool = false) async throws -> [CapturedPhoto] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, let capabilities = self.capabilities else {
                    continuation.resume(throwing: CameraError.notRunning)
                    return
                }
                var outputs: [(AVCapturePhotoOutput, CameraPosition)] = [(self.photoOutput, capabilities.setup.position)]
                if !primaryOnly, let secondary = self.secondaryPhotoOutput {
                    outputs.append((secondary, capabilities.setup.position.other))
                }
                let collector = Collector(count: outputs.count)
                for (index, entry) in outputs.enumerated() {
                    let (output, position) = entry
                    let useHEVC = output.availablePhotoCodecTypes.contains(.hevc)
                    let settings = useHEVC
                        ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                        : AVCapturePhotoSettings()
                    settings.maxPhotoDimensions = output.maxPhotoDimensions
                    settings.photoQualityPrioritization = fast ? .speed : output.maxPhotoQualityPrioritization
                    if compact {
                        let smallest = self.device?.activeFormat.supportedMaxPhotoDimensions.min { lhs, rhs in
                            Int(lhs.width) * Int(lhs.height) < Int(rhs.width) * Int(rhs.height)
                        }
                        if let smallest { settings.maxPhotoDimensions = smallest }
                        settings.photoQualityPrioritization = .speed
                    } else if output.isDepthDataDeliveryEnabled {
                        // Die Tiefenkarte liegt geglättet in der Originaldatei.
                        settings.isDepthDataDeliveryEnabled = true
                        settings.embedsDepthDataInPhoto = true
                        settings.isDepthDataFiltered = true
                    }
                    let id = settings.uniqueID
                    let processor = PhotoCaptureProcessor(fileExtension: useHEVC ? "heic" : "jpg", camera: position) { result in
                        self.queue.async {
                            self.inFlight[id] = nil
                            collector.results[index] = result
                            collector.remaining -= 1
                            guard collector.remaining == 0 else { return }
                            switch collector.results[0] {
                            case .success(let primary):
                                var photos = [primary]
                                for case .success(let extra)? in collector.results.dropFirst() { photos.append(extra) }
                                continuation.resume(returning: photos)
                            case .failure(let error):
                                continuation.resume(throwing: error)
                            case nil:
                                continuation.resume(throwing: CameraError.noPhotoData)
                            }
                        }
                    }
                    self.inFlight[id] = processor
                    output.capturePhoto(with: settings, delegate: processor)
                }
            }
        }
    }

    /// Stellt die Kamera für die Einzelbilder einer Langzeitbelichtung fest ein und wartet, bis die Werte gelten.
    /// Ohne vorgegebene ISO übernimmt jedes Einzelbild die Lichtmenge der laufenden Messung.
    private func prepareLongExposure(duration: Double, iso: Float?) async throws -> LongExposurePlan {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, let device = self.device, let capabilities = self.capabilities,
                      device.isExposureModeSupported(.custom)
                else {
                    continuation.resume(throwing: CameraError.notRunning)
                    return
                }
                let format = device.activeFormat
                let low = format.minExposureDuration.seconds
                let high = format.maxExposureDuration.seconds
                let frames = capabilities.frameCount(for: duration)
                let frameDuration = min(max(duration / Double(frames), low), high)
                let metered = device.exposureDuration.seconds * Double(device.iso) * pow(2, -Double(device.exposureTargetOffset))
                let wanted = iso ?? Float(metered / frameDuration)
                let used = min(max(wanted, format.minISO), format.maxISO)
                let plan = LongExposurePlan(
                    frames: frames, frameDuration: frameDuration, iso: used,
                    overexposure: iso == nil ? max(0, Double(log2(used / max(wanted, 0.001)))) : 0
                )
                do {
                    try device.lockForConfiguration()
                    device.setExposureModeCustom(
                        duration: CMTime(seconds: frameDuration, preferredTimescale: 1_000_000), iso: used
                    ) { _ in
                        continuation.resume(returning: plan)
                    }
                    device.unlockForConfiguration()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Langzeitbelichtung: so viele Einzelbilder hintereinander, wie die Zeit verlangt, zu einem Bild gemittelt.
    /// Die Belichtung wird erst hier umgestellt; der Sucher läuft bis zum Auslösen unverändert weiter.
    func captureLongExposure(duration: Double, iso: Float?,
                             progress: @escaping @Sendable (Int, Int) -> Void) async throws -> (photo: CapturedPhoto, plan: LongExposurePlan) {
        let plan = try await prepareLongExposure(duration: duration, iso: iso)
        let stacker = LongExposureStacker()
        var camera = CameraPosition.back
        progress(0, plan.frames)
        for index in 0..<plan.frames {
            guard let frame = try await capturePhotos(primaryOnly: true, compact: plan.frames > 1).first else {
                throw CameraError.noPhotoData
            }
            // Reicht eine einzige Belichtung, bleibt sie unverändert und in voller Auflösung.
            if plan.frames == 1 {
                progress(1, 1)
                return (frame, plan)
            }
            camera = frame.camera
            try stacker.add(frame.data)
            progress(index + 1, plan.frames)
        }
        let result = try stacker.finish()
        let photo = CapturedPhoto(
            data: result.data, pixelWidth: result.width, pixelHeight: result.height,
            iso: Double(plan.iso), exposureTime: duration, fileExtension: result.fileExtension, camera: camera
        )
        return (photo, plan)
    }

    /// Sammelt die Ergebnisse einer Auslösung. Wird nur auf `queue` angefasst.
    private final class Collector: @unchecked Sendable {
        var results: [Result<CapturedPhoto, Error>?]
        var remaining: Int

        init(count: Int) {
            results = Array(repeating: nil, count: count)
            remaining = count
        }
    }

    // MARK: - Einrichtung (nur auf `queue`)

    private static func camera(_ position: CameraPosition) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position == .back ? .back : .front)
    }

    /// Kamera mit Tiefenmessung: hinten das Paar aus Haupt- und Ultraweitwinkelkamera, vorn die TrueDepth-Kamera.
    private static func depthCamera(_ position: CameraPosition) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInDualWideCamera, .builtInDualCamera]
            : [.builtInTrueDepthCamera]
        for type in types {
            if let device = AVCaptureDevice.default(type, for: .video, position: position == .back ? .back : .front) {
                return device
            }
        }
        return nil
    }

    /// Bildwinkel der Hauptkamera über die volle Sensorbreite, aus ihren 4:3-Formaten.
    private static func wideFieldOfView(_ position: CameraPosition) -> Double? {
        guard let device = camera(position) else { return nil }
        let fields = device.formats.compactMap { format -> Double? in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.height > 0, abs(Double(size.width) / Double(size.height) - 4.0 / 3.0) < 0.02 else { return nil }
            return Double(format.videoFieldOfView)
        }
        return fields.max()
    }

    private func configure(_ setup: CameraSetup) throws -> CameraCapabilities {
        if let capabilities, capabilities.setup == setup { return capabilities }

        if session.isRunning { session.stopRunning() }
        renderer?.clearPreview()
        capabilities = nil
        gazeTracker.setEnabled(false)

        // Tiefe gibt es nur mit einer Kamera; bei gleichzeitiger Aufnahme entfällt sie.
        let depthDevice = setup.depth && !setup.dual ? Self.depthCamera(setup.position) : nil
        guard let primary = depthDevice ?? Self.camera(setup.position) else { throw CameraError.noCamera }
        var depthActive = false
        let newSession: AVCaptureSession = setup.dual ? AVCaptureMultiCamSession() : AVCaptureSession()
        let photo = AVCapturePhotoOutput()
        let video = AVCaptureVideoDataOutput()
        var secondaryPhoto: AVCapturePhotoOutput?
        var secondary: AVCaptureDevice?

        if let renderer {
            let tap = FrameTap(renderer: renderer, gaze: gazeTracker, live: liveFrames)
            frameTap = tap
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            // Späte Bilder werden verworfen, damit sich nichts staut.
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(tap, queue: videoQueue)
        }

        newSession.beginConfiguration()
        do {
            if setup.dual {
                guard AVCaptureMultiCamSession.isMultiCamSupported, let other = Self.camera(setup.position.other) else {
                    throw CameraError.dualUnavailable
                }
                try Self.selectMultiCamFormat(primary)
                try Self.selectMultiCamFormat(other)
                let primaryInput = try AVCaptureDeviceInput(device: primary)
                let otherInput = try AVCaptureDeviceInput(device: other)
                let extraPhoto = AVCapturePhotoOutput()
                guard newSession.canAddInput(primaryInput), newSession.canAddInput(otherInput) else {
                    throw CameraError.dualUnavailable
                }
                newSession.addInputWithNoConnections(primaryInput)
                newSession.addInputWithNoConnections(otherInput)
                var outputs: [AVCaptureOutput] = [photo, extraPhoto]
                if renderer != nil { outputs.append(video) }
                for output in outputs {
                    guard newSession.canAddOutput(output) else { throw CameraError.dualUnavailable }
                    newSession.addOutputWithNoConnections(output)
                }
                guard let primaryPort = primaryInput.ports(for: .video, sourceDeviceType: primary.deviceType, sourceDevicePosition: primary.position).first,
                      let otherPort = otherInput.ports(for: .video, sourceDeviceType: other.deviceType, sourceDevicePosition: other.position).first
                else { throw CameraError.dualUnavailable }
                var links: [(AVCaptureInput.Port, AVCaptureOutput)] = [(primaryPort, photo), (otherPort, extraPhoto)]
                if renderer != nil { links.append((primaryPort, video)) }
                for (port, output) in links {
                    let connection = AVCaptureConnection(inputPorts: [port], output: output)
                    guard newSession.canAddConnection(connection) else { throw CameraError.dualUnavailable }
                    newSession.addConnection(connection)
                }
                secondaryPhoto = extraPhoto
                secondary = other
            } else {
                let input = try AVCaptureDeviceInput(device: primary)
                newSession.sessionPreset = .photo
                guard newSession.canAddInput(input), newSession.canAddOutput(photo) else {
                    throw CameraError.cannotConfigure
                }
                newSession.addInput(input)
                newSession.addOutput(photo)
                if renderer != nil, newSession.canAddOutput(video) { newSession.addOutput(video) }
                if depthDevice != nil, photo.isDepthDataDeliverySupported {
                    photo.isDepthDataDeliveryEnabled = true
                    depthActive = true
                }
            }
        } catch {
            newSession.commitConfiguration()
            throw error
        }

        // Hochformat für alle Ausgänge; der Sucher der Frontkamera ist gespiegelt, das Foto nicht.
        let allOutputs: [AVCaptureOutput?] = [photo, video, secondaryPhoto]
        for output in allOutputs.compactMap({ $0 }) {
            guard let connection = output.connection(with: .video) else { continue }
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if output === video, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = setup.position == .front
            }
        }
        // Mit Tiefenkarte bleibt es bei der Fotogröße, die die Kamera dafür vorsieht.
        if depthActive {
            photo.maxPhotoQualityPrioritization = .quality
        } else {
            Self.useLargestPhotoDimensions(photo, device: primary)
        }
        gazeTracker.setEnabled(setup.position == .front)
        if let secondaryPhoto, let secondary { Self.useLargestPhotoDimensions(secondaryPhoto, device: secondary) }
        let controlsAdded = addCameraControls(to: newSession)
        newSession.commitConfiguration()

        // Die Mehrkamera-Session meldet, ob das Gerät die Last tragen kann.
        if let multi = newSession as? AVCaptureMultiCamSession, multi.hardwareCost > 1 {
            throw CameraError.dualUnavailable
        }

        // Das Kamerapaar beginnt beim Ultraweitwinkel. Ab dem Umschaltpunkt liefert die Hauptkamera das Bild
        // und die zweite Kamera nur noch die Tiefe.
        var baseFocal = CameraCapabilities.equivalentFocalLength(
            horizontalFieldOfViewDegrees: Double(primary.activeFormat.videoFieldOfView)
        )
        if depthActive, primary.isVirtualDevice,
           let factor = primary.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue {
            let zoom = min(max(CGFloat(factor), primary.minAvailableVideoZoomFactor), primary.maxAvailableVideoZoomFactor)
            if (try? primary.lockForConfiguration()) != nil {
                primary.videoZoomFactor = zoom
                primary.unlockForConfiguration()
            }
            baseFocal = Self.wideFieldOfView(setup.position)
                .map { CameraCapabilities.equivalentFocalLength(horizontalFieldOfViewDegrees: $0) } ?? baseFocal * Double(zoom)
        }

        let format = primary.activeFormat
        let dimensions = photo.maxPhotoDimensions
        let minDuration = format.minExposureDuration.seconds
        let maxDuration = format.maxExposureDuration.seconds
        let torch = setup.position == .back ? primary : nil
        let result = CameraCapabilities(
            deviceName: primary.localizedName,
            setup: setup,
            baseFocalLength: baseFocal,
            maxPhotoWidth: Int(dimensions.width),
            maxPhotoHeight: Int(dimensions.height),
            isoRange: format.minISO...max(format.minISO, format.maxISO),
            exposureDurationRange: minDuration...max(minDuration, maxDuration),
            biasRange: primary.minExposureTargetBias...max(primary.minExposureTargetBias, primary.maxExposureTargetBias),
            supportsHEVC: photo.availablePhotoCodecTypes.contains(.hevc),
            supportsCustomExposure: primary.isExposureModeSupported(.custom),
            supportsManualFocus: primary.isLockingFocusWithCustomLensPositionSupported,
            supportsCameraControl: controlsAdded,
            hasTorch: torch?.hasTorch ?? false,
            supportsDualCapture: AVCaptureMultiCamSession.isMultiCamSupported,
            secondaryBaseFocalLength: secondary.map {
                CameraCapabilities.equivalentFocalLength(horizontalFieldOfViewDegrees: Double($0.activeFormat.videoFieldOfView))
            },
            supportsDepth: Self.depthCamera(setup.position) != nil,
            capturesDepth: depthActive
        )
        session = newSession
        photoOutput = photo
        secondaryPhotoOutput = secondaryPhoto
        device = primary
        torchDevice = torch
        capabilities = result
        return result
    }

    private static func useLargestPhotoDimensions(_ output: AVCapturePhotoOutput, device: AVCaptureDevice) {
        let largest = device.activeFormat.supportedMaxPhotoDimensions.max { lhs, rhs in
            Int(lhs.width) * Int(lhs.height) < Int(rhs.width) * Int(rhs.height)
        }
        if let largest { output.maxPhotoDimensions = largest }
        output.maxPhotoQualityPrioritization = .quality
    }

    /// Wählt für den Mehrkamera-Betrieb das Format mit den größten Fotos, bevorzugt im Verhältnis 4:3.
    private static func selectMultiCamFormat(_ device: AVCaptureDevice) throws {
        func photoArea(_ format: AVCaptureDevice.Format) -> Int {
            format.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
        }
        func isFourByThree(_ format: AVCaptureDevice.Format) -> Bool {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.height > 0 && abs(Double(size.width) / Double(size.height) - 4.0 / 3.0) < 0.02
        }
        let candidates = device.formats.filter(\.isMultiCamSupported)
        let preferred = candidates.filter(isFourByThree)
        guard let best = (preferred.isEmpty ? candidates : preferred).max(by: { photoArea($0) < photoArea($1) }) else {
            throw CameraError.dualUnavailable
        }
        try device.lockForConfiguration()
        device.activeFormat = best
        device.unlockForConfiguration()
    }

    /// Brennweite und Belichtungskorrektur über Camera Control, sofern das Gerät es anbietet.
    private func addCameraControls(to session: AVCaptureSession) -> Bool {
        guard session.supportsControls else { return false }
        let focal = AVCaptureIndexPicker(
            "Brennweite",
            symbolName: "camera.aperture",
            localizedIndexTitles: FocalLength.allCases.map { "\($0.rawValue) mm" }
        )
        focal.selectedIndex = FocalLength.allCases.firstIndex(of: .f50) ?? 0
        focal.setActionQueue(queue) { [weak self] index in
            self?.emit(.focalIndex(index))
        }
        let bias = AVCaptureSlider("Korrektur", symbolName: "plusminus.circle", in: -3...3, step: 1.0 / 3.0)
        bias.setActionQueue(queue) { [weak self] value in
            self?.emit(.bias(value))
        }
        var added = false
        for control in [focal, bias] as [AVCaptureControl] where session.canAddControl(control) {
            session.addControl(control)
            added = true
        }
        if added { session.setControlsDelegate(self, queue: queue) }
        return added
    }
}

extension CameraSession: AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}

/// Reicht Kamerabilder an den Renderer weiter. Läuft auf der Videoqueue.
private final class FrameTap: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let renderer: FilmRenderer
    private let gaze: GazeTracker
    private let live: LiveFrameSource

    init(renderer: FilmRenderer, gaze: GazeTracker, live: LiveFrameSource) {
        self.renderer = renderer
        self.gaze = gaze
        self.live = live
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        renderer.enqueue(pixelBuffer)
        gaze.consider(pixelBuffer)
        live.consider(pixelBuffer)
    }
}

/// Sammelt die Rückmeldungen einer einzelnen Aufnahme und meldet genau einmal das Ergebnis.
private final class PhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let fileExtension: String
    private let camera: CameraPosition
    private let completion: @Sendable (Result<CapturedPhoto, Error>) -> Void
    private var result: Result<CapturedPhoto, Error>?

    init(fileExtension: String, camera: CameraPosition, completion: @escaping @Sendable (Result<CapturedPhoto, Error>) -> Void) {
        self.fileExtension = fileExtension
        self.camera = camera
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            result = .failure(error)
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            result = .failure(CameraError.noPhotoData)
            return
        }
        let dimensions = photo.resolvedSettings.photoDimensions
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        let exposureTime = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        result = .success(CapturedPhoto(
            data: data,
            pixelWidth: Int(dimensions.width),
            pixelHeight: Int(dimensions.height),
            iso: iso,
            exposureTime: exposureTime,
            fileExtension: fileExtension,
            camera: camera,
            hasDepth: photo.depthData != nil
        ))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error, result == nil {
            completion(.failure(error))
        } else {
            completion(result ?? .failure(CameraError.noPhotoData))
        }
    }
}
