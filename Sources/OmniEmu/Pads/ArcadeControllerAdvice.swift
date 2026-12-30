import Foundation

/// Tells which arcade controller a game was made for, so that a driving game
/// starts with a wheel. MAME says what a game reads, not what its cabinet
/// looked like: a motorcycle's handlebars are a paddle to it. Games where that
/// matters are listed by set.
enum ArcadeControllerAdvice {
    /// A `ConsoleControllerCatalog` key; nil for the usual joystick.
    static func controllerKey(for game: GameDefinition) -> String? {
        guard game.consoleKey == MAMELauncher.arcadeConsoleKey else { return nil }
        if let kinds = game.controllerKindsOverride { return chosen.first { kinds.contains($0.kind) }?.key }
        guard !game.isLightGun else { return nil }
        if let cabinet = cabinets.first(where: { $0.isFor(game) }) { return cabinet.key }
        let types = Set(game.controls)
        guard let key = reading.first(where: { !types.isDisjoint(with: $0.types) })?.key,
              game.buttons <= MAMEPanel.panel(forController: key).buttonCount else { return nil }
        return key
    }

    private struct Cabinet {
        let key: String
        /// Without their clones.
        var sets: Set<String> = []
        var series: Series?

        func isFor(_ game: GameDefinition) -> Bool {
            let names = [game.launchName, game.cloneOf].compactMap { $0 }
            return !sets.isDisjoint(with: names) || series?.has(game) == true
        }
    }

    /// Too many sets to list. The control type keeps out others whose names
    /// start alike: `ddragon` is Double Dragon.
    private struct Series {
        let prefixes: [String]
        let type: String

        func has(_ game: GameDefinition) -> Bool {
            game.controls.contains(type) && prefixes.contains(where: game.launchName.hasPrefix)
        }
    }

    private static let cabinets = [
        // MAME does not run these Chihiro games and knows nothing of their
        // controls.
        Cabinet(key: ConsoleControllerCatalog.arcadeWheelKey, sets: ["outr2", "wangmid", "wangmid2", "crtaxihr"]),
        Cabinet(key: ConsoleControllerCatalog.arcadeClutchWheelKey, sets: ["harddriv", "racedriv", "strtdriv", "hdrivair"]),
        Cabinet(key: ConsoleControllerCatalog.arcadeHandlebarsKey, sets: [
            "hangon", "hangonjr", "shangon", "enduror", "manxtt", "motoraid", "cybrcycc", "500gp", "motoxgo", "motofren",
            "radikalb", "paperboy", "aquajet", "waverunr", "hydra",
        ]),
        // Their throttle is a pedal to MAME.
        Cabinet(key: ConsoleControllerCatalog.arcadeFlightStickKey, sets: ["wingwar", "landhigh", "swa", "tceptor"]),
        Cabinet(key: ConsoleControllerCatalog.arcadeYokeKey, sets: ["starwars", "esb", "firefox"]),
        Cabinet(
            key: ConsoleControllerCatalog.arcadeDanceStageKey,
            series: Series(prefixes: ["ddr", "dstage", "dsfd", "dsftkd", "dsem"], type: "joy")
        ),
    ]

    /// By MAME's control types; the first that a game has decides.
    private static let reading: [(types: Set<String>, key: String)] = [
        (["pedal"], ConsoleControllerCatalog.arcadeWheelKey),
        (["doublejoy", "doublejoy2way", "doublejoy4way", "doublejoy8way"], ConsoleControllerCatalog.arcadeTwinSticksKey),
        (["trackball"], ConsoleControllerCatalog.arcadeTrackballKey),
        (["dial", "paddle", "positional"], ConsoleControllerCatalog.arcadeSpinnerKey),
        (["stick"], ConsoleControllerCatalog.arcadeFlightStickKey),
    ]

    /// What the user says about a game in Get Info settles it.
    private static let chosen: [(kind: ControllerKind, key: String)] = [
        (.wheel, ConsoleControllerCatalog.arcadeWheelKey), (.flightStick, ConsoleControllerCatalog.arcadeFlightStickKey),
        (.trackball, ConsoleControllerCatalog.arcadeTrackballKey),
    ]
}

extension GameDefinition {
    /// What the game's own pad layouts belong to.
    var padLayoutScope: PadLayoutScope {
        .game(id: id, consoleKey: consoleKey, usualController: ArcadeControllerAdvice.controllerKey(for: self))
    }
}
