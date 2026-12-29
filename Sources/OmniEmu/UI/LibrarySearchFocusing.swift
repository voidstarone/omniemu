import AppKit

/// Target of Library > Search (⌘F). Whichever library screen is in front
/// answers it: the desktop library focuses its sidebar search field, the
/// cabinet opens its Spotlight-style search.
@MainActor
@objc protocol LibrarySearchFocusing {
    func focusSearch(_ sender: Any?)
}
