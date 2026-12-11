import Foundation

/// How a drop of files onto the library splits up: files no configured
/// emulator runs, and batches of files sharing the same emulators that
/// can run them. A batch with one emulator is added straight away; with
/// several, the user picks one for the whole batch.
struct ManualImportPlan {
    struct Emulator: Equatable {
        let id: String
        let displayName: String
        /// What this emulator does with the file: list it or install it.
        var action: MediaImportAction = .add
    }

    struct Batch: Equatable {
        let emulators: [Emulator]
        let urls: [URL]

        var needsChoice: Bool { emulators.count > 1 }
        /// Packages to install rather than files to list; batches never
        /// mix the two because the action is part of each emulator.
        var installs: Bool { emulators.contains { $0.action == .install } }
    }

    let batches: [Batch]
    let unsupported: [URL]

    init(urls: [URL], emulators: (URL) -> [Emulator]) {
        var batches: [Batch] = []
        var unsupported: [URL] = []
        for url in urls {
            let candidates = emulators(url)
            if candidates.isEmpty {
                unsupported.append(url)
            } else if let index = batches.firstIndex(where: { $0.emulators == candidates }) {
                batches[index] = Batch(emulators: candidates, urls: batches[index].urls + [url])
            } else {
                batches.append(Batch(emulators: candidates, urls: [url]))
            }
        }
        self.batches = batches
        self.unsupported = unsupported
    }

    var isEmpty: Bool { batches.isEmpty }
}
