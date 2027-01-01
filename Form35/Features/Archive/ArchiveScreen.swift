import SwiftUI

/// Archive. Öffnet mit der zuletzt aufgenommenen Aufnahme im Vollbild; seitlich wischen blättert,
/// zwei Finger zoomen, nach oben wischen zeigt die Aufnahmedaten. Zwei Finger zusammenziehen führt auf den
/// Kontaktbogen: alle Aufnahmen als Filmstreifen, mit Suche nach Tags und Mehrfachauswahl.
struct ArchiveScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.safeInsets) private var insets

    @State private var selection: UUID?
    @State private var zoomed = false
    @State private var showInfo = false
    @State private var share: ShareItem?
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    /// Mehrfachauswahl auf dem Kontaktbogen.
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var confirmDeletePicked = false
    @State private var progress: String?

    private var library: Library { app.library }

    var body: some View {
        ZStack {
            if library.shots.isEmpty {
                theme.body
                Text("Noch keine Aufnahme.")
                    .font(Typography.value)
                    .foregroundStyle(theme.dim)
            } else if app.archiveGrid {
                sheet
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            } else {
                // Das Bild wächst aus dem Bogen heraus und sinkt beim Schließen dorthin zurück.
                pager
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
        }
        .animation(Motion.settle, value: app.archiveGrid)
        .onAppear {
            selection = app.archiveShotID ?? library.shots.last?.id
            searching = !app.archiveQuery.isEmpty
            app.tagPending()
        }
        .onChange(of: app.archiveGrid) { _, grid in
            if !grid { endSelecting() }
        }
        .confirmationDialog(
            picked.count == 1 ? "Diese Aufnahme löschen?" : "\(picked.count) Aufnahmen löschen?",
            isPresented: $confirmDeletePicked, titleVisibility: .visible
        ) {
            Button("Löschen", role: .destructive) { deletePicked() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Originale und Entwicklungen werden endgültig entfernt.")
        }
        .onChange(of: app.archiveShotID) { _, id in
            if let id { selection = id }
        }
        .sheet(item: $share) { item in
            ActivitySheet(urls: item.urls)
        }
        .confirmationDialog("Diese Aufnahme löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Aufnahme löschen", role: .destructive) {
                if let shot = current { delete(shot) }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Original und Entwicklung werden endgültig entfernt.")
        }
        .sheet(isPresented: $showInfo) {
            if let shot = current {
                ShotInfo(shot: shot)
                    .environment(\.theme, theme)
                    .presentationDetents([.height(480)])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(theme.panel)
            }
        }
    }

    private var current: ShotRecord? {
        pagerShots.first { $0.id == selection } ?? pagerShots.last
    }

    /// Was sich durchblättern lässt. Mit Favoritenfilter nur die Favoriten; die gerade gezeigte Aufnahme
    /// bleibt stehen, auch wenn ihr Herz eben entfernt wurde.
    private var pagerShots: [ShotRecord] {
        ArchiveFilter.pager(
            library.shots, favoritesOnly: app.archiveFavoritesOnly, keeping: selection,
            query: app.archiveQuery, profiles: library.profiles
        )
    }

    // MARK: - Einzelbild

    private var pager: some View {
        ZStack {
            Color.black

            TabView(selection: $selection) {
                ForEach(pagerShots) { shot in
                    ShotPage(shot: shot, onTap: {
                        withAnimation(Motion.fade) { app.chromeHidden.toggle() }
                    }, onZoomChange: { value in
                        if shot.id == selection { zoomed = value }
                    }, onPinchClose: {
                        withAnimation(Motion.settle) { app.archiveGrid = true }
                    })
                    .tag(Optional(shot.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // Nach oben wischen öffnet die Aufnahmedaten, solange nicht gezoomt ist.
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                let dy = value.translation.height
                guard !zoomed, dy < -70, abs(dy) > abs(value.translation.width) * 1.5 else { return }
                showInfo = true
            })

            if let shot = current {
                pagerChrome(shot)
                    .opacity(app.chromeHidden ? 0 : 1)
                    .allowsHitTesting(!app.chromeHidden)
            }
        }
        .onChange(of: selection) { _, _ in zoomed = false }
    }

    private func pagerChrome(_ shot: ShotRecord) -> some View {
        let shots = pagerShots
        let index = (shots.firstIndex { $0.id == shot.id } ?? 0) + 1
        return VStack(spacing: 0) {
            HStack {
                glyph("chevron.left", label: "Zum Kontaktbogen") {
                    app.archiveGrid = true
                }
                Spacer()
                TagLabel(
                    text: (app.archiveFavoritesOnly ? "Favoriten  " : "") + (app.archiveQuery.isEmpty ? "" : app.archiveQuery + "  ")
                        + String(format: "%03d / %03d", index, shots.count)
                )
                    .padding(.trailing, Spacing.s)
            }
            .padding(.top, insets.top + MenuBar.height + Spacing.xxs)
            .padding(.horizontal, Spacing.xxs)

            Spacer()

            Button { showInfo = true } label: {
                Capsule()
                    .fill(Palette.ivory.opacity(0.55))
                    .frame(width: 36, height: 4)
                    .frame(width: 88, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Aufnahmedaten zeigen")

            HStack(spacing: 0) {
                glyph("camera", label: "Zur Kamera") {
                    app.show(.camera)
                }
                Spacer()
                glyph("trash", label: "Aufnahme löschen") {
                    confirmDelete = true
                }
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button(format.title) { export(shot, format: format) }
                    }
                    Button("Original") {
                        if let url = app.originalURL(for: shot) { share = ShareItem(url: url) }
                    }
                } label: {
                    Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(Palette.ivory)
                        .frame(width: 56, height: Spacing.touch)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityLabel("Exportieren")
                glyph("slider.horizontal.3", label: "Im Darkroom entwickeln") {
                    app.openInDarkroom(shot)
                }
                glyph(shot.favorite ? "heart.fill" : "heart", label: shot.favorite ? "Favorit entfernen" : "Als Favorit markieren") {
                    app.camera.haptics.detent()
                    Task { await library.toggleFavorite(shot) }
                }
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.bottom, insets.bottom + Spacing.xxs)
        }
        .background(alignment: .bottom) {
            // Ruhiger Grund unter den Symbolen, damit sie auf hellen Bildern lesbar bleiben.
            Palette.carbon.opacity(0.45)
                .frame(height: insets.bottom + Spacing.touch + 32)
                .allowsHitTesting(false)
        }
    }

    private func glyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Motion.settle) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Palette.ivory)
                .frame(width: 56, height: Spacing.touch)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    // MARK: - Kontaktbogen

    /// Die Aufnahmen des Bogens in zeitlicher Folge, nach Favoriten und Suche gefiltert.
    private var sheetShots: [ShotRecord] {
        let profiles = library.profiles
        let query = app.archiveQuery
        return library.shots.filter { shot in
            (!app.archiveFavoritesOnly || shot.favorite) && ShotTags.matches(query, shot: shot, profiles: profiles)
        }
    }

    private var sheet: some View {
        let shots = sheetShots
        let strips = ContactSheet.strips(shots)
        return VStack(spacing: 0) {
            sheetHeader(count: shots.count)
                .padding(.top, insets.top + MenuBar.height + Spacing.xs)
                .padding(.bottom, Spacing.xs)
                .animation(Motion.quick, value: searching)
                .animation(Motion.quick, value: selecting)

            if searching, !selecting {
                suggestions
            }

            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(strips) { strip in
                            ContactStrip(
                                strip: strip, filmName: library.profiles.film(strip.filmID).name,
                                current: selection, selecting: selecting, picked: picked,
                                onTap: { shot in tapFrame(shot) },
                                onHold: { shot in
                                    app.camera.haptics.press()
                                    withAnimation(Motion.quick) {
                                        selecting = true
                                        picked.insert(shot.id)
                                    }
                                }
                            )
                            .id(strip.id)
                        }
                        if shots.isEmpty {
                            Text(app.archiveQuery.isEmpty ? "Noch keine Favoriten." : "Keine Aufnahme passt zu „\(app.archiveQuery)“.")
                                .font(Typography.value)
                                .foregroundStyle(theme.dim)
                                .padding(.top, Spacing.xl)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, insets.bottom + (selecting ? 84 : Spacing.l))
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
                .onAppear {
                    // Der Bogen öffnet an der Stelle des zuletzt gezeigten Bilds.
                    if let id = ContactSheet.stripID(of: selection, in: strips) { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
        .background(theme.body)
        .overlay(alignment: .bottom) {
            if selecting {
                selectionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.settle, value: selecting)
    }

    /// Ein Tipp öffnet das Bild; beim Auswählen wählt er es an oder ab.
    private func tapFrame(_ shot: ShotRecord) {
        if selecting {
            app.camera.haptics.detent()
            if picked.contains(shot.id) {
                picked.remove(shot.id)
            } else {
                picked.insert(shot.id)
            }
            return
        }
        searchFocused = false
        selection = shot.id
        app.archiveShotID = shot.id
        withAnimation(Motion.settle) { app.archiveGrid = false }
    }

    private func endSelecting() {
        selecting = false
        picked = []
    }

    @ViewBuilder
    private func sheetHeader(count: Int) -> some View {
        HStack(spacing: 0) {
            if selecting {
                Text(picked.isEmpty ? "Aufnahmen wählen" : (picked.count == 1 ? "1 gewählt" : "\(picked.count) gewählt"))
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.ink)
                    .contentTransition(.numericText())
                Spacer()
                Button("Fertig") {
                    withAnimation(Motion.quick) { endSelecting() }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.ink)
                .frame(minWidth: Spacing.touch, minHeight: Spacing.touch)
                .padding(.trailing, Spacing.xs)
            } else if searching {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.dim)
                    TextField("Tag suchen", text: Binding(get: { app.archiveQuery }, set: { app.archiveQuery = $0 }))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .tint(Palette.signalRed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { searchFocused = false }
                    Button {
                        app.archiveQuery = ""
                        searchFocused = false
                        searching = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(theme.dim)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Suche beenden")
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .frame(height: 40)
                .background(theme.fill)
                .clipShape(Capsule())
                .padding(.trailing, 12)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                Text(count == 1 ? "1 Aufnahme" : "\(count) Aufnahmen")
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.dim)
                    .contentTransition(.numericText())
                Spacer()
                gridGlyph("magnifyingglass", label: "Tags durchsuchen") {
                    searching = true
                    searchFocused = true
                }
                gridGlyph(app.archiveFavoritesOnly ? "heart.fill" : "heart", label: "Nur Favoriten") {
                    withAnimation(Motion.quick) { app.archiveFavoritesOnly.toggle() }
                }
                gridGlyph("checkmark.circle", label: "Mehrere auswählen") {
                    withAnimation(Motion.quick) { selecting = true }
                }
                Menu {
                    Button("Kontaktbogen als JPEG") { exportSheet(pdf: false) }
                    Button("Kontaktbogen als PDF") { exportSheet(pdf: true) }
                } label: {
                    Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(theme.ink)
                        .frame(width: Spacing.touch, height: Spacing.touch)
                }
                .disabled(busy || count == 0)
                .accessibilityLabel("Kontaktbogen exportieren")
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, Spacing.xs)
        .frame(height: Spacing.touch)
    }

    /// Während der Eingabe: Tags des Archivs, die zur Suche passen. Ein Tipp übernimmt den Tag.
    @ViewBuilder
    private var suggestions: some View {
        let found = ShotTags.suggestions(for: app.archiveQuery, in: library.shots, profiles: library.profiles)
        if !found.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.m) {
                    ForEach(found, id: \.self) { tag in
                        Button(tag) {
                            app.archiveQuery = tag
                            searchFocused = false
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.dim)
                        .frame(height: 32)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, Spacing.xxs)
            .transition(.opacity)
        }
    }

    /// Was mit den gewählten Aufnahmen geschieht: teilen oder sichern über das Share Sheet von iOS, oder löschen.
    private var selectionBar: some View {
        HStack(spacing: 0) {
            Button {
                confirmDeletePicked = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 64, height: Spacing.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Gewählte Aufnahmen löschen")
            Spacer()
            if let progress {
                Text(progress)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .contentTransition(.numericText())
            }
            Spacer()
            Menu {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.title) { sharePicked(format: format) }
                }
            } label: {
                Image(systemName: busy ? "ellipsis" : "square.and.arrow.up")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 64, height: Spacing.touch)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Gewählte Aufnahmen teilen oder sichern")
        }
        .foregroundStyle(Palette.ivory)
        .disabled(picked.isEmpty || busy)
        .opacity(picked.isEmpty ? 0.45 : 1)
        .padding(.horizontal, Spacing.s)
        .frame(height: 56)
        .background(Palette.carbon.opacity(0.92))
        .clipShape(Capsule())
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, insets.bottom + Spacing.xs)
    }

    private func gridGlyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(theme.ink)
                .frame(width: Spacing.touch, height: Spacing.touch)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }

    /// Entwickelt die gewählten Aufnahmen nacheinander und reicht sie gemeinsam an das Share Sheet.
    private func sharePicked(format: ExportFormat) {
        let shots = library.shots.filter { picked.contains($0.id) }
        guard !shots.isEmpty else { return }
        busy = true
        Task {
            var urls: [URL] = []
            for (index, shot) in shots.enumerated() {
                progress = "\(index + 1) / \(shots.count)"
                if let url = await exportFile(shot, format: format) { urls.append(url) }
            }
            busy = false
            progress = nil
            if urls.isEmpty {
                library.notice = "Der Export ist fehlgeschlagen. Die Aufnahmen sind unverändert vorhanden."
            } else {
                if urls.count < shots.count {
                    library.notice = "\(shots.count - urls.count) Aufnahmen ließen sich nicht exportieren."
                }
                share = ShareItem(urls: urls)
            }
        }
    }

    private func deletePicked() {
        let shots = library.shots.filter { picked.contains($0.id) }
        Task {
            for shot in shots { _ = await library.delete(shot) }
            app.camera.haptics.detent()
            withAnimation(Motion.settle) {
                endSelecting()
                if let selection, !library.shots.contains(where: { $0.id == selection }) {
                    self.selection = library.shots.last?.id
                    app.archiveShotID = self.selection
                }
            }
        }
    }

    // MARK: - Löschen

    /// Löscht die Aufnahme und zeigt danach die benachbarte.
    private func delete(_ shot: ShotRecord) {
        let shots = pagerShots
        let index = shots.firstIndex { $0.id == shot.id } ?? 0
        let neighbour = index + 1 < shots.count ? shots[index + 1].id : (index > 0 ? shots[index - 1].id : nil)
        Task {
            guard await library.delete(shot) else { return }
            app.camera.haptics.detent()
            withAnimation(Motion.settle) {
                selection = neighbour
                app.archiveShotID = neighbour
                if neighbour == nil { app.chromeHidden = false }
            }
        }
    }

    // MARK: - Export

    /// Entwickelt in voller Größe des Ausschnitts, begrenzt auf die größte Exportseite, und reicht die Datei an das Share Sheet.
    private func export(_ shot: ShotRecord, format: ExportFormat) {
        busy = true
        Task {
            let url = await exportFile(shot, format: format)
            busy = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Der Export ist fehlgeschlagen. Die Aufnahme ist unverändert vorhanden."
            }
        }
    }

    /// Entwickelt eine Aufnahme und schreibt sie als Datei für das Share Sheet.
    private func exportFile(_ shot: ShotRecord, format: ExportFormat) async -> URL? {
        guard let developer = app.developer else { return nil }
        let film = library.profiles.film(shot.filmID)
        let lens = library.profiles.lens(shot.lensID)
        let roll = library.roll(for: shot)
        let longSide = min(max(shot.cropPixelSize.width, shot.cropPixelSize.height), Developer.maximumExportSide)
        // Ortsstempel nur, wenn er eingeschaltet ist und die Aufnahme einen Ort trägt.
        let defaults = UserDefaults.standard
        let stampText = defaults.bool(forKey: Pref.stampOnExport)
            ? shot.place?.text(withCoordinates: defaults.bool(forKey: Pref.showCoordinates)) : nil
        let developed = await developer.image(for: shot, maxLongSide: longSide)
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let developed else { return nil }
            let metadata = Exporter.metadata(shot: shot, film: film, lens: lens)
            let image = stampText.map { Exporter.stamp(developed.cgImage, text: $0) } ?? developed.cgImage
            guard let data = try? Exporter.data(image: image, format: format, metadata: metadata) else { return nil }
            return try? Exporter.writeTemporary(data, name: Exporter.fileName(shot: shot, roll: roll, format: format))
        }.value
    }

    private func exportSheet(pdf: Bool) {
        guard let developer = app.developer else { return }
        let shots = sheetShots
        let title = "form 35    " + Date().formatted(date: .numeric, time: .omitted) + (app.archiveFavoritesOnly ? "    Favoriten" : "")
        let name = "form35-kontaktbogen." + (pdf ? "pdf" : "jpg")
        let profiles = library.profiles
        busy = true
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
            busy = false
            if let url {
                share = ShareItem(url: url)
            } else {
                library.notice = "Der Kontaktbogen ließ sich nicht erstellen."
            }
        }
    }
}

/// Eine Seite des Archivs: das entwickelte Bild, zoombar.
private struct ShotPage: View {
    let shot: ShotRecord
    let onTap: () -> Void
    let onZoomChange: (Bool) -> Void
    var onPinchClose: () -> Void = {}

    @Environment(AppModel.self) private var app
    @State private var image: CGImage?
    @State private var failed = false

    private var key: String { ThumbnailCache.key(shot, size: 2400) }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                ZoomableImage(image: image, onTap: onTap, onZoomChange: onZoomChange, onPinchClose: onPinchClose)
            } else if failed {
                Text("Die Aufnahme ließ sich nicht entwickeln. Das Original ist unverändert vorhanden.")
                    .font(Typography.value)
                    .foregroundStyle(Palette.silver)
                    .multilineTextAlignment(.center)
                    .padding(Spacing.xl)
            } else {
                // Bis das große Bild steht, zeigt die Seite die Miniatur.
                DevelopedImage(shot: shot, maxLongSide: 300)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        }
        .ignoresSafeArea()
        .task(id: key) {
            if let cached = app.thumbnails.image(for: key) {
                image = cached
                return
            }
            guard let developer = app.developer else {
                failed = true
                return
            }
            let result = await developer.image(for: shot, maxLongSide: 2400)?.cgImage
            guard !Task.isCancelled else { return }
            if let result {
                app.thumbnails.store(result, for: key)
                image = result
            } else {
                failed = true
            }
        }
    }
}

/// Aufnahmedaten: reale Werte links, simulierte Filmwerte rechts.
private struct ShotInfo: View {
    let shot: ShotRecord

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var adding = false
    @State private var newTag = ""

    var body: some View {
        let profiles = app.library.profiles
        let film = profiles.film(shot.filmID)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline) {
                Text(film.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Spacer()
                Text(String(format: "%03d", shot.frameNumber))
                    .font(.system(size: 20, weight: .regular).monospacedDigit())
                    .foregroundStyle(theme.dim)
            }
            FilmWedge(film: film, steps: 21)
                .frame(height: 10)
                .clipShape(Capsule())
            HStack(alignment: .top, spacing: 24) {
                column("Aufnahme", rows: [
                    ("Zeit", shot.exposureTime.map(ExposureFormat.shutter) ?? "–"),
                    ("Sensor-ISO", shot.iso.map { "\(Int($0.rounded()))" } ?? "–"),
                    ("Brennweite", "\(shot.focalLength) mm"),
                    ("Korrektur", ExposureFormat.stops(shot.exposureBias)),
                    ("Kamera", shot.camera.title),
                    ("Ort", shot.place?.name ?? shot.place?.coordinateText ?? "–"),
                    ("Größe", String(format: "%.1f MP", shot.megapixels)),
                    ("Datum", shot.capturedAt.formatted(date: .numeric, time: .shortened))
                ])
                column("Simulation", rows: [
                    ("Film", film.name),
                    ("Nennwert", "ISO \(film.iso)"),
                    ("Objektiv", profiles.lens(shot.lensID).name),
                    ("Filter", film.isMonochrome ? shot.settings.filter.title : "–"),
                    ("Push/Pull", ExposureFormat.stops(shot.settings.push)),
                    ("Korn-Seed", "\(shot.seed)")
                ])
            }
            tagRow
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
        .alert("Tag hinzufügen", isPresented: $adding) {
            TextField("Tag", text: $newTag)
            Button("Hinzufügen") {
                let tags = ShotTags.adding(newTag, to: shot.tags)
                newTag = ""
                Task { await app.library.setTags(tags, for: shot.id) }
            }
            Button("Abbrechen", role: .cancel) { newTag = "" }
        }
    }

    /// Erkannte und eigene Tags lassen sich antippen und entfernen; die abgeleiteten stehen dahinter und bleiben.
    private var tagRow: some View {
        let own = shot.tags ?? []
        let ownKeys = Set(own.map { $0.lowercased() })
        let derived = ShotTags.derived(for: shot, profiles: app.library.profiles).filter { !ownKeys.contains($0.lowercased()) }
        return VStack(alignment: .leading, spacing: 7) {
            Text("Tags")
                .font(Typography.label)
                .foregroundStyle(theme.dim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(own, id: \.self) { tag in
                        Button {
                            let remaining = own.filter { $0 != tag }
                            Task { await app.library.setTags(remaining, for: shot.id) }
                        } label: {
                            HStack(spacing: 5) {
                                Text(tag)
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(theme.dim)
                            }
                            .tagChip(ink: theme.ink, fill: theme.fill)
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel("Tag \(tag) entfernen")
                    }
                    ForEach(derived, id: \.self) { tag in
                        Text(tag)
                            .tagChip(ink: theme.dim, fill: .clear)
                            .overlay(Capsule().strokeBorder(theme.line))
                    }
                    Button { adding = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .tagChip(ink: Palette.signalRed, fill: theme.fill)
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel("Tag hinzufügen")
                }
            }
            if shot.tags == nil {
                Text("Motive werden noch erkannt.")
                    .font(Typography.label)
                    .foregroundStyle(theme.dim)
            }
        }
    }

    private func column(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(Typography.label)
                .foregroundStyle(theme.dim)
                .padding(.bottom, 2)
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(theme.dim)
                    Spacer(minLength: 4)
                    Text(row.1).foregroundStyle(theme.ink)
                }
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View {
    func tagChip(ink: Color, fill: Color) -> some View {
        font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(fill)
            .clipShape(Capsule())
    }
}

/// Suche und Favoritenfilter über Aufnahmen, ohne Oberfläche.
enum ArchiveFilter {
    /// Die Aufnahmen zum Durchblättern. Mit Favoriten- oder Tagfilter nur die passenden und die gerade gezeigte
    /// Aufnahme; passt keine, bleibt alles sichtbar, damit das Archiv nie leer erscheint.
    static func pager(_ shots: [ShotRecord], favoritesOnly: Bool, keeping current: UUID?,
                      query: String = "", profiles: ProfileLibrary? = nil) -> [ShotRecord] {
        guard favoritesOnly || !query.isEmpty else { return shots }
        let matching = shots.filter { shot in
            if shot.id == current { return true }
            if favoritesOnly, !shot.favorite { return false }
            if let profiles, !ShotTags.matches(query, shot: shot, profiles: profiles) { return false }
            return true
        }
        return matching.isEmpty ? shots : matching
    }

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
