import Foundation

/// Answers whether a feature is on right now.
@MainActor
protocol FeatureReading: AnyObject {
    func isOn(_ feature: AppFeature) -> Bool
}

/// Keeps the parts of the app that show a feature in step with it.
@MainActor
protocol FeatureFollowing: AnyObject {
    /// Calls `onChange` at once with the present state, and again whenever it
    /// changes, for as long as `follower` lives. `onChange` must not hold
    /// `follower` strongly.
    func follow(_ feature: AppFeature, as follower: AnyObject, onChange: @escaping @MainActor (Bool) -> Void)
}

/// Takes over the choices of a loaded or changed config.
@MainActor
protocol FeatureSwitching: AnyObject {
    func use(_ choices: FeatureChoices)
}

/// Knows no feature by name: what a feature does is up to its followers.
@MainActor
final class FeatureTogglesImpl: FeatureReading, FeatureFollowing, FeatureSwitching {
    private struct Following {
        weak var follower: AnyObject?
        let feature: AppFeature
        let onChange: @MainActor (Bool) -> Void
    }

    private var choices: FeatureChoices
    private var followings: [Following] = []

    init(choices: FeatureChoices = FeatureChoices()) {
        self.choices = choices
    }

    func isOn(_ feature: AppFeature) -> Bool {
        choices.isOn(feature)
    }

    func follow(_ feature: AppFeature, as follower: AnyObject, onChange: @escaping @MainActor (Bool) -> Void) {
        followings.append(Following(follower: follower, feature: feature, onChange: onChange))
        onChange(isOn(feature))
    }

    func use(_ choices: FeatureChoices) {
        let previous = self.choices
        self.choices = choices
        followings.removeAll { $0.follower == nil }
        for following in followings where previous.isOn(following.feature) != choices.isOn(following.feature) {
            following.onChange(choices.isOn(following.feature))
        }
    }
}
