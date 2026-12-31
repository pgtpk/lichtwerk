@preconcurrency import AVFoundation
import ImageIO

/// Besitzt die AVCaptureSession. Jeder veränderliche Zustand wird ausschließlich auf `queue` angefasst;
/// deshalb ist die Klasse `@unchecked Sendable`. Die Oberfläche spricht sie nur über ihre Methoden an.
final class CameraSession: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "form35.camera.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "form35.camera.video", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let renderer: FilmRenderer?
    private var frameTap: FrameTap?
    private var device: AVCaptureDevice?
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

    /// Richtet die Session beim ersten Aufruf ein und startet sie.
    func start() async throws -> CameraCapabilities {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let capabilities = try self.configureIfNeeded()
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

    // MARK: - Belichtung und Fokus

    private func configureDevice(_ body: @escaping @Sendable (AVCaptureDevice) -> Void) {
        queue.async {
            guard let device = self.device else { return }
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

    // MARK: - Aufnahme

    /// Nimmt ein Foto in der größten Auflösung des aktiven Formats auf.
    func capturePhoto() async throws -> CapturedPhoto {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, self.capabilities != nil else {
                    continuation.resume(throwing: CameraError.notRunning)
                    return
                }
                let useHEVC = self.photoOutput.availablePhotoCodecTypes.contains(.hevc)
                let settings = useHEVC
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                    : AVCapturePhotoSettings()
                settings.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
                settings.photoQualityPrioritization = self.photoOutput.maxPhotoQualityPrioritization
                let id = settings.uniqueID
                let processor = PhotoCaptureProcessor(fileExtension: useHEVC ? "heic" : "jpg") { result in
                    self.queue.async { self.inFlight[id] = nil }
                    continuation.resume(with: result)
                }
                self.inFlight[id] = processor
                self.photoOutput.capturePhoto(with: settings, delegate: processor)
            }
        }
    }

    // MARK: - Einrichtung (nur auf `queue`)

    private func configureIfNeeded() throws -> CameraCapabilities {
        if let capabilities { return capabilities }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: device)

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photoOutput) else {
            throw CameraError.cannotConfigure
        }
        session.addInput(input)
        session.addOutput(photoOutput)

        // Livebild für den Metal-Sucher. Späte Bilder werden verworfen, damit sich nichts staut.
        if let renderer, session.canAddOutput(videoOutput) {
            let tap = FrameTap(renderer: renderer)
            frameTap = tap
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(tap, queue: videoQueue)
            session.addOutput(videoOutput)
        }
        for output in [photoOutput, videoOutput] as [AVCaptureOutput] {
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }

        let format = device.activeFormat
        let largest = format.supportedMaxPhotoDimensions.max { lhs, rhs in
            Int(lhs.width) * Int(lhs.height) < Int(rhs.width) * Int(rhs.height)
        }
        if let largest { photoOutput.maxPhotoDimensions = largest }
        photoOutput.maxPhotoQualityPrioritization = .quality

        let controlsAdded = addCameraControls()

        let dimensions = photoOutput.maxPhotoDimensions
        let minDuration = format.minExposureDuration.seconds
        let maxDuration = format.maxExposureDuration.seconds
        let result = CameraCapabilities(
            deviceName: device.localizedName,
            baseFocalLength: CameraCapabilities.equivalentFocalLength(
                horizontalFieldOfViewDegrees: Double(format.videoFieldOfView)
            ),
            maxPhotoWidth: Int(dimensions.width),
            maxPhotoHeight: Int(dimensions.height),
            isoRange: format.minISO...max(format.minISO, format.maxISO),
            exposureDurationRange: minDuration...max(minDuration, maxDuration),
            biasRange: device.minExposureTargetBias...max(device.minExposureTargetBias, device.maxExposureTargetBias),
            supportsHEVC: photoOutput.availablePhotoCodecTypes.contains(.hevc),
            supportsCustomExposure: device.isExposureModeSupported(.custom),
            supportsManualFocus: device.isLockingFocusWithCustomLensPositionSupported,
            supportsCameraControl: controlsAdded
        )
        self.device = device
        self.capabilities = result
        return result
    }

    /// Brennweite und Belichtungskorrektur über Camera Control, sofern das Gerät es anbietet.
    private func addCameraControls() -> Bool {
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

    init(renderer: FilmRenderer) {
        self.renderer = renderer
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        renderer.enqueue(pixelBuffer)
    }
}

/// Sammelt die Rückmeldungen einer einzelnen Aufnahme und meldet genau einmal das Ergebnis.
private final class PhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let fileExtension: String
    private let completion: @Sendable (Result<CapturedPhoto, Error>) -> Void
    private var result: Result<CapturedPhoto, Error>?

    init(fileExtension: String, completion: @escaping @Sendable (Result<CapturedPhoto, Error>) -> Void) {
        self.fileExtension = fileExtension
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
            fileExtension: fileExtension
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
