import Foundation

/// Token-based observer list. Stores and controllers used to hand-roll this
/// (same UUID map, same three methods) in several classes; one shared type
/// keeps subscription semantics identical everywhere.
struct ObserverRegistry<Value> {
    private var observers: [UUID: (Value) -> Void] = [:]

    @discardableResult
    mutating func add(_ handler: @escaping (Value) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    mutating func remove(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    func notify(_ value: Value) {
        for handler in observers.values {
            handler(value)
        }
    }
}
