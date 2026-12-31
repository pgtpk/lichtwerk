import SwiftUI

/// Bildkontrolle der letzten Aufnahme: der gespeicherte Ausschnitt, die realen Aufnahmewerte, das Original zum Teilen.
struct ReviewView: View {
    let record: ShotRecord
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Palette.carbon.ignoresSafeArea()
            VStack(spacing: Spacing.m) {
                HStack {
                    Button("Schließen") { dismiss() }
                    Spacer()
                    ShareLink(item: url) { Text("Original teilen") }
                }
                .font(Typography.control)
                .foregroundStyle(Palette.ivory)
                .frame(minHeight: Spacing.touch)

                Group {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFit()
                    } else if failed {
                        Text("Die Aufnahme ließ sich nicht lesen. Die Originaldatei ist unverändert vorhanden.")
                            .font(Typography.value)
                            .foregroundStyle(Palette.silver)
                            .multilineTextAlignment(.center)
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: Spacing.m) {
                    Text("\(record.focalLength) mm")
                    if let time = record.exposureTime { Text(ExposureFormat.shutter(time)) }
                    if let iso = record.iso { Text("ISO \(Int(iso.rounded()))") }
                    Text(String(format: "%.1f MP", record.megapixels))
                }
                .font(Typography.tag)
                .foregroundStyle(Palette.silver)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, Spacing.s)
        }
        .task {
            let fileURL = self.url
            let crop = record.crop
            let loaded = await Task.detached(priority: .userInitiated) {
                ImageLoader.load(url: fileURL, crop: crop, maxPixelSize: 2400)
            }.value
            image = loaded?.cgImage
            failed = loaded == nil
        }
    }
}

/// Miniatur der letzten Aufnahme für die Taste links neben dem Auslöser.
struct ThumbnailView: View {
    let record: ShotRecord
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: record.id) {
            let fileURL = self.url
            let crop = record.crop
            let loaded = await Task.detached(priority: .utility) {
                ImageLoader.load(url: fileURL, crop: crop, maxPixelSize: 160)
            }.value
            withAnimation(Motion.fade) { image = loaded?.cgImage }
        }
    }
}
