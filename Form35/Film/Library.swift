import Foundation
import Observation

/// Filme, Objektive, Aufnahmen und Rezepte: der Zustand hinter Filmmenü, Darkroom und Archive.
@MainActor
@Observable
final class Library {
    let profiles: ProfileLibrary
    private(set) var rolls: [Roll] = []
    /// Alle Aufnahmen, älteste zuerst.
    private(set) var shots: [ShotRecord] = []
    private(set) var recipes: [Recipe] = []
    /// Angelegte Alben. Ein Album ist ein Tag, den der Nutzer selbst benannt hat.
    private(set) var albums: [String]
    private(set) var selectedFilmID: String
    private(set) var selectedLensID: String
    private(set) var filter: ColorFilter
    /// Virtuelle Blende des Objektivprofils.
    private(set) var aperture: Double
    /// Kurze Meldung für die Oberfläche.
    var notice: String?

    private let repository: (any PhotoRepository)?
    private let defaults: UserDefaults
    private var didLoad = false
    /// Zählt eigene Änderungen, damit ein gleichzeitiges Neueinlesen sie nicht mit älterem Stand überschreibt.
    private var changes = 0

    init(profiles: ProfileLibrary, repository: (any PhotoRepository)?, defaults: UserDefaults = .standard) {
        self.profiles = profiles
        self.repository = repository
        self.defaults = defaults
        albums = defaults.stringArray(forKey: "form35.albums") ?? []
        selectedFilmID = defaults.string(forKey: "form35.film") ?? "mono400"
        selectedLensID = defaults.string(forKey: "form35.lens") ?? "classic50"
        filter = ColorFilter(rawValue: defaults.string(forKey: "form35.filter") ?? "") ?? .neutral
        let stored = defaults.double(forKey: "form35.aperture")
        aperture = LensProfile.apertures.contains(stored) ? stored : LensProfile.referenceAperture
        if profiles.loadError != nil {
            notice = "Die Filmprofile ließen sich nicht lesen. Es gilt ein neutrales Ersatzprofil."
        }
    }

    // MARK: - Film und Objektiv

    var film: FilmProfile { profiles.film(selectedFilmID) }

    var lens: LensProfile { profiles.lens(selectedLensID) }

    /// Filter wirkt nur bei Schwarz-Weiß.
    var effectiveFilter: ColorFilter { film.isMonochrome ? filter : .neutral }

    func selectFilm(_ id: String) {
        selectedFilmID = id
        defaults.set(id, forKey: "form35.film")
    }

    func selectLens(_ id: String) {
        selectedLensID = id
        defaults.set(id, forKey: "form35.lens")
    }

    /// Nächstes oder vorheriges Objektiv, am Ende der Reihe wieder von vorn.
    func cycleLens(by delta: Int) {
        let lenses = profiles.lenses
        guard !lenses.isEmpty else { return }
        let index = lenses.firstIndex { $0.id == lens.id } ?? 0
        selectLens(lenses[((index + delta) % lenses.count + lenses.count) % lenses.count].id)
    }

    func selectAperture(_ value: Double) {
        aperture = value
        defaults.set(value, forKey: "form35.aperture")
    }

    func selectFilter(_ value: ColorFilter) {
        filter = value
        defaults.set(value.rawValue, forKey: "form35.filter")
    }

    // MARK: - Laden

    func load() async {
        guard !didLoad, let repository else { return }
        didLoad = true
        rolls = await repository.loadRolls()
        shots = await repository.loadAll()
        recipes = await repository.loadRecipes()

        // Rollen aus der Zeit der Modi Analog und Purist: Nichts bleibt unentwickelt verborgen.
        for roll in rolls where !roll.isDeveloped {
            var developed = roll
            developed.developedAt = Date()
            _ = await store(developed)
        }
        // Aufnahmen aus der ersten Entwicklungsstufe gehören noch zu keiner Rolle.
        let orphans = shots.filter { shot in shot.rollID == nil || !rolls.contains { $0.id == shot.rollID } }
        if !orphans.isEmpty, let roll = await currentRoll() {
            var number = shots.count - orphans.count
            for var shot in orphans {
                number += 1
                shot.rollID = roll.id
                shot.frameNumber = number
                await update(shot)
            }
        }
    }

    // MARK: - Zählwerk

    func roll(for shot: ShotRecord) -> Roll? {
        rolls.first { $0.id == shot.rollID }
    }

    /// Fortlaufende Bildnummer der nächsten Aufnahme.
    var nextFrameNumber: Int { (shots.map(\.frameNumber).max() ?? 0) + 1 }

    var counterText: String { String(format: "%03d", shots.count) }

    /// Die fortlaufende Rolle, in die neue Aufnahmen kommen.
    private func currentRoll() async -> Roll? {
        if let roll = rolls.first(where: { $0.mode == .digital }) { return roll }
        let roll = Roll(number: (rolls.map(\.number).max() ?? 0) + 1, mode: .digital, createdAt: Date())
        guard await store(roll) else { return nil }
        return roll
    }

    private func store(_ roll: Roll) async -> Bool {
        guard let repository else { return false }
        do {
            try await repository.save(roll)
        } catch {
            notice = "Die Rolle ließ sich nicht sichern."
            return false
        }
        if let index = rolls.firstIndex(where: { $0.id == roll.id }) {
            rolls[index] = roll
        } else {
            rolls.append(roll)
        }
        return true
    }

    /// Rolle und Bildnummer für die nächste Aufnahme. `nil`, wenn die Rolle nicht gesichert werden kann.
    func nextFrame() async -> (roll: Roll, number: Int)? {
        guard let roll = await currentRoll() else { return nil }
        return (roll, nextFrameNumber)
    }

    // MARK: - Aufnahmen

    func add(_ shot: ShotRecord) {
        changes += 1
        shots.append(shot)
    }

    func update(_ shot: ShotRecord) async {
        guard let index = shots.firstIndex(where: { $0.id == shot.id }) else { return }
        changes += 1
        shots[index] = shot
        do {
            try await repository?.update(shot)
        } catch {
            notice = "Die Änderung ließ sich nicht sichern."
        }
        changes += 1
    }

    /// Sichert nur die Entwicklungswerte. Alles andere bleibt, wie es inzwischen im Archiv steht,
    /// etwa Tags, die währenddessen erkannt wurden.
    func updateSettings(of id: UUID, to settings: DevelopmentSettings) async {
        guard var current = shots.first(where: { $0.id == id }) else { return }
        current.settings = settings
        await update(current)
    }

    /// Wendet ein Rezept auf mehrere Aufnahmen an. Gibt zurück, wie viele sich dadurch geändert haben.
    @discardableResult
    func apply(_ recipe: Recipe, to ids: Set<UUID>) async -> Int {
        var changed = 0
        for shot in shots where ids.contains(shot.id) {
            let next = shot.settings.applying(recipe.settings)
            guard next != shot.settings else { continue }
            await updateSettings(of: shot.id, to: next)
            changed += 1
        }
        return changed
    }

    // MARK: - Alben

    /// Legt ein Album an und gibt seinen Namen zurück. Gibt es den Namen schon, bleibt es bei dem vorhandenen.
    @discardableResult
    func addAlbum(_ raw: String) -> String? {
        guard let name = ShotTags.clean(raw) else { return nil }
        if let existing = albums.first(where: { $0.lowercased() == name.lowercased() }) { return existing }
        albums.append(name)
        defaults.set(albums, forKey: "form35.albums")
        return name
    }

    /// Alle angelegten Alben, in der Reihenfolge ihrer Anlage.
    var allAlbums: [String] { albums }

    /// Teilt mehreren Aufnahmen einen Tag zu. Gibt zurück, wie viele ihn neu bekommen haben.
    @discardableResult
    func assign(tag raw: String, to ids: Set<UUID>) async -> Int {
        guard let tag = ShotTags.clean(raw) else { return 0 }
        var changed = 0
        for id in ids {
            guard var shot = shots.first(where: { $0.id == id }) else { continue }
            let tags = ShotTags.adding(tag, to: shot.tags)
            guard tags != (shot.tags ?? []) else { continue }
            shot.tags = tags
            await update(shot)
            changed += 1
        }
        return changed
    }

    /// Liest die Aufnahmen neu, etwa wenn ein anderes Gerät über iCloud welche ergänzt hat.
    func refresh() async {
        guard didLoad, let repository else { return }
        let before = changes
        let current = await repository.loadAll()
        // Hat sich währenddessen hier etwas geändert, gilt der eigene Stand; das nächste Einlesen holt den Rest.
        guard before == changes, current != shots else { return }
        shots = current
    }

    func markSavedToPhotos(_ id: UUID) async {
        guard var current = shots.first(where: { $0.id == id }) else { return }
        current.savedToPhotos = Date()
        await update(current)
    }

    /// Setzt die Tags einer Aufnahme.
    func setTags(_ tags: [String], for id: UUID) async {
        guard var current = shots.first(where: { $0.id == id }) else { return }
        current.tags = tags
        await update(current)
    }

    /// Löscht eine Aufnahme endgültig. Liefert `false`, wenn das nicht gelang.
    @discardableResult
    func delete(_ shot: ShotRecord) async -> Bool {
        do {
            try await repository?.delete(shot)
            ThumbnailStore.remove(shotID: shot.id)
        } catch {
            notice = "Die Aufnahme ließ sich nicht löschen."
            return false
        }
        changes += 1
        shots.removeAll { $0.id == shot.id }
        return true
    }

    func toggleFavorite(_ shot: ShotRecord) async {
        var changed = shot
        changed.favorite.toggle()
        await update(changed)
    }

    // MARK: - Rezepte

    func saveRecipe(name: String, settings: DevelopmentSettings) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        recipes.append(Recipe(name: trimmed.isEmpty ? "Rezept \(recipes.count + 1)" : trimmed, settings: settings))
        do {
            try await repository?.saveRecipes(recipes)
        } catch {
            notice = "Das Rezept ließ sich nicht sichern."
        }
    }
}
