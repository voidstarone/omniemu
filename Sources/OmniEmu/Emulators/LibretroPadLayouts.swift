import Foundation
import PlayerControl

/// Puts the players' layouts in the built-in player's terms.
enum LibretroPadLayouts {
    /// The libretro controls that work each input of a console controller. An
    /// input that is missing cannot be worked in the console's core.
    ///
    /// Where a core's source was not listed in `LibretroCorePads`, it reads
    /// the pad by position, as the catalog's own layout does (checked for
    /// Beetle PSX, PCEE2, RPCS3, Flycast, PPSSPP, FinalBurn Neo and MAME).
    static func targets(forControllerKey key: String) -> [String: Set<RetroPad>] {
        if let known = LibretroDolphinPads.targets[key] ?? LibretroArcadePads.targets[key] { return known }
        if let core = LibretroSystem.system(forConsoleKey: key)?.core,
           let known = LibretroCorePads.all.first(where: { $0.fileName == core.name })?.consoles[key] {
            return known.targets.mapValues { [$0] }
        }
        return ConsoleInputCatalog.defaultBindings(forConsoleKey: key).compactMapValues { inputs in
            let controls = inputs.compactMap(\.padControl)
            // Joysticks without steps in between are d-pads.
            return (controls.first { $0.push?.part == .dpad } ?? controls.first).map { [RetroPad($0)] }
        }
    }

    /// - Parameter core: the one that runs the game; nil for the console's.
    static func arguments(for players: [PlayerPad], core: LibretroCoreID? = nil) -> [String] {
        let reserved = core.flatMap { LibretroArcadePads.operatorControls[$0.name] } ?? []
        return players.flatMap { layout(of: $0, without: reserved).arguments }
    }

    /// The core options these layouts work best with.
    static func options(for players: [PlayerPad]) -> [String: String] {
        let pointsByKey = players.contains { player in
            player.pad.reference.isKeyboard && player.bindings.contains { $0.key.hasPrefix("pointer.") && !$0.value.isEmpty }
        }
        return pointsByKey ? LibretroDolphinPads.steadyPointerOptions : [:]
    }

    private static func layout(of player: PlayerPad, without reserved: Set<RetroPad>) -> PlayerInputLayout {
        var sources: [Int: Set<Int>] = [:]
        for (input, targets) in targets(forControllerKey: player.controllerKey) {
            let numbers = player.inputs(for: input).compactMap { number(of: $0, on: player.pad.reference.family) }
            for target in targets.subtracting(reserved) { sources[target.rawValue, default: []].formUnion(numbers) }
        }
        let reference = player.pad.reference
        return PlayerInputLayout(
            player: player.player,
            device: reference.isKeyboard ? .keyboard : .gamepad(kind: reference.family.rawValue),
            keyboard: reference.keyboardID,
            sources: sources
        )
    }

    private static func number(of input: PadInput, on family: PadFamily) -> Int? {
        switch input {
        case .control(let control): family.number(of: control)
        case .key(let key): key.code
        case .mouse(let mouse): mouse.source.number
        case .joystick: nil
        }
    }
}

extension PadFamily {
    /// GameCube controllers are read by their letters, which sit elsewhere
    /// than on the RetroPad.
    private static let gameCubeLetters: [PadControl: RetroPad] = [.south: .a, .west: .b, .east: .x, .north: .y]

    /// What the built-in player calls a control of this kind of pad.
    func number(of control: PadControl) -> Int {
        ((self == .gameCube ? Self.gameCubeLetters[control] : nil) ?? RetroPad(control)).rawValue
    }

    func control(numbered number: Int) -> PadControl? { PadControl.allCases.first { self.number(of: $0) == number } }
}

private extension MouseInput {
    var source: MouseSource {
        switch self {
        case .button(let button): .button(button)
        case .motion(.x, .negative): .left
        case .motion(.x, .positive): .right
        case .motion(.y, .negative): .up
        case .motion(.y, .positive): .down
        }
    }
}
