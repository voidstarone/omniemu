import QuartzCore

/// Shows a layer that another process shares.
@MainActor
protocol LayerHosting {
    /// Nil when macOS has no such thing.
    func layer(showing contextID: UInt32) -> CALayer?
}

/// The other end of the player's `LayerSharingImpl`.
@MainActor
struct LayerHostingImpl: LayerHosting {
    func layer(showing contextID: UInt32) -> CALayer? {
        guard let type = NSClassFromString("CALayerHost") as? CALayer.Type,
              type.instancesRespond(to: NSSelectorFromString("setContextId:")) else { return nil }
        let layer = type.init()
        layer.setValue(contextID, forKey: "contextId")
        return layer
    }
}
