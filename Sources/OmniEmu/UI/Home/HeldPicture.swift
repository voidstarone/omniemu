import Observation

/// Lets go of a picture on request.
@MainActor
protocol DroppablePicture: AnyObject {
    func drop()
}

/// A picture a view shows for as long as `HomeModel` lets it.
@MainActor
@Observable
final class HeldPicture<Value>: DroppablePicture {
    var value: Value?

    func drop() { value = nil }
}
