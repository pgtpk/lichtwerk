@preconcurrency import AVFoundation
import ImageIO

/// Besitzt die AVCaptureSession. Jeder veränderliche Zustand wird ausschließlich auf `queue` angefasst;
/// deshalb ist die Klasse `@unchecked Sendable`. Die Oberfläche spricht sie nur über die async-Methoden an.
final class CameraSession: NSObject, @unchecked Sendable {
    /// Für die Vorschau-Ebene. Konfiguriert wird nur auf `queue`.
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "lichtwerk.camera.session", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var capabilities: CameraCapabilities?
    private var inFlight: [Int64: PhotoCaptureProcessor] = [:]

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
                    offset: device.exposureTargetOffset
                ))
            }
        }
    }

    /// Belichtungskorrektur in Blendenstufen, auf den Bereich des Geräts begrenzt.
    func setExposureBias(_ stops: Float) {
        queue.async {
            guard let device = self.device else { return }
            let clamped = min(max(stops, device.minExposureTargetBias), device.maxExposureTargetBias)
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Die Kamera gehört gerade einer anderen App; der Wert wird beim nächsten Setzen übernommen.
            }
        }
    }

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

        let format = device.activeFormat
        let largest = format.supportedMaxPhotoDimensions.max { lhs, rhs in
            Int(lhs.width) * Int(lhs.height) < Int(rhs.width) * Int(rhs.height)
        }
        if let largest { photoOutput.maxPhotoDimensions = largest }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }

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
            supportsHEVC: photoOutput.availablePhotoCodecTypes.contains(.hevc)
        )
        self.device = device
        self.capabilities = result
        return result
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
