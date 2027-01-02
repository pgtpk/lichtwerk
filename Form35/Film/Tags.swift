import Foundation

/// Tags einer Aufnahme. Zwei Quellen: was die App sicher weiß (Film, Objektiv, Brennweite, Ort, Lichtphase)
/// und was die Bilderkennung im Motiv findet. Die ersten werden jedes Mal neu abgeleitet und sind immer richtig;
/// die zweiten liegen in der Aufnahme und lassen sich von Hand ändern.
enum ShotTags {
    /// Höchstens so viele erkannte Motive je Aufnahme.
    static let limit = 5
    static let maximumLength = 24

    /// Was sich aus den Daten der Aufnahme ergibt.
    static func derived(for shot: ShotRecord, profiles: ProfileLibrary) -> [String] {
        let film = profiles.film(shot.filmID)
        var tags = [film.isMonochrome ? "Schwarz-Weiß" : "Farbe", film.name]
        let lens = profiles.lens(shot.lensID)
        if lens.id != LensProfile.neutral.id { tags.append(lens.name) }
        tags.append("\(shot.focalLength) mm")
        if shot.camera == .front { tags.append("Selfie") }
        if let time = shot.exposureTime, time >= 1 { tags.append("Langzeit") }
        if shot.hasDepth { tags.append("Tiefe") }
        if let place = shot.place {
            if let name = place.name, !name.isEmpty { tags.append(name) }
            let sun = SolarCalculator.position(at: shot.capturedAt, latitude: place.latitude, longitude: place.longitude)
            if SolarPhase.golden.elevationRange.contains(sun.elevation) { tags.append("Goldene Stunde") }
            if SolarPhase.blue.elevationRange.contains(sun.elevation) { tags.append("Blaue Stunde") }
        }
        return tags
    }

    /// Alle Tags einer Aufnahme, erkannte und eigene zuerst, ohne Doppelte.
    static func all(for shot: ShotRecord, profiles: ProfileLibrary) -> [String] {
        var seen = Set<String>()
        return ((shot.tags ?? []) + derived(for: shot, profiles: profiles)).filter { seen.insert($0.lowercased()).inserted }
    }

    static func has(_ tag: String, shot: ShotRecord, profiles: ProfileLibrary) -> Bool {
        let needle = tag.lowercased()
        return all(for: shot, profiles: profiles).contains { $0.lowercased() == needle }
    }

    /// Ob eine Aufnahme zur Suche passt: Jedes Wort der Eingabe muss in einem ihrer Tags vorkommen.
    /// Eine leere Suche passt auf alles.
    static func matches(_ query: String, shot: ShotRecord, profiles: ProfileLibrary) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let tags = all(for: shot, profiles: profiles).map { $0.lowercased() }
        return words.allSatisfy { word in tags.contains { $0.contains(word) } }
    }

    /// Vorschläge zur Eingabe: Tags des Archivs, die damit beginnen, danach solche, die sie enthalten.
    static func suggestions(for query: String, in shots: [ShotRecord], profiles: ProfileLibrary, limit: Int = 6) -> [String] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return [] }
        let known = frequent(in: shots, profiles: profiles, limit: .max)
        let starting = known.filter { $0.lowercased().hasPrefix(needle) }
        let containing = known.filter { !$0.lowercased().hasPrefix(needle) && $0.lowercased().contains(needle) }
        return Array((starting + containing).filter { $0.lowercased() != needle }.prefix(limit))
    }

    /// Die häufigsten Tags des Archivs, häufigste zuerst; bei Gleichstand nach Alphabet.
    static func frequent(in shots: [ShotRecord], profiles: ProfileLibrary, limit: Int = 16) -> [String] {
        var counts: [String: Int] = [:]
        for shot in shots {
            for tag in all(for: shot, profiles: profiles) { counts[tag, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// Bringt eine Eingabe in Form: ohne Rand, ohne Zeilenumbruch, begrenzte Länge. Leeres gibt `nil`.
    static func clean(_ raw: String) -> String? {
        let text = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(maximumLength))
    }

    /// Fügt einen Tag hinzu, sofern er noch nicht vorhanden ist.
    static func adding(_ raw: String, to tags: [String]?) -> [String] {
        var list = tags ?? []
        guard let tag = clean(raw), !list.contains(where: { $0.lowercased() == tag.lowercased() }) else { return list }
        list.append(tag)
        return list
    }

    /// Wählt aus den Treffern der Bilderkennung die sichersten aus und benennt sie.
    /// Oberbegriffe ohne Aussage fallen weg; zwei Treffer mit demselben Namen zählen einmal.
    static func pick(from hits: [(identifier: String, confidence: Float)], limit: Int = ShotTags.limit) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for hit in hits.sorted(by: { $0.confidence > $1.confidence }) {
            guard result.count < limit, !ignored.contains(hit.identifier) else { continue }
            let name = label(for: hit.identifier)
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }

    /// Deutscher Name eines Begriffs der Bilderkennung. Unbekannte Begriffe bleiben lesbar stehen.
    static func label(for identifier: String) -> String {
        if let known = names[identifier] { return known }
        return identifier.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Oberbegriffe, die über ein Bild nichts sagen.
    static let ignored: Set<String> = [
        "structure", "material", "adult", "people", "land", "liquid",
        "outdoor", "machine", "media", "textile", "tool", "housewares",
        "recreation", "utensil", "tableware", "conveyance", "container", "appliance",
        "consumer_electronics", "domicile", "mammal", "arthropods", "ungulates", "celestial_body",
        "celestial_body_other", "vegetation", "road_other", "snake_other", "chair_other", "glove_other",
        "candy_other", "raw_glass", "wood_processed", "wood_natural", "teen", "games",
        "optical_equipment", "headgear"
    ]

    /// Deutsche Namen für die Begriffe, die in Fotos häufig vorkommen. Die Schlüssel sind Begriffe der
    /// Bilderkennung von iOS; ein Test prüft, dass es sie dort gibt. Hunderassen heißen schlicht „Hund“.
    static let names: [String: String] = [
        "adult_cat": "Katze", "agriculture": "Landwirtschaft", "aircraft": "Flugzeug", "airplane": "Flugzeug",
        "airport": "Flughafen", "alley": "Gasse", "amusement_park": "Freizeitpark", "animal": "Tier",
        "apartment": "Wohnhaus", "apple": "Apfel", "aquarium": "Aquarium", "arch": "Bogen",
        "arena": "Arena", "armchair": "Sessel", "art": "Kunst", "aurora": "Polarlicht",
        "australian_shepherd": "Hund", "automobile": "Auto", "baby": "Baby", "backpack": "Rucksack",
        "bag": "Tasche", "balcony": "Balkon", "ball": "Ball", "balloon": "Ballon",
        "balloon_hotair": "Heißluftballon", "banana": "Banane", "bar": "Bar", "barn": "Scheune",
        "basenji": "Hund", "basset": "Hund", "bath": "Bad", "bathroom": "Bad",
        "bathroom_room": "Bad", "beach": "Strand", "beagle": "Hund", "bear": "Bär",
        "bed": "Bett", "bedroom": "Schlafzimmer", "bee": "Biene", "beer": "Bier",
        "bench": "Bank", "bernese_mountain": "Hund", "berry": "Beeren", "bichon": "Hund",
        "bicycle": "Fahrrad", "bird": "Vogel", "birthday_cake": "Geburtstagstorte", "blossom": "Blüte",
        "blue_sky": "Blauer Himmel", "boat": "Boot", "book": "Buch", "bookshelf": "Bücherregal",
        "boot": "Stiefel", "bottle": "Flasche", "bouquet": "Strauß", "branch": "Ast",
        "bread": "Brot", "brick": "Ziegel", "bride": "Braut", "bridge": "Brücke",
        "building": "Gebäude", "bulldog": "Hund", "bus": "Bus", "butterfly": "Schmetterling",
        "cableway": "Seilbahn", "cactus": "Kaktus", "cake": "Kuchen", "camera": "Kamera",
        "camping": "Camping", "candle": "Kerze", "canine": "Hund", "canoe": "Kanu",
        "canyon": "Schlucht", "car": "Auto", "carnival": "Karneval", "carousel": "Karussell",
        "castle": "Burg", "cat": "Katze", "cave": "Höhle", "celebration": "Feier",
        "ceremony": "Zeremonie", "chair": "Stuhl", "chandelier": "Kronleuchter", "cheese": "Käse",
        "chess": "Schach", "chihuahua": "Hund", "child": "Kind", "chimney": "Schornstein",
        "chocolate": "Schokolade", "christmas_decoration": "Weihnachtsschmuck", "christmas_tree": "Weihnachtsbaum", "circus": "Zirkus",
        "cityscape": "Stadtbild", "classroom": "Klassenzimmer", "cliff": "Klippe", "clock": "Uhr",
        "clock_tower": "Uhrturm", "clothing": "Kleidung", "cloudy": "Wolken", "cocktail": "Cocktail",
        "coffee": "Kaffee", "collie": "Hund", "computer": "Computer", "concert": "Konzert",
        "convertible": "Cabrio", "cookie": "Keks", "coral_reef": "Korallenriff", "corgi": "Hund",
        "costume": "Kostüm", "cow": "Kuh", "crab": "Krabbe", "creek": "Bach",
        "crosswalk": "Zebrastreifen", "crowd": "Menschenmenge", "cruise_ship": "Kreuzfahrtschiff", "cup": "Tasse",
        "curtain": "Vorhang", "cycling": "Radfahren", "dachshund": "Hund", "dalmatian": "Hund",
        "dam": "Staudamm", "dancing": "Tanz", "daytime": "Tageslicht", "deck": "Deck",
        "decoration": "Dekoration", "deer": "Hirsch", "desert": "Wüste", "desk": "Schreibtisch",
        "dessert": "Dessert", "dining_room": "Esszimmer", "dirt_road": "Feldweg", "doberman": "Hund",
        "dock": "Anleger", "document": "Dokument", "dog": "Hund", "doll": "Puppe",
        "dolphin": "Delfin", "dome": "Kuppel", "donkey": "Esel", "door": "Tür",
        "dove": "Taube", "dragonfly": "Libelle", "drink": "Getränk", "drinking_glass": "Glas",
        "drum": "Trommel", "eagle": "Adler", "egg": "Ei", "elephant": "Elefant",
        "escalator": "Rolltreppe", "evergreen": "Nadelbaum", "eyeglasses": "Brille", "fairground": "Jahrmarkt",
        "farm": "Bauernhof", "feline": "Katze", "fence": "Zaun", "ferns": "Farn",
        "ferris_wheel": "Riesenrad", "fire": "Feuer", "fireplace": "Kamin", "fireworks": "Feuerwerk",
        "fish": "Fisch", "fishing": "Angeln", "flag": "Flagge", "flame": "Flamme",
        "flamingo": "Flamingo", "flower": "Blume", "flower_arrangement": "Blumen", "foliage": "Laub",
        "food": "Essen", "football": "Football", "footwear": "Schuhe", "forest": "Wald",
        "fountain": "Brunnen", "fox": "Fuchs", "frog": "Frosch", "fruit": "Obst",
        "furniture": "Möbel", "garage": "Garage", "garden": "Garten", "german_shepherd": "Hund",
        "giraffe": "Giraffe", "glacier": "Gletscher", "goat": "Ziege", "golf": "Golf",
        "graduation": "Abschlussfeier", "graffiti": "Graffiti", "grape": "Trauben", "grass": "Gras",
        "grave": "Grab", "greenhouse": "Gewächshaus", "greyhound": "Hund", "grill": "Grill",
        "groom": "Bräutigam", "guitar": "Gitarre", "gull": "Möwe", "hamburger": "Burger",
        "handwriting": "Handschrift", "harbour": "Hafen", "hat": "Hut", "haze": "Dunst",
        "helicopter": "Hubschrauber", "hiking": "Wandern", "hill": "Hügel", "horse": "Pferd",
        "hound": "Hund", "house_single": "Haus", "houseboat": "Hausboot", "husky": "Hund",
        "ice": "Eis", "ice_cream": "Eis", "iceberg": "Eisberg", "illustrations": "Illustration",
        "insect": "Insekt", "interior_room": "Innenraum", "interior_shop": "Laden", "irish_wolfhound": "Hund",
        "island": "Insel", "jack_russell_terrier": "Hund", "jacket": "Jacke", "jeans": "Jeans",
        "jewelry": "Schmuck", "jungle": "Dschungel", "kayak": "Kajak", "kitchen": "Küche",
        "kitchen_room": "Küche", "kite": "Drachen", "kitten": "Kätzchen", "lake": "See",
        "lamp": "Lampe", "lamppost": "Laterne", "lantern": "Laterne", "laptop": "Laptop",
        "lemon": "Zitrone", "library": "Bibliothek", "light": "Licht", "lighthouse": "Leuchtturm",
        "lightning": "Blitz", "lion": "Löwe", "living_room": "Wohnzimmer", "luggage": "Gepäck",
        "malamute": "Hund", "malinois": "Hund", "map": "Karte", "mask": "Maske",
        "mastiff": "Hund", "meat": "Fleisch", "monument": "Denkmal", "moon": "Mond",
        "moss": "Moos", "motorcycle": "Motorrad", "mountain": "Berg", "mug": "Becher",
        "museum": "Museum", "mushroom": "Pilz", "music": "Musik", "musical_instrument": "Instrument",
        "newfoundland": "Hund", "newspaper": "Zeitung", "night_sky": "Nachthimmel", "nightclub": "Club",
        "ocean": "Meer", "orchard": "Obstgarten", "orchestra": "Orchester", "owl": "Eule",
        "painting": "Gemälde", "palm_tree": "Palme", "parade": "Umzug", "park": "Park",
        "parking_lot": "Parkplatz", "parrot": "Papagei", "pasta": "Pasta", "pastry": "Gebäck",
        "path": "Weg", "patio": "Terrasse", "penguin": "Pinguin", "performance": "Aufführung",
        "phone": "Telefon", "piano": "Klavier", "pier": "Steg", "pig": "Schwein",
        "pigeon": "Taube", "pitbull": "Hund", "pizza": "Pizza", "plant": "Pflanze",
        "plate": "Teller", "playground": "Spielplatz", "pomeranian": "Hund", "poodle": "Hund",
        "pool": "Pool", "porch": "Veranda", "printed_page": "Druckseite", "pug": "Hund",
        "pumpkin": "Kürbis", "rabbit": "Kaninchen", "railroad": "Gleise", "rainbow": "Regenbogen",
        "receipt": "Beleg", "red_wine": "Rotwein", "restaurant": "Restaurant", "retriever": "Hund",
        "ridgeback": "Hund", "river": "Fluss", "road": "Straße", "rocks": "Felsen",
        "roof": "Dach", "rose": "Rose", "rottweiler": "Hund", "rowboat": "Ruderboot",
        "ruins": "Ruine", "sailboat": "Segelboot", "saint_bernard": "Hund", "salad": "Salat",
        "sand": "Sand", "sand_dune": "Düne", "sandwich": "Sandwich", "scarf": "Schal",
        "schnauzer": "Hund", "scooter": "Roller", "screenshot": "Bildschirmfoto", "seafood": "Meeresfrüchte",
        "seal": "Robbe", "setter": "Hund", "shark": "Hai", "sheep": "Schaf",
        "sheepdog": "Hund", "shoes": "Schuhe", "shore": "Ufer", "shrub": "Strauch",
        "sidewalk": "Gehweg", "sign": "Schild", "singer": "Gesang", "skateboard": "Skateboard",
        "skiing": "Skifahren", "sky": "Himmel", "skyscraper": "Hochhaus", "snake": "Schlange",
        "snow": "Schnee", "snowman": "Schneemann", "soccer": "Fußball", "sofa": "Sofa",
        "soup": "Suppe", "spaniel": "Hund", "spider": "Spinne", "sport": "Sport",
        "sportscar": "Sportwagen", "squirrel": "Eichhörnchen", "stadium": "Stadion", "stained_glass": "Buntglas",
        "stairs": "Treppe", "statue": "Statue", "steak": "Steak", "storefront": "Schaufenster",
        "storm": "Sturm", "strawberry": "Erdbeere", "street": "Straße", "street_sign": "Straßenschild",
        "streetcar": "Straßenbahn", "stroller": "Kinderwagen", "suit": "Anzug", "suitcase": "Koffer",
        "sun": "Sonne", "sunflower": "Sonnenblume", "sunglasses": "Sonnenbrille", "sunset_sunrise": "Sonnenuntergang",
        "surfing": "Surfen", "sushi": "Sushi", "swan": "Schwan", "swimming": "Schwimmen",
        "table": "Tisch", "tattoo": "Tattoo", "tea_drink": "Tee", "television": "Fernseher",
        "tennis": "Tennis", "tent": "Zelt", "terrier": "Hund", "theater": "Theater",
        "thunderstorm": "Gewitter", "tiger": "Tiger", "tomato": "Tomate", "tower": "Turm",
        "toy": "Spielzeug", "track_rail": "Gleise", "tractor": "Traktor", "traffic_light": "Ampel",
        "trail": "Pfad", "train": "Zug", "train_real": "Zug", "train_station": "Bahnhof",
        "tramway": "Straßenbahn", "tree": "Baum", "truck": "Lastwagen", "tulip": "Tulpe",
        "tunnel": "Tunnel", "turtle": "Schildkröte", "umbrella": "Schirm", "underwater": "Unterwasser",
        "van": "Transporter", "vase": "Vase", "vegetable": "Gemüse", "vehicle": "Fahrzeug",
        "vineyard": "Weinberg", "vizsla": "Hund", "volcano": "Vulkan", "watch": "Uhr",
        "water": "Wasser", "water_body": "Gewässer", "watercraft": "Boot", "waterfall": "Wasserfall",
        "waterways": "Wasserweg", "wedding": "Hochzeit", "wedding_dress": "Brautkleid", "weimaraner": "Hund",
        "wetland": "Feuchtgebiet", "whale": "Wal", "wheat": "Weizen", "wheelchair": "Rollstuhl",
        "white_wine": "Weißwein", "wind_turbine": "Windrad", "windmill": "Windmühle", "window": "Fenster",
        "wine": "Wein", "winter_sport": "Wintersport", "yacht": "Yacht", "yoga": "Yoga",
        "zebra": "Zebra", "zoo": "Zoo"
    ]
}
