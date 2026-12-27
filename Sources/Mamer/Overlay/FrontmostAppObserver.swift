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

    var frontmostPID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onChange?() }
        }
    }

    func stop() {
        guard let observer else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(observer)
        self.observer = nil
    }
}
