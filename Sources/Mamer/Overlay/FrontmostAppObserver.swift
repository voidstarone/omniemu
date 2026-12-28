import AppKit

/// Which application the user is in.
@MainActor
protocol FrontmostAppObserver: AnyObject {
    var frontmostPID: Int32? { get }
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
final class WorkspaceFrontmostAppObserverImpl: FrontmostAppObserver {
    var onChange: (() -> Void)?
    private var observer: NSObjectProtocol?
    private let workspace: NSWorkspace

    init(workspace: NSWorkspace) {
        self.workspace = workspace
    }

    var frontmostPID: Int32? { workspace.frontmostApplication?.processIdentifier }

    func start() {
        guard observer == nil else { return }
        observer = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onChange?() }
        }
    }

    func stop() {
        guard let observer else { return }
        workspace.notificationCenter.removeObserver(observer)
        self.observer = nil
    }
}
