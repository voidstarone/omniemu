import QuartzCore

/// Lets another process show a layer of this one.
@MainActor
protocol LayerSharing: AnyObject {
    /// What the other process finds the layer by; nil when macOS refuses.
    /// The layer is shared for as long as this object lives.
    func share(_ layer: CALayer) -> UInt32?
}

/// Goes through the window server, so frames reach the screen without a
/// detour through OmniEmu. `CAContext` is not public API, but browsers show
/// their pages with it; its public counterpart, `CARemoteLayerClient`, no
/// longer shows Metal layers.
@MainActor
final class LayerSharingImpl: LayerSharing {
    private var context: NSObject?

    func share(_ layer: CALayer) -> UInt32? {
        let make = NSSelectorFromString("remoteContextWithOptions:")
        guard let type = NSClassFromString("CAContext") as? NSObject.Type, type.responds(to: make),
              let context = type.perform(make, with: NSDictionary())?.takeUnretainedValue() as? NSObject,
              context.responds(to: NSSelectorFromString("setLayer:")),
              context.responds(to: NSSelectorFromString("contextId")) else { return nil }
        context.setValue(layer, forKey: "layer")
        self.context = context
        CATransaction.flush()
        return (context.value(forKey: "contextId") as? NSNumber)?.uint32Value
    }
}
