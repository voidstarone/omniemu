import Metal

/// Shows finished pictures a second time.
@MainActor
protocol PictureDuplicating: AnyObject {
    /// - Parameter commands: those that draw the picture; what is added to them comes after.
    func duplicate(_ picture: MTLTexture, with commands: MTLCommandBuffer)
}

/// Hands on what its target gets, so that the TV's picture can be seen on the
/// Mac just as it is, with everything around the game.
@MainActor
final class DuplicatedPictureTarget: PictureTarget {
    private let target: PictureTarget
    private let duplicate: PictureDuplicating

    init(target: PictureTarget, duplicate: PictureDuplicating) {
        self.target = target
        self.duplicate = duplicate
    }

    var size: CGSize { target.size }
    func resize(to size: CGSize) { target.resize(to: size) }

    func next() -> PicturePlace? {
        target.next().map { place in
            PicturePlace(texture: place.texture) { [duplicate] commands in
                duplicate.duplicate(place.texture, with: commands)
                place.show(commands)
            }
        }
    }
}
