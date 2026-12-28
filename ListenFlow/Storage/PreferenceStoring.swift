import Foundation

@MainActor
protocol PreferenceStoring: AnyObject {
    func load() -> PlaybackPreferences
    func save(_ preferences: PlaybackPreferences)
}

@MainActor
final class UserDefaultsPreferenceStore: PreferenceStoring {
    private enum Keys {
        static let playbackRate = "listenflow.playbackRate"
        static let seekStep = "listenflow.seekStep"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PlaybackPreferences {
        let rate: Double
        if defaults.object(forKey: Keys.playbackRate) != nil {
            rate = defaults.double(forKey: Keys.playbackRate)
        } else {
            rate = PlaybackPreferences.defaultRate
        }

        let step: TimeInterval
        if defaults.object(forKey: Keys.seekStep) != nil {
            step = defaults.double(forKey: Keys.seekStep)
        } else {
            step = PlaybackPreferences.defaultSeekStep
        }

        return PlaybackPreferences(playbackRate: rate, seekStep: step)
    }

    func save(_ preferences: PlaybackPreferences) {
        let normalized = PlaybackPreferences(
            playbackRate: preferences.playbackRate,
            seekStep: preferences.seekStep
        )
        defaults.set(normalized.playbackRate, forKey: Keys.playbackRate)
        defaults.set(normalized.seekStep, forKey: Keys.seekStep)
    }
}
