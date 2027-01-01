import Foundation
import Photos

/// Sichert eine Bilddatei in die Fotos-App. Die App bittet nur um das Recht, Bilder hinzuzufügen;
/// lesen oder löschen kann sie dort nichts.
enum PhotoSaver {
    enum Outcome: Sendable {
        case saved, denied, failed
    }

    static func save(fileAt url: URL) async -> Outcome {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
            }
            return .saved
        } catch {
            return .failed
        }
    }
}
