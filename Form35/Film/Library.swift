import Foundation
import Observation

/// Filme, Objektive, Rollen, Aufnahmen und Rezepte: der Zustand hinter Films, Darkroom und Archive.
@MainActor
@Observable
final class Library {
    let profiles: ProfileLibrary
    private(set) var rolls: [Roll] = []
    private(set) var shots: [ShotRecord] = []
    private(set) var recipes: [Recipe] = []
    private(set) var selectedFilmID: String
    private(set) var selectedLensID: String
    private(set) var filter: ColorFilter
    /// Auswahl für die nächste Rolle.
    var pendingMode: RollMode = .digital
    var pendingLength = 36
    /// Kurze Meldung für die Oberfläche.
    var notice: String?

    private let repository: (any PhotoRepository)?
    private let defaults: UserDefaults
    private var didLoad = false

    init(profiles: ProfileLibrary, repository: (any PhotoRepository)?, defaults: UserDefaults = .standard) {
        self.profiles = profiles
        self.repository = repository
        self.defaults = defaults
        selectedFilmID = defaults.string(forKey: "form35.film") ?? "mono400"
        selectedLensID = defaults.string(forKey: "form35.lens") ?? "classic50"
        filter = ColorFilter(rawValue: defaults.string(forKey: "form35.filter") ?? "") ?? .neutral
        if profiles.loadError != nil {
            notice = "Die Filmprofile ließen sich nicht lesen. Es gilt ein neutrales Ersatzprofil."
        }
    }

    // MARK: - Aktueller Film

    /// Eingelegter, noch nicht entwickelter Analog- oder Purist-Film.
    var activeRoll: Roll? {
        rolls.last { $0.mode != .digital && $0.developedAt == nil }
    }

    var film: FilmProfile { profiles.film(activeRoll?.filmID ?? selectedFilmID) }

    var lens: LensProfile { profiles.lens(activeRoll?.lensID ?? selectedLensID) }

    /// Filter wirkt nur bei Schwarz-Weiß.
    var effectiveFilter: ColorFilter { film.isMonochrome ? filter : .neutral }

    func selectFilm(_ id: String) {
        guard RollLogic.canChangeFilm(active: activeRoll) else {
            notice = "Der Film ist eingelegt und lässt sich erst nach der Entwicklung wechseln."
            return
        }
        selectedFilmID = id
        defaults.set(id, forKey: "form35.film")
    }

    func selectLens(_ id: String) {
        guard RollLogic.canChangeLens(active: activeRoll) else {
            notice = "Purist: Das Objektiv bleibt für diese Rolle fest."
            return
        }
        selectedLensID = id
        defaults.set(id, forKey: "form35.lens")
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
        // Aufnahmen aus der ersten Entwicklungsstufe gehören noch zu keiner Rolle.
        let orphans = shots.filter { shot in shot.rollID == nil || !rolls.contains { $0.id == shot.rollID } }
        if !orphans.isEmpty, let roll = await digitalRoll() {
            var number = exposedCount(roll)
            for var shot in orphans {
                number += 1
                shot.rollID = roll.id
                shot.frameNumber = number
                await update(shot)
            }
        }
    }

    // MARK: - Rollen

    func exposedCount(_ roll: Roll) -> Int {
        shots.reduce(0) { $0 + ($1.rollID == roll.id ? 1 : 0) }
    }

    func shots(in roll: Roll) -> [ShotRecord] {
        shots.filter { $0.rollID == roll.id }.sorted { $0.frameNumber < $1.frameNumber }
    }

    func roll(for shot: ShotRecord) -> Roll? {
        rolls.first { $0.id == shot.rollID }
    }

    /// Aufnahmen, die angesehen und bearbeitet werden dürfen, älteste zuerst.
    var developedShots: [ShotRecord] {
        let developed = Set(rolls.filter(\.isDeveloped).map(\.id))
        return shots.filter { $0.rollID.map(developed.contains) ?? false }
    }

    var counterText: String {
        if let roll = activeRoll { return RollLogic.counterText(roll, exposed: exposedCount(roll)) }
        let digital = rolls.first { $0.mode == .digital }
        return RollLogic.counterText(nil, exposed: digital.map(exposedCount) ?? 0)
    }

    private func digitalRoll() async -> Roll? {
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

    /// Rolle und Bildnummer für die nächste Aufnahme. `nil`, wenn die Rolle voll ist oder nicht gesichert werden kann.
    func nextFrame() async -> (roll: Roll, number: Int)? {
        if let roll = activeRoll {
            let exposed = exposedCount(roll)
            if RollLogic.isFull(roll, exposed: exposed) {
                notice = "Rolle voll. Unter Films zurückspulen und entwickeln."
                return nil
            }
            return (roll, RollLogic.nextFrameNumber(exposed: exposed))
        }
        guard let roll = await digitalRoll() else { return nil }
        return (roll, RollLogic.nextFrameNumber(exposed: exposedCount(roll)))
    }

    func loadFilm() async {
        guard activeRoll == nil, pendingMode != .digital else { return }
        let roll = Roll(
            number: (rolls.map(\.number).max() ?? 0) + 1,
            mode: pendingMode,
            filmID: selectedFilmID,
            lensID: pendingMode == .purist ? selectedLensID : nil,
            length: pendingLength,
            createdAt: Date()
        )
        if await store(roll) {
            notice = "\(profiles.film(selectedFilmID).name) eingelegt."
        }
    }

    /// Spult zurück und gibt die Rolle für Archiv und Dunkelkammer frei. Die Originale bleiben unberührt.
    func develop(_ roll: Roll) async {
        var developed = roll
        developed.developedAt = Date()
        developed.length = exposedCount(roll)
        if await store(developed) {
            pendingMode = .digital
            notice = String(format: "Rolle %03d entwickelt. Der Kontaktbogen liegt im Archiv.", roll.number)
        }
    }

    // MARK: - Aufnahmen

    func add(_ shot: ShotRecord) {
        shots.append(shot)
    }

    func update(_ shot: ShotRecord) async {
        guard let index = shots.firstIndex(where: { $0.id == shot.id }) else { return }
        shots[index] = shot
        do {
            try await repository?.update(shot)
        } catch {
            notice = "Die Änderung ließ sich nicht sichern."
        }
    }

    func toggleFavorite(_ shot: ShotRecord) async {
        var changed = shot
        changed.favorite.toggle()
        await update(changed)
    }

    /// Überträgt eine Entwicklung auf alle Aufnahmen der Rolle.
    func apply(_ settings: DevelopmentSettings, toRollOf shot: ShotRecord) async -> Int {
        guard let roll = roll(for: shot) else { return 0 }
        let targets = shots(in: roll)
        for var target in targets {
            target.settings = settings
            await update(target)
        }
        return targets.count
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
