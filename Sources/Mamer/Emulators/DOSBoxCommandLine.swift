import Foundation

/// DOSBox Staging arguments for a launch plan: mount the game's drive as
/// C: (and its CD image as D:), change to the program's folder, run it,
/// and quit DOSBox when it exits. A plan with no program leaves the user at
/// the C:\> prompt with DOSBox open.
///
/// Mounting by `-c` rather than passing the program as DOSBox's PATH
/// argument keeps C: at the drive root: launcher batch files such as
/// "DUKE3D.BAT" `cd \DUKE3D` from there, while the PATH form would mount
/// the program's own folder as C:.
enum DOSBoxCommandLine {
    nonisolated static func arguments(driveRoot: URL, plan: DOSLaunchPlan) -> [String] {
        var commands = ["mount c \(quoted(driveRoot.path))"]
        if let cdImage = plan.cdImage {
            let image = driveRoot.appendingPathComponent(cdImage.joined(separator: "/"))
            commands.append("imgmount d \(quoted(image.path)) -t cdrom")
        }
        commands.append("c:")

        let program: [String]?
        switch plan.program {
        case .run(let path), .install(let path):
            program = path
        case .prompt:
            program = nil
        }
        guard let program, let name = program.last else {
            return commands.flatMap { ["-c", $0] }
        }
        let folder = program.dropLast()
        if !folder.isEmpty {
            commands.append("cd \\" + folder.joined(separator: "\\"))
        }
        // A batch file run without CALL replaces the rest of the startup
        // commands, so DOSBox would never reach its exit.
        let isBatch = (name as NSString).pathExtension.lowercased() == "bat"
        commands.append(isBatch ? "call \(name)" : name)
        return commands.flatMap { ["-c", $0] } + ["--exit"]
    }

    private nonisolated static func quoted(_ path: String) -> String {
        "\"\(path)\""
    }
}
