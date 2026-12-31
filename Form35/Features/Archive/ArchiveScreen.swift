import SwiftUI

/// Archive: jede Rolle als Kontaktbogen. Antippen öffnet die Einzelansicht mit Metadaten und Export.
struct ArchiveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var newestFirst = true
    @State private var share: ShareItem?
    @State private var busyRoll: UUID?

    private var library: Library { app.library }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 4)

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                tools
                ScrollView {
                    LazyVStack(spacing: 24) {
                        let rolls = visibleRolls
                        if rolls.isEmpty {
                            Text("Keine Aufnahmen für diese Auswahl.")
                                .font(Typography.value)
                                .foregroundStyle(theme.dim)
                                .padding(.top, 48)
                        }
                        ForEach(rolls) { roll in
                            rollSection(roll)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 44)
                }
                .scrollIndicators(.hidden)
            }

            if let shot = library.shots.first(where: { $0.id == app.archiveShotID }) {
                ShotDetail(shot: shot, share: $share)
                    .background(theme.body)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(Motion.settle, value: app.archiveShotID)
        .sheet(item: $share) { item in
            ActivitySheet(url: item.url)
        }
    }

    // MARK: - Suche und Sortierung

    private var tools: some View {
        HStack(spacing: 8) {
            TextField("Film, Rolle, Brennweite", text: $query)
                .font(.system(size: 14))
                .foregroundStyle(theme.ink)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            toolButton("Favoriten", active: favoritesOnly) { favoritesOnly.toggle() }
            toolButton(newestFirst ? "Neu" : "Alt", active: false) { newestFirst.toggle() }
                .accessibilityLabel("Sortierung umkehren")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private func toolButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typography.control)
                .foregroundStyle(active ? theme.body : theme.dim)
                .padding(.horizontal, 12)
                .frame(minWidth: 52, minHeight: 46)
                .background(active ? theme.ink : theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var visibleRolls: [Roll] {
        let rolls = library.rolls.filter { roll in
            let all = library.shots(in: roll)
            return !all.isEmpty && (!isFiltering || !matching(all, in: roll).isEmpty)
        }
        return newestFirst ? rolls.reversed() : rolls
    }

    private var isFiltering: Bool { favoritesOnly || !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private func matching(_ shots: [ShotRecord], in roll: Roll) -> [ShotRecord] {
        ArchiveFilter.apply(
            shots, query: query, favoritesOnly: favoritesOnly, rollNumber: roll.number,
            filmName: { library.profiles.film($0).name }, lensName: { library.profiles.lens($0).name }
        )
    }

    // MARK: - Kontaktbogen

    private func rollTitle(_ roll: Roll) -> String {
        let name = roll.filmID.map { library.profiles.film($0).name } ?? "Digital"
        return String(format: "Rolle %03d · ", roll.number) + name
    }

    private func rollSection(_ roll: Roll) -> some View {
        let all = library.shots(in: roll)
        let shots = roll.isDeveloped ? matching(all, in: roll) : all
        return VStack(alignment: .leading, spacing: 10) {
            Text(rollTitle(roll))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.ink)
            Text(roll.isDeveloped
                 ? "\(roll.mode.title) · \(roll.createdAt.formatted(date: .numeric, time: .omitted)) · \(shots.count)"
                 : "\(roll.mode.title) · \(RollLogic.counterText(roll, exposed: all.count)) · nicht entwickelt")
                .font(Typography.tag)
                .foregroundStyle(theme.dim)

            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(shots) { shot in
                    if roll.isDeveloped {
                        Button {
                            app.archiveShotID = shot.id
                        } label: {
                            cell(shot, developed: true)
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel("Aufnahme \(shot.frameNumber)\(shot.favorite ? ", Favorit" : "")")
                    } else {
                        cell(shot, developed: false)
                            .accessibilityLabel("Aufnahme \(shot.frameNumber), nicht entwickelt")
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            if roll.isDeveloped {
                HStack(spacing: 8) {
                    WideButton(title: busyRoll == roll.id ? "Wird erstellt" : "Kontaktbogen JPEG", prominent: false) {
                        exportSheet(roll, pdf: false)
                    }
                    WideButton(title: "Kontaktbogen PDF", prominent: false) {
                        exportSheet(roll, pdf: true)
                    }
                }
                .disabled(busyRoll != nil)
            }
        }
    }

    private func cell(_ shot: ShotRecord, developed: Bool) -> some View {
        Color(hex: 0x1A1A19)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if developed { DevelopedImage(shot: shot, maxLongSide: 300, fill: true) }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                Text(String(format: "%02d", shot.frameNumber))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.brass)
                    .padding(3)
            }
            .overlay {
                if shot.favorite {
                    Ellipse()
                        .strokeBorder(Palette.signalRed, lineWidth: 1.5)
                        .padding(4)
                }
            }
    }

    private func exportSheet(_ roll: Roll, pdf: Bool) {
        guard let developer = app.developer else { return }
        let shots = library.shots(in: roll)
        let title = "Form 35    " + rollTitle(roll) + "    " + roll.createdAt.formatted(date: .numeric, time: .omitted)
        let name = String(format: "form35-kontaktbogen-r%03d.", roll.number) + (pdf ? "pdf" : "jpg")
        let profiles = library.profiles
        busyRoll = roll.id
        Task {
            var frames: [ContactSheetRenderer.Frame] = []
            for shot in shots {
                if let image = await developer.image(for: shot, maxLongSide: 360)?.cgImage {
                    frames.append(.init(number: shot.frameNumber, image: image, favorite: shot.favorite, caption: profiles.film(shot.filmID).name))
                }
            }
            let sheetFrames = frames
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                let data = pdf ? ContactSheetRenderer.pdf(title: title, frames: sheetFrames) : ContactSheetRenderer.jpeg(title: title, frames: sheetFrames)
                return try? Exporter.writeTemporary(data, name: name)
            }.value
            busyRoll = nil
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Der Kontaktbogen ließ sich nicht erstellen."
            }
        }
    }
}

/// Suche und Favoritenfilter des Archivs, ohne Oberfläche.
enum ArchiveFilter {
    static func apply(_ shots: [ShotRecord], query: String, favoritesOnly: Bool, rollNumber: Int,
                      filmName: (String) -> String, lensName: (String) -> String) -> [ShotRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return shots.filter { shot in
            if favoritesOnly, !shot.favorite { return false }
            if needle.isEmpty { return true }
            let haystack = [
                filmName(shot.filmID), lensName(shot.lensID), "rolle \(rollNumber)",
                "\(shot.focalLength) mm", String(format: "%02d", shot.frameNumber)
            ].joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
    }
}

/// Einzelansicht: das entwickelte Bild, reale und simulierte Werte getrennt, Export.
private struct ShotDetail: View {
    let shot: ShotRecord
    @Binding var share: ShareItem?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale
    @State private var fullSize = false
    @State private var exporting = false

    private var library: Library { app.library }

    var body: some View {
        let film = library.profiles.film(shot.filmID)
        let lens = library.profiles.lens(shot.lensID)
        VStack(spacing: 0) {
            Group {
                if fullSize {
                    // 100 %: ein Bildpunkt der Datei auf einem Bildpunkt des Displays.
                    ScrollView([.horizontal, .vertical]) {
                        DevelopedImage(shot: shot, maxLongSide: 3000)
                            .frame(
                                width: CGFloat(min(shot.cropPixelSize.width, 2000)) / displayScale,
                                height: CGFloat(min(shot.cropPixelSize.height, 3000)) / displayScale
                            )
                    }
                } else {
                    DevelopedImage(shot: shot, maxLongSide: 1600)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .background(Color.black)
            .clipped()

            HStack(spacing: 2) {
                bar("‹ Zurück") { app.archiveShotID = nil }
                bar(shot.favorite ? "Favorit ●" : "Favorit") { Task { await library.toggleFavorite(shot) } }
                bar(fullSize ? "Ganz" : "100 %") { fullSize.toggle() }
                bar("Entwickeln") { app.openInDarkroom(shot) }
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button(format.title) { export(format, film: film, lens: lens) }
                    }
                    Button("Original") {
                        if let url = app.originalURL(for: shot) { share = ShareItem(url: url) }
                    }
                } label: {
                    Text(exporting ? "…" : "Export")
                        .font(Typography.control)
                        .foregroundStyle(theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .disabled(exporting)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            ScrollView {
                HStack(alignment: .top, spacing: 20) {
                    column("Aufnahme (real)", rows: [
                        ("Zeit", shot.exposureTime.map(ExposureFormat.shutter) ?? "–"),
                        ("Sensor-ISO", shot.iso.map { "\(Int($0.rounded()))" } ?? "–"),
                        ("Brennweite", "\(shot.focalLength) mm äquiv."),
                        ("Korrektur", ExposureFormat.stops(shot.exposureBias)),
                        ("Ausschnitt", String(format: "%.1f MP", shot.megapixels)),
                        ("Pixel", "\(shot.cropPixelSize.width) × \(shot.cropPixelSize.height)"),
                        ("Datum", shot.capturedAt.formatted(date: .numeric, time: .shortened))
                    ])
                    column("Film (simuliert)", rows: [
                        ("Rolle", String(format: "%03d / %02d", library.roll(for: shot)?.number ?? 0, shot.frameNumber)),
                        ("Film", film.name),
                        ("Nennwert", "ISO \(film.iso)"),
                        ("Objektiv", lens.name),
                        ("Filter", film.isMonochrome ? shot.settings.filter.title : "entfällt"),
                        ("Push/Pull", ExposureFormat.stops(shot.settings.push)),
                        ("Korn-Seed", "\(shot.seed)")
                    ])
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func bar(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typography.control)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    private func column(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
                .padding(.bottom, 3)
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(theme.dim)
                    Spacer(minLength: 4)
                    Text(row.1).foregroundStyle(theme.ink)
                }
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Entwickelt in voller Größe des Ausschnitts, begrenzt auf die größte Exportseite, und reicht die Datei an das Share Sheet.
    private func export(_ format: ExportFormat, film: FilmProfile, lens: LensProfile) {
        guard let developer = app.developer else { return }
        let roll = library.roll(for: shot)
        let longSide = min(max(shot.cropPixelSize.width, shot.cropPixelSize.height), Developer.maximumExportSide)
        let record = self.shot
        exporting = true
        Task {
            let developed = await developer.image(for: record, maxLongSide: longSide)
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                guard let developed else { return nil }
                let metadata = Exporter.metadata(shot: record, film: film, lens: lens)
                guard let data = try? Exporter.data(image: developed.cgImage, format: format, metadata: metadata) else { return nil }
                return try? Exporter.writeTemporary(data, name: Exporter.fileName(shot: record, roll: roll, format: format))
            }.value
            exporting = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Der Export ist fehlgeschlagen. Die Aufnahme ist unverändert vorhanden."
            }
        }
    }
}
